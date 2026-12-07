import Foundation
import Observation

/// Phase 2 (read-only) view model. It depends only on the `WalkingPadDiagnosticsClient`
/// protocol, so it is unit-tested with a mock and never sees a characteristic or a byte.
///
/// Phase 3 extends this type with START/STOP/speed *intents* that go to a
/// `WalkingPadSafetyController`. There are deliberately no disabled placeholders for them now:
/// a greyed-out STOP button reads as "STOP exists", and here it does not.
@MainActor
@Observable
public final class WalkingPadViewModel {

    public private(set) var availability: BluetoothAvailability = .unknown
    public private(set) var isScanning = false
    public private(set) var devices: [DiscoveredDevice] = []
    public private(set) var phase: ConnectionPhase = .disconnected
    public private(set) var connectedInfo: ConnectedDeviceInfo?
    public private(set) var latestTelemetry: TelemetrySnapshot?
    public private(set) var isLinkLost = false
    public private(set) var lastMachineStatus: FTMSMachineStatus?
    public private(set) var recentValues: [ObservedValue] = []
    public private(set) var report: DiagnosticReport?
    public private(set) var errorMessage: String?
    public private(set) var lastDisconnectWasUnexpected = false

    /// Opt-in to the single allowlisted write (the WiLink status query). Read at connect time,
    /// because the probe level is fixed for a session.
    public var allowStatusQuery = false

    public let staleAfter: Duration
    public static let recentValuesLimit = 50

    private let client: any WalkingPadDiagnosticsClient
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var connectedAt: ContinuousClock.Instant?

    public init(client: any WalkingPadDiagnosticsClient,
                staleAfter: Duration = WalkingPadTelemetryService.defaultStaleAfter) {
        self.client = client
        self.staleAfter = staleAfter
    }

    // MARK: - Derived state

    public func beltState(now: ContinuousClock.Instant) -> BeltState {
        BeltState.current(latest: latestTelemetry, isLinkLost: isLinkLost, now: now, staleAfter: staleAfter)
    }

    public func freshness(now: ContinuousClock.Instant) -> TelemetryFreshness {
        TelemetryFreshness.evaluate(latest: latestTelemetry, isLinkLost: isLinkLost, now: now, staleAfter: staleAfter)
    }

    public var assessment: ControlAssessment? { report?.assessment }
    public var isPolling: Bool { pollTask != nil }

    // MARK: - Intents

    public func startScan() async {
        errorMessage = nil
        do {
            try await client.prepare(timeout: .seconds(10))
            availability = client.availability
            devices = []
            try client.startScan { [weak self] device in self?.upsert(device) }
            isScanning = true
        } catch {
            availability = client.availability
            errorMessage = error.localizedDescription
        }
    }

    public func stopScan() {
        client.stopScan()
        isScanning = false
    }

    public func connect(_ device: DiscoveredDevice) async {
        guard phase == .disconnected else { return }
        stopScan()
        resetConnectionState()
        let level: ProbePolicy.Level = allowStatusQuery ? .statusQuery : .passive
        do {
            let info = try await client.connect(device.id, level: level) { [weak self] update in
                self?.apply(update)
            }
            connectedInfo = info
            connectedAt = ContinuousClock.now
            refreshReport()
            if level == .statusQuery, !info.layout.wilinkChannels.isEmpty {
                startPolling()
            }
        } catch {
            phase = .disconnected
            errorMessage = error.localizedDescription
        }
    }

    public func disconnect() async {
        stopPolling()
        refreshReport()
        await client.disconnect()
    }

    /// Leaving the device screen: disconnect if needed, then forget the session (the last
    /// report stays available until the next connect, for sharing).
    public func endSession() async {
        await disconnect()
        connectedInfo = nil
        latestTelemetry = nil
        recentValues = []
        isLinkLost = false
        lastDisconnectWasUnexpected = false
        connectedAt = nil
    }

    public func refreshReport() {
        let listened = connectedAt.map { Int($0.duration(to: ContinuousClock.now).components.seconds) } ?? 0
        if let fresh = client.currentReport(listenSeconds: listened) {
            report = fresh
        }
    }

    public func dismissError() {
        errorMessage = nil
    }

    // MARK: - Private

    private func upsert(_ device: DiscoveredDevice) {
        if let index = devices.firstIndex(where: { $0.id == device.id }) {
            devices[index] = device
        } else {
            devices.append(device)
        }
        devices.sort { lhs, rhs in
            if lhs.advertisement.looksLikeWalkingPad != rhs.advertisement.looksLikeWalkingPad {
                return lhs.advertisement.looksLikeWalkingPad
            }
            return lhs.advertisement.rssi > rhs.advertisement.rssi
        }
    }

    private func resetConnectionState() {
        errorMessage = nil
        report = nil
        connectedInfo = nil
        latestTelemetry = nil
        lastMachineStatus = nil
        recentValues = []
        isLinkLost = false
        lastDisconnectWasUnexpected = false
        connectedAt = nil
    }

    func apply(_ update: SessionUpdate) {
        switch update {
        case .phase(let newPhase):
            phase = newPhase
        case .telemetry(let snapshot):
            latestTelemetry = snapshot
            isLinkLost = false
        case .machineStatus(let status):
            lastMachineStatus = status
        case .observed(let value):
            recentValues.append(value)
            if recentValues.count > Self.recentValuesLimit {
                recentValues.removeFirst(recentValues.count - Self.recentValuesLimit)
            }
        case .disconnected(let reason, let unexpected):
            stopPolling()
            phase = .disconnected
            isLinkLost = true
            lastDisconnectWasUnexpected = unexpected
            if unexpected {
                errorMessage = "Connection lost\(reason.map { " (\($0))" } ?? ""). The belt state is UNKNOWN. Check the treadmill itself."
            }
            refreshReport()
        }
    }

    /// Status query loop: one stored, cancellable task. It ends on cancel, disconnect or any
    /// policy denial. It never retries a denial.
    private func startPolling() {
        stopPolling()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                do {
                    try await self.client.sendStatusQuery()
                } catch {
                    if !(error is CancellationError) {
                        self.errorMessage = "Status query stopped: \(error.localizedDescription)"
                    }
                    self.pollTask = nil
                    return
                }
                try? await Task.sleep(for: ProbePolicy.minimumStatusQueryInterval)
            }
        }
    }

    private func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }
}
