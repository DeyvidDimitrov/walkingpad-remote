import Foundation

/// What is structurally present on the peripheral. It says nothing about whether it *works*:
/// that is `WalkingPadProtocolDetector`'s job, which also weighs observed telemetry.
public struct GATTLayout: Sendable, Hashable, Codable {

    public enum WiLinkVariant: String, Sendable, Codable {
        /// Service 0xFE00 - the layout ph4-walkingpad controls on A1/R1/C2 units.
        case standardFE00
        /// Service 0xFEE7 - early WPA1F. Rejects Write Requests, fragments indications.
        case earlyA1FEE7
    }

    public struct WiLinkChannel: Sendable, Hashable, Codable {
        public let variant: WiLinkVariant
        public let serviceUUID: String
        public let status: CharacteristicInfo?
        public let command: CharacteristicInfo?

        public var statusIsSubscribable: Bool { status?.properties.canSubscribe ?? false }
        public var commandIsWritable: Bool { command?.properties.isWritable ?? false }
    }

    public struct FTMSChannel: Sendable, Hashable, Codable {
        public let feature: CharacteristicInfo?
        public let treadmillData: CharacteristicInfo?
        public let trainingStatus: CharacteristicInfo?
        public let supportedSpeedRange: CharacteristicInfo?
        public let controlPoint: CharacteristicInfo?
        public let machineStatus: CharacteristicInfo?

        /// The spec requires Write + Indicate on the Control Point; indications carry the
        /// result code, which is what makes FTMS commands confirmable.
        public var controlPointIsUsable: Bool {
            guard let props = controlPoint?.properties else { return false }
            return props.contains(.write) && props.contains(.indicate)
        }
    }

    public let wilinkChannels: [WiLinkChannel]
    public let ftms: FTMSChannel?
    public let hasKingSmithSupplement: Bool
    public let hasVendorPreamble: Bool
    public let hasOTA: Bool
    /// Writable characteristics this project does not recognise, as "SERVICE/CHAR".
    /// Listed for the report only. Nothing in this project ever writes to them.
    public let unknownWritableCharacteristics: [String]

    public var wilinkStandard: WiLinkChannel? { wilinkChannels.first { $0.variant == .standardFE00 } }
    public var wilinkEarlyA1: WiLinkChannel? { wilinkChannels.first { $0.variant == .earlyA1FEE7 } }
}

/// Pure function from inventory to layout. Deterministic and hardware-free, so every branch
/// is unit-tested with synthetic inventories (`GATTLayoutClassifierTests`).
public enum GATTLayoutClassifier {

    public static func classify(_ inventory: GATTInventory) -> GATTLayout {
        let wilink: [GATTLayout.WiLinkChannel] = [
            (BLEIdentifiers.wilinkService, GATTLayout.WiLinkVariant.standardFE00),
            (BLEIdentifiers.wilinkEarlyA1Service, GATTLayout.WiLinkVariant.earlyA1FEE7),
        ].compactMap { candidate in
            let (serviceUUID, variant) = candidate
            guard let service = inventory.service(serviceUUID) else { return nil }
            return GATTLayout.WiLinkChannel(
                variant: variant,
                serviceUUID: service.uuid,
                status: service.characteristic(BLEIdentifiers.wilinkStatus),
                command: service.characteristic(BLEIdentifiers.wilinkCommand)
            )
        }

        let ftms = inventory.service(BLEIdentifiers.ftmsService).map { service in
            GATTLayout.FTMSChannel(
                feature: service.characteristic(BLEIdentifiers.ftmsFeature),
                treadmillData: service.characteristic(BLEIdentifiers.ftmsTreadmillData),
                trainingStatus: service.characteristic(BLEIdentifiers.ftmsTrainingStatus),
                supportedSpeedRange: service.characteristic(BLEIdentifiers.ftmsSupportedSpeedRange),
                controlPoint: service.characteristic(BLEIdentifiers.ftmsControlPoint),
                machineStatus: service.characteristic(BLEIdentifiers.ftmsMachineStatus)
            )
        }

        let allCharacteristicUUIDs = Set(inventory.services.flatMap { $0.characteristics.map(\.uuid) })
        let hasOTA = !allCharacteristicUUIDs.isDisjoint(with: BLEIdentifiers.otaIdentifiers)
            || inventory.services.contains { $0.uuid.hasPrefix("32E2314C-") }

        return GATTLayout(
            wilinkChannels: wilink,
            ftms: ftms,
            hasKingSmithSupplement: inventory.service(BLEIdentifiers.ksSupplementService) != nil,
            hasVendorPreamble: allCharacteristicUUIDs.contains(BLEIdentifiers.ksVendorPreamble)
                || inventory.service(BLEIdentifiers.ksVendorPreamble) != nil,
            hasOTA: hasOTA,
            unknownWritableCharacteristics: unknownWritables(in: inventory)
        )
    }

    /// Writable characteristics we know the purpose of (whether or not we would ever write them).
    private static func isKnownWritable(service: String, characteristic: String) -> Bool {
        switch (service, characteristic) {
        case (BLEIdentifiers.wilinkService, BLEIdentifiers.wilinkCommand),
             (BLEIdentifiers.wilinkEarlyA1Service, BLEIdentifiers.wilinkCommand),
             (BLEIdentifiers.ftmsService, BLEIdentifiers.ftmsControlPoint):
            return true
        default:
            let vendor: Set<String> = [
                BLEIdentifiers.ksSupplementWrite, BLEIdentifiers.ksSupplementWriteV6,
                BLEIdentifiers.ksVendorPreamble, BLEIdentifiers.otaWrite,
            ]
            return vendor.contains(characteristic)
        }
    }

    private static func unknownWritables(in inventory: GATTInventory) -> [String] {
        inventory.services.flatMap { service in
            service.characteristics
                .filter { $0.properties.isWritable && !isKnownWritable(service: service.uuid, characteristic: $0.uuid) }
                .map { "\(service.uuid)/\($0.uuid)" }
        }
    }
}
