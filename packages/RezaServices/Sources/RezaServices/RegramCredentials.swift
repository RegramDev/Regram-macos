import Foundation
import Security
import PasscodeCore
import RezaCore

public enum RegramCredentialPurpose: String {
    case translation, summary, transcription
}

public struct RegramKeychainError: Error {
    public let status: OSStatus
}

public final class RegramCredentials {
    public static let shared = RegramCredentials()
    private static let fallbackStoreLock = NSLock()
    private static var fallbackStore: AdhocLocalKeychainStore?

    private let service: String
    private let lock = NSLock()
    private var cache: [RegramCredentialPurpose: String] = [:]
    private let localStoreProvider: () -> AdhocLocalKeychainStore?
    private let legacyCopy: (([String: Any]) -> (OSStatus, Data?))?
    private let legacyExists: (([String: Any]) -> OSStatus)?
    private let legacyDelete: (([String: Any]) -> OSStatus)?

    private static func defaultLocalStore() -> AdhocLocalKeychainStore? {
        if let configured = PasscodeEnvironment.shared.adhocLocalKeychainStore() {
            return configured
        }
        guard AdhocLocalKeychainStore.shouldUseLocalStore(accessGroup: nil),
              let directory = AdhocLocalKeychainStore.defaultApplicationSupportDirectory() else {
            return nil
        }
        fallbackStoreLock.lock()
        defer { fallbackStoreLock.unlock() }
        if let existing = fallbackStore {
            return existing
        }
        let created = AdhocLocalKeychainStore(directory: directory)
        fallbackStore = created
        return created
    }

    public init(service: String = (Bundle.main.bundleIdentifier ?? "Reza.macOS") + ".Reza.Services") {
        self.service = service
        self.localStoreProvider = Self.defaultLocalStore
        self.legacyCopy = nil
        self.legacyExists = nil
        self.legacyDelete = nil
    }

    init(
        service: String,
        localStore: AdhocLocalKeychainStore?,
        legacyCopy: (([String: Any]) -> (OSStatus, Data?))? = nil,
        legacyExists: (([String: Any]) -> OSStatus)? = nil,
        legacyDelete: (([String: Any]) -> OSStatus)? = nil
    ) {
        self.service = service
        self.localStoreProvider = { localStore }
        self.legacyCopy = legacyCopy
        self.legacyExists = legacyExists
        self.legacyDelete = legacyDelete
    }

    public func read(purpose: RegramCredentialPurpose) throws -> String {
        lock.lock()
        defer { lock.unlock() }
        if let cached = cache[purpose] { return cached }
        if let value = try read(scope: "shared", purpose: purpose) {
            cache[purpose] = value
            return value
        }
        guard let accountId = RegramPreferences.shared.legacySettingsAccountId else {
            return ""
        }
        guard let value = try read(scope: String(accountId), purpose: purpose) else {
            cache[purpose] = ""
            return ""
        }
        try write(value, scope: "shared", purpose: purpose)
        cache[purpose] = value
        return value
    }

    public func write(_ value: String, purpose: RegramCredentialPurpose) throws {
        lock.lock()
        defer { lock.unlock() }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        try write(trimmed, scope: "shared", purpose: purpose)
        cache[purpose] = trimmed
    }

    public func removeLegacyAccount(_ accountId: Int64) throws {
        lock.lock()
        defer { lock.unlock() }
        let isMigrationSource = RegramPreferences.shared.legacySettingsAccountId == accountId
        for purpose in [RegramCredentialPurpose.translation, .transcription, .summary] {
            if isMigrationSource && purpose != .summary,
               try read(scope: "shared", purpose: purpose) == nil { continue }
            let account = "\(accountId).\(purpose.rawValue)"
            let query = baseQuery(String(accountId), purpose)
            if let localStore = localStoreProvider() {
                guard localStore.remove(service: service, account: account) else {
                    throw RegramKeychainError(status: errSecIO)
                }
                let status: OSStatus
                if let deleteOverride = legacyDelete {
                    status = localStore.legacyDeleteIfPresent(query: query, legacyExists: legacyExists, delete: deleteOverride)
                } else {
                    status = localStore.legacyDeleteIfPresent(query: query, legacyExists: legacyExists)
                }
                guard status == errSecSuccess || status == errSecItemNotFound || status == errSecNoSuchKeychain else {
                    throw RegramKeychainError(status: status)
                }
                continue
            }
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw RegramKeychainError(status: status) }
        }
    }

    private func read(scope: String, purpose: RegramCredentialPurpose) throws -> String? {
        let account = "\(scope).\(purpose.rawValue)"
        let base = baseQuery(scope, purpose)
        if let localStore = localStoreProvider() {
            let (status, data) = localStore.readMigratingLegacy(
                service: service,
                account: account,
                legacyQuery: base,
                legacyExists: legacyExists
            ) {
                var query = base
                query[kSecReturnData as String] = true
                query[kSecMatchLimit as String] = kSecMatchLimitOne
                if let copyOverride = legacyCopy {
                    return copyOverride(query)
                }
                var result: CFTypeRef?
                let readStatus = SecItemCopyMatching(query as CFDictionary, &result)
                return (readStatus, result as? Data)
            }
            if status == errSecItemNotFound { return nil }
            guard status == errSecSuccess, let data, let value = String(data: data, encoding: .utf8) else {
                throw RegramKeychainError(status: status)
            }
            return value
        }
        var query = base
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data, let value = String(data: data, encoding: .utf8) else { throw RegramKeychainError(status: status) }
        return value
    }

    private func write(_ value: String, scope: String, purpose: RegramCredentialPurpose) throws {
        let account = "\(scope).\(purpose.rawValue)"
        let query = baseQuery(scope, purpose)
        let data = Data(value.utf8)
        if let localStore = localStoreProvider() {
            guard localStore.write(data, service: service, account: account) else {
                throw RegramKeychainError(status: errSecIO)
            }
            if let deleteOverride = legacyDelete {
                _ = localStore.legacyDeleteIfPresent(query: query, legacyExists: legacyExists, delete: deleteOverride)
            } else if legacyExists == nil {
                _ = localStore.legacyDeleteIfPresent(query: query)
            }
            return
        }
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let added = SecItemAdd(item as CFDictionary, nil)
            guard added == errSecSuccess else { throw RegramKeychainError(status: added) }
        } else if status != errSecSuccess { throw RegramKeychainError(status: status) }
    }

    private func baseQuery(_ scope: String, _ purpose: RegramCredentialPurpose) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: "\(scope).\(purpose.rawValue)",
         kSecAttrSynchronizable as String: false]
    }
}
