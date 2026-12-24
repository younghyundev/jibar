import Foundation
import Security

public struct Credentials: Equatable, Sendable {
    public let email: String
    public let token: String

    public init(email: String, token: String) {
        self.email = email; self.token = token
    }

    var authorization: String { "Basic " + Data("\(email):\(token)".utf8).base64EncodedString() }
}

/// The API token lives only in the login Keychain: account = email, password = token.
public enum Keychain {
    public static let service = "jira-app-token"

    /// Blocks while macOS asks the person to allow access, so call it off the main thread.
    /// Without an email, whichever account was saved first.
    public static func load(email: String?) -> Credentials? {
        var result: CFTypeRef?
        var query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service,
                                      kSecReturnData: true, kSecReturnAttributes: true, kSecMatchLimit: kSecMatchLimitOne]
        if let email { query[kSecAttrAccount] = email }
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let item = result as? [CFString: Any],
              let email = item[kSecAttrAccount] as? String, !email.isEmpty,
              let data = item[kSecValueData] as? Data,
              let token = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !token.isEmpty else { return nil }
        return Credentials(email: email, token: token)
    }

    public static func save(_ credentials: Credentials) -> Bool {
        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service,
                                      kSecAttrAccount: credentials.email]
        let values: [CFString: Any] = [kSecValueData: Data(credentials.token.utf8)]
        let status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        return SecItemAdd(query.merging(values) { $1 } as CFDictionary, nil) == errSecSuccess
    }
}
