import Foundation
import Testing
@testable import WalkingPadKit

private func status(_ speed: Double, _ seconds: Int, _ meters: Int, _ steps: Int, _ calories: Int, mode: Int = 1) -> WalkingPadMiIOStatus {
    WalkingPadMiIOStatus(mode: mode, speedKmh: speed, elapsedSeconds: seconds, distanceMeters: meters, calories: calories, steps: steps)
}

private let t0 = Date(timeIntervalSince1970: 1_796_000_000)
private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

@Suite("Walk tracker (treadmill totals → walks)")
struct WalkSessionTrackerTests {

    /// Numbers from the 2026-12-07 logs: the totals were already 196 s / 100 m / 277 steps before
    /// this run, so the walk is the difference, not the totals.
    @Test func walkIsTheDifferenceBetweenStartAndStop() throws {
        var tracker = WalkSessionTracker()
        #expect(tracker.ingest(status(0, 196, 100, 277, 6370), at: at(0)) == nil)
        #expect(tracker.ingest(status(0.8, 197, 100, 277, 6380), at: at(5)) == nil)
        #expect(tracker.isWalking)
        #expect(tracker.ingest(status(2.0, 257, 130, 370, 8400), at: at(65)) == nil)
        #expect(tracker.inProgress?.steps == 93)
        let ended = tracker.ingest(status(0, 258, 130, 372, 8450), at: at(70))
        let walk = try #require(ended)
        #expect(walk.steps == 95)
        #expect(walk.meters == 30)
        #expect(abs(walk.kcal - 2.08) < 0.001)
        #expect(walk.start == at(4))   // seen moving at 5 s with 1 running second on the counter
        #expect(walk.end == at(66))    // start + 62 running seconds
        #expect(!tracker.isWalking)
    }

    @Test func runWithNobodyOnTheBeltIsNotAWalk() {
        var tracker = WalkSessionTracker()
        _ = tracker.ingest(status(0, 196, 100, 277, 6370), at: at(0))
        _ = tracker.ingest(status(2.0, 199, 100, 277, 6430), at: at(8))
        #expect(tracker.ingest(status(0, 199, 100, 277, 6430), at: at(12)) == nil)
    }

    @Test func beltAlreadyRunningWithoutBaselineRecordsNothing() {
        var tracker = WalkSessionTracker()
        #expect(tracker.ingest(status(2.0, 500, 200, 700, 9000), at: at(0)) == nil)
        #expect(!tracker.isWalking)
        #expect(tracker.ingest(status(0, 560, 230, 790, 9900), at: at(60)) == nil)
    }

    /// The phone locked mid-walk and the app came back an hour later: times come from the
    /// treadmill's running seconds, and the tracker survives being stored and restored.
    @Test func walkThatEndedWhileTheAppWasClosedKeepsTheTreadmillTimes() throws {
        var tracker = WalkSessionTracker()
        _ = tracker.ingest(status(0, 0, 0, 0, 0), at: at(0))
        _ = tracker.ingest(status(2.0, 5, 0, 8, 120), at: at(10))
        let restored = try JSONDecoder().decode(WalkSessionTracker.self, from: JSONEncoder().encode(tracker))
        tracker = restored
        let ended = tracker.ingest(status(0, 1205, 670, 1890, 61000), at: at(3600))
        let walk = try #require(ended)
        #expect(walk.start == at(5))
        #expect(walk.end == at(1210))   // start + 1205 running seconds, not when the app looked
        #expect(walk.steps == 1890 && walk.meters == 670)
    }

    @Test func counterResetEndsTheWalkWithWhatWasSeenBefore() throws {
        var tracker = WalkSessionTracker()
        _ = tracker.ingest(status(0, 10, 0, 0, 100), at: at(0))
        _ = tracker.ingest(status(2.0, 11, 0, 2, 120), at: at(2))
        _ = tracker.ingest(status(2.0, 70, 30, 95, 2000), at: at(61))
        let ended = tracker.ingest(status(0, 0, 0, 0, 0, mode: 2), at: at(4000))
        let walk = try #require(ended)
        #expect(walk.steps == 95 && walk.meters == 30)
        #expect(walk.end == at(61))
        #expect(!tracker.isWalking)
    }

    @Test func statusWithoutTotalsIsIgnored() {
        var tracker = WalkSessionTracker()
        let partial = WalkingPadMiIOStatus(mode: 1, speedKmh: 2, elapsedSeconds: nil, distanceMeters: nil, calories: nil, steps: nil)
        #expect(tracker.ingest(partial, at: at(0)) == nil)
        #expect(tracker == WalkSessionTracker())
    }

    /// 2026-12-08: START from the app at 11:19:40, the belt stopped itself 6 s later with 1 step
    /// (nobody on it yet). Not a walk.
    @Test func beltStoppingItselfAfterStartIsNotAWalk() {
        var tracker = WalkSessionTracker()
        _ = tracker.ingest(status(0, 0, 0, 0, 0), at: at(0))
        _ = tracker.ingest(status(1.0, 2, 0, 0, 30), at: at(2))
        #expect(tracker.ingest(status(0, 6, 0, 1, 90), at: at(6)) == nil)
        #expect(!tracker.isWalking)
    }

    /// Same morning: the phone stayed locked for two walks and the app next looked at 11:57 with
    /// 3,223 steps more on the totals. One walk, ending when the app looked, time estimated.
    @Test func walkTheAppDidNotSeeIsRecordedFromTheTotals() throws {
        var tracker = WalkSessionTracker()
        _ = tracker.ingest(status(0, 6, 0, 1, 90), at: at(0))
        let found = tracker.ingest(status(0, 2215, 1150, 3224, 71660, mode: 2), at: at(2235))
        let walk = try #require(found)
        #expect(walk.steps == 3223 && walk.meters == 1150 && abs(walk.kcal - 71.57) < 0.001)
        #expect(walk.end == at(2235))
        #expect(walk.start == at(26))      // 2,209 running seconds before the app looked
        #expect(walk.timeEstimated)
        #expect(tracker.ingest(status(0, 2215, 1150, 3224, 71660), at: at(2240)) == nil)  // counted once
    }

    /// START was acknowledged, then the phone locked before the app saw the belt move.
    @Test func walkTheAppDidNotSeeStartsAtTheAppsStart() throws {
        var tracker = WalkSessionTracker()
        _ = tracker.ingest(status(0, 100, 50, 200, 5000), at: at(0))
        tracker.startRequested(at: at(3))
        _ = tracker.ingest(status(0, 100, 50, 200, 5000), at: at(4))  // countdown: not moving yet
        let restored = try JSONDecoder().decode(WalkSessionTracker.self, from: JSONEncoder().encode(tracker))
        tracker = restored
        let found = tracker.ingest(status(0, 1300, 650, 2000, 65000), at: at(7200))
        let walk = try #require(found)
        #expect(walk.start == at(3) && walk.end == at(1203))
        #expect(walk.steps == 1800 && walk.timeEstimated)
    }

    @Test func startTheBeltDidNotFollowIsForgotten() throws {
        var tracker = WalkSessionTracker()
        _ = tracker.ingest(status(0, 100, 50, 200, 5000), at: at(0))
        tracker.startRequested(at: at(1))
        _ = tracker.ingest(status(0, 100, 50, 200, 5000), at: at(40))
        let found = tracker.ingest(status(0, 700, 350, 1100, 35000), at: at(7200))
        let walk = try #require(found)
        #expect(walk.end == at(7200) && walk.start == at(6600))
    }

    @Test func seenWalkIsNotEstimatedAndClearsThePendingStart() throws {
        var tracker = WalkSessionTracker()
        _ = tracker.ingest(status(0, 0, 0, 0, 0), at: at(0))
        tracker.startRequested(at: at(1))
        _ = tracker.ingest(status(2.0, 3, 0, 4, 100), at: at(5))
        let ended = tracker.ingest(status(0, 63, 40, 90, 3000), at: at(66))
        let walk = try #require(ended)
        #expect(!walk.timeEstimated && walk.start == at(2))
        _ = tracker.ingest(status(0, 63, 40, 90, 3000), at: at(67))
        let next = tracker.ingest(status(0, 123, 80, 190, 6000), at: at(9000))
        let later = try #require(next)
        #expect(later.start == at(8940))  // the old START is not reused
    }

    @Test func totalsResetBetweenReadingsRecordNothing() {
        var tracker = WalkSessionTracker()
        _ = tracker.ingest(status(0, 2215, 1150, 3224, 71660), at: at(0))
        #expect(tracker.ingest(status(0, 300, 200, 400, 9000), at: at(86_400)) == nil)
        #expect(tracker.ingest(status(0, 300, 200, 400, 9000), at: at(86_410)) == nil)
    }

    @Test func estimatedFlagIsStoredOnlyWhenSet() throws {
        let seen = WalkSessionRecord(start: at(0), end: at(60), steps: 90, meters: 40, kcal: 3)
        let unseen = WalkSessionRecord(start: at(0), end: at(60), steps: 90, meters: 40, kcal: 3, timeEstimated: true)
        #expect(!String(decoding: try JSONEncoder().encode(seen), as: UTF8.self).contains("estimated"))
        let decoded = try JSONDecoder().decode(WalkSessionRecord.self, from: JSONEncoder().encode(unseen))
        #expect(decoded.timeEstimated && decoded == unseen && decoded != seen)
        #expect(seen.id == unseen.id)
    }

    @Test func sameWalkHasTheSameID() {
        let a = WalkSessionRecord(start: at(4), end: at(66), steps: 95, meters: 30, kcal: 2)
        let b = WalkSessionRecord(start: at(4), end: at(70), steps: 99, meters: 30, kcal: 2)
        #expect(a.id == b.id)
        #expect(a.id == "walkingpad.walk.1796000004")
    }
}

/// Records saved walks; `failure` makes the next saves throw.
actor RecordingSink: WalkSessionSink {
    struct Failure: LocalizedError { let errorDescription: String? }
    private(set) var saved: [WalkSessionRecord] = []
    var failure: String?
    func setFailure(_ text: String?) { failure = text }
    func save(_ walk: WalkSessionRecord) async throws {
        if let failure { throw Failure(errorDescription: failure) }
        saved.append(walk)
    }
}

@Suite("Walks through the remote (simulated treadmill)", .serialized)
@MainActor
struct WalkRemoteTests {

    private func defaults() -> UserDefaults {
        let name = "walk-tests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    /// START, walk 120 steps, STOP: one walk reaches the sink, and tracking added no command.
    private func walk(_ fake: FakeTreadmill, _ vm: WalkingPadRemoteViewModel, steps: Int = 120) async {
        #expect(await until { vm.canStart() })
        vm.start()
        #expect(await until { if case .running = vm.belt() { true } else { false } })
        fake.seconds += 60; fake.meters += 40; fake.steps += steps; fake.calories += 3000
        #expect(await until { vm.currentWalk?.steps == steps })
        vm.stop()
        #expect(await until { if case .confirmed = vm.lastStopOutcome { true } else { false } })
    }

    @Test func stopSavesTheWalkOnce() async throws {
        let fake = FakeTreadmill()
        fake.seconds = 196; fake.meters = 100; fake.steps = 277; fake.calories = 6370
        let store = defaults()
        let sink = RecordingSink()
        let vm = makeVM(fake, walkDefaults: store)
        vm.walkSink = sink
        vm.activate()
        await walk(fake, vm)
        #expect(await until { vm.lastWalkSave == .saved })
        let saved = await sink.saved
        #expect(saved.count == 1)
        #expect(saved.first?.steps == 120 && saved.first?.meters == 40)
        #expect(fake.motorLog.allSatisfy { ["set_power on", "set_mode 1", "set_state run", "set_state stop"].contains($0) })
        let journal = WalkJournal.load(from: store)
        #expect(journal.last?.steps == 120 && journal.lastSaved && journal.pending.isEmpty)
        try? await Task.sleep(for: .milliseconds(150))
        #expect(await sink.saved.count == 1)  // idle polls after the walk add nothing
        vm.deactivate()
    }

    @Test func failedSaveIsKeptAndRetriedOnNextActivate() async {
        let fake = FakeTreadmill()
        let store = defaults()
        let sink = RecordingSink()
        await sink.setFailure("Health is not available")
        let vm = makeVM(fake, walkDefaults: store)
        vm.walkSink = sink
        vm.activate()
        await walk(fake, vm, steps: 300)
        #expect(await until { vm.lastWalkSave == .notSaved("Health is not available") })
        vm.deactivate()
        #expect(WalkJournal.load(from: store).pending.count == 1)

        await sink.setFailure(nil)
        let relaunched = makeVM(fake, walkDefaults: store)  // as after the app was closed
        relaunched.walkSink = sink
        relaunched.activate()
        #expect(await until { relaunched.lastWalkSave == .saved })
        #expect(await sink.saved.map(\.steps) == [300])
        relaunched.deactivate()
    }

    @Test func turningSavingOffDropsTheQueue() async {
        let fake = FakeTreadmill()
        let sink = RecordingSink()
        await sink.setFailure("offline")
        let vm = makeVM(fake, walkDefaults: defaults())
        vm.walkSink = sink
        vm.activate()
        await walk(fake, vm, steps: 80)
        #expect(await until { vm.lastWalkSave == .notSaved("offline") })
        vm.walkSink = nil
        #expect(vm.walks.pending.isEmpty && vm.lastWalkSave == .off)
        vm.deactivate()
    }

    @Test func withSavingOffTheWalkIsShownButNotQueued() async {
        let fake = FakeTreadmill()
        let vm = makeVM(fake, walkDefaults: defaults())
        vm.activate()
        await walk(fake, vm, steps: 50)
        #expect(await until { vm.lastWalk?.steps == 50 })
        #expect(vm.lastWalkSave == .off)
        #expect(vm.walks.pending.isEmpty)
        vm.deactivate()
    }

    /// Two walks with saving off: kept, not saved when saving is turned on, saved once when asked.
    @Test func earlierWalksAreSavedOnlyWhenAsked() async {
        let fake = FakeTreadmill()
        let store = defaults()
        let vm = makeVM(fake, walkDefaults: store)
        vm.activate()
        await walk(fake, vm, steps: 50)
        #expect(await until { vm.lastWalk?.steps == 50 })
        try? await Task.sleep(for: .seconds(1.1))  // walk IDs are per second, as on the real belt
        await walk(fake, vm, steps: 70)
        #expect(await until { vm.lastWalk?.steps == 70 })
        #expect(vm.earlierWalks.map(\.steps) == [50, 70])
        vm.saveEarlierWalks()  // saving is off: nothing happens
        #expect(vm.walks.pending.isEmpty)

        let sink = RecordingSink()
        vm.walkSink = sink
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await sink.saved.isEmpty)
        #expect(vm.earlierWalks.count == 2)

        vm.saveEarlierWalks()
        #expect(await until { vm.earlierWalks.isEmpty && vm.walks.pending.isEmpty })
        #expect(await sink.saved.map(\.steps) == [50, 70])
        #expect(vm.lastWalkSave == .saved)
        vm.saveEarlierWalks()  // nothing left: no second copy
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await sink.saved.count == 2)
        vm.deactivate()

        let journal = WalkJournal.load(from: store)
        #expect(journal.history.count == 2 && journal.unsaved.isEmpty)
    }

    /// The app saw the treadmill idle, the phone locked, a walk happened, the app came back:
    /// the walk is recorded from the higher totals and saved.
    @Test func walkWhileTheAppWasAwayIsSaved() async {
        let fake = FakeTreadmill()
        fake.seconds = 10; fake.steps = 5
        let store = defaults()
        let sink = RecordingSink()
        let vm = makeVM(fake, walkDefaults: store)
        vm.walkSink = sink
        vm.activate()
        #expect(await until { vm.status?.steps == 5 })
        vm.deactivate()
        fake.seconds += 900; fake.meters += 500; fake.steps += 1400; fake.calories += 40000

        let relaunched = makeVM(fake, walkDefaults: store)
        relaunched.walkSink = sink
        relaunched.activate()
        #expect(await until { relaunched.lastWalkSave == .saved })
        let saved = await sink.saved
        #expect(saved.map(\.steps) == [1400] && saved.first?.timeEstimated == true)
        #expect(fake.motorLog.isEmpty)
        relaunched.deactivate()
    }

    @Test func aWalkDroppedFromTheQueueIsOfferedLater() async {
        let fake = FakeTreadmill()
        let sink = RecordingSink()
        await sink.setFailure("offline")
        let vm = makeVM(fake, walkDefaults: defaults())
        vm.walkSink = sink
        vm.activate()
        await walk(fake, vm, steps: 80)
        #expect(await until { vm.lastWalkSave == .notSaved("offline") })
        #expect(vm.earlierWalks.isEmpty)  // queued, so not offered twice
        vm.walkSink = nil
        #expect(vm.earlierWalks.map(\.steps) == [80])
        vm.deactivate()
    }
}

@Suite("Walk journal")
struct WalkJournalTests {

    private func record(day: Double, steps: Int) -> WalkSessionRecord {
        WalkSessionRecord(start: at(day * 86_400), end: at(day * 86_400 + 600), steps: steps, meters: 400, kcal: 20)
    }

    @Test func keepsNinetyDaysOfWalksOldestFirst() {
        var journal = WalkJournal()
        journal.record(record(day: 5, steps: 2), now: at(5 * 86_400 + 700))
        journal.record(record(day: 0, steps: 1), now: at(5 * 86_400 + 700))
        #expect(journal.history.map(\.steps) == [1, 2])
        #expect(journal.last?.steps == 2)
        journal.markSaved(record(day: 0, steps: 1))
        journal.record(record(day: 92, steps: 3), now: at(92 * 86_400 + 700))
        #expect(journal.history.map(\.steps) == [2, 3])  // day 0 is past 90 days
        #expect(journal.savedIDs.isEmpty)                // and its saved mark went with it
        #expect(journal.unsaved.map(\.steps) == [2, 3])
    }

    @Test func savingMarksAndUnqueues() {
        var journal = WalkJournal()
        let walk = record(day: 0, steps: 10)
        journal.record(walk, now: at(700))
        journal.pending = [walk]
        #expect(journal.unsaved.isEmpty && !journal.lastSaved)
        journal.markSaved(walk)
        #expect(journal.pending.isEmpty && journal.lastSaved && journal.unsaved.isEmpty)
    }

    /// The journal written by the first Health build (tracker, pending, last, lastSaved) still loads.
    @Test func readsTheVersionOneJournal() throws {
        let last = record(day: 1, steps: 185)
        let queued = record(day: 0, steps: 277)
        func json<T: Encodable>(_ value: T) throws -> Any {
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(value), options: .fragmentsAllowed)
        }
        let v1: [String: Any] = ["tracker": try json(WalkSessionTracker()), "pending": try json([queued]),
                                 "last": try json(last), "lastSaved": true]
        let journal = try JSONDecoder().decode(WalkJournal.self, from: JSONSerialization.data(withJSONObject: v1))
        #expect(journal.history.map(\.steps) == [277, 185])
        #expect(journal.lastSaved && journal.pending == [queued] && journal.unsaved.isEmpty)

        let again = try JSONDecoder().decode(WalkJournal.self, from: JSONEncoder().encode(journal))
        #expect(again == journal)
    }
}
