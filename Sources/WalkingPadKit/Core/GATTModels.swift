import Foundation

/// Mirrors `CBCharacteristicProperties` bit-for-bit so the BLE layer can convert with
/// `CharacteristicProperties(rawValue: cbProperties.rawValue)` and `Core` stays CoreBluetooth-free.
public struct CharacteristicProperties: OptionSet, Sendable, Hashable, Codable {
    public let rawValue: UInt

    public init(rawValue: UInt) {
        self.rawValue = rawValue
    }

    public static let broadcast = CharacteristicProperties(rawValue: 0x001)
    public static let read = CharacteristicProperties(rawValue: 0x002)
    public static let writeWithoutResponse = CharacteristicProperties(rawValue: 0x004)
    public static let write = CharacteristicProperties(rawValue: 0x008)
    public static let notify = CharacteristicProperties(rawValue: 0x010)
    public static let indicate = CharacteristicProperties(rawValue: 0x020)
    public static let authenticatedSignedWrites = CharacteristicProperties(rawValue: 0x040)
    public static let extendedProperties = CharacteristicProperties(rawValue: 0x080)
    public static let notifyEncryptionRequired = CharacteristicProperties(rawValue: 0x100)
    public static let indicateEncryptionRequired = CharacteristicProperties(rawValue: 0x200)

    public var isWritable: Bool {
        !isDisjoint(with: [.write, .writeWithoutResponse, .authenticatedSignedWrites])
    }

    public var canSubscribe: Bool {
        !isDisjoint(with: [.notify, .indicate])
    }

    /// Short labels for reports, in a fixed order.
    public var labels: [String] {
        let table: [(CharacteristicProperties, String)] = [
            (.broadcast, "broadcast"), (.read, "read"), (.writeWithoutResponse, "write-without-response"),
            (.write, "write"), (.notify, "notify"), (.indicate, "indicate"),
            (.authenticatedSignedWrites, "signed-write"), (.extendedProperties, "extended"),
            (.notifyEncryptionRequired, "notify-encrypted"), (.indicateEncryptionRequired, "indicate-encrypted"),
        ]
        return table.filter { contains($0.0) }.map(\.1)
    }
}

public struct CharacteristicInfo: Sendable, Hashable, Codable {
    /// Normalised with `BLEUUID.normalize`.
    public let uuid: String
    public let properties: CharacteristicProperties

    public init(uuid: String, properties: CharacteristicProperties) {
        self.uuid = BLEUUID.normalize(uuid)
        self.properties = properties
    }
}

public struct ServiceInfo: Sendable, Hashable, Codable {
    public let uuid: String
    public let isPrimary: Bool
    public let characteristics: [CharacteristicInfo]

    public init(uuid: String, isPrimary: Bool, characteristics: [CharacteristicInfo]) {
        self.uuid = BLEUUID.normalize(uuid)
        self.isPrimary = isPrimary
        self.characteristics = characteristics
    }

    public func characteristic(_ uuid: String) -> CharacteristicInfo? {
        let key = BLEUUID.normalize(uuid)
        return characteristics.first { $0.uuid == key }
    }
}

/// Everything discovered on one peripheral. Built by the BLE layer, consumed by the pure
/// classifier, so classification is testable without hardware.
public struct GATTInventory: Sendable, Hashable, Codable {
    public let services: [ServiceInfo]

    public init(services: [ServiceInfo]) {
        self.services = services
    }

    public func service(_ uuid: String) -> ServiceInfo? {
        let key = BLEUUID.normalize(uuid)
        return services.first { $0.uuid == key }
    }

    /// Characteristic lookup scoped to a service: the same 16-bit UUID (FE01/FE02) appears
    /// under different services on different revisions, so an unscoped lookup is ambiguous.
    public func characteristic(_ uuid: String, in serviceUUID: String) -> CharacteristicInfo? {
        service(serviceUUID)?.characteristic(uuid)
    }

    /// The service that owns a characteristic, when the characteristic UUID is unique.
    public func owningServices(of characteristicUUID: String) -> [String] {
        let key = BLEUUID.normalize(characteristicUUID)
        return services.filter { $0.characteristic(key) != nil }.map(\.uuid)
    }
}

/// One advertisement as seen during scanning.
public struct AdvertisementSnapshot: Sendable, Hashable, Codable {
    public let localName: String?
    public let peripheralName: String?
    public let serviceUUIDs: [String]
    public let manufacturerData: [UInt8]?
    public let rssi: Int
    public let isConnectable: Bool?

    public init(localName: String?, peripheralName: String?, serviceUUIDs: [String],
                manufacturerData: [UInt8]?, rssi: Int, isConnectable: Bool?) {
        self.localName = localName
        self.peripheralName = peripheralName
        self.serviceUUIDs = serviceUUIDs.map(BLEUUID.normalize)
        self.manufacturerData = manufacturerData
        self.rssi = rssi
        self.isConnectable = isConnectable
    }

    public var displayName: String {
        localName ?? peripheralName ?? "(unnamed)"
    }

    /// Heuristic used only to sort and highlight scan results, never to unlock behaviour.
    /// (walkingpad-controller derives capabilities from the name; see SECURITY_AUDIT.md B-10.)
    public var looksLikeWalkingPad: Bool {
        let name = displayName.lowercased()
        let nameHint = ["walkingpad", "kingsmith", "ks-", "wpa"].contains { name.contains($0) }
        let serviceHint = !Set(serviceUUIDs).isDisjoint(with: [
            BLEIdentifiers.wilinkService, BLEIdentifiers.wilinkEarlyA1Service, BLEIdentifiers.ftmsService,
        ])
        return nameHint || serviceHint
    }
}
