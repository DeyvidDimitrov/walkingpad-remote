import Foundation
import Testing
@testable import WalkingPadKit

@Suite("Telemetry service")
struct TelemetryServiceTests {

    let t0 = ContinuousClock.now
    let real1 = WiLinkStatusFrameTests.real1

    @Test("WiLink frame → device-reported snapshot; calories are absent, not estimated")
    func wilinkSnapshot() throws {
        var service = WalkingPadTelemetryService()
        let snapshots = service.ingest(characteristic: "FE01", bytes: real1, at: t0)
        let snapshot = try #require(snapshots.first)
        #expect(snapshot.beltState == .running)
        #expect(snapshot.beltStateIsInferred == false)
        #expect(snapshot.speedKmh == 6.0)
        #expect(snapshot.distanceMeters == 790)
        #expect(snapshot.steps == 977)
        #expect(snapshot.caloriesKcal == nil)
        #expect(service.observation.validStatusFrames == 1)
    }

    @Test("Stale telemetry makes the belt state UNKNOWN")
    func staleness() {
        var service = WalkingPadTelemetryService(staleAfter: .seconds(3))
        service.ingest(characteristic: "FE01", bytes: real1, at: t0)
        #expect(service.currentBeltState(now: t0.advanced(by: .seconds(2))) == .running)
        #expect(service.currentBeltState(now: t0.advanced(by: .seconds(4))) == .unknown)
        #expect(service.freshness(now: t0.advanced(by: .seconds(4))) == .stale(age: .seconds(4)))
    }

    @Test("Link loss: belt UNKNOWN immediately, even with a 'running' frame 1 ms old")
    func linkLoss() {
        var service = WalkingPadTelemetryService()
        service.ingest(characteristic: "FE01", bytes: real1, at: t0)
        service.markLinkLost()
        #expect(service.currentBeltState(now: t0.advanced(by: .milliseconds(1))) == .unknown)
        #expect(service.freshness(now: t0) == .linkLost)
        #expect(service.latest != nil) // kept as history, never as current state
    }

    @Test("A fragment from before a link loss is never completed by the next link")
    func fragmentAcrossLinkLoss() {
        var service = WalkingPadTelemetryService()
        #expect(service.ingest(characteristic: "FE01", bytes: Array(real1.prefix(16)), at: t0).isEmpty)
        service.markLinkLost()
        #expect(service.ingest(characteristic: "FE01", bytes: Array(real1.dropFirst(16)), at: t0).isEmpty)
    }

    @Test("FTMS: belt state inferred from device speed and flagged as inferred")
    func ftmsInferred() throws {
        var service = WalkingPadTelemetryService()
        let moving = try #require(service.ingest(characteristic: "2ACD", bytes: [0x00, 0x00, 0xFA, 0x00], at: t0).first)
        #expect(moving.beltState == .running)
        #expect(moving.beltStateIsInferred)
        let stopped = try #require(service.ingest(characteristic: "2ACD", bytes: [0x00, 0x00, 0x00, 0x00], at: t0).first)
        #expect(stopped.beltState == .idle)
        let noSpeed = try #require(service.ingest(characteristic: "2ACD", bytes: [0x05, 0x00, 0x96, 0x00, 0x00], at: t0).first)
        #expect(noSpeed.beltState == .unknown)
    }

    @Test func machineStatusAndUnknownCharacteristics() {
        var service = WalkingPadTelemetryService()
        #expect(service.ingest(characteristic: "2ADA", bytes: [0x03], at: t0).isEmpty)
        #expect(service.lastMachineStatus == .stoppedBySafetyKey)
        #expect(service.ingest(characteristic: "ABCD", bytes: real1, at: t0).isEmpty)
        #expect(service.observation.validStatusFrames == 0)
    }
}

// MARK: - View model with a mocked BLE client

@MainActor
final class MockDiagnosticsClient: WalkingPadDiagnosticsClient {
    var availability: BluetoothAvailability = .poweredOn
    var devicesToEmit: [DiscoveredDevice] = []
    var connectResult: Result<ConnectedDeviceInfo, WalkingPadBLEError>
    private(set) var connectCalls = 0
    private(set) var requestedLevels: [ProbePolicy.Level] = []
    private(set) var statusQueries = 0
    private(set) var disconnectCalls = 0
    private var onUpdate: (@MainActor (SessionUpdate) -> Void)?

    init(connectResult: Result<ConnectedDeviceInfo, WalkingPadBLEError>) {
        self.connectResult = connectResult
    }

    func prepare(timeout: Duration) async throws {
        if availability != .poweredOn { throw WalkingPadBLEError.bluetoothUnavailable(availability) }
    }

    func startScan(onDevice: @escaping @MainActor (DiscoveredDevice) -> Void) throws {
        // A for-in, not `forEach(onDevice)`: passing a @MainActor function where a nonisolated
        // closure is expected would drop its isolation, which Swift 6 rejects.
        for device in devicesToEmit {
            onDevice(device)
        }
    }

    func stopScan() {}

    func connect(_ deviceID: UUID, level: ProbePolicy.Level,
                 onUpdate: @escaping @MainActor (SessionUpdate) -> Void) async throws -> ConnectedDeviceInfo {
        connectCalls += 1
        requestedLevels.append(level)
        self.onUpdate = onUpdate
        onUpdate(.phase(.ready))
        return try connectResult.get()
    }

    func sendStatusQuery() async throws {
        statusQueries += 1
    }

    func currentReport(listenSeconds: Int) -> DiagnosticReport? { nil }

    func disconnect() async {
        disconnectCalls += 1
        onUpdate?(.disconnected(reason: nil, unexpected: false))
    }

    func simulate(_ update: SessionUpdate) {
        onUpdate?(update)
    }
}

@MainActor
@Suite("WalkingPadViewModel (mocked BLE)")
struct ViewModelTests {

    static func device(_ name: String, rssi: Int, services: [String] = []) -> DiscoveredDevice {
        DiscoveredDevice(id: UUID(), advertisement: AdvertisementSnapshot(
            localName: name, peripheralName: nil, serviceUUIDs: services, manufacturerData: nil,
            rssi: rssi, isConnectable: true), lastSeen: Date())
    }

    static func info(_ inventory: GATTInventory) -> ConnectedDeviceInfo {
        ConnectedDeviceInfo(deviceID: UUID(), inventory: inventory,
                            layout: GATTLayoutClassifier.classify(inventory), deviceInformation: [:])
    }

    @Test("Scan lists WalkingPad-like devices first, then by RSSI")
    func scanSorting() async {
        let mock = MockDiagnosticsClient(connectResult: .success(Self.info(Fixtures.fee7)))
        mock.devicesToEmit = [Self.device("Headphones", rssi: -40), Self.device("WalkingPad", rssi: -80),
                              Self.device("Watch", rssi: -50, services: ["FEE7"])]
        let viewModel = WalkingPadViewModel(client: mock)
        await viewModel.startScan()
        #expect(viewModel.devices.map(\.advertisement.displayName) == ["Watch", "WalkingPad", "Headphones"])
        #expect(viewModel.isScanning)
    }

    @Test("Bluetooth off surfaces an error and does not scan")
    func bluetoothOff() async {
        let mock = MockDiagnosticsClient(connectResult: .success(Self.info(Fixtures.fee7)))
        mock.availability = .poweredOff
        let viewModel = WalkingPadViewModel(client: mock)
        await viewModel.startScan()
        #expect(!viewModel.isScanning)
        #expect(viewModel.errorMessage != nil)
    }

    @Test("Default connect is passive: no status query, no polling")
    func passiveByDefault() async {
        let mock = MockDiagnosticsClient(connectResult: .success(Self.info(Fixtures.fee7)))
        let viewModel = WalkingPadViewModel(client: mock)
        await viewModel.connect(Self.device("WalkingPad", rssi: -60))
        #expect(mock.requestedLevels == [.passive])
        #expect(!viewModel.isPolling)
        #expect(viewModel.phase == .ready)
    }

    @Test("Opt-in status query polls only on WiLink layouts and stops on disconnect")
    func optInPolling() async {
        let mock = MockDiagnosticsClient(connectResult: .success(Self.info(Fixtures.fee7)))
        let viewModel = WalkingPadViewModel(client: mock)
        viewModel.allowStatusQuery = true
        await viewModel.connect(Self.device("WalkingPad", rssi: -60))
        #expect(mock.requestedLevels == [.statusQuery])
        #expect(viewModel.isPolling)
        await viewModel.disconnect()
        #expect(!viewModel.isPolling)
        #expect(viewModel.phase == .disconnected)

        let ftmsMock = MockDiagnosticsClient(connectResult: .success(Self.info(Fixtures.ftmsNoControl)))
        let ftmsViewModel = WalkingPadViewModel(client: ftmsMock)
        ftmsViewModel.allowStatusQuery = true
        await ftmsViewModel.connect(Self.device("WalkingPad", rssi: -60))
        #expect(!ftmsViewModel.isPolling)
    }

    @Test("Unexpected disconnect: belt UNKNOWN, user told to check the treadmill, no auto-reconnect")
    func unexpectedDisconnect() async {
        let mock = MockDiagnosticsClient(connectResult: .success(Self.info(Fixtures.fee7)))
        let viewModel = WalkingPadViewModel(client: mock)
        await viewModel.connect(Self.device("WalkingPad", rssi: -60))

        let now = ContinuousClock.now
        var service = WalkingPadTelemetryService()
        let snapshot = service.ingest(characteristic: "FE01", bytes: WiLinkStatusFrameTests.real1, at: now)[0]
        mock.simulate(.telemetry(snapshot))
        #expect(viewModel.beltState(now: now) == .running)

        mock.simulate(.disconnected(reason: "Supervision timeout", unexpected: true))
        #expect(viewModel.beltState(now: now) == .unknown)
        #expect(viewModel.phase == .disconnected)
        #expect(viewModel.lastDisconnectWasUnexpected)
        #expect(viewModel.errorMessage?.contains("UNKNOWN") == true)
        #expect(mock.connectCalls == 1)
    }

    @Test("Connect failure is reported and leaves the VM disconnected")
    func connectFailure() async {
        let mock = MockDiagnosticsClient(connectResult: .failure(.timeout("connect")))
        let viewModel = WalkingPadViewModel(client: mock)
        await viewModel.connect(Self.device("WalkingPad", rssi: -60))
        #expect(viewModel.phase == .disconnected)
        #expect(viewModel.errorMessage?.contains("Timed out") == true)
        #expect(viewModel.connectedInfo == nil)
    }

    @Test("Observed values are capped")
    func observedCap() async {
        let mock = MockDiagnosticsClient(connectResult: .success(Self.info(Fixtures.fee7)))
        let viewModel = WalkingPadViewModel(client: mock)
        await viewModel.connect(Self.device("WalkingPad", rssi: -60))
        for i in 0..<(WalkingPadViewModel.recentValuesLimit + 10) {
            mock.simulate(.observed(ObservedValue(millisecondsSinceConnect: i, service: "FEE7",
                                                  characteristic: "FE01", hex: "", decoded: "")))
        }
        #expect(viewModel.recentValues.count == WalkingPadViewModel.recentValuesLimit)
        #expect(viewModel.recentValues.last?.millisecondsSinceConnect == WalkingPadViewModel.recentValuesLimit + 9)
    }
}

@Suite("Diagnostic report")
struct DiagnosticReportTests {

    @Test("Serial redacted by default; hostile names cannot inject Markdown or escapes")
    func redactionAndSanitising() {
        let serial = DeviceInformationDecoder.decode(characteristic: "2A25", bytes: Array("SN123".utf8), redactSerial: true)
        #expect(serial.hasPrefix("REDACTED"))
        let model = DeviceInformationDecoder.decode(characteristic: "2A24", bytes: Array("A1|`x\u{1B}[2J".utf8) + [0x00, 0x41],
                                                    redactSerial: true)
        #expect(model == "A1/'x[2J")
    }

    @Test("Markdown states that no motor command was sent and shows the decision")
    func markdown() {
        let layout = GATTLayoutClassifier.classify(Fixtures.fee7)
        let report = DiagnosticReport(
            generatedAt: Date(timeIntervalSince1970: 0), tool: "test", probeLevel: .statusQuery, listenSeconds: 15,
            advertisement: nil, inventory: Fixtures.fee7, deviceInformation: [:],
            assessment: WalkingPadProtocolDetector.assess(layout, observation: Fixtures.frames),
            observation: Fixtures.frames, observedValues: [], deniedOperations: [], errors: [])
        let markdown = report.markdown()
        #expect(markdown.contains("no motor-control command was sent"))
        #expect(markdown.contains("undetermined"))
        #expect(markdown.contains("| FEE7 | FE02 | write-without-response |"))
    }
}
