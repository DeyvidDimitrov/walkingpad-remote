import Testing
@testable import WalkingPadKit

/// Expected values were produced by running the *reference* parsers, not hand-derived:
/// ph4-walkingpad 1.0.2 `WalkingPadCurStatus.from_data` and walkingpad-controller's
/// `A1FrameAssembler` (tools/audit/python-repro/cross_validate_vectors.py). Assembler counters
/// come from an executed line-by-line port (tools/audit/python-repro/derive_test_vectors.py).
@Suite("WiLink status frame")
struct WiLinkStatusFrameTests {

    // Real captures from ph4-walkingpad's README.
    static let real1 = Hex.bytes("f8a2013c0100022a00004f0003d1b4000000e3fd")!
    static let real2 = Hex.bytes("f8a2013c0100022b00004f0003d4b4000000e7fd")!
    static let real3 = Hex.bytes("f8a2013c0100022d0000500003d6b4000000ecfd")!
    // Synthetic, mirroring ph4 README's standby example (state 5, mode 2, button 2, app_speed 2).
    static let standby = Hex.bytes("f8a205000200000000000000000002000200adfd")!

    @Test("Decodes real capture exactly like ph4")
    func decodesRealCapture() throws {
        let frame = try WiLinkStatusFrame.parse(Self.real1)
        #expect(frame.belt == .running)
        #expect(frame.speedTenthsKmh == 60)
        #expect(frame.speedKmh == 6.0)
        #expect(frame.mode == .manual)
        #expect(frame.elapsedSeconds == 554)
        #expect(frame.distanceTensOfMeters == 79)
        #expect(frame.distanceMeters == 790)
        #expect(frame.steps == 977)
        #expect(frame.rawByte14 == 180)
        #expect(frame.rawByte16 == 0)
    }

    struct Capture: Sendable {
        let hex: String
        let time: UInt32
        let dist: UInt32
        let steps: UInt32
    }

    @Test("Consecutive real captures", arguments: [
        Capture(hex: "f8a2013c0100022b00004f0003d4b4000000e7fd", time: 555, dist: 79, steps: 980),
        Capture(hex: "f8a2013c0100022d0000500003d6b4000000ecfd", time: 557, dist: 80, steps: 982),
    ])
    func consecutiveCaptures(_ capture: Capture) throws {
        let frame = try WiLinkStatusFrame.parse(try #require(Hex.bytes(capture.hex)))
        #expect(frame.elapsedSeconds == capture.time)
        #expect(frame.distanceTensOfMeters == capture.dist)
        #expect(frame.steps == capture.steps)
    }

    @Test("Belt codes other than 0/1 stay unverified; mode 2 is standby")
    func standbyFrame() throws {
        let frame = try WiLinkStatusFrame.parse(Self.standby)
        #expect(frame.belt == .unverified(5))
        #expect(frame.mode == .standby)
        #expect(frame.speedKmh == 0)
    }

    @Test("Checksum matches the rule used by command frames")
    func checksumRule() {
        #expect(WiLinkStatusFrame.checksum(of: Self.real1) == 0xE3)
        // Status query F7 A2 00 00 [A2] FD uses the same sum-of-middle-bytes rule.
        #expect(WiLinkStatusFrame.checksum(of: ProbePolicy.statusQueryFrame) == 0xA2)
    }

    @Test("Bad checksum is rejected (ph4 accepts it; see SECURITY_AUDIT.md C-02)")
    func badChecksum() {
        var bytes = Self.real1
        bytes[18] ^= 0x01
        #expect(WiLinkStatusFrame.validate(bytes) == .failure(.checksumMismatch(expected: 0xE3, actual: 0xE2)))
    }

    @Test("Wrong header, terminator and length are rejected before any field is read")
    func structuralRejections() {
        var header = Self.real1
        header[1] = 0xA6
        #expect(WiLinkStatusFrame.validate(header) == .failure(.wrongHeader))

        var terminator = Self.real1
        terminator[19] = 0x00
        #expect(WiLinkStatusFrame.validate(terminator) == .failure(.wrongTerminator))

        #expect(WiLinkStatusFrame.validate(Array(Self.real1.prefix(19))) == .failure(.wrongLength(19)))
        #expect(WiLinkStatusFrame.validate([]) == .failure(.wrongLength(0)))
        #expect(WiLinkStatusFrame.validate(Self.real1 + [0x00]) == .failure(.wrongLength(21)))
    }
}

@Suite("WiLink frame assembler")
struct WiLinkFrameAssemblerTests {

    let real1 = WiLinkStatusFrameTests.real1
    let real2 = WiLinkStatusFrameTests.real2

    @Test("Early-A1 fragmentation 1+19 and 16+4 (hass-walkingpad PR #27)", arguments: [1, 16])
    func fragmented(split: Int) {
        var assembler = WiLinkFrameAssembler()
        #expect(assembler.feed(Array(real1.prefix(split))).isEmpty)
        let frames = assembler.feed(Array(real1.dropFirst(split)))
        #expect(frames.count == 1)
        #expect(frames.first?.steps == 977)
        #expect(assembler.discardedBytes == 0)
    }

    @Test("Two frames in one chunk")
    func twoFrames() {
        var assembler = WiLinkFrameAssembler()
        #expect(assembler.feed(real1 + real2).map(\.elapsedSeconds) == [554, 555])
    }

    @Test("Garbage before the header is discarded and counted")
    func garbagePrefix() {
        var assembler = WiLinkFrameAssembler()
        #expect(assembler.feed([0x00, 0x11, 0xF8] + real1).count == 1)
        #expect(assembler.discardedBytes == 3)
    }

    @Test("Corrupt frame costs a resync, the next good frame still decodes")
    func corruptThenGood() {
        var bad = real1
        bad[18] ^= 0x01
        var assembler = WiLinkFrameAssembler()
        let frames = assembler.feed(bad + real2)
        #expect(frames.count == 1)
        #expect(frames.first?.elapsedSeconds == 555)
        #expect(assembler.rejectedFrames == 1)
        #expect(assembler.discardedBytes == 20)
        #expect(assembler.lastRejection == .checksumMismatch(expected: 0xE3, actual: 0xE2))
    }

    @Test("Hostile input cannot grow the buffer")
    func boundedBuffer() {
        var zeros = WiLinkFrameAssembler()
        #expect(zeros.feed([UInt8](repeating: 0x00, count: 1000)).isEmpty)
        #expect(zeros.discardedBytes == 1000)

        var headers = WiLinkFrameAssembler()
        #expect(headers.feed([UInt8](repeating: 0xF8, count: 1000)).isEmpty)
        #expect(headers.discardedBytes == 999)

        var noTerminator = WiLinkFrameAssembler()
        #expect(noTerminator.feed([0xF8, 0xA2] + [UInt8](repeating: 0x01, count: 100)).isEmpty)
        #expect(noTerminator.rejectedFrames == 1)
        #expect(noTerminator.discardedBytes == 102)
    }

    @Test("reset() drops a partial frame so a new link cannot complete it")
    func resetDropsPartial() {
        var assembler = WiLinkFrameAssembler()
        _ = assembler.feed(Array(real1.prefix(16)))
        assembler.reset()
        #expect(assembler.feed(Array(real1.dropFirst(16))).isEmpty)
    }
}

@Suite("Hex")
struct HexTests {
    @Test func roundTrip() {
        #expect(Hex.string([0xF7, 0xA2, 0x00]) == "F7 A2 00")
        #expect(Hex.bytes("f7:a2 00") == [0xF7, 0xA2, 0x00])
        #expect(Hex.bytes("f7a") == nil)
        #expect(Hex.bytes("zz") == nil)
    }
}

/// Deterministic generator so a fuzz failure is reproducible from the seed.
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

@Suite("Parser fuzzing")
struct ParserFuzzTests {

    @Test("50k random inputs: no trap, bounded assembler, every accepted WiLink frame re-validates")
    func fuzz() {
        var rng = SplitMix64(seed: 0xA1F0_2020_07)
        var assembler = WiLinkFrameAssembler()
        var telemetry = WalkingPadTelemetryService()
        let now = ContinuousClock.now
        for _ in 0..<50_000 {
            let length = Int(rng.next() % 41)
            var bytes = (0..<length).map { _ in UInt8(truncatingIfNeeded: rng.next()) }
            if rng.next() % 4 == 0, bytes.count >= 2 { bytes[0] = 0xF8; bytes[1] = 0xA2 } // bias towards headers
            _ = WiLinkStatusFrame.validate(bytes)
            _ = FTMSTreadmillData.parse(bytes)
            _ = FTMSMachineStatus.parse(bytes)
            _ = FTMSSpeedRange.parse(bytes)
            _ = FTMSFeature.parse(bytes)
            _ = DeviceInformationDecoder.decode(characteristic: "2A50", bytes: bytes, redactSerial: true)
            for frame in assembler.feed(bytes) {
                #expect(WiLinkStatusFrame.validate(frame.bytes) == .success(frame))
            }
            telemetry.ingest(characteristic: "FE01", bytes: bytes, at: now)
            telemetry.ingest(characteristic: "2ACD", bytes: bytes, at: now)
        }
        #expect(assembler.discardedBytes > 0)
    }
}
