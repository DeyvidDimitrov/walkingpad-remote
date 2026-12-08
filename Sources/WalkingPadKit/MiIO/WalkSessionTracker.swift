import Foundation

/// The running totals in `get_prop ["all"]`. They are NOT per walk: they keep counting across START
/// and STOP and go back to 0 only now and then (seen 2026-12-07: 0 → 294 steps over a walk and
/// several test runs, 0 again hours later; most likely at standby, not measured). `seconds` counts
/// only while the belt moves (W-16 logs).
public struct WalkCounters: Codable, Sendable, Equatable {
    public var seconds: Int
    public var meters: Int
    public var steps: Int
    /// Small calories (cal / 1000 = kcal).
    public var calories: Int

    public init(seconds: Int, meters: Int, steps: Int, calories: Int) {
        self.seconds = seconds
        self.meters = meters
        self.steps = steps
        self.calories = calories
    }

    public init?(_ status: WalkingPadMiIOStatus) {
        guard let seconds = status.elapsedSeconds, let meters = status.distanceMeters,
              let steps = status.steps, let calories = status.calories else { return nil }
        self.init(seconds: seconds, meters: meters, steps: steps, calories: calories)
    }

    /// True when any counter went down: the treadmill reset its totals.
    func isBelow(_ other: WalkCounters) -> Bool {
        seconds < other.seconds || meters < other.meters || steps < other.steps || calories < other.calories
    }

    static func - (a: WalkCounters, b: WalkCounters) -> WalkCounters {
        WalkCounters(seconds: a.seconds - b.seconds, meters: a.meters - b.meters,
                     steps: a.steps - b.steps, calories: a.calories - b.calories)
    }
}

/// One walk, from the belt starting to the belt stopping, as the treadmill counted it.
public struct WalkSessionRecord: Codable, Sendable, Equatable, Identifiable {
    public let start: Date
    public let end: Date
    public let steps: Int
    /// In 10 m steps (W-16).
    public let meters: Int
    /// The treadmill's estimate. Shown, never written to Health: it does not know the walker's weight.
    public let kcal: Double
    /// Stored only when true, so records from before this field read the same.
    private let estimated: Bool?

    public init(start: Date, end: Date, steps: Int, meters: Int, kcal: Double, timeEstimated: Bool = false) {
        self.start = start
        self.end = end
        self.steps = steps
        self.meters = meters
        self.kcal = kcal
        self.estimated = timeEstimated ? true : nil
    }

    /// The app did not see this walk (phone locked or app closed all along): the numbers are the
    /// treadmill's, the start and end times are estimated.
    public var timeEstimated: Bool { estimated == true }

    /// Stable per walk, so saving the same walk twice replaces it in Health instead of doubling it.
    public var id: String { "walkingpad.walk.\(Int(start.timeIntervalSince1970))" }
    public var duration: TimeInterval { end.timeIntervalSince(start) }
}

/// Turns the treadmill's running totals into walks. Pure and `Codable`: the caller feeds every
/// fresh status with the wall-clock time it arrived and stores the tracker, so a walk survives the
/// app going to the background or being closed (the belt keeps running, W-20).
///
/// Rules:
/// - A walk starts when the belt is seen moving after a fresh idle status; that idle status is the
///   baseline. Opening the app while the belt already runs, with no baseline, records nothing.
/// - It ends at the first fresh status with speed 0. Its length comes from the treadmill's own
///   running seconds, so a walk that ended while the app was closed still gets the right times.
/// - Counters going down mean the treadmill reset them: the walk ends with what was seen before.
/// - Fewer than `minimumSteps` steps is not a walk (nobody on the belt, or the belt stopping itself
///   seconds after START before anyone stepped on, W-18).
/// - Totals that went up between two idle readings are a walk the app did not see (phone locked or
///   app closed for all of it). Its numbers are exact, its times estimated: it starts at the app's
///   own START if one is pending, otherwise it ends when the app looked again. Several walks in one
///   such gap become one; a counter reset in the gap loses them.
public struct WalkSessionTracker: Codable, Sendable, Equatable {

    public static let minimumSteps = 10
    /// Belt time an unseen walk needs: guards against a few steps counted while the belt slows down.
    static let unseenMinimumSeconds = 30
    /// A START the belt did not follow within this time, while the app watched, is no longer pending.
    static let startPendingFor: TimeInterval = 30

    struct Snapshot: Codable, Sendable, Equatable {
        var counters: WalkCounters
        var at: Date
    }

    struct Active: Codable, Sendable, Equatable {
        var start: Date
        var baseline: WalkCounters
        var latest: Snapshot
    }

    private(set) var lastIdle: Snapshot?
    private(set) var active: Active?
    /// When the app's last START was acknowledged, until a walk is seen or the belt did not follow.
    private(set) var startRequestedAt: Date?

    public init() {}

    public var isWalking: Bool { active != nil }

    /// The treadmill acknowledged the app's START. If the walk then happens entirely while the app
    /// is not looking, it starts here.
    public mutating func startRequested(at time: Date) { startRequestedAt = time }

    /// The walk so far (ends at the latest status), for display.
    public var inProgress: WalkSessionRecord? {
        active.map { Self.record($0, end: nil) }
    }

    /// Feed one fresh status. Returns a walk when this status ends one.
    public mutating func ingest(_ status: WalkingPadMiIOStatus, at now: Date) -> WalkSessionRecord? {
        guard let counters = WalkCounters(status), let speed = status.speedKmh else { return nil }
        let moving = speed > 0

        if var walk = active {
            if counters.isBelow(walk.latest.counters) {
                active = nil
                lastIdle = moving ? nil : Snapshot(counters: counters, at: now)
                return Self.finished(walk, end: walk.latest.at)
            }
            walk.latest = Snapshot(counters: counters, at: now)
            guard !moving else {
                active = walk
                return nil
            }
            active = nil
            lastIdle = walk.latest
            return Self.finished(walk, end: now)
        }

        guard moving else {
            let reading = Snapshot(counters: counters, at: now)
            let unseen = lastIdle.flatMap { Self.unseenWalk(from: $0, to: reading, startRequested: startRequestedAt) }
            lastIdle = reading
            if unseen != nil {
                startRequestedAt = nil
            } else if let requested = startRequestedAt, now.timeIntervalSince(requested) > Self.startPendingFor {
                startRequestedAt = nil
            }
            return unseen
        }
        startRequestedAt = nil  // the belt is seen moving: the counters give this walk's start
        guard let idle = lastIdle, !counters.isBelow(idle.counters) else {
            lastIdle = nil
            return nil
        }
        // The belt has been moving for `seconds` since the idle status (it counts only while moving).
        let ranFor = TimeInterval((counters - idle.counters).seconds)
        let start = max(idle.at, now.addingTimeInterval(-ranFor))
        active = Active(start: start, baseline: idle.counters, latest: Snapshot(counters: counters, at: now))
        lastIdle = nil
        return nil
    }

    private static func finished(_ walk: Active, end latestSeen: Date) -> WalkSessionRecord? {
        let record = record(walk, end: latestSeen)
        return record.steps >= minimumSteps && record.end > record.start ? record : nil
    }

    /// The belt ran and stopped between two idle readings, with nobody looking.
    private static func unseenWalk(from idle: Snapshot, to reading: Snapshot, startRequested: Date?) -> WalkSessionRecord? {
        guard !reading.counters.isBelow(idle.counters) else { return nil }  // reset: what ran before it is unknown
        let delta = reading.counters - idle.counters
        guard delta.steps >= minimumSteps, delta.seconds >= unseenMinimumSeconds, reading.at > idle.at else { return nil }
        let ranFor = TimeInterval(delta.seconds)
        let start: Date
        let end: Date
        if let startRequested, startRequested < reading.at {
            start = startRequested
            end = min(start.addingTimeInterval(ranFor), reading.at)
        } else {
            end = reading.at
            start = max(idle.at, end.addingTimeInterval(-ranFor))
        }
        guard end > start else { return nil }
        return WalkSessionRecord(start: start, end: end, steps: delta.steps, meters: delta.meters,
                                 kcal: Double(delta.calories) / 1000, timeEstimated: true)
    }

    private static func record(_ walk: Active, end latestSeen: Date?) -> WalkSessionRecord {
        let delta = walk.latest.counters - walk.baseline
        let byCounter = walk.start.addingTimeInterval(TimeInterval(max(delta.seconds, 1)))
        let end = min(byCounter, latestSeen ?? walk.latest.at)
        return WalkSessionRecord(start: walk.start, end: max(end, walk.start), steps: max(delta.steps, 0),
                                 meters: max(delta.meters, 0), kcal: Double(max(delta.calories, 0)) / 1000)
    }
}

/// Where finished walks go (Apple Health in the app). Saving the same walk again must replace it,
/// not add it twice (use `WalkSessionRecord.id`).
public protocol WalkSessionSink: Sendable {
    func save(_ walk: WalkSessionRecord) async throws
}

/// What the remote keeps about walks between launches.
public struct WalkJournal: Codable, Sendable, Equatable {
    public var tracker = WalkSessionTracker()
    /// Every walk the remote recorded, oldest first, whether saving was on or not: the treadmill keeps
    /// no history of its own. Kept for `keepDays` days, at most `keepCount` walks.
    public private(set) var history: [WalkSessionRecord] = []
    /// IDs of walks in `history` that reached the sink.
    public private(set) var savedIDs: Set<String> = []
    /// Walks queued for the sink, oldest first. Retried on the next activate until saved.
    public var pending: [WalkSessionRecord] = []

    public static let keepDays = 90
    public static let keepCount = 1000

    public init() {}

    public var last: WalkSessionRecord? { history.last }
    public var lastSaved: Bool { last.map(isSaved) ?? false }
    public func isSaved(_ walk: WalkSessionRecord) -> Bool { savedIDs.contains(walk.id) }

    /// Recorded walks neither saved nor queued, oldest first: what "save earlier walks" offers.
    public var unsaved: [WalkSessionRecord] { history.filter { !isSaved($0) && !pending.contains($0) } }

    /// Adds a finished walk to the history (not to the queue).
    public mutating func record(_ walk: WalkSessionRecord, now: Date = Date()) {
        history.removeAll { $0.id == walk.id }
        history.append(walk)
        history.sort { $0.start < $1.start }
        prune(now: now)
    }

    /// The sink saved this walk: off the queue, marked saved.
    public mutating func markSaved(_ walk: WalkSessionRecord) {
        pending.removeAll { $0 == walk }
        if history.contains(where: { $0.id == walk.id }) { savedIDs.insert(walk.id) }
    }

    mutating func prune(now: Date) {
        let cutoff = now.addingTimeInterval(-Double(Self.keepDays) * 86_400)
        history.removeAll { $0.end < cutoff }
        if history.count > Self.keepCount { history.removeFirst(history.count - Self.keepCount) }
        savedIDs.formIntersection(history.map(\.id))
    }

    /// Same key as version 1 (tracker, pending, last, lastSaved), which is still read.
    public static let defaultsKey = "walks.journal.v1"

    public static func load(from defaults: UserDefaults, now: Date = Date()) -> WalkJournal {
        guard let data = defaults.data(forKey: defaultsKey),
              var journal = try? JSONDecoder().decode(WalkJournal.self, from: data) else { return WalkJournal() }
        journal.prune(now: now)
        return journal
    }

    public func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.defaultsKey) }
    }

    private enum CodingKeys: String, CodingKey {
        case tracker, history, savedIDs, pending
        /// Version 1 only.
        case last, lastSaved
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tracker = try c.decode(WalkSessionTracker.self, forKey: .tracker)
        pending = try c.decodeIfPresent([WalkSessionRecord].self, forKey: .pending) ?? []
        if let history = try c.decodeIfPresent([WalkSessionRecord].self, forKey: .history) {
            self.history = history
            savedIDs = try c.decodeIfPresent(Set<String>.self, forKey: .savedIDs) ?? []
        } else {
            // Version 1 kept only the last walk and the queue: they start the history.
            for walk in pending { history.append(walk) }
            if let last = try c.decodeIfPresent(WalkSessionRecord.self, forKey: .last) {
                history.removeAll { $0.id == last.id }
                history.append(last)
                if try c.decodeIfPresent(Bool.self, forKey: .lastSaved) == true { savedIDs.insert(last.id) }
            }
            history.sort { $0.start < $1.start }
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(tracker, forKey: .tracker)
        try c.encode(history, forKey: .history)
        try c.encode(savedIDs, forKey: .savedIDs)
        try c.encode(pending, forKey: .pending)
    }
}
