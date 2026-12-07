import Foundation

/// Every GATT operation the diagnostic probe might perform. The BLE layer must call
/// `ProbePolicy.evaluate` before each one and do nothing on `.denied`. That makes the policy
/// the single place to audit for "can this tool move the motor?".
public enum ProbeOperation: Sendable, Hashable {
    case read(service: String, characteristic: String)
    case subscribe(service: String, characteristic: String)
    case write(service: String, characteristic: String, bytes: [UInt8])
}

public enum ProbeDecision: Sendable, Hashable {
    case allowed
    case denied(reason: String)

    public var isAllowed: Bool { self == .allowed }
}

/// Phase 2 safety policy: **read-only by construction**.
///
/// - Reads: an allowlist of standard, side-effect-free characteristics.
/// - Subscriptions: telemetry/status channels only.
/// - Writes: exactly one frame, the WiLink status query `F7 A2 00 00 A2 FD`, to FE02 under
///   FE00/FEE7. Only at `.statusQuery` level (explicit opt-in) and rate-limited. This frame has
///   been sent to an early WPA1F before (hass-walkingpad PR #27) and is what every WiLink
///   client polls with. It is a query, not a motor command.
/// - Everything else is denied, including FTMS Control Point, vendor, preference (F7 A6) and OTA.
public struct ProbePolicy: Sendable {

    public enum Level: String, Sendable, Codable, CaseIterable {
        /// Read + subscribe only. Nothing is ever written.
        case passive
        /// Passive plus the rate-limited status query.
        case statusQuery
    }

    public static let readAllowlist: Set<String> = [
        BLEIdentifiers.deviceName, BLEIdentifiers.appearance,
        BLEIdentifiers.systemID, BLEIdentifiers.modelNumber, BLEIdentifiers.serialNumber,
        BLEIdentifiers.firmwareRevision, BLEIdentifiers.hardwareRevision, BLEIdentifiers.softwareRevision,
        BLEIdentifiers.manufacturerName, BLEIdentifiers.pnpID, BLEIdentifiers.batteryLevel,
        BLEIdentifiers.ftmsFeature, BLEIdentifiers.ftmsSupportedSpeedRange, BLEIdentifiers.ftmsSupportedInclinationRange,
    ]

    /// (service, characteristic) pairs. Scoped by service because FE01 means different things
    /// under unknown services.
    public static let subscribeAllowlist: Set<ServiceCharacteristic> = [
        ServiceCharacteristic(BLEIdentifiers.wilinkService, BLEIdentifiers.wilinkStatus),
        ServiceCharacteristic(BLEIdentifiers.wilinkEarlyA1Service, BLEIdentifiers.wilinkStatus),
        ServiceCharacteristic(BLEIdentifiers.ftmsService, BLEIdentifiers.ftmsTreadmillData),
        ServiceCharacteristic(BLEIdentifiers.ftmsService, BLEIdentifiers.ftmsMachineStatus),
        ServiceCharacteristic(BLEIdentifiers.ftmsService, BLEIdentifiers.ftmsTrainingStatus),
    ]

    public static let statusQueryFrame: [UInt8] = [0xF7, 0xA2, 0x00, 0x00, 0xA2, 0xFD]
    public static let statusQueryTargets: Set<ServiceCharacteristic> = [
        ServiceCharacteristic(BLEIdentifiers.wilinkService, BLEIdentifiers.wilinkCommand),
        ServiceCharacteristic(BLEIdentifiers.wilinkEarlyA1Service, BLEIdentifiers.wilinkCommand),
    ]
    public static let minimumStatusQueryInterval: Duration = .seconds(1)
    public static let maximumStatusQueriesPerSession = 600  // 10 min at 1 Hz: a runaway-loop guard

    public let level: Level
    private var lastStatusQuery: ContinuousClock.Instant?
    public private(set) var statusQueriesSent = 0

    public init(level: Level) {
        self.level = level
    }

    /// Pure decision. Does not record anything. Call `recordWrite` after a write actually went out.
    public func evaluate(_ operation: ProbeOperation, now: ContinuousClock.Instant) -> ProbeDecision {
        switch operation {
        case .read(let service, let characteristic):
            let key = ServiceCharacteristic(service, characteristic)
            if let reason = Self.hardBlock(key) { return .denied(reason: reason) }
            return Self.readAllowlist.contains(key.characteristic)
                ? .allowed
                : .denied(reason: "Read of \(key) is not on the allowlist")

        case .subscribe(let service, let characteristic):
            let key = ServiceCharacteristic(service, characteristic)
            if let reason = Self.hardBlock(key) { return .denied(reason: reason) }
            return Self.subscribeAllowlist.contains(key)
                ? .allowed
                : .denied(reason: "Subscription to \(key) is not on the allowlist")

        case .write(let service, let characteristic, let bytes):
            let key = ServiceCharacteristic(service, characteristic)
            if let reason = Self.hardBlock(key) { return .denied(reason: reason) }
            guard level == .statusQuery else {
                return .denied(reason: "Probe level is passive: no writes at all")
            }
            guard Self.statusQueryTargets.contains(key) else {
                return .denied(reason: "Writes are only allowed to WiLink FE02, not \(key)")
            }
            guard bytes == Self.statusQueryFrame else {
                return .denied(reason: "Only the status query \(Hex.string(Self.statusQueryFrame)) may be written; got \(Hex.string(bytes))")
            }
            guard statusQueriesSent < Self.maximumStatusQueriesPerSession else {
                return .denied(reason: "Status query budget (\(Self.maximumStatusQueriesPerSession)) exhausted")
            }
            if let lastStatusQuery, lastStatusQuery.duration(to: now) < Self.minimumStatusQueryInterval {
                return .denied(reason: "Status query rate limit (1 per \(Self.minimumStatusQueryInterval))")
            }
            return .allowed
        }
    }

    public mutating func recordWrite(at now: ContinuousClock.Instant) {
        lastStatusQuery = now
        statusQueriesSent += 1
    }

    /// Never allowed, whatever the level: firmware update, vendor channels, FTMS control.
    private static func hardBlock(_ key: ServiceCharacteristic) -> String? {
        if BLEIdentifiers.otaIdentifiers.contains(key.characteristic) || key.service.hasPrefix("32E2314C-") {
            return "OTA (firmware update) characteristics are hard-blocked"
        }
        let vendor: Set<String> = [
            BLEIdentifiers.ksSupplementWrite, BLEIdentifiers.ksSupplementWriteV6, BLEIdentifiers.ksVendorPreamble,
        ]
        if vendor.contains(key.characteristic) {
            return "KingSmith vendor command characteristics are hard-blocked"
        }
        if key.characteristic == BLEIdentifiers.ftmsControlPoint {
            return "FTMS Control Point is motor control and is hard-blocked in Phase 2"
        }
        return nil
    }
}

public struct ServiceCharacteristic: Sendable, Hashable, Codable, CustomStringConvertible {
    public let service: String
    public let characteristic: String

    public init(_ service: String, _ characteristic: String) {
        self.service = BLEUUID.normalize(service)
        self.characteristic = BLEUUID.normalize(characteristic)
    }

    public var description: String { "\(service)/\(characteristic)" }
}
