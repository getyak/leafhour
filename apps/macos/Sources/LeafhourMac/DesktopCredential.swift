import Foundation
import Security
import LeafhourCore

enum DesktopCredential {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "org.leafhour.macos",
        kSecAttrAccount as String: "leafhour.com"
    ]

    static func read() throws -> CloudCredential? {
        var item: CFTypeRef?
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else {
            throw LibraryError.invalid("The login keychain is unavailable. Unlock it to restore your session.")
        }
        return try JSONDecoder().decode(CloudCredential.self, from: data)
    }

    static func write(_ credential: CloudCredential?) throws {
        guard let credential else {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw LibraryError.invalid("The login keychain could not remove this session.")
            }
            return
        }
        let update = [kSecValueData as String: try JSONEncoder().encode(credential)]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            let attributes = query.merging(update) { _, value in value }
            guard SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess else {
                throw LibraryError.invalid("The login keychain could not store this session.")
            }
        } else if status != errSecSuccess {
            throw LibraryError.invalid("The login keychain could not update this session.")
        }
    }
}
