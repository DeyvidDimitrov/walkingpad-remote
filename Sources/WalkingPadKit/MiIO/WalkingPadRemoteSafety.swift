import Foundation

/// What the remote is willing to say about the belt (ARCHITECTURE.md §5.2, adapted to miIO).
public enum RemoteBeltState: Sendable, Equatable {
    /// No fresh status: never received, stale, or the app just (re)connected.
    case unknown
    case idle
    /// START accepted; waiting for the belt to report movement (the A1 counts down ~4 s, W-15).
    case starting
    case running(speedKmh: Double)
    /// STOP requested; waiting for an acknowledged STOP and a fresh speed of 0.
    case stopping
    /// The STOP deadline passed without confirmation. Only fresh speed 0 clears it.
    case stopNotConfirmed
}

public enum RemoteStopOutcome: Sendable, Equatable {
    case confirmed(after: Duration)
    case notConfirmed
    case notSent(String)
}

/// Pure state machine, no I/O and no clock of its own (callers pass `now`), so every rule is
/// unit-tested:
///
/// 1. Never START after connect: START is allowed only from `idle`, which needs fresh telemetry.
/// 2. No auto-resume: nothing here ever schedules a command.
/// 3. STOP is always accepted and pre-empts START and speed changes (the view model cancels them).
/// 4. STOP is confirmed (acknowledged + fresh speed 0) or reported as not confirmed.
/// 5. Silence never means stopped: stale telemetry is `unknown`, and a phone that goes quiet
///    leaves the belt running (W-20).
/// 6. Speed changes only while `running` with fresh telemetry.
public struct WalkingPadRemoteSafety: Sendable {

    public static let staleAfter: Duration = .seconds(3)
    public static let startDeadline: Duration = .seconds(12)

    enum Phase: Sendable, Equatable {
        case observing
        case starting(since: ContinuousClock.Instant)
        case stopping(since: ContinuousClock.Instant, acknowledged: Bool)
        case stopNotConfirmed(since: ContinuousClock.Instant)
    }

    private(set) var phase: Phase = .observing
    public private(set) var latest: WalkingPadMiIOStatus?
    public private(set) var latestAt: ContinuousClock.Instant?

    public init() {}

    /// The STOP confirm window grows with speed: the belt brakes at roughly 0.7 km/h per second
    /// (W-16: 2.0 → 0 in 2.8 s; W-19/W-20: 1.5 → 0 in 3.8 s, 2.5 → 0 in 3.7 s incl. round trips).
    public static func stopDeadline(fromKmh speed: Double?) -> Duration {
        let kmh = max(0, speed ?? WalkingPadSpeed.maximum.kmh)
        return .milliseconds(Int((max(6.0, 3.0 + kmh * 1.5)) * 1000))
    }

    public func isFresh(now: ContinuousClock.Instant) -> Bool {
        guard let latestAt else { return false }
        return latestAt.duration(to: now) <= Self.staleAfter
    }

    public func state(now: ContinuousClock.Instant) -> RemoteBeltState {
        switch phase {
        case .stopping: return .stopping
        case .stopNotConfirmed: return .stopNotConfirmed
        case .starting: return .starting
        case .observing:
            guard isFresh(now: now), let speed = latest?.speedKmh else { return .unknown }
            return speed > 0 ? .running(speedKmh: speed) : .idle
        }
    }

    public func canStart(now: ContinuousClock.Instant) -> Bool {
        state(now: now) == .idle
    }

    public func canChangeSpeed(now: ContinuousClock.Instant) -> Bool {
        if case .running = state(now: now) { return true }
        return false
    }

    /// Feeds one fresh status. Returns `.confirmed` when it completes a STOP.
    @discardableResult
    public mutating func ingest(_ status: WalkingPadMiIOStatus, now: ContinuousClock.Instant) -> RemoteStopOutcome? {
        latest = status
        latestAt = now
        let moving = (status.speedKmh ?? 0) > 0
        switch phase {
        case .observing:
            return nil
        case .starting(let since):
            if moving || since.duration(to: now) > Self.startDeadline { phase = .observing }
            return nil
        case .stopping(let since, let acknowledged):
            guard acknowledged, status.speedKmh == 0 else { return nil }
            phase = .observing
            return .confirmed(after: since.duration(to: now))
        case .stopNotConfirmed(let since):
            guard status.speedKmh == 0 else { return nil }
            phase = .observing
            return .confirmed(after: since.duration(to: now))
        }
    }

    /// Call only after `canStart`. Blocks a second START until the belt moves or the deadline passes.
    public mutating func startSent(now: ContinuousClock.Instant) {
        phase = .starting(since: now)
    }

    /// The treadmill refused START, or a step of the start sequence failed.
    public mutating func startFailed() {
        if case .starting = phase { phase = .observing }
    }

    /// Always accepted. A repeated STOP keeps the original start time of the stop window.
    public mutating func stopRequested(now: ContinuousClock.Instant) {
        switch phase {
        case .stopping: return
        case .stopNotConfirmed(let since): phase = .stopping(since: since, acknowledged: false)
        default: phase = .stopping(since: now, acknowledged: false)
        }
    }

    public mutating func stopAcknowledged() {
        if case .stopping(let since, _) = phase { phase = .stopping(since: since, acknowledged: true) }
    }

    public mutating func stopDeadlinePassed() {
        if case .stopping(let since, _) = phase { phase = .stopNotConfirmed(since: since) }
    }

    /// App went to the background or the link was torn down: forget the telemetry (so the state is
    /// `unknown`, not `idle`), but keep a pending or unconfirmed STOP visible.
    public mutating func reset() {
        latest = nil
        latestAt = nil
        switch phase {
        case .stopping(let since, _), .stopNotConfirmed(let since): phase = .stopNotConfirmed(since: since)
        default: phase = .observing
        }
    }
}
