import Foundation
import Network

public enum MiIOLinkState: Sendable, Equatable {
    case preparing
    case ready
    /// iOS reports a missing Local Network permission here (policy denied).
    case waiting(String)
    case failed(String)
    case cancelled
}

/// One UDP association with the treadmill. Abstracted so tests can plug in a simulated device.
public protocol MiIODatagramLink: Sendable {
    func start()
    func send(_ bytes: [UInt8])
    func cancel()
}

public typealias MiIOLinkFactory = @MainActor (
    _ host: String,
    _ port: UInt16,
    _ onDatagram: @escaping @Sendable ([UInt8]) -> Void,
    _ onState: @escaping @Sendable (MiIOLinkState) -> Void
) -> any MiIODatagramLink

/// Network.framework UDP link. Unicast only: no broadcast, so iOS needs just the Local Network
/// permission, not the restricted multicast entitlement.
public final class NWMiIOLink: MiIODatagramLink {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "walkingpad.miio.udp")
    private let onDatagram: @Sendable ([UInt8]) -> Void
    private let onState: @Sendable (MiIOLinkState) -> Void

    public init(host: String, port: UInt16,
                onDatagram: @escaping @Sendable ([UInt8]) -> Void,
                onState: @escaping @Sendable (MiIOLinkState) -> Void) {
        connection = NWConnection(host: NWEndpoint.Host(host),
                                  port: NWEndpoint.Port(rawValue: port) ?? 54321,
                                  using: .udp)
        self.onDatagram = onDatagram
        self.onState = onState
    }

    public func start() {
        let onState = onState
        connection.stateUpdateHandler = { state in
            switch state {
            case .setup, .preparing: onState(.preparing)
            case .ready: onState(.ready)
            case .waiting(let error): onState(.waiting(error.localizedDescription))
            case .failed(let error): onState(.failed(error.localizedDescription))
            case .cancelled: onState(.cancelled)
            @unknown default: onState(.preparing)
            }
        }
        connection.start(queue: queue)
        receive()
    }

    private func receive() {
        connection.receiveMessage { [weak self] data, _, _, _ in
            guard let self else { return }
            if let data, !data.isEmpty { self.onDatagram([UInt8](data)) }
            switch self.connection.state {
            case .cancelled, .failed: return
            default: self.receive()
            }
        }
    }

    public func send(_ bytes: [UInt8]) {
        connection.send(content: Data(bytes), completion: .contentProcessed { _ in })
    }

    public func cancel() {
        connection.cancel()
    }
}

/// miIO request/response client for the treadmill. `@MainActor` like the BLE stack
/// (ARCHITECTURE.md §3): replies are matched to requests by id on one executor, so a STOP can be
/// in flight while a status poll is too, without locks.
@MainActor
public final class WalkingPadMiIOClient {

    public struct Configuration: Sendable, Equatable {
        public var host: String
        public var port: UInt16
        /// The DID from the owner's Mi Home record. A different device at that IP is refused.
        public var expectedDeviceID: UInt32?
        public var token: MiIOToken
        public var requestTimeout: Duration
        public var helloTimeout: Duration

        public init(host: String, port: UInt16 = 54321, expectedDeviceID: UInt32?, token: MiIOToken,
                    requestTimeout: Duration = .milliseconds(1500), helloTimeout: Duration = .seconds(2)) {
            self.host = host
            self.port = port
            self.expectedDeviceID = expectedDeviceID
            self.token = token
            self.requestTimeout = requestTimeout
            self.helloTimeout = helloTimeout
        }
    }

    public enum ClientError: Error, Sendable, Equatable, LocalizedError {
        case noHelloReply
        case wrongDevice(found: UInt32, expected: UInt32)
        case noReply(String)
        case wrongToken
        case notConnected

        public var errorDescription: String? {
            switch self {
            case .noHelloReply: "The treadmill did not answer. Check that it is on and on the same Wi-Fi, and that Local Network access is allowed."
            case .wrongDevice(let found, let expected): "Another device answered (ID \(found), expected \(expected)). Check the IP address."
            case .noReply(let what): "No reply to \(what)."
            case .wrongToken: "The treadmill rejected the token. Check it in Settings."
            case .notConnected: "Not connected."
            }
        }
    }

    public let configuration: Configuration
    public private(set) var linkState: MiIOLinkState = .preparing
    public private(set) var deviceID: UInt32?
    public private(set) var packetsSent = 0
    public private(set) var timeouts = 0

    private let linkFactory: MiIOLinkFactory
    private var link: (any MiIODatagramLink)?
    private let hello = PendingOperation<MiIOHeader>(name: "miIO hello")
    private var pending: [Int: PendingOperation<MiIOReply>] = [:]
    private var stamp: UInt32 = 0
    private var nextID = Int.random(in: 10_000...60_000)
    private var consecutiveTimeouts = 0

    public static let networkLink: MiIOLinkFactory = { host, port, onDatagram, onState in
        NWMiIOLink(host: host, port: port, onDatagram: onDatagram, onState: onState)
    }

    public init(configuration: Configuration, linkFactory: @escaping MiIOLinkFactory = WalkingPadMiIOClient.networkLink) {
        self.configuration = configuration
        self.linkFactory = linkFactory
    }

    /// Hello: learns the device id and clock, and refuses a device that is not the expected one.
    @discardableResult
    public func handshake() async throws -> UInt32 {
        let link = ensureLink()
        let header: MiIOHeader
        do {
            header = try await hello.run(timeout: configuration.helloTimeout) {
                link.send(MiIOCodec.helloPacket)
                packetsSent += 1
            }
        } catch is WalkingPadBLEError {
            throw ClientError.noHelloReply
        }
        if let expected = configuration.expectedDeviceID, header.deviceID != expected {
            deviceID = nil
            throw ClientError.wrongDevice(found: header.deviceID, expected: expected)
        }
        deviceID = header.deviceID
        stamp = header.stamp
        consecutiveTimeouts = 0
        return header.deviceID
    }

    /// Sends one request and waits for the reply with the same id. A device-side error comes back
    /// as a reply with `error` set; the caller decides what it means.
    public func send(_ request: MiIORequest) async throws -> MiIOReply {
        if deviceID == nil || consecutiveTimeouts >= 2 {
            try await handshake()
        }
        guard let packet = nextPacket(for: request) else { throw ClientError.notConnected }
        let link = ensureLink()
        let op = PendingOperation<MiIOReply>(name: request.method)
        pending[packet.id] = op
        defer { pending[packet.id] = nil }
        do {
            let reply = try await op.run(timeout: configuration.requestTimeout) {
                link.send(packet.bytes)
                packetsSent += 1
            }
            consecutiveTimeouts = 0
            return reply
        } catch is WalkingPadBLEError {
            timeouts += 1
            consecutiveTimeouts += 1
            throw ClientError.noReply(request.method)
        }
    }

    /// Puts one STOP on the wire synchronously, before any `await` (ARCHITECTURE.md §5.2 rule 3).
    /// Its reply is not awaited; the caller's confirm loop sends acknowledged STOPs right after.
    @discardableResult
    public func sendStopImmediately() -> Bool {
        guard let link, let packet = nextPacket(for: .stop) else { return false }
        link.send(packet.bytes)
        packetsSent += 1
        return true
    }

    public func close() {
        link?.cancel()
        link = nil
        deviceID = nil
        hello.resolve(.failure(ClientError.notConnected))
        for op in pending.values { op.resolve(.failure(ClientError.notConnected)) }
        pending.removeAll()
    }

    private func nextPacket(for request: MiIORequest) -> (id: Int, bytes: [UInt8])? {
        guard let deviceID else { return nil }
        let id = nextID
        nextID += 1
        stamp &+= 1
        let bytes = MiIOCodec.buildRequest(payload: request.payload(id: id), deviceID: deviceID,
                                           stamp: stamp, token: configuration.token)
        return (id, bytes)
    }

    private func ensureLink() -> any MiIODatagramLink {
        if let link { return link }
        let made = linkFactory(configuration.host, configuration.port,
                               { [weak self] bytes in Task { @MainActor in self?.deliver(bytes) } },
                               { [weak self] state in Task { @MainActor in self?.linkState = state } })
        link = made
        made.start()
        return made
    }

    private func deliver(_ bytes: [UInt8]) {
        guard let header = try? MiIOCodec.header(bytes) else { return }
        if bytes.count == MiIOCodec.headerLength {
            hello.resolve(.success(header))
            return
        }
        guard header.deviceID == deviceID else { return }
        do {
            let (_, plain) = try MiIOCodec.openReply(bytes, token: configuration.token)
            stamp = max(stamp, header.stamp)
            let reply = try MiIOReply.decode(plain)
            pending[reply.id]?.resolve(.success(reply))
        } catch MiIOCodecError.checksumMismatch {
            for op in pending.values { op.resolve(.failure(ClientError.wrongToken)) }
        } catch {
            // Malformed or undecodable reply: ignore it; the request times out instead.
        }
    }
}
