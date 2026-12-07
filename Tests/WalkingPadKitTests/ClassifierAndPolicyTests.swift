import Testing
@testable import WalkingPadKit

/// Synthetic GATT tables mirroring the documented layouts (HARDWARE_COMPATIBILITY.md §2).
enum Fixtures {
    static func char(_ uuid: String, _ props: CharacteristicProperties) -> CharacteristicInfo {
        CharacteristicInfo(uuid: uuid, properties: props)
    }

    static let deviceInformation = ServiceInfo(uuid: "180A", isPrimary: true, characteristics: [
        char("2A29", .read), char("2A24", .read), char("2A25", .read), char("2A26", .read),
    ])

    /// ph4-walkingpad layout (A1/R1/C2).
    static let fe00 = GATTInventory(services: [
        deviceInformation,
        ServiceInfo(uuid: "0000fe00-0000-1000-8000-00805f9b34fb", isPrimary: true, characteristics: [
            char("0000fe01-0000-1000-8000-00805f9b34fb", .notify),
            char("0000fe02-0000-1000-8000-00805f9b34fb", [.write, .writeWithoutResponse]),
        ]),
    ])

    /// Early WPA1F (hass-walkingpad PR #27): FEE7, FE01 indicate, FE02 write-without-response only.
    static let fee7 = GATTInventory(services: [
        ServiceInfo(uuid: "FEE7", isPrimary: true, characteristics: [
            char("FE01", .indicate), char("FE02", .writeWithoutResponse),
        ]),
    ])

    static let fee7NoCommand = GATTInventory(services: [
        ServiceInfo(uuid: "FEE7", isPrimary: true, characteristics: [char("FE01", .indicate)]),
    ])

    static let ftmsWithControl = GATTInventory(services: [
        ServiceInfo(uuid: "1826", isPrimary: true, characteristics: [
            char("2ACC", .read), char("2ACD", .notify), char("2AD4", .read),
            char("2AD9", [.write, .indicate]), char("2ADA", .notify),
        ]),
        ServiceInfo(uuid: "24E2521C-F63B-48ED-85BE-C5330A00FDF7", isPrimary: true, characteristics: [
            char("24E2521C-F63B-48ED-85BE-C5330B00FDF7", .notify),
            char("24E2521C-F63B-48ED-85BE-C5330D00FDF7", .write),
        ]),
        ServiceInfo(uuid: "32E2314C-0000-0000-0000-00000000FDF0", isPrimary: true, characteristics: [
            char("32E2314C-0000-0000-0000-00000000FDF1", .notify),
            char("32E2314C-0000-0000-0000-00000000FDF2", .write),
        ]),
    ])

    static let ftmsNoControl = GATTInventory(services: [
        ServiceInfo(uuid: "1826", isPrimary: true, characteristics: [char("2ACD", .notify)]),
    ])

    static let unrelated = GATTInventory(services: [
        ServiceInfo(uuid: "180D", isPrimary: true, characteristics: [char("2A37", .notify)]),
        ServiceInfo(uuid: "ABCD", isPrimary: true, characteristics: [char("ABCE", .write)]),
    ])

    static let frames = TelemetryObservation(validStatusFrames: 5)
}

@Suite("UUID normalisation")
struct UUIDTests {
    @Test func normalise() {
        #expect(BLEUUID.normalize("0000fee7-0000-1000-8000-00805f9b34fb") == "FEE7")
        #expect(BLEUUID.normalize("fe00") == "FE00")
        #expect(BLEUUID.normalize("24e2521c-f63b-48ed-85be-c5330a00fdf7") == BLEIdentifiers.ksSupplementService)
    }
}

@Suite("Layout classification and Go/No-Go")
struct DetectorTests {

    @Test("FE00: GO only once telemetry has been observed")
    func fe00() {
        let layout = GATTLayoutClassifier.classify(Fixtures.fe00)
        #expect(layout.wilinkStandard?.commandIsWritable == true)
        #expect(layout.wilinkEarlyA1 == nil)
        #expect(WalkingPadProtocolDetector.assess(layout, observation: nil).decision == .undetermined)
        #expect(WalkingPadProtocolDetector.assess(layout, observation: TelemetryObservation()).decision == .undetermined)
        let go = WalkingPadProtocolDetector.assess(layout, observation: Fixtures.frames)
        #expect(go.decision == .goPendingControlledTest)
        #expect(go.protocolInUse == .wilinkFE00)
        #expect(go.allowsMotorControlWork)
    }

    @Test("Early WPA1F (FEE7): UNDETERMINED even with telemetry. Never an automatic GO")
    func fee7() {
        let layout = GATTLayoutClassifier.classify(Fixtures.fee7)
        #expect(layout.wilinkEarlyA1?.variant == .earlyA1FEE7)
        let assessment = WalkingPadProtocolDetector.assess(layout, observation: Fixtures.frames)
        #expect(assessment.decision == .undetermined)
        #expect(assessment.protocolInUse == .wilinkEarlyA1FEE7)
        #expect(!assessment.allowsMotorControlWork)
    }

    @Test("FEE7 without a writable FE02 is telemetry-only")
    func fee7TelemetryOnly() {
        let layout = GATTLayoutClassifier.classify(Fixtures.fee7NoCommand)
        #expect(WalkingPadProtocolDetector.assess(layout, observation: Fixtures.frames).decision == .telemetryOnly)
    }

    @Test("FTMS with Control Point: GO with frames; vendor and OTA flagged, never used")
    func ftms() {
        let layout = GATTLayoutClassifier.classify(Fixtures.ftmsWithControl)
        #expect(layout.ftms?.controlPointIsUsable == true)
        #expect(layout.hasOTA)
        #expect(layout.hasKingSmithSupplement)
        #expect(layout.unknownWritableCharacteristics.isEmpty)
        let assessment = WalkingPadProtocolDetector.assess(layout, observation: Fixtures.frames)
        #expect(assessment.decision == .goPendingControlledTest)
        #expect(assessment.protocolInUse == .ftms)
        #expect(assessment.warnings.contains { $0.contains("OTA") })
    }

    @Test func ftmsWithoutControlPoint() {
        let layout = GATTLayoutClassifier.classify(Fixtures.ftmsNoControl)
        #expect(WalkingPadProtocolDetector.assess(layout, observation: Fixtures.frames).decision == .telemetryOnly)
    }

    @Test("Unrelated device: NO-GO, unknown writable listed")
    func unrelated() {
        let layout = GATTLayoutClassifier.classify(Fixtures.unrelated)
        #expect(layout.unknownWritableCharacteristics == ["ABCD/ABCE"])
        #expect(WalkingPadProtocolDetector.assess(layout, observation: Fixtures.frames).decision == .noGo)
    }
}

@Suite("ProbePolicy: the probe cannot move the motor")
struct ProbePolicyTests {

    let t0 = ContinuousClock.now

    /// Motor-control frames from the references. None may ever pass.
    static let motorFrames: [[UInt8]] = [
        [0xF7, 0xA2, 0x04, 0x01, 0xA7, 0xFD], // start
        [0xF7, 0xA2, 0x01, 0x00, 0xA3, 0xFD], // stop (speed 0)
        [0xF7, 0xA2, 0x01, 0x14, 0xB7, 0xFD], // speed 2.0
        [0xF7, 0xA2, 0x02, 0x01, 0xA5, 0xFD], // mode manual
        [0xF7, 0xA6, 0x00, 0x00, 0xA6, 0xFD], // preference frame family
        [0xF7, 0xA2, 0x01, 0xA3, 0xFD],       // WalkingPadSDK's malformed periodic frame (A-04)
    ]

    @Test("Passive level writes nothing, not even the status query")
    func passiveDeniesAll() {
        let policy = ProbePolicy(level: .passive)
        let op = ProbeOperation.write(service: "FEE7", characteristic: "FE02", bytes: ProbePolicy.statusQueryFrame)
        #expect(!policy.evaluate(op, now: t0).isAllowed)
    }

    @Test("Status query allowed on both WiLink layouts")
    func statusQueryAllowed() {
        let policy = ProbePolicy(level: .statusQuery)
        for service in ["FEE7", "0000fe00-0000-1000-8000-00805f9b34fb"] {
            let op = ProbeOperation.write(service: service, characteristic: "FE02", bytes: ProbePolicy.statusQueryFrame)
            #expect(policy.evaluate(op, now: t0) == .allowed)
        }
    }

    @Test("Every motor frame is denied", arguments: ProbePolicyTests.motorFrames)
    func motorFramesDenied(frame: [UInt8]) {
        let policy = ProbePolicy(level: .statusQuery)
        let op = ProbeOperation.write(service: "FEE7", characteristic: "FE02", bytes: frame)
        #expect(!policy.evaluate(op, now: t0).isAllowed)
    }

    @Test("FTMS Control Point, vendor and OTA are hard-blocked for every operation")
    func hardBlocks() {
        let policy = ProbePolicy(level: .statusQuery)
        let blocked: [ProbeOperation] = [
            .write(service: "1826", characteristic: "2AD9", bytes: [0x00]),
            .subscribe(service: "1826", characteristic: "2AD9"),
            .write(service: BLEIdentifiers.ksSupplementService, characteristic: BLEIdentifiers.ksSupplementWrite, bytes: [0x00]),
            .write(service: "32E2314C-0000-0000-0000-00000000FDF0", characteristic: BLEIdentifiers.otaWrite, bytes: [0x00]),
            .read(service: "32E2314C-0000-0000-0000-00000000FDF0", characteristic: BLEIdentifiers.otaNotify),
            .subscribe(service: "32E2314C-0000-0000-0000-00000000FDF0", characteristic: BLEIdentifiers.otaNotify),
            .write(service: "FEE7", characteristic: BLEIdentifiers.otaWrite, bytes: ProbePolicy.statusQueryFrame),
        ]
        for op in blocked {
            #expect(!policy.evaluate(op, now: t0).isAllowed, "\(op)")
        }
    }

    @Test("Status query is rate-limited and budgeted")
    func rateLimit() {
        var policy = ProbePolicy(level: .statusQuery)
        let op = ProbeOperation.write(service: "FEE7", characteristic: "FE02", bytes: ProbePolicy.statusQueryFrame)
        #expect(policy.evaluate(op, now: t0) == .allowed)
        policy.recordWrite(at: t0)
        #expect(!policy.evaluate(op, now: t0.advanced(by: .milliseconds(500))).isAllowed)
        #expect(policy.evaluate(op, now: t0.advanced(by: .seconds(1))) == .allowed)

        var exhausted = ProbePolicy(level: .statusQuery)
        for i in 0..<ProbePolicy.maximumStatusQueriesPerSession {
            exhausted.recordWrite(at: t0.advanced(by: .seconds(i)))
        }
        let later = t0.advanced(by: .seconds(ProbePolicy.maximumStatusQueriesPerSession + 10))
        #expect(!exhausted.evaluate(op, now: later).isAllowed)
    }

    @Test("Reads: standard allowlist only. Subscriptions: scoped by service")
    func readsAndSubscriptions() {
        let policy = ProbePolicy(level: .passive)
        #expect(policy.evaluate(.read(service: "180A", characteristic: "2A29"), now: t0) == .allowed)
        #expect(policy.evaluate(.read(service: "1826", characteristic: "2AD4"), now: t0) == .allowed)
        #expect(!policy.evaluate(.read(service: "ABCD", characteristic: "ABCE"), now: t0).isAllowed)
        #expect(policy.evaluate(.subscribe(service: "FEE7", characteristic: "FE01"), now: t0) == .allowed)
        #expect(policy.evaluate(.subscribe(service: "1826", characteristic: "2ACD"), now: t0) == .allowed)
        #expect(!policy.evaluate(.subscribe(service: "ABCD", characteristic: "FE01"), now: t0).isAllowed)
    }
}
