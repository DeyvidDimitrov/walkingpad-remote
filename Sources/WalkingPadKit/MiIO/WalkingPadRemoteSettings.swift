import Foundation
import Security

/// Where the remote's settings live: the token in the Keychain (this device only, never synced),
/// everything else in UserDefaults. Nothing here is ever logged.
public enum WalkingPadRemoteSettings {

    static let keychainService = "walkingpad.miio"
    static let keychainAccount = "token"
    static let hostKey = "miio.host"
    static let deviceIDKey = "miio.deviceID"
    static let speedCapKey = "miio.speedCapHalfSteps"

    public struct Values: Sendable, Equatable {
        public var host: String
        public var deviceID: UInt32?
        public var speedCap: WalkingPadSpeed
        public var hasToken: Bool
    }

    public static func load(defaults: UserDefaults = .standard) -> Values {
        let cap = WalkingPadSpeed(halfSteps: defaults.integer(forKey: speedCapKey)) ?? WalkingPadRemoteViewModel.defaultSpeedCap
        let did = (defaults.object(forKey: deviceIDKey) as? NSNumber).map { UInt32(truncatingIfNeeded: $0.int64Value) }
        return Values(host: defaults.string(forKey: hostKey) ?? "",
                      deviceID: did,
                      speedCap: cap,
                      hasToken: loadToken() != nil)
    }

    public static func configuration(defaults: UserDefaults = .standard) -> WalkingPadMiIOClient.Configuration? {
        let values = load(defaults: defaults)
        guard !values.host.isEmpty, let token = loadToken() else { return nil }
        return WalkingPadMiIOClient.Configuration(host: values.host, expectedDeviceID: values.deviceID, token: token)
    }

    /// `token` nil keeps the stored one.
    public static func save(host: String, deviceID: UInt32?, speedCap: WalkingPadSpeed, token: MiIOToken?,
                            defaults: UserDefaults = .standard) throws {
        defaults.set(host.trimmingCharacters(in: .whitespaces), forKey: hostKey)
        if let deviceID { defaults.set(NSNumber(value: deviceID), forKey: deviceIDKey) } else { defaults.removeObject(forKey: deviceIDKey) }
        defaults.set(speedCap.halfSteps, forKey: speedCapKey)
        if let token { try saveToken(token) }
    }

    // MARK: Keychain

    static func baseQuery() -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: keychainService,
         kSecAttrAccount as String: keychainAccount]
    }

    public static func loadToken() -> MiIOToken? {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, let hex = String(data: data, encoding: .utf8) else { return nil }
        return MiIOToken(hex: hex)
    }

    static func saveToken(_ token: MiIOToken) throws {
        let hex = token.bytes.map { String(format: "%02x", $0) }.joined()
        let data = Data(hex.utf8)
        let update = [kSecValueData as String: data] as CFDictionary
        var status = SecItemUpdate(baseQuery() as CFDictionary, update)
        if status == errSecItemNotFound {
            var add = baseQuery()
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(add as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    public struct KeychainError: Error, LocalizedError {
        public let status: OSStatus
        public var errorDescription: String? { "Keychain error \(status)" }
    }
}
