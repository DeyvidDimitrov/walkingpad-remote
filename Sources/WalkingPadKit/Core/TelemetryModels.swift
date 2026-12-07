import Foundation

/// What the app is willing to say about the belt.
///
/// `.unknown` is the default and the state after any link loss. It is never shown as
/// "stopped": a dropped BLE link says nothing about the motor (SECURITY_AUDIT.md A-09, B-02).
public enum BeltState: Sendable, Hashable {
    case idle
    case running
    /// Device-reported code whose meaning conflicts between sources. Shown raw.
    case unverified(raw: UInt8)
    /// No fresh device telemetry: never received, stale, or the link dropped.
    case unknown
}

public enum TelemetrySource: String, Sendable, Codable {
    case wilinkStatusFrame
    case ftmsTreadmillData
}

/// One decoded telemetry record. Every value is device-reported. `nil` means "the device did
/// not send it", and the UI shows "-". Nothing is estimated (no calories from speed × time).
public struct TelemetrySnapshot: Sendable, Hashable {
    public let source: TelemetrySource
    public let receivedAt: ContinuousClock.Instant
    public let beltState: BeltState
    /// FTMS has no belt-state field. There, idle/running is inferred from device speed == 0.
    public let beltStateIsInferred: Bool
    public let speedKmh: Double?
    public let distanceMeters: UInt32?
    public let elapsedSeconds: UInt32?
    public let steps: UInt32?
    /// WiLink frames carry no calories, so this is always nil on WiLink devices.
    public let caloriesKcal: UInt32?
    public let mode: WalkingPadMode?
    public let rawHex: String

    init(wilink frame: WiLinkStatusFrame, at instant: ContinuousClock.Instant) {
        source = .wilinkStatusFrame
        receivedAt = instant
        switch frame.belt {
        case .idle: beltState = .idle
        case .running: beltState = .running
        case .unverified(let raw): beltState = .unverified(raw: raw)
        }
        beltStateIsInferred = false
        speedKmh = frame.speedKmh
        distanceMeters = frame.distanceMeters
        elapsedSeconds = frame.elapsedSeconds
        steps = frame.steps
        caloriesKcal = nil
        mode = frame.mode
        rawHex = Hex.string(frame.bytes)
    }

    init(ftms data: FTMSTreadmillData, at instant: ContinuousClock.Instant) {
        source = .ftmsTreadmillData
        receivedAt = instant
        if let speed = data.speedHundredthsKmh {
            beltState = speed > 0 ? .running : .idle
        } else {
            beltState = .unknown
        }
        beltStateIsInferred = true
        speedKmh = data.speedKmh
        distanceMeters = data.totalDistanceMeters
        elapsedSeconds = data.elapsedSeconds.map(UInt32.init)
        steps = data.steps.map(UInt32.init)
        caloriesKcal = data.totalEnergyKcal.map(UInt32.init)
        mode = nil
        rawHex = Hex.string(data.bytes)
    }
}

public enum TelemetryFreshness: Sendable, Hashable {
    case none
    case fresh
    case stale(age: Duration)
    case linkLost

    /// Single definition of "fresh", shared by the telemetry service and the view model.
    public static func evaluate(latest: TelemetrySnapshot?, isLinkLost: Bool,
                                now: ContinuousClock.Instant, staleAfter: Duration) -> TelemetryFreshness {
        if isLinkLost { return .linkLost }
        guard let latest else { return .none }
        let age = latest.receivedAt.duration(to: now)
        return age <= staleAfter ? .fresh : .stale(age: age)
    }
}

extension BeltState {
    /// The only belt state that may be presented as *current*: anything not fresh is `.unknown`.
    public static func current(latest: TelemetrySnapshot?, isLinkLost: Bool,
                               now: ContinuousClock.Instant, staleAfter: Duration) -> BeltState {
        guard TelemetryFreshness.evaluate(latest: latest, isLinkLost: isLinkLost, now: now, staleAfter: staleAfter) == .fresh,
              let latest else { return .unknown }
        return latest.beltState
    }
}

/// Pure telemetry pipeline: bytes in, snapshots out. It has no CoreBluetooth and no clock of
/// its own (the caller passes `now`), so every staleness and link-loss rule is unit-testable.
public struct WalkingPadTelemetryService: Sendable {

    public static let defaultStaleAfter: Duration = .seconds(3)

    public let staleAfter: Duration
    public private(set) var latest: TelemetrySnapshot?
    public private(set) var lastMachineStatus: FTMSMachineStatus?
    public private(set) var observation = TelemetryObservation()
    public private(set) var isLinkLost = false
    private var assembler = WiLinkFrameAssembler()

    public init(staleAfter: Duration = WalkingPadTelemetryService.defaultStaleAfter) {
        self.staleAfter = staleAfter
    }

    /// Routes one notification by characteristic. Unknown characteristics are ignored.
    @discardableResult
    public mutating func ingest(characteristic: String, bytes: [UInt8],
                                at instant: ContinuousClock.Instant) -> [TelemetrySnapshot] {
        isLinkLost = false
        switch BLEUUID.normalize(characteristic) {
        case BLEIdentifiers.wilinkStatus:
            let rejectedBefore = assembler.rejectedFrames
            let frames = assembler.feed(bytes)
            observation.rejectedStatusFrames += assembler.rejectedFrames - rejectedBefore
            observation.validStatusFrames += frames.count
            let snapshots = frames.map { TelemetrySnapshot(wilink: $0, at: instant) }
            if let last = snapshots.last { latest = last }
            return snapshots

        case BLEIdentifiers.ftmsTreadmillData:
            switch FTMSTreadmillData.parse(bytes) {
            case .success(let data):
                observation.validStatusFrames += 1
                let snapshot = TelemetrySnapshot(ftms: data, at: instant)
                latest = snapshot
                return [snapshot]
            case .failure:
                observation.rejectedStatusFrames += 1
                return []
            }

        case BLEIdentifiers.ftmsMachineStatus:
            lastMachineStatus = FTMSMachineStatus.parse(bytes)
            return []

        default:
            return []
        }
    }

    public mutating func recordStatusQuerySent() {
        observation.statusQueriesSent += 1
    }

    /// Link dropped. Partial frames are discarded and the belt becomes `.unknown`. `latest`
    /// is kept for display as history ("last seen …") but is never treated as current.
    public mutating func markLinkLost() {
        isLinkLost = true
        assembler.reset()
    }

    public func freshness(now: ContinuousClock.Instant) -> TelemetryFreshness {
        TelemetryFreshness.evaluate(latest: latest, isLinkLost: isLinkLost, now: now, staleAfter: staleAfter)
    }

    public func currentBeltState(now: ContinuousClock.Instant) -> BeltState {
        BeltState.current(latest: latest, isLinkLost: isLinkLost, now: now, staleAfter: staleAfter)
    }
}
