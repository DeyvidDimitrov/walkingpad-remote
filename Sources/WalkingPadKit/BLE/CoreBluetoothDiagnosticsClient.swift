#if canImport(CoreBluetooth)
@preconcurrency import CoreBluetooth
import Foundation

/// The real `WalkingPadDiagnosticsClient`. It composes the manager, the scanner and one
/// connection manager per connection, and runs **every** GATT operation through `ProbePolicy`.
///
/// It never reconnects on its own. After an unexpected disconnect the user must connect again
/// explicitly. That is the Phase 2 rehearsal of the Phase 3 "no auto-resume" rule.
@MainActor
public final class CoreBluetoothDiagnosticsClient: WalkingPadDiagnosticsClient {

    public struct Configuration: Sendable {
        public var connectTimeout: Duration
        public var gattTimeout: Duration
        public var redactSerial: Bool
        public var maxObservedValues: Int

        public init(connectTimeout: Duration = .seconds(15), gattTimeout: Duration = .seconds(5),
                    redactSerial: Bool = true, maxObservedValues: Int = 500) {
            self.connectTimeout = connectTimeout
            self.gattTimeout = gattTimeout
            self.redactSerial = redactSerial
            self.maxObservedValues = maxObservedValues
        }
    }

    private let configuration: Configuration
    private let bluetooth: WalkingPadBluetoothManager
    private let scanner: WalkingPadDeviceScanner
    private let clock = ContinuousClock()

    private var connection: WalkingPadConnectionManager?
    private var policy = ProbePolicy(level: .passive)
    private var telemetry = WalkingPadTelemetryService()
    private var info: ConnectedDeviceInfo?
    private var advertisement: AdvertisementSnapshot?
    private var connectedAt: ContinuousClock.Instant?
    private var observed: [ObservedValue] = []
    private var denied: [String] = []
    private var errors: [String] = []
    private var onUpdate: (@MainActor (SessionUpdate) -> Void)?

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
        let bluetooth = WalkingPadBluetoothManager()
        self.bluetooth = bluetooth
        self.scanner = WalkingPadDeviceScanner(bluetooth: bluetooth)
    }

    public var availability: BluetoothAvailability { bluetooth.availability }

    public func prepare(timeout: Duration) async throws {
        try await bluetooth.waitUntilPoweredOn(timeout: timeout)
    }

    public func startScan(onDevice: @escaping @MainActor (DiscoveredDevice) -> Void) throws {
        try scanner.start(onDevice: onDevice)
    }

    public func stopScan() {
        scanner.stop()
    }

    /// CLI helper: scan until a device whose name contains `query` (or whose identifier equals it) appears.
    public func find(_ query: String, timeout: Duration) async throws -> DiscoveredDevice {
        try await scanner.find(query, timeout: timeout)
    }

    // MARK: - Connect

    public func connect(_ deviceID: UUID, level: ProbePolicy.Level,
                        onUpdate: @escaping @MainActor (SessionUpdate) -> Void) async throws -> ConnectedDeviceInfo {
        guard connection == nil else { throw WalkingPadBLEError.busy("connect") }
        guard let peripheral = scanner.peripheral(for: deviceID) else { throw WalkingPadBLEError.deviceNotFound }
        scanner.stop()

        resetSessionState(level: level)
        self.onUpdate = onUpdate
        advertisement = scanner.devices[deviceID]?.advertisement

        let connection = WalkingPadConnectionManager(bluetooth: bluetooth)
        self.connection = connection
        connection.onPhaseChange = { [weak self] phase in self?.onUpdate?(.phase(phase)) }
        connection.onNotification = { [weak self] key, bytes in self?.handleNotification(key, bytes) }
        connection.onDisconnect = { [weak self] reason, unexpected in
            self?.handleDisconnect(reason: reason, unexpected: unexpected)
        }

        do {
            try await connection.connect(peripheral, timeout: configuration.connectTimeout)
            connectedAt = clock.now
            let inventory = try await connection.discoverInventory(timeout: configuration.gattTimeout)
            let layout = GATTLayoutClassifier.classify(inventory)
            connection.setPhase(.reading)
            let deviceInformation = await readAllowlisted(inventory, using: connection)
            await subscribeAllowlisted(inventory, using: connection)
            connection.setPhase(.ready)
            let info = ConnectedDeviceInfo(deviceID: deviceID, inventory: inventory, layout: layout,
                                           deviceInformation: deviceInformation)
            self.info = info
            return info
        } catch {
            errors.append("connect: \(error.localizedDescription)")
            await connection.disconnect()
            self.connection = nil
            throw error
        }
    }

    public func disconnect() async {
        guard let connection else { return }
        await connection.disconnect()
        self.connection = nil
    }

    // MARK: - The one write

    public func sendStatusQuery() async throws {
        guard let connection, let info, connection.phase == .ready else { throw WalkingPadBLEError.notConnected }
        guard let channel = info.layout.wilinkStandard ?? info.layout.wilinkEarlyA1, channel.commandIsWritable else {
            throw WalkingPadBLEError.deniedByPolicy("This device has no WiLink command channel; there is nothing to query.")
        }
        let key = ServiceCharacteristic(channel.serviceUUID, BLEIdentifiers.wilinkCommand)
        let frame = ProbePolicy.statusQueryFrame
        let now = clock.now
        let decision = policy.evaluate(.write(service: key.service, characteristic: key.characteristic, bytes: frame), now: now)
        if case .denied(let reason) = decision {
            denied.append("write \(key): \(reason)")
            throw WalkingPadBLEError.deniedByPolicy(reason)
        }
        // Record *before* awaiting. Check-then-act across an `await` is a race even on one actor:
        // a second call could pass `evaluate` while the first is suspended in `write`.
        policy.recordWrite(at: now)
        telemetry.recordStatusQuerySent()
        _ = try await connection.write(key, bytes: frame, timeout: configuration.gattTimeout)
    }

    // MARK: - Report

    public func currentReport(listenSeconds: Int) -> DiagnosticReport? {
        guard let info else { return nil }
        return DiagnosticReport(
            generatedAt: Date(),
            tool: "WalkingPadKit \(WalkingPadKitInfo.version)",
            probeLevel: policy.level,
            listenSeconds: listenSeconds,
            advertisement: advertisement,
            inventory: info.inventory,
            deviceInformation: info.deviceInformation,
            assessment: WalkingPadProtocolDetector.assess(info.layout, observation: telemetry.observation),
            observation: telemetry.observation,
            observedValues: observed,
            deniedOperations: denied,
            errors: errors
        )
    }

    // MARK: - Private

    private func resetSessionState(level: ProbePolicy.Level) {
        policy = ProbePolicy(level: level)
        telemetry = WalkingPadTelemetryService()
        info = nil
        connectedAt = nil
        observed = []
        denied = []
        errors = []
    }

    private func readAllowlisted(_ inventory: GATTInventory, using connection: WalkingPadConnectionManager) async -> [String: String] {
        var values: [String: String] = [:]
        for service in inventory.services {
            for characteristic in service.characteristics where characteristic.properties.contains(.read) {
                let key = ServiceCharacteristic(service.uuid, characteristic.uuid)
                let decision = policy.evaluate(.read(service: key.service, characteristic: key.characteristic), now: clock.now)
                guard decision.isAllowed else {
                    if case .denied(let reason) = decision { denied.append("read \(key): \(reason)") }
                    continue
                }
                do {
                    let bytes = try await connection.read(key, timeout: configuration.gattTimeout)
                    values[DeviceInformationDecoder.label(for: key.characteristic)] = DeviceInformationDecoder.decode(
                        characteristic: key.characteristic, bytes: bytes, redactSerial: configuration.redactSerial)
                } catch {
                    errors.append("read \(key): \(error.localizedDescription)")
                }
            }
        }
        return values
    }

    private func subscribeAllowlisted(_ inventory: GATTInventory, using connection: WalkingPadConnectionManager) async {
        for service in inventory.services {
            for characteristic in service.characteristics where characteristic.properties.canSubscribe {
                let key = ServiceCharacteristic(service.uuid, characteristic.uuid)
                let decision = policy.evaluate(.subscribe(service: key.service, characteristic: key.characteristic), now: clock.now)
                guard decision.isAllowed else {
                    if case .denied(let reason) = decision { denied.append("subscribe \(key): \(reason)") }
                    continue
                }
                do {
                    try await connection.subscribe(key, timeout: configuration.gattTimeout)
                } catch {
                    errors.append("subscribe \(key): \(error.localizedDescription)")
                }
            }
        }
    }

    private func handleNotification(_ key: ServiceCharacteristic, _ bytes: [UInt8]) {
        let now = clock.now
        let rejectedBefore = telemetry.observation.rejectedStatusFrames
        let snapshots = telemetry.ingest(characteristic: key.characteristic, bytes: bytes, at: now)
        let rejected = telemetry.observation.rejectedStatusFrames > rejectedBefore

        let decoded: String
        if let last = snapshots.last {
            decoded = last.summary
        } else if rejected {
            decoded = "REJECTED (length/header/checksum/terminator)"
        } else if key.characteristic == BLEIdentifiers.ftmsMachineStatus, let status = telemetry.lastMachineStatus {
            decoded = "machine status: \(status)"
        } else if key.characteristic == BLEIdentifiers.wilinkStatus {
            decoded = "fragment buffered (\(bytes.count) bytes)"
        } else {
            decoded = ""
        }

        let value = ObservedValue(millisecondsSinceConnect: milliseconds(since: connectedAt, now: now),
                                  service: key.service, characteristic: key.characteristic,
                                  hex: Hex.string(bytes), decoded: decoded)
        if observed.count < configuration.maxObservedValues {
            observed.append(value)
        }
        onUpdate?(.observed(value))
        for snapshot in snapshots {
            onUpdate?(.telemetry(snapshot))
        }
        if key.characteristic == BLEIdentifiers.ftmsMachineStatus, let status = telemetry.lastMachineStatus {
            onUpdate?(.machineStatus(status))
        }
    }

    private func handleDisconnect(reason: String?, unexpected: Bool) {
        telemetry.markLinkLost()
        if unexpected {
            errors.append("Unexpected disconnect\(reason.map { ": \($0)" } ?? ""). Belt state is now UNKNOWN, not stopped.")
        }
        connection = nil
        onUpdate?(.disconnected(reason: reason, unexpected: unexpected))
    }

    private func milliseconds(since start: ContinuousClock.Instant?, now: ContinuousClock.Instant) -> Int {
        guard let start else { return 0 }
        let components = start.duration(to: now).components
        return Int(components.seconds) * 1000 + Int(components.attoseconds / 1_000_000_000_000_000)
    }
}
#endif
