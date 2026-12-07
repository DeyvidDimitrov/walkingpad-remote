#if canImport(CoreBluetooth)
// `@preconcurrency`: CoreBluetooth predates Sendable annotations. Its callbacks arrive on the
// main queue (we pass `.main`), and every type here is `@MainActor`, so no CB object ever
// crosses an isolation boundary. The import attribute only silences diagnostics for that.
@preconcurrency import CoreBluetooth
import Foundation

/// Owns the single `CBCentralManager` and is its delegate. Scanner and connection manager
/// register routing closures. That keeps one owner for the central, plus separate classes for
/// discovery and per-peripheral GATT work.
@MainActor
public final class WalkingPadBluetoothManager: NSObject {

    public private(set) var availability: BluetoothAvailability = .unknown
    private var central: CBCentralManager?

    // Routing. Set by WalkingPadDeviceScanner / WalkingPadConnectionManager.
    var onDiscover: (@MainActor (CBPeripheral, AdvertisementSnapshot) -> Void)?
    var onConnect: (@MainActor (CBPeripheral) -> Void)?
    var onFailToConnect: (@MainActor (CBPeripheral, (any Error)?) -> Void)?
    var onDisconnect: (@MainActor (CBPeripheral, (any Error)?) -> Void)?
    var onAvailabilityChange: (@MainActor (BluetoothAvailability) -> Void)?

    public override init() {
        super.init()
    }

    /// Lazily creates the central. Creating it is what shows the iOS Bluetooth permission
    /// prompt, so it happens on first use, not at app launch.
    var centralManager: CBCentralManager {
        if let central { return central }
        let created = CBCentralManager(delegate: self, queue: .main,
                                       options: [CBCentralManagerOptionShowPowerAlertKey: true])
        central = created
        return created
    }

    /// Waits until Bluetooth is powered on. Fails fast on `unauthorized`/`unsupported`, and keeps
    /// waiting on `poweredOff` (the user may switch it on) until the timeout.
    public func waitUntilPoweredOn(timeout: Duration = .seconds(10)) async throws {
        _ = centralManager
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while availability != .poweredOn {
            if availability == .unauthorized || availability == .unsupported {
                throw WalkingPadBLEError.bluetoothUnavailable(availability)
            }
            guard clock.now < deadline else { throw WalkingPadBLEError.bluetoothUnavailable(availability) }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    static func availability(from state: CBManagerState) -> BluetoothAvailability {
        switch state {
        case .poweredOn: return .poweredOn
        case .poweredOff: return .poweredOff
        case .unauthorized: return .unauthorized
        case .unsupported: return .unsupported
        case .resetting: return .resetting
        case .unknown: return .unknown
        @unknown default: return .unknown
        }
    }

    static func snapshot(advertisementData: [String: Any], peripheral: CBPeripheral, rssi: NSNumber) -> AdvertisementSnapshot {
        let services = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? [])
            + (advertisementData[CBAdvertisementDataOverflowServiceUUIDsKey] as? [CBUUID] ?? [])
        let manufacturer = (advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data).map { [UInt8]($0) }
        let connectable = (advertisementData[CBAdvertisementDataIsConnectable] as? NSNumber)?.boolValue
        return AdvertisementSnapshot(
            localName: (advertisementData[CBAdvertisementDataLocalNameKey] as? String).map(DeviceInformationDecoder.sanitize),
            peripheralName: peripheral.name.map(DeviceInformationDecoder.sanitize),
            serviceUUIDs: services.map(\.uuidString),
            manufacturerData: manufacturer,
            rssi: rssi.intValue,
            isConnectable: connectable
        )
    }
}

extension WalkingPadBluetoothManager: @preconcurrency CBCentralManagerDelegate {

    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        availability = Self.availability(from: central.state)
        onAvailabilityChange?(availability)
    }

    public func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                               advertisementData: [String: Any], rssi RSSI: NSNumber) {
        // 127 is CoreBluetooth's "RSSI unavailable" sentinel.
        guard RSSI.intValue != 127 else { return }
        onDiscover?(peripheral, Self.snapshot(advertisementData: advertisementData, peripheral: peripheral, rssi: RSSI))
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        onConnect?(peripheral)
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: (any Error)?) {
        onFailToConnect?(peripheral, error)
    }

    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: (any Error)?) {
        onDisconnect?(peripheral, error)
    }
}
#endif
