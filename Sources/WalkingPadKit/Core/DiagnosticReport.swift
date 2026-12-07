import Foundation

/// Turns allowlisted read values into human-readable strings for the report.
public enum DeviceInformationDecoder {

    public static func label(for characteristic: String) -> String {
        switch BLEUUID.normalize(characteristic) {
        case BLEIdentifiers.deviceName: return "Device name"
        case BLEIdentifiers.appearance: return "Appearance"
        case BLEIdentifiers.systemID: return "System ID"
        case BLEIdentifiers.modelNumber: return "Model number"
        case BLEIdentifiers.serialNumber: return "Serial number"
        case BLEIdentifiers.firmwareRevision: return "Firmware revision"
        case BLEIdentifiers.hardwareRevision: return "Hardware revision"
        case BLEIdentifiers.softwareRevision: return "Software revision"
        case BLEIdentifiers.manufacturerName: return "Manufacturer"
        case BLEIdentifiers.pnpID: return "PnP ID"
        case BLEIdentifiers.batteryLevel: return "Battery level"
        case BLEIdentifiers.ftmsFeature: return "FTMS feature"
        case BLEIdentifiers.ftmsSupportedSpeedRange: return "FTMS supported speed range"
        case BLEIdentifiers.ftmsSupportedInclinationRange: return "FTMS supported inclination range"
        default: return characteristic
        }
    }

    public static func decode(characteristic: String, bytes: [UInt8], redactSerial: Bool) -> String {
        let uuid = BLEUUID.normalize(characteristic)
        switch uuid {
        case BLEIdentifiers.serialNumber where redactSerial:
            return "REDACTED (\(bytes.count) bytes; pass --include-serial to show)"
        case BLEIdentifiers.deviceName, BLEIdentifiers.modelNumber, BLEIdentifiers.serialNumber,
             BLEIdentifiers.firmwareRevision, BLEIdentifiers.hardwareRevision, BLEIdentifiers.softwareRevision,
             BLEIdentifiers.manufacturerName:
            return printableString(bytes) ?? "hex \(Hex.string(bytes))"
        case BLEIdentifiers.appearance:
            var reader = ByteReader(bytes)
            return reader.uint16LE().map { String(format: "0x%04X", Int($0)) } ?? "hex \(Hex.string(bytes))"
        case BLEIdentifiers.pnpID:
            var reader = ByteReader(bytes)
            guard let source = reader.uint8(), let vendor = reader.uint16LE(),
                  let product = reader.uint16LE(), let version = reader.uint16LE() else {
                return "hex \(Hex.string(bytes))"
            }
            return String(format: "source %d, vendor 0x%04X, product 0x%04X, version 0x%04X",
                          Int(source), Int(vendor), Int(product), Int(version))
        case BLEIdentifiers.batteryLevel:
            return bytes.first.map { "\($0)%" } ?? "empty"
        case BLEIdentifiers.ftmsSupportedSpeedRange:
            guard let range = FTMSSpeedRange.parse(bytes) else { return "malformed: \(Hex.string(bytes))" }
            return String(format: "%.2f–%.2f km/h, step %.2f",
                          Double(range.minimumHundredthsKmh) / 100, Double(range.maximumHundredthsKmh) / 100,
                          Double(range.incrementHundredthsKmh) / 100)
        case BLEIdentifiers.ftmsFeature:
            guard let feature = FTMSFeature.parse(bytes) else { return "malformed: \(Hex.string(bytes))" }
            let flags = String(format: "machine 0x%08X, target 0x%08X", feature.machineFeatures, feature.targetSettingFeatures)
            return "\(flags) (speed target supported: \(feature.supportsSpeedTarget ? "yes" : "no"))"
        default:
            return "hex \(Hex.string(bytes))"
        }
    }

    /// UTF-8 with control characters stripped, so a hostile name cannot inject terminal escapes
    /// or Markdown structure into the report.
    static func printableString(_ bytes: [UInt8]) -> String? {
        let trimmed = bytes.prefix { $0 != 0 }
        guard let text = String(bytes: trimmed, encoding: .utf8) else { return nil }
        return sanitize(text)
    }

    public static func sanitize(_ text: String) -> String {
        String(text.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.map(Character.init))
            .replacingOccurrences(of: "|", with: "/")
            .replacingOccurrences(of: "`", with: "'")
    }
}

/// A notification as observed during the listen window.
public struct ObservedValue: Sendable, Hashable, Codable {
    public let millisecondsSinceConnect: Int
    public let service: String
    public let characteristic: String
    public let hex: String
    public let decoded: String
}

/// The artefact the owner sends back to decide Go/No-Go. Codable JSON plus Markdown.
/// Redacts the serial number by default. The peripheral identifier is a per-phone random UUID
/// assigned by iOS/macOS, not the Bluetooth address.
public struct DiagnosticReport: Sendable, Codable {
    public var generatedAt: Date
    public var tool: String
    public var probeLevel: ProbePolicy.Level
    public var listenSeconds: Int
    public var advertisement: AdvertisementSnapshot?
    public var inventory: GATTInventory
    public var deviceInformation: [String: String]
    public var assessment: ControlAssessment
    public var observation: TelemetryObservation
    public var observedValues: [ObservedValue]
    public var deniedOperations: [String]
    public var errors: [String]

    public init(generatedAt: Date, tool: String, probeLevel: ProbePolicy.Level, listenSeconds: Int,
                advertisement: AdvertisementSnapshot?, inventory: GATTInventory, deviceInformation: [String: String],
                assessment: ControlAssessment, observation: TelemetryObservation, observedValues: [ObservedValue],
                deniedOperations: [String], errors: [String]) {
        self.generatedAt = generatedAt
        self.tool = tool
        self.probeLevel = probeLevel
        self.listenSeconds = listenSeconds
        self.advertisement = advertisement
        self.inventory = inventory
        self.deviceInformation = deviceInformation
        self.assessment = assessment
        self.observation = observation
        self.observedValues = observedValues
        self.deniedOperations = deniedOperations
        self.errors = errors
    }

    public func jsonData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    public func markdown(maxObservedValues: Int = 40) -> String {
        var md: [String] = []
        md.append("# WalkingPad diagnostic report")
        md.append("")
        md.append("- Generated: \(ISO8601DateFormatter().string(from: generatedAt))")
        md.append("- Tool: \(tool)")
        md.append("- Probe level: `\(probeLevel.rawValue)` (no motor-control command was sent)")
        md.append("- Listen window: \(listenSeconds) s")
        md.append("")
        md.append("## Assessment: **\(assessment.decision.rawValue)**")
        md.append("")
        md.append("- Protocol: \(assessment.protocolInUse?.rawValue ?? "none")")
        md.append(contentsOf: assessment.rationale.map { "- \($0)" })
        if !assessment.warnings.isEmpty {
            md.append("")
            md.append("Warnings:")
            md.append(contentsOf: assessment.warnings.map { "- ⚠️ \($0)" })
        }
        md.append("")
        md.append("## Telemetry observed")
        md.append("")
        md.append("- Valid status frames: \(observation.validStatusFrames)")
        md.append("- Rejected frames: \(observation.rejectedStatusFrames)")
        md.append("- Status queries sent: \(observation.statusQueriesSent)")
        if let ad = advertisement {
            md.append("")
            md.append("## Advertisement")
            md.append("")
            md.append("- Name: \(DeviceInformationDecoder.sanitize(ad.displayName))")
            md.append("- Advertised services: \(ad.serviceUUIDs.isEmpty ? "none" : ad.serviceUUIDs.joined(separator: ", "))")
            md.append("- Manufacturer data: \(ad.manufacturerData.map { Hex.string($0) } ?? "none")")
            md.append("- RSSI: \(ad.rssi) dBm")
        }
        md.append("")
        md.append("## Device information")
        md.append("")
        if deviceInformation.isEmpty {
            md.append("_None readable._")
        } else {
            md.append("| Field | Value |")
            md.append("|---|---|")
            for key in deviceInformation.keys.sorted() {
                md.append("| \(key) | \(deviceInformation[key] ?? "") |")
            }
        }
        md.append("")
        md.append("## GATT inventory")
        md.append("")
        md.append("| Service | Characteristic | Properties |")
        md.append("|---|---|---|")
        for service in inventory.services {
            if service.characteristics.isEmpty {
                md.append("| \(service.uuid) | - | - |")
            }
            for characteristic in service.characteristics {
                md.append("| \(service.uuid) | \(characteristic.uuid) | \(characteristic.properties.labels.joined(separator: ", ")) |")
            }
        }
        if !observedValues.isEmpty {
            md.append("")
            md.append("## Notifications (first \(min(maxObservedValues, observedValues.count)) of \(observedValues.count))")
            md.append("")
            md.append("| t (ms) | Characteristic | Hex | Decoded |")
            md.append("|---|---|---|---|")
            for value in observedValues.prefix(maxObservedValues) {
                md.append("| \(value.millisecondsSinceConnect) | \(value.service)/\(value.characteristic) | `\(value.hex)` | \(value.decoded) |")
            }
        }
        if !deniedOperations.isEmpty {
            md.append("")
            md.append("## Operations denied by ProbePolicy")
            md.append("")
            md.append(contentsOf: deniedOperations.map { "- \($0)" })
        }
        if !errors.isEmpty {
            md.append("")
            md.append("## Errors")
            md.append("")
            md.append(contentsOf: errors.map { "- \($0)" })
        }
        md.append("")
        return md.joined(separator: "\n")
    }
}

extension TelemetrySnapshot {
    /// One-line summary for reports and the CLI. Absent fields are printed as "-".
    public var summary: String {
        func show<T>(_ value: T?, _ format: (T) -> String) -> String { value.map(format) ?? "-" }
        let belt: String
        switch beltState {
        case .idle: belt = "idle"
        case .running: belt = "running"
        case .unverified(let raw): belt = "unverified(\(raw))"
        case .unknown: belt = "unknown"
        }
        return [
            "belt \(belt)\(beltStateIsInferred ? " (inferred)" : "")",
            "speed \(show(speedKmh) { String(format: "%.1f km/h", $0) })",
            "dist \(show(distanceMeters) { "\($0) m" })",
            "time \(show(elapsedSeconds) { "\($0) s" })",
            "steps \(show(steps) { "\($0)" })",
            "kcal \(show(caloriesKcal) { "\($0)" })",
            "mode \(show(mode) { "\($0)" })",
        ].joined(separator: ", ")
    }
}
