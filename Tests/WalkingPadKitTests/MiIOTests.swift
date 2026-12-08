import Foundation
import Testing
@testable import WalkingPadKit

// Vectors produced with pycryptodome by the same codec as tools/miio (the code that talked to the
// real treadmill on 2026-12-07). Dummy token and device ID.
private enum Vectors {
    static let token = MiIOToken(hex: "00112233445566778899aabbccddeeff")!
    static let did: UInt32 = 123_456_789
    static let key = "6e8311168ee16d6aa1aa48c64145003c"
    static let iv = "6f434fa9acd75da73e5fb999f641cda2"
    static let request = "2131006000000000075bcd15000003e97852493b4dd66616aee0ff337b7b64035e71ab5e5d74aa6dcab7a3bcb4810cb998b2d8e0f3c1e2e6af15f324c16af515ed2d270e29f9ca13f6671c856c0f0bfb0080bde185f83b7c30f3481288c14fc7"
    static let reply = "2131009000000000075bcd15000003ea93611d729a48d8a797764e5720629cb8a122d0f0027128dd8d311866c8f17b15f246819afe5508056ab97d754308458cbef39d93af5da8c35a30d9871e3b91fa1cd79be3cd1de090dfbc2007ddf8729e9af3777aa34d52257d10127688de5982079ea0f53afffc6e3fbb4892662845dfbfaa9073ed0f03fae77d0d10271c9fa7"
}

private func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02x", $0) }.joined() }
private func bytes(_ h: String) -> [UInt8] {
    stride(from: 0, to: h.count, by: 2).map {
        let i = h.index(h.startIndex, offsetBy: $0)
        return UInt8(h[i..<h.index(i, offsetBy: 2)], radix: 16)!
    }
}

@Suite("miIO codec")
struct MiIOCodecTests {
    @Test func keyAndIVMatchPython() {
        let (key, iv) = MiIOCodec.keyIV(Vectors.token)
        #expect(hex(key) == Vectors.key)
        #expect(hex(iv) == Vectors.iv)
    }

    @Test func requestPacketIsByteIdenticalToPython() {
        let packet = MiIOCodec.buildRequest(payload: MiIORequest.statusAll.payload(id: 12345),
                                            deviceID: Vectors.did, stamp: 1001, token: Vectors.token)
        #expect(hex(packet) == Vectors.request)
    }

    @Test func replyFromPythonOpensAndParses() throws {
        let (header, plain) = try MiIOCodec.openReply(bytes(Vectors.reply), token: Vectors.token)
        #expect(header.deviceID == Vectors.did && header.stamp == 1002)
        let reply = try MiIOReply.decode(plain)
        #expect(reply.id == 12345 && reply.error == nil && reply.isAcknowledged)
        let status = try #require(WalkingPadMiIOStatus(allResult: reply.result))
        #expect(status == WalkingPadMiIOStatus(mode: 1, speedKmh: 2.0, elapsedSeconds: 12, distanceMeters: 10, calories: 740, steps: 29))
        #expect(status.kcal == 0.74)
    }

    @Test func tamperedOrWrongTokenIsRejected() {
        var tampered = bytes(Vectors.reply)
        tampered[40] ^= 0x01
        #expect(throws: MiIOCodecError.checksumMismatch) { try MiIOCodec.openReply(tampered, token: Vectors.token) }
        let other = MiIOToken(hex: "ffeeddccbbaa99887766554433221100")!
        #expect(throws: MiIOCodecError.checksumMismatch) { try MiIOCodec.openReply(bytes(Vectors.reply), token: other) }
        #expect(throws: MiIOCodecError.lengthMismatch) { try MiIOCodec.openReply(Array(bytes(Vectors.reply).dropLast()), token: Vectors.token) }
    }

    @Test func helloAndTokenHygiene() {
        #expect(hex(MiIOCodec.helloPacket) == "21310020" + String(repeating: "ff", count: 28))
        #expect(MiIOToken(hex: "short") == nil)
        #expect(MiIOToken(hex: String(repeating: "zz", count: 16)) == nil)
        #expect("\(Vectors.token)" == "MiIOToken(<redacted>)")
    }

    @Test func deviceErrorIsNotAnAcknowledgement() throws {
        let refused = try MiIOReply.decode(Array(#"{"id":7,"error":{"code":-5000,"message":"not_supported"},"exe_time":551}"#.utf8))
        #expect(!refused.isAcknowledged && refused.error?.code == -5000)
        let echo = try MiIOReply.decode(Array(#"{"id":8,"result":[1],"exe_time":425}"#.utf8))
        #expect(echo.isAcknowledged)
    }
}

@Suite("miIO request allow-list")
struct MiIORequestTests {
    @Test func payloadsAreExactlyTheVerifiedCommands() {
        func p(_ r: MiIORequest) -> String { String(decoding: r.payload(id: 1).dropLast(), as: UTF8.self) }
        #expect(p(.statusAll) == #"{"id":1,"method":"get_prop","params":["all"]}"#)
        #expect(p(.property(.startSpeed)) == #"{"id":1,"method":"get_prop","params":["start_speed"]}"#)
        #expect(p(.powerOn) == #"{"id":1,"method":"set_power","params":["on"]}"#)
        #expect(p(.manualMode) == #"{"id":1,"method":"set_mode","params":[1]}"#)
        #expect(p(.run) == #"{"id":1,"method":"set_state","params":["run"]}"#)
        #expect(p(.stop) == #"{"id":1,"method":"set_state","params":["stop"]}"#)
        #expect(p(.speed(WalkingPadSpeed(kmh: 2.5)!)) == #"{"id":1,"method":"set_speed","params":[2.5]}"#)
        #expect(p(.speed(WalkingPadSpeed(kmh: 1)!)) == #"{"id":1,"method":"set_speed","params":[1.0]}"#)
        #expect(MiIORequest.statusAll.payload(id: 1).last == 0)
    }

    @Test func speedOutsideRangeOrOffStepCannotBeExpressed() {
        for bad in [0, 0.25, 1.25, 6.5, 7, -1, .nan, .infinity] {
            #expect(WalkingPadSpeed(kmh: bad) == nil, "\(bad)")
        }
        #expect(WalkingPadSpeed(kmh: 0.5) == .minimum && WalkingPadSpeed(kmh: 6) == .maximum)
        let range = WalkingPadSpeed(kmh: 1)!...WalkingPadSpeed(kmh: 2.5)!
        #expect(WalkingPadSpeed(kmh: 2.5)!.stepped(by: 1, within: range) == nil)
        #expect(WalkingPadSpeed(kmh: 1)!.stepped(by: -1, within: range) == nil)
        #expect(WalkingPadSpeed(kmh: 2)!.stepped(by: 1, within: range) == WalkingPadSpeed(kmh: 2.5))
    }

    @Test func onlyMotorCommandsAreFlagged() {
        #expect(!MiIORequest.statusAll.isMotorCommand && !MiIORequest.info.isMotorCommand)
        #expect(MiIORequest.stop.isMotorCommand && MiIORequest.run.isMotorCommand)
    }
}

@Suite("Remote safety state machine")
struct WalkingPadRemoteSafetyTests {
    let t0 = ContinuousClock.now
    func status(_ sp: Double, mode: Int = 1) -> WalkingPadMiIOStatus {
        WalkingPadMiIOStatus(mode: mode, speedKmh: sp, elapsedSeconds: 0, distanceMeters: 0, calories: 0, steps: 0)
    }

    @Test func unknownUntilFreshTelemetryAndStaleBecomesUnknown() {
        var s = WalkingPadRemoteSafety()
        #expect(s.state(now: t0) == .unknown && !s.canStart(now: t0))
        s.ingest(status(0), now: t0)
        #expect(s.state(now: t0) == .idle && s.canStart(now: t0))
        #expect(s.state(now: t0 + .seconds(4)) == .unknown && !s.canStart(now: t0 + .seconds(4)))
    }

    @Test func startOnlyOnceAndSpeedOnlyWhileRunning() {
        var s = WalkingPadRemoteSafety()
        s.ingest(status(0), now: t0)
        #expect(!s.canChangeSpeed(now: t0))
        s.startSent(now: t0)
        #expect(s.state(now: t0) == .starting && !s.canStart(now: t0) && !s.canChangeSpeed(now: t0))
        s.ingest(status(0), now: t0 + .seconds(2))
        #expect(s.state(now: t0 + .seconds(2)) == .starting)
        s.ingest(status(0.4), now: t0 + .seconds(4))
        #expect(s.state(now: t0 + .seconds(4)) == .running(speedKmh: 0.4) && s.canChangeSpeed(now: t0 + .seconds(4)))
    }

    @Test func startThatNeverMovesTimesOut() {
        var s = WalkingPadRemoteSafety()
        s.ingest(status(0), now: t0)
        s.startSent(now: t0)
        s.ingest(status(0), now: t0 + .seconds(13))
        #expect(s.state(now: t0 + .seconds(13)) == .idle)
    }

    @Test func stopNeedsAcknowledgementAndSpeedZero() {
        var s = WalkingPadRemoteSafety()
        s.ingest(status(2), now: t0)
        s.stopRequested(now: t0)
        #expect(s.state(now: t0) == .stopping && !s.canStart(now: t0))
        #expect(s.ingest(status(0), now: t0 + .seconds(1)) == nil)  // speed 0 but no ack yet
        s.stopAcknowledged()
        #expect(s.ingest(status(1.2), now: t0 + .seconds(2)) == nil)
        #expect(s.ingest(status(0), now: t0 + .seconds(3)) == .confirmed(after: .seconds(3)))
        #expect(s.state(now: t0 + .seconds(3)) == .idle)
    }

    @Test func unconfirmedStopStaysVisibleUntilSpeedZero() {
        var s = WalkingPadRemoteSafety()
        s.ingest(status(2), now: t0)
        s.stopRequested(now: t0)
        s.stopDeadlinePassed()
        #expect(s.state(now: t0 + .seconds(9)) == .stopNotConfirmed)
        s.reset()  // backgrounding must not hide it
        #expect(s.state(now: t0 + .seconds(9)) == .stopNotConfirmed)
        #expect(s.ingest(status(2), now: t0 + .seconds(10)) == nil)
        #expect(s.ingest(status(0), now: t0 + .seconds(11)) == .confirmed(after: .seconds(11)))
    }

    @Test func resetForgetsTelemetry() {
        var s = WalkingPadRemoteSafety()
        s.ingest(status(2), now: t0)
        s.reset()
        #expect(s.state(now: t0) == .unknown)
    }

    @Test func stopDeadlineGrowsWithSpeed() {
        #expect(WalkingPadRemoteSafety.stopDeadline(fromKmh: 0) == .seconds(6))
        #expect(WalkingPadRemoteSafety.stopDeadline(fromKmh: 4) == .seconds(9))
        #expect(WalkingPadRemoteSafety.stopDeadline(fromKmh: nil) == .seconds(12))
    }
}

// MARK: - Simulated treadmill

/// Behaves like the owner's v1 as observed (W-14 … W-19): RUN is refused outside manual mode,
/// STOP brings speed to 0, `set_mode` echoes its value. `ignoresStop` simulates a lost STOP.
@MainActor
final class FakeTreadmill {
    var did: UInt32 = 123_456_789
    var token = Vectors.token
    var replyToken: MiIOToken?
    var power = "off"
    var mode = 2
    var speed = 0.0
    var ignoresStop = false
    /// Running totals as `get_prop ["all"]` reports them (they never reset on START, W-16 logs).
    var seconds = 0, meters = 0, steps = 0, calories = 0
    var silent = false
    private(set) var log: [String] = []
    private var stamp: UInt32 = 5000

    var motorLog: [String] { log.filter { $0.hasPrefix("set_") } }

    struct Request: Decodable { let id: Int; let method: String; let params: JSONValue }

    static func render(_ v: JSONValue) -> String {
        switch v {
        case .array(let items): items.map(render).joined(separator: ",")
        case .string(let s): s
        case .number(let n): n == n.rounded() && abs(n) < 1e9 ? String(Int(n)) : String(n)
        default: "?"
        }
    }

    nonisolated func linkFactory() -> MiIOLinkFactory {
        { [self] _, _, onDatagram, _ in FakeLink(treadmill: self, onDatagram: onDatagram) }
    }

    func handle(_ bytes: [UInt8], reply: @Sendable ([UInt8]) -> Void) {
        guard !silent else { return }
        stamp += 1
        if bytes.count == 32 {
            var h: [UInt8] = [0x21, 0x31, 0x00, 0x20, 0, 0, 0, 0]
            h += [UInt8(did >> 24), UInt8(did >> 16 & 0xFF), UInt8(did >> 8 & 0xFF), UInt8(did & 0xFF)]
            h += [UInt8(stamp >> 24), UInt8(stamp >> 16 & 0xFF), UInt8(stamp >> 8 & 0xFF), UInt8(stamp & 0xFF)]
            reply(h + [UInt8](repeating: 0, count: 16))
            return
        }
        guard let (_, plain) = try? MiIOCodec.openReply(bytes, token: token),
              let req = try? JSONDecoder().decode(Request.self, from: Data(plain)) else { return }
        log.append(req.method + " " + Self.render(req.params))
        let result: String
        switch (req.method, req.params) {
        case ("get_prop", .array([.string("all")])):
            result = #""result":["mode:\#(mode)","time:\#(seconds)","sp:\#(speed)","dist:\#(meters)","cal:\#(calories)","step:\#(steps)"]"#
        case ("get_prop", .array([.string("power")])): result = #""result":["\#(power)"]"#
        case ("get_prop", _): result = #""result":[0]"#
        case ("set_power", _): power = "on"; result = #""result":["ok"]"#
        case ("set_mode", _): mode = 1; result = #""result":[1]"#
        case ("set_state", .array([.string("run")])):
            if mode == 1 { speed = 2.0; result = #""result":["ok"]"# } else { result = #""error":{"code":-5000,"message":"not_supported"}"# }
        case ("set_state", .array([.string("stop")])):
            if !ignoresStop { speed = 0 }
            result = #""result":["ok"]"#
        case ("set_speed", .array(let items)):
            if case .number(let v)? = items.first { speed = v }
            result = #""result":["ok"]"#
        default: result = #""error":{"code":-9999,"message":"unknown"}"#
        }
        let payload = Array(#"{"id":\#(req.id),\#(result)}"#.utf8) + [0]
        reply(MiIOCodec.buildRequest(payload: payload, deviceID: did, stamp: stamp, token: replyToken ?? token))
    }
}

final class FakeLink: MiIODatagramLink {
    let treadmill: FakeTreadmill
    let onDatagram: @Sendable ([UInt8]) -> Void
    init(treadmill: FakeTreadmill, onDatagram: @escaping @Sendable ([UInt8]) -> Void) {
        self.treadmill = treadmill
        self.onDatagram = onDatagram
    }
    func start() {}
    func cancel() {}
    func send(_ bytes: [UInt8]) {
        let treadmill = treadmill, onDatagram = onDatagram
        Task { @MainActor in treadmill.handle(bytes, reply: onDatagram) }
    }
}

@MainActor
func until(_ timeout: Duration = .seconds(3), _ condition: () -> Bool) async -> Bool {
    let end = ContinuousClock.now + timeout
    while ContinuousClock.now < end {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

@MainActor
func makeVM(_ fake: FakeTreadmill, cap: Double = 4, stopDeadline: Duration? = nil,
            walkDefaults: UserDefaults? = nil) -> WalkingPadRemoteViewModel {
    var timing = WalkingPadRemoteViewModel.Timing()
    timing.pollInterval = .milliseconds(30)
    timing.speedSpacing = .milliseconds(30)
    timing.stopResend = .milliseconds(20)
    timing.stopDeadlineOverride = stopDeadline
    let config = WalkingPadMiIOClient.Configuration(host: "192.0.2.1", expectedDeviceID: 123_456_789, token: Vectors.token,
                                                    requestTimeout: .milliseconds(300), helloTimeout: .milliseconds(300))
    let factory = fake.linkFactory()
    return WalkingPadRemoteViewModel(configuration: config, speedCap: WalkingPadSpeed(kmh: cap)!, timing: timing,
                                     walkDefaults: walkDefaults) {
        WalkingPadMiIOClient(configuration: $0, linkFactory: factory)
    }
}

@Suite("miIO client and remote view model (simulated treadmill)", .serialized)
@MainActor
struct WalkingPadRemoteTests {

    @Test func wrongDeviceIsRefusedBeforeAnyRequest() async {
        let fake = FakeTreadmill()
        fake.did = 111
        let client = WalkingPadMiIOClient(configuration: .init(host: "x", expectedDeviceID: 123_456_789, token: Vectors.token,
                                                               helloTimeout: .milliseconds(300)),
                                          linkFactory: fake.linkFactory())
        await #expect(throws: WalkingPadMiIOClient.ClientError.wrongDevice(found: 111, expected: 123_456_789)) {
            try await client.send(.statusAll)
        }
        #expect(fake.log.isEmpty)
    }

    @Test func wrongTokenIsReported() async {
        let fake = FakeTreadmill()
        fake.replyToken = MiIOToken(hex: "ffeeddccbbaa99887766554433221100")
        let client = WalkingPadMiIOClient(configuration: .init(host: "x", expectedDeviceID: nil, token: Vectors.token,
                                                               requestTimeout: .milliseconds(300)),
                                          linkFactory: fake.linkFactory())
        await #expect(throws: WalkingPadMiIOClient.ClientError.wrongToken) { try await client.send(.statusAll) }
    }

    @Test func connectingNeverSendsAMotorCommand() async {
        let fake = FakeTreadmill()
        let vm = makeVM(fake)
        vm.activate()
        #expect(await until { vm.belt() == .idle })
        try? await Task.sleep(for: .milliseconds(150))
        #expect(fake.motorLog.isEmpty)
        vm.deactivate()
        #expect(vm.belt() == .unknown)
    }

    @Test func startSequenceIsPowerManualRunAndStopIsConfirmed() async {
        let fake = FakeTreadmill()
        let vm = makeVM(fake)
        vm.activate()
        #expect(await until { vm.canStart() })
        vm.start()
        #expect(await until { if case .running = vm.belt() { true } else { false } })
        #expect(fake.motorLog == ["set_power on", "set_mode 1", "set_state run"])
        vm.stop()
        #expect(vm.belt() == .stopping)
        #expect(await until { if case .confirmed = vm.lastStopOutcome { true } else { false } })
        #expect(vm.belt() == .idle)
        vm.deactivate()
    }

    @Test func unconfirmedStopIsReportedAndClearsOnlyOnSpeedZero() async {
        let fake = FakeTreadmill()
        let vm = makeVM(fake, stopDeadline: .milliseconds(400))
        vm.activate()
        #expect(await until { vm.canStart() })
        vm.start()
        #expect(await until { if case .running = vm.belt() { true } else { false } })
        fake.ignoresStop = true
        vm.stop()
        #expect(await until { vm.lastStopOutcome == .notConfirmed })
        #expect(vm.belt() == .stopNotConfirmed && !vm.canStart())
        fake.speed = 0  // e.g. the owner used the power switch
        #expect(await until { if case .confirmed = vm.lastStopOutcome { true } else { false } })
        vm.deactivate()
    }

    @Test func speedStepsWithinCapAndRefusesAbove() async {
        let fake = FakeTreadmill()
        let vm = makeVM(fake, cap: 2.5)
        vm.activate()
        #expect(await until { vm.canStart() })
        #expect(!vm.canChangeSpeed(by: 1))  // not running
        vm.start()
        #expect(await until { vm.belt() == .running(speedKmh: 2.0) })
        vm.speedUp()
        #expect(await until { vm.belt() == .running(speedKmh: 2.5) })
        #expect(!vm.canChangeSpeed(by: 1))
        vm.speedUp()
        #expect(vm.message?.contains("cap") == true)
        #expect(fake.motorLog.filter { $0.hasPrefix("set_speed") }.count == 1)
        vm.stop()
        #expect(await until { if case .confirmed = vm.lastStopOutcome { true } else { false } })
        vm.deactivate()
    }

    @Test func stopPreemptsAPendingStartSequence() async {
        let fake = FakeTreadmill()
        let vm = makeVM(fake)
        vm.activate()
        #expect(await until { vm.canStart() })
        vm.start()
        vm.stop()  // same run-loop turn: the start sequence must not send RUN afterwards
        #expect(await until { if case .confirmed = vm.lastStopOutcome { true } else { false } })
        try? await Task.sleep(for: .milliseconds(150))
        #expect(!fake.motorLog.contains("set_state run"))
        vm.deactivate()
    }

    @Test func stopWithoutConnectionSaysUseThePowerSwitch() {
        let vm = WalkingPadRemoteViewModel(configuration: nil)
        vm.stop()
        guard case .notSent(let text)? = vm.lastStopOutcome else { Issue.record("expected notSent"); return }
        #expect(text.contains("power switch"))
    }
}
