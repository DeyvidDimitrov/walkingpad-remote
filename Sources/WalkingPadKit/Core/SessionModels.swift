import Foundation

public enum BluetoothAvailability: String, Sendable, Codable {
    case unknown, resetting, unsupported, unauthorized, poweredOff, poweredOn
}

public enum WalkingPadBLEError: Error, Sendable, Hashable, LocalizedError {
    case bluetoothUnavailable(BluetoothAvailability)
    case deviceNotFound
    case timeout(String)
    case connectionFailed(String)
    case disconnected(String?)
    case busy(String)
    case notConnected
    case deniedByPolicy(String)
    case characteristicNotFound(String)
    case gatt(String)

    public var errorDescription: String? {
        switch self {
        case .bluetoothUnavailable(let availability):
            switch availability {
            case .unauthorized: return "Bluetooth permission denied. Enable it in Settings › Privacy & Security › Bluetooth."
            case .poweredOff: return "Bluetooth is off."
            case .unsupported: return "This device does not support Bluetooth LE."
            default: return "Bluetooth is not ready (\(availability.rawValue))."
            }
        case .deviceNotFound: return "Device not found. Is the treadmill powered on and not connected to another phone or app?"
        case .timeout(let operation): return "Timed out: \(operation)."
        case .connectionFailed(let reason): return "Connection failed: \(reason)"
        case .disconnected(let reason): return "Disconnected\(reason.map { ": \($0)" } ?? ".")"
        case .busy(let operation): return "Another \(operation) is already in progress."
        case .notConnected: return "Not connected."
        case .deniedByPolicy(let reason): return "Blocked by safety policy: \(reason)"
        case .characteristicNotFound(let key): return "Characteristic \(key) not found."
        case .gatt(let reason): return "GATT error: \(reason)"
        }
    }
}

public enum ConnectionPhase: String, Sendable, Codable {
    case disconnected, connecting, discovering, reading, ready, disconnecting
}

public struct DiscoveredDevice: Sendable, Hashable, Identifiable {
    /// CoreBluetooth's per-central random identifier. Not the MAC address, and not stable across phones.
    public let id: UUID
    public let advertisement: AdvertisementSnapshot
    public let lastSeen: Date

    public init(id: UUID, advertisement: AdvertisementSnapshot, lastSeen: Date) {
        self.id = id
        self.advertisement = advertisement
        self.lastSeen = lastSeen
    }
}

/// Result of connecting + discovering + reading. Everything the Go/No-Go needs except the
/// listen window, which keeps updating the `TelemetryObservation`.
public struct ConnectedDeviceInfo: Sendable, Hashable {
    public let deviceID: UUID
    public let inventory: GATTInventory
    public let layout: GATTLayout
    public let deviceInformation: [String: String]

    public init(deviceID: UUID, inventory: GATTInventory, layout: GATTLayout, deviceInformation: [String: String]) {
        self.deviceID = deviceID
        self.inventory = inventory
        self.layout = layout
        self.deviceInformation = deviceInformation
    }
}

public enum SessionUpdate: Sendable {
    case phase(ConnectionPhase)
    case telemetry(TelemetrySnapshot)
    case machineStatus(FTMSMachineStatus)
    case observed(ObservedValue)
    /// `unexpected == true` when we did not ask for it. The belt state becomes `.unknown`,
    /// never "stopped".
    case disconnected(reason: String?, unexpected: Bool)
}

/// The only surface the UI (and CLI) has onto Bluetooth. It exposes intents, never
/// characteristics or raw frames, so nothing above this line can compose a BLE write.
/// `CoreBluetoothDiagnosticsClient` is the real implementation; tests use a mock.
@MainActor
public protocol WalkingPadDiagnosticsClient: AnyObject {
    var availability: BluetoothAvailability { get }
    func prepare(timeout: Duration) async throws
    func startScan(onDevice: @escaping @MainActor (DiscoveredDevice) -> Void) throws
    func stopScan()
    func connect(_ deviceID: UUID, level: ProbePolicy.Level,
                 onUpdate: @escaping @MainActor (SessionUpdate) -> Void) async throws -> ConnectedDeviceInfo
    /// Sends the single allowlisted status query. Throws `.deniedByPolicy` at `.passive` level,
    /// on non-WiLink layouts, or when rate-limited.
    func sendStatusQuery() async throws
    func currentReport(listenSeconds: Int) -> DiagnosticReport?
    func disconnect() async
}
