#if canImport(CoreBluetooth)
@preconcurrency import CoreBluetooth
import Foundation

/// One peripheral's lifecycle and GATT operations. All GATT methods are `internal`: code
/// outside WalkingPadKit (the app, the CLI) cannot reach a read, subscribe or write except
/// through `CoreBluetoothDiagnosticsClient`, which runs every call through `ProbePolicy`.
/// Access control is the enforcement, not a convention.
@MainActor
final class WalkingPadConnectionManager: NSObject {

    enum WriteOutcome: Sendable, Equatable {
        /// Write Command (no ATT response). Nothing confirms the peripheral received it.
        case sentWithoutResponse
        /// Write Request acknowledged by the peripheral's ATT layer. This confirms receipt,
        /// not that the firmware acted on it.
        case acknowledged
    }

    private(set) var phase: ConnectionPhase = .disconnected
    private let bluetooth: WalkingPadBluetoothManager
    private var peripheral: CBPeripheral?
    private var userRequestedDisconnect = false
    private var servicesAwaitingCharacteristics = 0
    private var discoveryErrors: [String] = []

    private let connectOp = PendingOperation<Void>(name: "connect")
    private let discoveryOp = PendingOperation<GATTInventory>(name: "GATT discovery")
    private let disconnectOp = PendingOperation<Void>(name: "disconnect")
    private var readOps: [ServiceCharacteristic: PendingOperation<[UInt8]>] = [:]
    private var subscribeOps: [ServiceCharacteristic: PendingOperation<Void>] = [:]
    private var writeOps: [ServiceCharacteristic: PendingOperation<Void>] = [:]

    var onPhaseChange: (@MainActor (ConnectionPhase) -> Void)?
    var onNotification: (@MainActor (ServiceCharacteristic, [UInt8]) -> Void)?
    var onDisconnect: (@MainActor (_ reason: String?, _ unexpected: Bool) -> Void)?

    init(bluetooth: WalkingPadBluetoothManager) {
        self.bluetooth = bluetooth
        super.init()
    }

    func setPhase(_ newPhase: ConnectionPhase) {
        guard phase != newPhase else { return }
        phase = newPhase
        onPhaseChange?(newPhase)
    }

    // MARK: - Connect / disconnect

    func connect(_ target: CBPeripheral, timeout: Duration) async throws {
        guard phase == .disconnected else { throw WalkingPadBLEError.busy("connect") }
        peripheral = target
        target.delegate = self
        userRequestedDisconnect = false
        let targetID = target.identifier

        bluetooth.onConnect = { [weak self] connected in
            guard connected.identifier == targetID else { return }
            self?.connectOp.resolve(.success(()))
        }
        bluetooth.onFailToConnect = { [weak self] failed, error in
            guard failed.identifier == targetID else { return }
            self?.connectOp.resolve(.failure(WalkingPadBLEError.connectionFailed(error?.localizedDescription ?? "unknown reason")))
        }
        bluetooth.onDisconnect = { [weak self] disconnected, error in
            guard disconnected.identifier == targetID else { return }
            self?.handleDisconnect(error: error)
        }

        setPhase(.connecting)
        do {
            try await connectOp.run(timeout: timeout) {
                bluetooth.centralManager.connect(target, options: nil)
            }
        } catch {
            // CoreBluetooth retries a pending connect forever unless it is cancelled explicitly.
            bluetooth.centralManager.cancelPeripheralConnection(target)
            resetAfterDisconnect()
            throw error
        }
    }

    /// Requested disconnect. Waits for the callback (bounded) and cleans up locally even if
    /// the callback never comes.
    func disconnect(timeout: Duration = .seconds(3)) async {
        guard let peripheral else { return }
        userRequestedDisconnect = true
        setPhase(.disconnecting)
        _ = try? await disconnectOp.run(timeout: timeout) {
            bluetooth.centralManager.cancelPeripheralConnection(peripheral)
        }
        if self.peripheral != nil {
            resetAfterDisconnect()
            onDisconnect?("local cleanup after disconnect timeout", false)
        }
    }

    private func handleDisconnect(error: (any Error)?) {
        let unexpected = !userRequestedDisconnect
        let reason = error?.localizedDescription
        let failure = WalkingPadBLEError.disconnected(reason)
        // Fail everything that is waiting: an awaited read must not hang because the link died.
        connectOp.resolve(.failure(failure))
        discoveryOp.resolve(.failure(failure))
        readOps.values.forEach { $0.resolve(.failure(failure)) }
        subscribeOps.values.forEach { $0.resolve(.failure(failure)) }
        writeOps.values.forEach { $0.resolve(.failure(failure)) }
        disconnectOp.resolve(.success(()))
        resetAfterDisconnect()
        onDisconnect?(reason, unexpected)
    }

    private func resetAfterDisconnect() {
        peripheral?.delegate = nil
        peripheral = nil
        readOps.removeAll()
        subscribeOps.removeAll()
        writeOps.removeAll()
        servicesAwaitingCharacteristics = 0
        bluetooth.onConnect = nil
        bluetooth.onFailToConnect = nil
        bluetooth.onDisconnect = nil
        setPhase(.disconnected)
    }

    // MARK: - GATT

    func discoverInventory(timeout: Duration) async throws -> GATTInventory {
        guard let peripheral, phase == .connecting || phase == .discovering else { throw WalkingPadBLEError.notConnected }
        setPhase(.discovering)
        discoveryErrors = []
        return try await discoveryOp.run(timeout: timeout) {
            peripheral.discoverServices(nil)
        }
    }

    func read(_ key: ServiceCharacteristic, timeout: Duration) async throws -> [UInt8] {
        guard let peripheral else { throw WalkingPadBLEError.notConnected }
        guard let characteristic = cbCharacteristic(key) else { throw WalkingPadBLEError.characteristicNotFound(key.description) }
        let op = readOps[key] ?? PendingOperation<[UInt8]>(name: "read \(key)")
        readOps[key] = op
        return try await op.run(timeout: timeout) {
            peripheral.readValue(for: characteristic)
        }
    }

    func subscribe(_ key: ServiceCharacteristic, timeout: Duration) async throws {
        guard let peripheral else { throw WalkingPadBLEError.notConnected }
        guard let characteristic = cbCharacteristic(key) else { throw WalkingPadBLEError.characteristicNotFound(key.description) }
        let op = subscribeOps[key] ?? PendingOperation<Void>(name: "subscribe \(key)")
        subscribeOps[key] = op
        try await op.run(timeout: timeout) {
            peripheral.setNotifyValue(true, for: characteristic)
        }
    }

    /// Prefers Write Command (without response) when offered. The early WPA1F rejects Write
    /// Requests with ATT error 0x80 (hass-walkingpad PR #27).
    func write(_ key: ServiceCharacteristic, bytes: [UInt8], timeout: Duration) async throws -> WriteOutcome {
        guard let peripheral else { throw WalkingPadBLEError.notConnected }
        guard let characteristic = cbCharacteristic(key) else { throw WalkingPadBLEError.characteristicNotFound(key.description) }

        if characteristic.properties.contains(.writeWithoutResponse) {
            guard peripheral.canSendWriteWithoutResponse else {
                throw WalkingPadBLEError.busy("write without response (link flow control)")
            }
            peripheral.writeValue(Data(bytes), for: characteristic, type: .withoutResponse)
            return .sentWithoutResponse
        }
        guard characteristic.properties.contains(.write) else {
            throw WalkingPadBLEError.gatt("\(key) is not writable")
        }
        let op = writeOps[key] ?? PendingOperation<Void>(name: "write \(key)")
        writeOps[key] = op
        try await op.run(timeout: timeout) {
            peripheral.writeValue(Data(bytes), for: characteristic, type: .withResponse)
        }
        return .acknowledged
    }

    // MARK: - Helpers

    private func cbCharacteristic(_ key: ServiceCharacteristic) -> CBCharacteristic? {
        peripheral?.services?
            .first { BLEUUID.normalize($0.uuid.uuidString) == key.service }?
            .characteristics?
            .first { BLEUUID.normalize($0.uuid.uuidString) == key.characteristic }
    }

    private func key(for characteristic: CBCharacteristic) -> ServiceCharacteristic? {
        guard let service = characteristic.service else { return nil }
        return ServiceCharacteristic(service.uuid.uuidString, characteristic.uuid.uuidString)
    }

    private func buildInventory() -> GATTInventory {
        let services = (peripheral?.services ?? []).map { service in
            ServiceInfo(
                uuid: service.uuid.uuidString,
                isPrimary: service.isPrimary,
                characteristics: (service.characteristics ?? []).map {
                    CharacteristicInfo(uuid: $0.uuid.uuidString,
                                       properties: CharacteristicProperties(rawValue: $0.properties.rawValue))
                }
            )
        }
        return GATTInventory(services: services)
    }
}

extension WalkingPadConnectionManager: @preconcurrency CBPeripheralDelegate {

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: (any Error)?) {
        if let error {
            discoveryOp.resolve(.failure(WalkingPadBLEError.gatt("service discovery: \(error.localizedDescription)")))
            return
        }
        let services = peripheral.services ?? []
        guard !services.isEmpty else {
            discoveryOp.resolve(.success(GATTInventory(services: [])))
            return
        }
        servicesAwaitingCharacteristics = services.count
        for service in services {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: (any Error)?) {
        if let error {
            // Keep going: one failing service must not hide the rest of the table.
            discoveryErrors.append("\(service.uuid.uuidString): \(error.localizedDescription)")
        }
        servicesAwaitingCharacteristics -= 1
        if servicesAwaitingCharacteristics == 0 {
            discoveryOp.resolve(.success(buildInventory()))
        }
    }

    /// CoreBluetooth uses this one callback for both read responses and notifications. A pending
    /// read on the characteristic claims the value. Anything else is a notification. Only plain
    /// readable characteristics (DIS, FTMS feature/range) are ever read, so the two do not overlap.
    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: (any Error)?) {
        guard let key = key(for: characteristic) else { return }
        if let op = readOps[key], op.isPending {
            if let error {
                op.resolve(.failure(WalkingPadBLEError.gatt("read \(key): \(error.localizedDescription)")))
            } else {
                op.resolve(.success([UInt8](characteristic.value ?? Data())))
            }
            return
        }
        guard error == nil, let value = characteristic.value else { return }
        onNotification?(key, [UInt8](value))
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: (any Error)?) {
        guard let key = key(for: characteristic), let op = subscribeOps[key] else { return }
        if let error {
            op.resolve(.failure(WalkingPadBLEError.gatt("subscribe \(key): \(error.localizedDescription)")))
        } else {
            op.resolve(.success(()))
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: (any Error)?) {
        guard let key = key(for: characteristic), let op = writeOps[key] else { return }
        if let error {
            op.resolve(.failure(WalkingPadBLEError.gatt("write \(key): \(error.localizedDescription)")))
        } else {
            op.resolve(.success(()))
        }
    }
}
#endif
