import Foundation

/// GATT identifiers seen on KingSmith WalkingPad hardware revisions.
///
/// Kept as normalised strings instead of `CBUUID` so that `Core` has no CoreBluetooth
/// dependency and can be unit-tested anywhere. Evidence for every entry is in
/// HARDWARE_COMPATIBILITY.md §2 (assumption log).
public enum BLEIdentifiers {

    // MARK: - WiLink / "F7" legacy protocol

    /// Standard WiLink service (A1/R1/C2 revisions documented by ph4-walkingpad).
    public static let wilinkService = "FE00"
    /// Early A1 (WPA1F, 2019) layout. 0xFEE7 is SIG-assigned to Tencent (WeChat); KingSmith
    /// reused it. Evidence: walkingpad-controller `a1.py`, hass-walkingpad PR #27 (one unit).
    public static let wilinkEarlyA1Service = "FEE7"
    /// Status frames (notify on FE00 layouts, indicate on the early A1 layout).
    public static let wilinkStatus = "FE01"
    /// Command channel. Writing anything other than the status query is motor control.
    public static let wilinkCommand = "FE02"

    // MARK: - Bluetooth SIG Fitness Machine Service (FTMS)

    public static let ftmsService = "1826"
    public static let ftmsFeature = "2ACC"
    public static let ftmsTreadmillData = "2ACD"
    public static let ftmsTrainingStatus = "2AD3"
    public static let ftmsSupportedSpeedRange = "2AD4"
    public static let ftmsSupportedInclinationRange = "2AD5"
    public static let ftmsControlPoint = "2AD9"
    public static let ftmsMachineStatus = "2ADA"

    // MARK: - Generic Access / Device Information / Battery

    public static let deviceName = "2A00"
    public static let appearance = "2A01"
    public static let systemID = "2A23"
    public static let modelNumber = "2A24"
    public static let serialNumber = "2A25"
    public static let firmwareRevision = "2A26"
    public static let hardwareRevision = "2A27"
    public static let softwareRevision = "2A28"
    public static let manufacturerName = "2A29"
    public static let pnpID = "2A50"
    public static let batteryLevel = "2A19"

    // MARK: - KingSmith vendor services (observed, NEVER written by this project)

    public static let ksSupplementService = "24E2521C-F63B-48ED-85BE-C5330A00FDF7"
    public static let ksSupplementNotify = "24E2521C-F63B-48ED-85BE-C5330B00FDF7"
    public static let ksSupplementWrite = "24E2521C-F63B-48ED-85BE-C5330D00FDF7"
    public static let ksSupplementNotifyV6 = "24E2521C-F63B-48ED-85BE-C5330E00FDF7"
    public static let ksSupplementWriteV6 = "24E2521C-F63B-48ED-85BE-C5330F00FDF7"
    public static let ksVendorPreamble = "D18D2C10-C44C-11E8-A355-529269FB1459"
    /// Firmware update (OTA) characteristics. Hard-blocked for every operation except
    /// being listed in the inventory. A stray write here could brick the controller.
    public static let otaNotify = "32E2314C-0000-0000-0000-00000000FDF1"
    public static let otaWrite = "32E2314C-0000-0000-0000-00000000FDF2"

    /// Every identifier whose service or characteristic belongs to the OTA path.
    public static let otaIdentifiers: Set<String> = [otaNotify, otaWrite]
}

/// UUID normalisation shared by the classifier, the policy and the BLE layer.
public enum BLEUUID {

    private static let sigBaseSuffix = "-0000-1000-8000-00805F9B34FB"

    /// Uppercases the UUID and shortens Bluetooth-SIG base UUIDs to their 16-bit form,
    /// so "0000fe00-0000-1000-8000-00805f9b34fb", "fe00" and "FE00" compare equal.
    ///
    /// Example: `BLEUUID.normalize("0000fee7-0000-1000-8000-00805f9b34fb") == "FEE7"`.
    public static func normalize(_ uuid: String) -> String {
        let upper = uuid.trimmingCharacters(in: .whitespaces).uppercased()
        guard upper.count == 36, upper.hasSuffix(sigBaseSuffix), upper.hasPrefix("0000") else {
            return upper
        }
        // "0000XXXX-0000-1000-8000-00805F9B34FB" -> "XXXX"
        let start = upper.index(upper.startIndex, offsetBy: 4)
        let end = upper.index(start, offsetBy: 4)
        return String(upper[start..<end])
    }
}
