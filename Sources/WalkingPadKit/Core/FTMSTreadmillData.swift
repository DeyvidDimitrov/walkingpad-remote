import Foundation

/// FTMS Treadmill Data (0x2ACD). Every optional field stays `nil` when the flags say it is
/// absent: a missing field is never reported as 0 (WalkingPadSDK does that, SECURITY_AUDIT.md A-11).
///
/// Flag bit 0 is "More Data". When it is **set**, Instantaneous Speed is **absent**. Both
/// WalkingPadSDK and walkingpad-controller read speed unconditionally, which misplaces every
/// following field in a multi-packet record.
public struct FTMSTreadmillData: Sendable, Hashable {

    public struct Flags: OptionSet, Sendable, Hashable {
        public let rawValue: UInt16
        public init(rawValue: UInt16) { self.rawValue = rawValue }

        public static let moreData = Flags(rawValue: 1 << 0)
        public static let averageSpeed = Flags(rawValue: 1 << 1)
        public static let totalDistance = Flags(rawValue: 1 << 2)
        public static let inclination = Flags(rawValue: 1 << 3)
        public static let elevationGain = Flags(rawValue: 1 << 4)
        public static let instantaneousPace = Flags(rawValue: 1 << 5)
        public static let averagePace = Flags(rawValue: 1 << 6)
        public static let expendedEnergy = Flags(rawValue: 1 << 7)
        public static let heartRate = Flags(rawValue: 1 << 8)
        public static let metabolicEquivalent = Flags(rawValue: 1 << 9)
        public static let elapsedTime = Flags(rawValue: 1 << 10)
        public static let remainingTime = Flags(rawValue: 1 << 11)
        public static let forceOnBeltAndPower = Flags(rawValue: 1 << 12)
        /// Reserved in the SIG spec. KingSmith uses it for uint16 LE steps + 1 pad byte
        /// (walkingpad-controller `ftms.py`, decoded from KS Fit).
        public static let kingSmithSteps = Flags(rawValue: 1 << 13)
    }

    public enum ParseError: Error, Sendable, Hashable {
        case tooShort
        case truncated(field: String, flags: UInt16, length: Int)
    }

    public let flags: Flags
    /// 0.01 km/h.
    public let speedHundredthsKmh: UInt16?
    public let averageSpeedHundredthsKmh: UInt16?
    public let totalDistanceMeters: UInt32?
    public let inclinationTenthsPercent: Int16?
    public let totalEnergyKcal: UInt16?
    public let heartRateBpm: UInt8?
    public let elapsedSeconds: UInt16?
    public let remainingSeconds: UInt16?
    public let steps: UInt16?
    /// Bit 13 was set but the 3 vendor bytes were missing. WalkingPadSDK's "real capture" test
    /// frame (flags 0x2484, 14 bytes) looks like this. Standard SIG fields are parsed strictly
    /// (a truncated one rejects the record). The vendor field is tolerated and flagged instead.
    public let vendorExtensionTruncated: Bool
    public let bytes: [UInt8]

    public var speedKmh: Double? { speedHundredthsKmh.map { Double($0) / 100 } }

    public static func parse(_ data: [UInt8]) -> Result<FTMSTreadmillData, ParseError> {
        var reader = ByteReader(data)
        guard let rawFlags = reader.uint16LE() else { return .failure(.tooShort) }
        let flags = Flags(rawValue: rawFlags)

        func truncated(_ field: String) -> ParseError {
            .truncated(field: field, flags: rawFlags, length: data.count)
        }

        var speed: UInt16?
        if !flags.contains(.moreData) {
            guard let value = reader.uint16LE() else { return .failure(truncated("instantaneousSpeed")) }
            speed = value
        }

        var averageSpeed: UInt16?
        if flags.contains(.averageSpeed) {
            guard let value = reader.uint16LE() else { return .failure(truncated("averageSpeed")) }
            averageSpeed = value
        }
        var distance: UInt32?
        if flags.contains(.totalDistance) {
            guard let value = reader.uint24LE() else { return .failure(truncated("totalDistance")) }
            distance = value
        }
        var inclination: Int16?
        if flags.contains(.inclination) {
            // Inclination sint16 + Ramp Angle Setting sint16.
            guard let value = reader.int16LE(), reader.skip(2) else { return .failure(truncated("inclination")) }
            inclination = value
        }
        if flags.contains(.elevationGain) {
            guard reader.skip(4) else { return .failure(truncated("elevationGain")) }
        }
        if flags.contains(.instantaneousPace) {
            guard reader.skip(1) else { return .failure(truncated("instantaneousPace")) }
        }
        if flags.contains(.averagePace) {
            guard reader.skip(1) else { return .failure(truncated("averagePace")) }
        }
        var energy: UInt16?
        if flags.contains(.expendedEnergy) {
            // Total Energy uint16 + Energy/Hour uint16 + Energy/Minute uint8.
            guard let total = reader.uint16LE(), reader.skip(3) else { return .failure(truncated("expendedEnergy")) }
            // 0xFFFF means "Data Not Available" in the FTMS spec.
            energy = total == 0xFFFF ? nil : total
        }
        var heartRate: UInt8?
        if flags.contains(.heartRate) {
            guard let value = reader.uint8() else { return .failure(truncated("heartRate")) }
            heartRate = value
        }
        if flags.contains(.metabolicEquivalent) {
            guard reader.skip(1) else { return .failure(truncated("metabolicEquivalent")) }
        }
        var elapsed: UInt16?
        if flags.contains(.elapsedTime) {
            guard let value = reader.uint16LE() else { return .failure(truncated("elapsedTime")) }
            elapsed = value
        }
        var remaining: UInt16?
        if flags.contains(.remainingTime) {
            guard let value = reader.uint16LE() else { return .failure(truncated("remainingTime")) }
            remaining = value
        }
        if flags.contains(.forceOnBeltAndPower) {
            guard reader.skip(4) else { return .failure(truncated("forceOnBeltAndPower")) }
        }
        var steps: UInt16?
        var vendorExtensionTruncated = false
        if flags.contains(.kingSmithSteps) {
            if let value = reader.uint16LE(), reader.skip(1) {
                steps = value
            } else {
                vendorExtensionTruncated = true
            }
        }

        return .success(FTMSTreadmillData(
            flags: flags, speedHundredthsKmh: speed, averageSpeedHundredthsKmh: averageSpeed,
            totalDistanceMeters: distance, inclinationTenthsPercent: inclination, totalEnergyKcal: energy,
            heartRateBpm: heartRate, elapsedSeconds: elapsed, remainingSeconds: remaining, steps: steps,
            vendorExtensionTruncated: vendorExtensionTruncated, bytes: data
        ))
    }
}

/// FTMS Fitness Machine Status (0x2ADA). Full opcode table from the FTMS 1.0 spec.
/// WalkingPadSDK maps 0x08 to "control lost"; 0x08 is Target Power Changed, and the real
/// "Control Permission Lost" is 0xFF (SECURITY_AUDIT.md A-05).
public enum FTMSMachineStatus: Sendable, Hashable {
    case reset
    case stoppedByUser
    case pausedByUser
    case stoppedBySafetyKey
    case startedOrResumedByUser
    case targetSpeedChanged(hundredthsKmh: UInt16)
    case targetInclineChanged
    case targetResistanceChanged
    case targetPowerChanged
    case targetHeartRateChanged
    case otherTargetChanged(opcode: UInt8)
    case controlPermissionLost
    case unknown(opcode: UInt8, payload: [UInt8])
    case malformed([UInt8])

    public static func parse(_ data: [UInt8]) -> FTMSMachineStatus {
        guard let opcode = data.first else { return .malformed(data) }
        let payload = Array(data.dropFirst())
        switch opcode {
        case 0x01: return .reset
        case 0x02:
            switch payload.first {
            case 0x01?: return .stoppedByUser
            case 0x02?: return .pausedByUser
            default: return .malformed(data)
            }
        case 0x03: return .stoppedBySafetyKey
        case 0x04: return .startedOrResumedByUser
        case 0x05:
            var reader = ByteReader(payload)
            guard let speed = reader.uint16LE() else { return .malformed(data) }
            return .targetSpeedChanged(hundredthsKmh: speed)
        case 0x06: return .targetInclineChanged
        case 0x07: return .targetResistanceChanged
        case 0x08: return .targetPowerChanged
        case 0x09: return .targetHeartRateChanged
        case 0x0A...0x15: return .otherTargetChanged(opcode: opcode)
        case 0xFF: return .controlPermissionLost
        default: return .unknown(opcode: opcode, payload: payload)
        }
    }

    /// True when the event is the machine itself reporting the belt has been stopped. Pause is
    /// deliberately excluded: a paused session can resume.
    public var reportsStop: Bool {
        switch self {
        case .stoppedByUser, .stoppedBySafetyKey: return true
        default: return false
        }
    }
}

/// FTMS Supported Speed Range (0x2AD4): min, max, increment, all uint16 in 0.01 km/h.
public struct FTMSSpeedRange: Sendable, Hashable, Codable {
    public let minimumHundredthsKmh: UInt16
    public let maximumHundredthsKmh: UInt16
    public let incrementHundredthsKmh: UInt16

    public static func parse(_ data: [UInt8]) -> FTMSSpeedRange? {
        var reader = ByteReader(data)
        guard let min = reader.uint16LE(), let max = reader.uint16LE(), let inc = reader.uint16LE(),
              min <= max else { return nil }
        return FTMSSpeedRange(minimumHundredthsKmh: min, maximumHundredthsKmh: max, incrementHundredthsKmh: inc)
    }
}

/// FTMS Feature (0x2ACC): two uint32 bitfields. Only the bits this project reports are named.
public struct FTMSFeature: Sendable, Hashable, Codable {
    public let machineFeatures: UInt32
    public let targetSettingFeatures: UInt32

    public var supportsSpeedTarget: Bool { targetSettingFeatures & 0x1 != 0 }
    public var reportsStepCount: Bool { machineFeatures & (1 << 6) != 0 }
    public var reportsExpendedEnergy: Bool { machineFeatures & (1 << 9) != 0 }

    public static func parse(_ data: [UInt8]) -> FTMSFeature? {
        var reader = ByteReader(data)
        guard let machine = reader.uint32LE(), let target = reader.uint32LE() else { return nil }
        return FTMSFeature(machineFeatures: machine, targetSettingFeatures: target)
    }
}
