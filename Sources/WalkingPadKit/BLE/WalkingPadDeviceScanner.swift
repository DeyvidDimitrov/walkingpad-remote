#if canImport(CoreBluetooth)
@preconcurrency import CoreBluetooth
import Foundation

/// Discovery only. Scans with no service filter, because the early WPA1F does not necessarily
/// advertise FEE7 (classification happens after connecting, from the real GATT table).
@MainActor
public final class WalkingPadDeviceScanner {

    private let bluetooth: WalkingPadBluetoothManager
    private var peripherals: [UUID: CBPeripheral] = [:]
    public private(set) var devices: [UUID: DiscoveredDevice] = [:]
    public private(set) var isScanning = false

    public init(bluetooth: WalkingPadBluetoothManager) {
        self.bluetooth = bluetooth
    }

    /// Starts scanning; `onDevice` is called for each new or updated device.
    public func start(onDevice: @escaping @MainActor (DiscoveredDevice) -> Void) throws {
        guard bluetooth.availability == .poweredOn else {
            throw WalkingPadBLEError.bluetoothUnavailable(bluetooth.availability)
        }
        bluetooth.onDiscover = { [weak self] peripheral, advertisement in
            guard let self else { return }
            self.peripherals[peripheral.identifier] = peripheral
            let device = DiscoveredDevice(id: peripheral.identifier, advertisement: advertisement, lastSeen: Date())
            self.devices[peripheral.identifier] = device
            onDevice(device)
        }
        bluetooth.centralManager.scanForPeripherals(withServices: nil,
                                                    options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        isScanning = true
    }

    public func stop() {
        guard isScanning else { return }
        bluetooth.centralManager.stopScan()
        bluetooth.onDiscover = nil
        isScanning = false
    }

    /// The `CBPeripheral` must be retained by us between discovery and connect, or CoreBluetooth
    /// cancels the pending connection when it is deallocated. A classic silent failure.
    func peripheral(for id: UUID) -> CBPeripheral? {
        if let known = peripherals[id] { return known }
        // Also works for devices remembered by the system from an earlier session.
        return bluetooth.centralManager.retrievePeripherals(withIdentifiers: [id]).first
    }

    /// Scans until a device matching `query` (identifier, or case-insensitive name substring)
    /// shows up. Used by the CLI.
    public func find(_ query: String, timeout: Duration) async throws -> DiscoveredDevice {
        let wantedID = UUID(uuidString: query)
        let needle = query.lowercased()
        func match() -> DiscoveredDevice? {
            devices.values.first { $0.id == wantedID || $0.advertisement.displayName.lowercased().contains(needle) }
        }
        // Polling our own `devices` map avoids mutating a captured local from a @MainActor
        // (and therefore implicitly @Sendable in Swift 6) closure.
        try start { _ in }
        defer { stop() }
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while clock.now < deadline {
            if let device = match() { return device }
            try await Task.sleep(for: .milliseconds(100))
        }
        guard let device = match() else { throw WalkingPadBLEError.deviceNotFound }
        return device
    }
}
#endif
