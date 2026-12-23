import Foundation
#if canImport(Security)
import Security
#endif

public struct RegistryCredentials: Equatable, Sendable {
    public var username: String
    public var password: String

    public init(username: String, password: String) {
        self.username = username
        self.password = password
    }
}

/// Finds registry credentials. Order: UVM_REGISTRY_USERNAME/PASSWORD, then
/// GITHUB_TOKEN for ghcr.io (as in Actions), then the macOS Keychain entry
/// written by `uvm login`, then ~/.docker/config.json "auths".
public enum CredentialStore {
    static let keychainLabel = "macos-uvm registry"

    public static func lookup(host: String, environment: [String: String] = ProcessInfo.processInfo.environment) -> RegistryCredentials? {
        if let user = environment["UVM_REGISTRY_USERNAME"], let pass = environment["UVM_REGISTRY_PASSWORD"], !pass.isEmpty {
            return RegistryCredentials(username: user, password: pass)
        }
        if host == "ghcr.io", let token = environment["GITHUB_TOKEN"], !token.isEmpty {
            return RegistryCredentials(username: environment["GITHUB_ACTOR"] ?? "token", password: token)
        }
        if let stored = keychainLookup(host: host) { return stored }
        return dockerConfigLookup(host: host)
    }

    static func dockerConfigLookup(host: String) -> RegistryCredentials? {
        let url = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".docker/config.json")
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let auths = json["auths"] as? [String: Any]
        else { return nil }
        for key in [host, "https://\(host)", "https://\(host)/v1/", "https://\(host)/v2/"] {
            if let entry = auths[key] as? [String: Any], let auth = entry["auth"] as? String,
               let decoded = Data(base64Encoded: auth).flatMap({ String(data: $0, encoding: .utf8) }),
               let colon = decoded.firstIndex(of: ":") {
                return RegistryCredentials(username: String(decoded[..<colon]),
                                           password: String(decoded[decoded.index(after: colon)...]))
            }
        }
        return nil
    }

    #if canImport(Security)
    static func keychainLookup(host: String) -> RegistryCredentials? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassInternetPassword,
            kSecAttrServer as String: host,
            kSecAttrLabel as String: keychainLabel,
            kSecReturnAttributes as String: true,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let dict = item as? [String: Any],
              let account = dict[kSecAttrAccount as String] as? String,
              let data = dict[kSecValueData as String] as? Data,
              let password = String(data: data, encoding: .utf8)
        else { return nil }
        return RegistryCredentials(username: account, password: password)
    }

    public static func save(host: String, credentials: RegistryCredentials) throws {
        try? remove(host: host)
        let attrs: [String: Any] = [
            kSecClass as String: kSecClassInternetPassword,
            kSecAttrServer as String: host,
            kSecAttrLabel as String: keychainLabel,
            kSecAttrAccount as String: credentials.username,
            kSecValueData as String: Data(credentials.password.utf8),
        ]
        let status = SecItemAdd(attrs as CFDictionary, nil)
        guard status == errSecSuccess else { throw UVMError("could not save credentials to the Keychain (\(status))") }
    }

    public static func remove(host: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassInternetPassword,
            kSecAttrServer as String: host,
            kSecAttrLabel as String: keychainLabel,
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw UVMError("could not remove credentials from the Keychain (\(status))")
        }
    }
    #else
    static func keychainLookup(host: String) -> RegistryCredentials? { nil }
    public static func save(host: String, credentials: RegistryCredentials) throws {
        throw UVMError("credential storage needs macOS; use UVM_REGISTRY_USERNAME and UVM_REGISTRY_PASSWORD")
    }
    public static func remove(host: String) throws {}
    #endif
}
