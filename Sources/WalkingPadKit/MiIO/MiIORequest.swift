import Foundation

/// A belt speed the app is willing to send: 0.5 … 6.0 km/h in 0.5 steps (MIoT spec ksmb-v1
/// "Speed Level"; `set_speed` verified on hardware for 1.5 … 2.5, W-19). There is no other way to
/// express a speed, so an out-of-range or off-step value cannot reach the wire.
public struct WalkingPadSpeed: Sendable, Hashable, Comparable, CustomStringConvertible {
    public let halfSteps: Int

    public static let minimum = WalkingPadSpeed(validHalfSteps: 1)   // 0.5 km/h
    public static let maximum = WalkingPadSpeed(validHalfSteps: 12)  // 6.0 km/h

    public init?(halfSteps: Int) {
        guard (1...12).contains(halfSteps) else { return nil }
        self.halfSteps = halfSteps
    }

    public init?(kmh: Double) {
        guard kmh.isFinite else { return nil }
        let doubled = kmh * 2
        guard doubled == doubled.rounded() else { return nil }
        self.init(halfSteps: Int(doubled))
    }

    private init(validHalfSteps: Int) { halfSteps = validHalfSteps }

    public var kmh: Double { Double(halfSteps) / 2 }
    public var description: String { String(format: "%.1f km/h", kmh) }

    public static func < (a: WalkingPadSpeed, b: WalkingPadSpeed) -> Bool { a.halfSteps < b.halfSteps }

    /// The next speed up or down by one 0.5 step, or nil past `range`.
    public func stepped(by delta: Int, within range: ClosedRange<WalkingPadSpeed>) -> WalkingPadSpeed? {
        guard let next = WalkingPadSpeed(halfSteps: halfSteps + delta), range.contains(next) else { return nil }
        return next
    }
}

public enum MiIOReadableProperty: String, Sendable, CaseIterable {
    case power
    case mode
    case startSpeed = "start_speed"
    case sensitivity
    case state
}

/// Every request this app can ever send to the treadmill. There is no raw method/params API
/// (ARCHITECTURE.md §5.1): an unknown method, AUTO mode, power-off, or a preference write cannot
/// be expressed. The motor commands are the ones verified on the owner's v1 (W-14, W-15, W-19).
public enum MiIORequest: Sendable, Hashable {
    case info
    case statusAll
    case property(MiIOReadableProperty)
    case powerOn
    case manualMode
    case run
    case stop
    case speed(WalkingPadSpeed)

    public var isMotorCommand: Bool {
        switch self {
        case .info, .statusAll, .property: false
        case .powerOn, .manualMode, .run, .stop, .speed: true
        }
    }

    public var method: String {
        switch self {
        case .info: "miIO.info"
        case .statusAll, .property: "get_prop"
        case .powerOn: "set_power"
        case .manualMode: "set_mode"
        case .run, .stop: "set_state"
        case .speed: "set_speed"
        }
    }

    public var paramsJSON: String {
        switch self {
        case .info: "[]"
        case .statusAll: #"["all"]"#
        case .property(let p): #"[""# + p.rawValue + #""]"#
        case .powerOn: #"["on"]"#
        case .manualMode: "[1]"
        case .run: #"["run"]"#
        case .stop: #"["stop"]"#
        case .speed(let s): "[" + String(format: "%.1f", s.kmh) + "]"
        }
    }

    /// Compact JSON plus the NUL terminator python-miio appends.
    func payload(id: Int) -> [UInt8] {
        Array(#"{"id":\#(id),"method":"\#(method)","params":\#(paramsJSON)}"#.utf8) + [0]
    }
}

/// `get_prop ["all"]` → `["mode:1", "time:12", "sp:2.0", "dist:10", "cal:740", "step:29"]` (W-10, W-16).
public struct WalkingPadMiIOStatus: Sendable, Equatable {
    /// 0 auto, 1 manual, 2 off (python-miio v3, consistent with W-12).
    public let mode: Int?
    public let speedKmh: Double?
    public let elapsedSeconds: Int?
    /// Metres, in 10 m steps (W-16).
    public let distanceMeters: Int?
    /// Small calories (W-16: 6260 after 3 min at 2 km/h). `kcal` divides by 1000.
    public let calories: Int?
    public let steps: Int?

    public var kcal: Double? { calories.map { Double($0) / 1000 } }

    public init(mode: Int?, speedKmh: Double?, elapsedSeconds: Int?, distanceMeters: Int?, calories: Int?, steps: Int?) {
        self.mode = mode
        self.speedKmh = speedKmh
        self.elapsedSeconds = elapsedSeconds
        self.distanceMeters = distanceMeters
        self.calories = calories
        self.steps = steps
    }

    public init?(allResult: JSONValue?) {
        guard case .array(let items)? = allResult else { return nil }
        var fields: [String: String] = [:]
        for case .string(let item) in items {
            let parts = item.split(separator: ":", maxSplits: 1).map(String.init)
            if parts.count == 2 { fields[parts[0]] = parts[1] }
        }
        guard !fields.isEmpty else { return nil }
        self.init(mode: fields["mode"].flatMap { Int($0) },
                  speedKmh: fields["sp"].flatMap { Double($0) },
                  elapsedSeconds: fields["time"].flatMap { Int($0) },
                  distanceMeters: fields["dist"].flatMap { Int($0) },
                  calories: fields["cal"].flatMap { Int($0) },
                  steps: fields["step"].flatMap { Int($0) })
    }
}
