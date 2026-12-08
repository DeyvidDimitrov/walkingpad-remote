import Foundation
import Observation

/// Phase 3 remote over Wi-Fi (miIO). Views send intents; every rule lives in
/// `WalkingPadRemoteSafety`, and every packet goes through `WalkingPadMiIOClient`.
@MainActor
@Observable
public final class WalkingPadRemoteViewModel {

    public enum Connection: Sendable, Equatable {
        case notConfigured
        case idle
        case connecting
        case connected
        case failed(String)
    }

    public struct Timing: Sendable {
        public var pollInterval: Duration = .seconds(1)
        public var speedSpacing: Duration = .milliseconds(700)
        public var stopResend: Duration = .milliseconds(250)
        /// Tests shorten the STOP window; nil means `WalkingPadRemoteSafety.stopDeadline`.
        public var stopDeadlineOverride: Duration?
        public init() {}
    }

    public private(set) var connection: Connection = .notConfigured
    public private(set) var safety = WalkingPadRemoteSafety()
    public private(set) var lastStopOutcome: RemoteStopOutcome?
    public private(set) var message: String?
    public private(set) var speedTarget: WalkingPadSpeed?
    public private(set) var configuration: WalkingPadMiIOClient.Configuration?
    public private(set) var speedCap: WalkingPadSpeed
    public var status: WalkingPadMiIOStatus? { safety.latest }

    /// Walks recorded from the treadmill's totals (`WalkSessionTracker`). Read-only: tracking never
    /// sends anything to the treadmill.
    public private(set) var walks: WalkJournal
    /// Why the last save to `walkSink` failed; cleared on the next attempt.
    public private(set) var walkSaveError: String?
    /// Where finished walks are saved (Apple Health), nil when saving is off. Walks that finish while
    /// it is set are queued and retried on the next `activate` until saved. Turning saving off drops
    /// the queue, so nothing is saved later without the owner knowing; those walks stay in the
    /// history and go only through `saveEarlierWalks`.
    @ObservationIgnored public var walkSink: (any WalkSessionSink)? {
        didSet {
            if walkSink == nil {
                walks.pending.removeAll()
                walkSaveError = nil
            }
            flushWalks()
        }
    }

    public enum WalkSaveState: Sendable, Equatable {
        /// Saving was off when the walk ended.
        case off
        case saving
        case saved
        case notSaved(String)
    }

    public var currentWalk: WalkSessionRecord? { walks.tracker.inProgress }
    public var lastWalk: WalkSessionRecord? { walks.last }
    public var lastWalkSave: WalkSaveState? {
        guard let last = walks.last else { return nil }
        if walks.lastSaved { return .saved }
        guard walks.pending.contains(last) else { return .off }
        return walkSaveError.map(WalkSaveState.notSaved) ?? .saving
    }

    /// Recorded walks that never reached the sink (saving was off, or switched off before they went
    /// through), oldest first, from the last `WalkJournal.keepDays` days.
    public var earlierWalks: [WalkSessionRecord] { walks.unsaved }

    /// The owner asked to save the earlier walks: queue them all. Does nothing while saving is off.
    public func saveEarlierWalks() {
        let earlier = walks.unsaved
        guard walkSink != nil, !earlier.isEmpty else { return }
        walks.pending = (walks.pending + earlier).sorted { $0.start < $1.start }
        flushWalks()
    }

    /// Lowest speed offered by −: 1.0 km/h. Below that, use STOP.
    public nonisolated static let minimumWalkingSpeed = WalkingPadSpeed(halfSteps: 2)!
    /// ARCHITECTURE.md §5.2 rule 8: default cap 4.0 km/h, adjustable in Settings up to 6.0.
    public nonisolated static let defaultSpeedCap = WalkingPadSpeed(halfSteps: 8)!

    @ObservationIgnored private var client: WalkingPadMiIOClient?
    @ObservationIgnored private let clientFactory: @MainActor (WalkingPadMiIOClient.Configuration) -> WalkingPadMiIOClient
    @ObservationIgnored private let timing: Timing
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var startTask: Task<Void, Never>?
    @ObservationIgnored private var speedTask: Task<Void, Never>?
    @ObservationIgnored private var stopTask: Task<Void, Never>?
    @ObservationIgnored private var stopGeneration = 0
    @ObservationIgnored private var lastSpeedSentAt: ContinuousClock.Instant?
    @ObservationIgnored private let walkDefaults: UserDefaults?
    @ObservationIgnored private var walkSaveTask: Task<Void, Never>?

    public init(configuration: WalkingPadMiIOClient.Configuration?,
                speedCap: WalkingPadSpeed = WalkingPadRemoteViewModel.defaultSpeedCap,
                timing: Timing = Timing(),
                walkDefaults: UserDefaults? = nil,
                clientFactory: @escaping @MainActor (WalkingPadMiIOClient.Configuration) -> WalkingPadMiIOClient = {
                    WalkingPadMiIOClient(configuration: $0)
                }) {
        self.configuration = configuration
        self.speedCap = speedCap
        self.timing = timing
        self.clientFactory = clientFactory
        self.walkDefaults = walkDefaults
        walks = walkDefaults.map { WalkJournal.load(from: $0) } ?? WalkJournal()
        connection = configuration == nil ? .notConfigured : .idle
    }

    // MARK: - Derived state for the UI

    public func belt(now: ContinuousClock.Instant = .now) -> RemoteBeltState { safety.state(now: now) }
    public func canStart(now: ContinuousClock.Instant = .now) -> Bool { client != nil && safety.canStart(now: now) }

    public var speedRange: ClosedRange<WalkingPadSpeed> { Self.minimumWalkingSpeed...max(Self.minimumWalkingSpeed, speedCap) }

    public func canChangeSpeed(by delta: Int, now: ContinuousClock.Instant = .now) -> Bool {
        guard safety.canChangeSpeed(now: now), let base = speedBase(now: now) else { return false }
        return base.stepped(by: delta, within: speedRange) != nil
    }

    // MARK: - Lifecycle

    public func configure(_ configuration: WalkingPadMiIOClient.Configuration, speedCap: WalkingPadSpeed) {
        deactivate()
        if configuration.host != self.configuration?.host || configuration.expectedDeviceID != self.configuration?.expectedDeviceID {
            walks.tracker = WalkSessionTracker()  // another treadmill: its totals are not this walk's
            persistWalks()
        }
        self.configuration = configuration
        self.speedCap = speedCap
        connection = .idle
        activate()
    }

    /// Foreground: connect and poll. Connecting never sends a motor command (rule 1).
    public func activate() {
        guard let configuration, pollTask == nil else { return }
        let client = clientFactory(configuration)
        self.client = client
        connection = .connecting
        message = nil
        flushWalks()
        pollTask = Task { [weak self] in
            do {
                try await client.handshake()
                self?.connection = .connected
            } catch {
                self?.connection = .failed(error.localizedDescription)
            }
            while !Task.isCancelled {
                await self?.pollOnce(client)
                guard let interval = self?.timing.pollInterval else { return }
                try? await Task.sleep(for: interval)
            }
        }
    }

    /// Background: no traffic while the app is not on screen (ARCHITECTURE.md §7). The belt
    /// state becomes `unknown`; a pending STOP stays visible as not confirmed.
    public func deactivate() {
        pollTask?.cancel()
        startTask?.cancel()
        speedTask?.cancel()
        stopTask?.cancel()
        pollTask = nil
        startTask = nil
        speedTask = nil
        stopTask = nil
        speedTarget = nil
        if case .stopping = safety.state(now: .now) { lastStopOutcome = .notConfirmed }
        safety.reset()
        client?.close()
        client = nil
        if configuration != nil { connection = .idle }
    }

    // MARK: - Intents

    /// START: power on if needed, manual mode if needed (W-14: v1 refuses RUN in auto), RUN.
    public func start() {
        let now = ContinuousClock.now
        guard let client, safety.canStart(now: now) else { return }
        safety.startSent(now: now)
        lastStopOutcome = nil
        message = nil
        let generation = stopGeneration
        startTask = Task { [weak self] in
            do {
                let power = try await client.send(.property(.power))
                guard self?.stopGeneration == generation else { return }
                if power.result?.firstElement != .string("on") {
                    try await self?.require(client.send(.powerOn), "power on")
                }
                guard self?.stopGeneration == generation else { return }
                if self?.safety.latest?.mode != 1 {
                    try await self?.require(client.send(.manualMode), "manual mode")
                }
                guard self?.stopGeneration == generation else { return }
                try await self?.require(client.send(.run), "START")
                self?.walks.tracker.startRequested(at: Date())
                self?.persistWalks()
            } catch {
                guard let self, self.stopGeneration == generation else { return }
                self.safety.startFailed()
                self.message = "START failed: \(error.localizedDescription)"
            }
        }
    }

    /// STOP: synchronous, always accepted, pre-empts everything (rule 3), then confirmed or
    /// reported as not confirmed (rule 4).
    public func stop() {
        stopGeneration += 1
        startTask?.cancel()
        speedTask?.cancel()
        startTask = nil
        speedTask = nil
        speedTarget = nil
        let now = ContinuousClock.now
        guard let client else {
            lastStopOutcome = .notSent("Not connected. STOP cannot be sent. Use the treadmill's power switch.")
            return
        }
        let speedAtStop = safety.latest?.speedKmh
        safety.stopRequested(now: now)
        lastStopOutcome = nil
        message = nil
        client.sendStopImmediately()
        stopTask?.cancel()
        let deadline = now + (timing.stopDeadlineOverride ?? WalkingPadRemoteSafety.stopDeadline(fromKmh: speedAtStop))
        stopTask = Task { [weak self] in
            await self?.confirmStop(client, deadline: deadline)
        }
    }

    public func speedUp() { requestSpeedChange(+1) }
    public func speedDown() { requestSpeedChange(-1) }

    // MARK: - Internals

    private func require(_ reply: MiIOReply, _ what: String) throws {
        guard reply.isAcknowledged else {
            throw RemoteCommandError.refused(what, reply.error.map { "\($0.message) (\($0.code))" } ?? "no acknowledgement")
        }
    }

    private func pollOnce(_ client: WalkingPadMiIOClient) async {
        if case .stopping = safety.state(now: .now) { return }  // the STOP loop polls on its own
        do {
            let reply = try await client.send(.statusAll)
            guard self.client === client else { return }
            if let status = WalkingPadMiIOStatus(allResult: reply.result) {
                ingest(status)
                connection = .connected
            }
        } catch let error as WalkingPadMiIOClient.ClientError {
            if error != .notConnected { connection = .failed(error.localizedDescription) }
        } catch {
            connection = .failed(error.localizedDescription)
        }
    }

    private func ingest(_ status: WalkingPadMiIOStatus) {
        if let outcome = observe(status) {
            lastStopOutcome = outcome
            stopTask?.cancel()
            stopTask = nil
        }
    }

    /// Every fresh status goes through here: the safety state machine, then the walk tracker.
    private func observe(_ status: WalkingPadMiIOStatus) -> RemoteStopOutcome? {
        let outcome = safety.ingest(status, now: .now)
        let before = walks.tracker
        if let walk = walks.tracker.ingest(status, at: Date()) {
            walks.record(walk)
            if walkSink != nil { walks.pending.append(walk) }
            flushWalks()
        }
        if walks.tracker != before { persistWalks() }
        return outcome
    }

    private func persistWalks() {
        if let walkDefaults { walks.save(to: walkDefaults) }
    }

    /// Saves queued walks one by one; stops at the first failure and tries again on the next
    /// `activate`, finished walk or sink change.
    private func flushWalks() {
        persistWalks()
        guard let sink = walkSink, walkSaveTask == nil, !walks.pending.isEmpty else { return }
        walkSaveError = nil
        walkSaveTask = Task { [weak self] in
            while let walk = self?.walks.pending.first {
                do {
                    try await sink.save(walk)
                } catch {
                    self?.walkSaveError = error.localizedDescription
                    break
                }
                self?.walkSaved(walk)
            }
            self?.walkSaveTask = nil
        }
    }

    private func walkSaved(_ walk: WalkSessionRecord) {
        walks.markSaved(walk)
        persistWalks()
    }

    private func confirmStop(_ client: WalkingPadMiIOClient, deadline: ContinuousClock.Instant) async {
        while ContinuousClock.now < deadline, !Task.isCancelled {
            if let reply = try? await client.send(.stop), reply.isAcknowledged {
                safety.stopAcknowledged()
            }
            if let reply = try? await client.send(.statusAll),
               let status = WalkingPadMiIOStatus(allResult: reply.result) {
                if let outcome = observe(status) {
                    lastStopOutcome = outcome
                    return
                }
            }
            try? await Task.sleep(for: timing.stopResend)
        }
        guard !Task.isCancelled else { return }
        safety.stopDeadlinePassed()
        lastStopOutcome = .notConfirmed
    }

    private func speedBase(now: ContinuousClock.Instant) -> WalkingPadSpeed? {
        if let speedTarget { return speedTarget }
        guard case .running(let kmh) = safety.state(now: now) else { return nil }
        return WalkingPadSpeed(kmh: (kmh * 2).rounded() / 2)
    }

    /// Rule 6: only while running with fresh telemetry; taps coalesce (latest target wins) and
    /// sends are spaced by `timing.speedSpacing`.
    private func requestSpeedChange(_ delta: Int) {
        let now = ContinuousClock.now
        guard safety.canChangeSpeed(now: now), let base = speedBase(now: now) else { return }
        guard let target = base.stepped(by: delta, within: speedRange) else {
            message = delta > 0 ? "Speed cap is \(speedCap). Change it in Settings." : "Lowest speed is \(Self.minimumWalkingSpeed). Use STOP to stop."
            return
        }
        speedTarget = target
        message = nil
        guard speedTask == nil, let client else { return }
        let generation = stopGeneration
        speedTask = Task { [weak self] in
            await self?.sendSpeedTargets(client, generation: generation)
        }
    }

    private func sendSpeedTargets(_ client: WalkingPadMiIOClient, generation: Int) async {
        defer { if stopGeneration == generation { speedTask = nil } }
        while let target = speedTarget, !Task.isCancelled, stopGeneration == generation {
            if let last = lastSpeedSentAt {
                let wait = timing.speedSpacing - last.duration(to: .now)
                if wait > .zero { try? await Task.sleep(for: wait) }
            }
            guard stopGeneration == generation, !Task.isCancelled, safety.canChangeSpeed(now: .now) else {
                speedTarget = nil
                return
            }
            let reply = try? await client.send(.speed(target))
            lastSpeedSentAt = .now
            if speedTarget == target { speedTarget = nil }
            if reply?.isAcknowledged != true { message = "Speed change to \(target) was not acknowledged." }
        }
    }
}

public enum RemoteCommandError: Error, LocalizedError, Equatable {
    case refused(String, String)

    public var errorDescription: String? {
        switch self {
        case .refused(let what, let why): "the treadmill refused \(what): \(why)"
        }
    }
}
