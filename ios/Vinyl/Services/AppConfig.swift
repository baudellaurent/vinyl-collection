import Foundation
import Security

enum AppConfig {
    private static let apiOverrideKey = "apiBaseURLOverride"

    /// The VPS API, e.g. https://example.com/vinyl-collection/api.
    /// Set at build time (VINYL_API_BASE_URL), can be overridden in Réglages.
    static var apiBaseURL: URL? {
        get {
            let raw = UserDefaults.standard.string(forKey: apiOverrideKey)
                ?? Bundle.main.object(forInfoDictionaryKey: "VinylAPIBaseURL") as? String
                ?? ""
            guard !raw.contains("VOTRE-DOMAINE"), let url = URL(string: raw), url.scheme != nil else { return nil }
            return url
        }
        set {
            UserDefaults.standard.set(newValue?.absoluteString, forKey: apiOverrideKey)
        }
    }

    static var cloudKitContainer: String {
        Bundle.main.object(forInfoDictionaryKey: "VinylCloudKitContainer") as? String ?? "iCloud.com.clhv.vinyl"
    }

    static var version: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(short) (\(build))"
    }
}

/// Minimal Keychain wrapper for the session token and the Apple user id.
enum Keychain {
    private static let service = "com.clhv.vinyl"

    static func set(_ value: String?, for key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
        guard let value, let data = value.data(using: .utf8) else { return }
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }

    static func get(_ key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
