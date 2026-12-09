import Foundation
import Security
import os

enum KeychainError: LocalizedError {
    case unexpectedStatus(OSStatus)
    case invalidData

    var errorDescription: String? {
        switch self {
        case .unexpectedStatus(let status):
            return "Keychain error \(status)"
        case .invalidData:
            return "The stored credential could not be read."
        }
    }
}

/// All secrets live in the Keychain. Nothing here is ever written to the
/// database, logs, project files or crash reports.
enum Keychain {
    static let providerService = "dev.mobileide.provider"
    static let cloudService = "dev.mobileide.cloud"

    static func save(_ secret: String, service: String, account: String) throws {
        guard let data = secret.data(using: .utf8) else { throw KeychainError.invalidData }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecSuccess { return }
        if status == errSecItemNotFound {
            var insert = query
            insert.merge(attributes) { current, _ in current }
            let addStatus = SecItemAdd(insert as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw KeychainError.unexpectedStatus(addStatus) }
            return
        }
        throw KeychainError.unexpectedStatus(status)
    }

    static func read(service: String, account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        return text
    }

    static func delete(service: String, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }

    static func hasValue(service: String, account: String) -> Bool {
        read(service: service, account: account)?.isEmpty == false
    }
}

/// Cached access to one provider's API key. Never logged.
struct ProviderSecrets {
    static func apiKey(for providerID: UUID) -> String? {
        Keychain.read(service: Keychain.providerService, account: providerID.uuidString)
    }

    static func setAPIKey(_ key: String, for providerID: UUID) throws {
        try Keychain.save(key, service: Keychain.providerService, account: providerID.uuidString)
    }

    static func removeAPIKey(for providerID: UUID) {
        Keychain.delete(service: Keychain.providerService, account: providerID.uuidString)
    }

    static func hasAPIKey(for providerID: UUID) -> Bool {
        Keychain.hasValue(service: Keychain.providerService, account: providerID.uuidString)
    }
}

enum Log {
    static let subsystem = "dev.mobileide.app"
    static let files = Logger(subsystem: subsystem, category: "files")
    static let ai = Logger(subsystem: subsystem, category: "ai")
    static let git = Logger(subsystem: subsystem, category: "git")
    static let cloud = Logger(subsystem: subsystem, category: "cloud")
    static let editor = Logger(subsystem: subsystem, category: "editor")

    /// Logging helper that never includes request bodies, headers or credentials.
    static func describe(_ error: Error) -> String {
        if let localized = error as? LocalizedError, let description = localized.errorDescription {
            return description
        }
        return (error as NSError).localizedDescription
    }
}
