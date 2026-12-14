import Foundation
import Security
import LocalAuthentication
#if canImport(PasscodeCore)
import PasscodeCore
#endif

struct WebAppKeychain {
    var copy: ([String: Any]) -> (OSStatus, Any?)
    var add: ([String: Any]) -> OSStatus
    var update: ([String: Any], [String: Any]) -> OSStatus
    var delete: ([String: Any]) -> OSStatus
    var useAdhocLocalStore: Bool = false
    var localStoreDirectory: String? = nil

    private static let fallbackStoreLock = NSLock()
    private static var fallbackStoreStorage: AnyObject?

    static let live = WebAppKeychain(copy: { query in
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        return (status, result)
    }, add: { SecItemAdd($0 as CFDictionary, nil) }, update: {
        SecItemUpdate($0 as CFDictionary, $1 as CFDictionary)
    }, delete: { SecItemDelete($0 as CFDictionary) }, useAdhocLocalStore: true)

    static let lock = NSRecursiveLock()

    enum Store {
        case legacyShape
        case dataProtection
    }

    struct Failure: Swift.Error, Equatable {
        let status: OSStatus
    }

    static func query(service: String, account: String, store: Store = .legacyShape) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        if case .dataProtection = store, #available(macOS 10.15, *) {
            query[kSecUseDataProtectionKeychain as String] = true
        }
        return query
    }

    #if canImport(PasscodeCore)
    @available(macOS 10.15, *)
    private func resolveLocalStore(store: Store) -> AdhocLocalKeychainStore? {
        guard case .legacyShape = store else { return nil }
        if let localStoreDirectory {
            return AdhocLocalKeychainStore(directory: localStoreDirectory)
        }
        guard useAdhocLocalStore else { return nil }
        if let configured = PasscodeEnvironment.shared.adhocLocalKeychainStore() {
            return configured
        }
        guard AdhocLocalKeychainStore.shouldUseLocalStore(accessGroup: nil),
              let directory = AdhocLocalKeychainStore.defaultApplicationSupportDirectory() else {
            return nil
        }
        Self.fallbackStoreLock.lock()
        defer { Self.fallbackStoreLock.unlock() }
        if let existing = Self.fallbackStoreStorage as? AdhocLocalKeychainStore {
            return existing
        }
        let created = AdhocLocalKeychainStore(directory: directory)
        Self.fallbackStoreStorage = created
        return created
    }
    #endif

    func accounts(service: String) throws -> [String] {
        var localAccounts: [String] = []
        #if canImport(PasscodeCore)
        if #available(macOS 10.15, *), let localStore = resolveLocalStore(store: .legacyShape) {
            localAccounts = localStore.accounts(service: service)
        }
        #endif
        let (status, result) = copy([
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecReturnAttributes as String: true
        ])
        if status == errSecItemNotFound || status == errSecNoSuchKeychain { return localAccounts }
        guard status == errSecSuccess, let items = result as? [[String: Any]] else {
            throw Failure(status: status == errSecSuccess ? errSecDecode : status)
        }
        let keychainAccounts = try items.map {
            guard let account = $0[kSecAttrAccount as String] as? String else { throw Failure(status: errSecDecode) }
            return account
        }
        guard !localAccounts.isEmpty else { return keychainAccounts }
        var seen = Set(localAccounts)
        var combined = localAccounts
        for account in keychainAccounts where seen.insert(account).inserted {
            combined.append(account)
        }
        return combined
    }

    func read(service: String, account: String, store: Store = .legacyShape, authentication: LAContext? = nil) throws -> Data? {
        #if canImport(PasscodeCore)
        if #available(macOS 10.15, *), let localStore = resolveLocalStore(store: store) {
            let base = Self.query(service: service, account: account, store: store)
            let (status, data) = localStore.readMigratingLegacy(
                service: service,
                account: account,
                legacyQuery: base,
                legacyExists: { query in
                    var search = query
                    search[kSecReturnAttributes as String] = true
                    search[kSecMatchLimit as String] = kSecMatchLimitOne
                    return self.copy(search).0
                }
            ) {
                var query = base
                query[kSecReturnData as String] = true
                query[kSecMatchLimit as String] = kSecMatchLimitOne
                if let authentication {
                    query[kSecUseAuthenticationContext as String] = authentication
                }
                let (readStatus, result) = self.copy(query)
                return (readStatus, result as? Data)
            }
            if status == errSecItemNotFound { return nil }
            guard status == errSecSuccess, let data else {
                throw Failure(status: status == errSecSuccess ? errSecDecode : status)
            }
            return data
        }
        #endif
        var query = Self.query(service: service, account: account, store: store)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        if let authentication {
            query[kSecUseAuthenticationContext as String] = authentication
        }
        let (status, result) = copy(query)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw Failure(status: status == errSecSuccess ? errSecDecode : status)
        }
        return data
    }

    func write(_ data: Data, service: String, account: String, store: Store = .legacyShape, accessible: CFString = kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly) throws {
        let base = Self.query(service: service, account: account, store: store)
        #if canImport(PasscodeCore)
        if #available(macOS 10.15, *), let localStore = resolveLocalStore(store: store) {
            guard localStore.write(data, service: service, account: account) else {
                throw Failure(status: errSecIO)
            }
            _ = localStore.legacyDeleteIfPresent(
                query: base,
                legacyExists: { query in
                    var search = query
                    search[kSecReturnAttributes as String] = true
                    search[kSecMatchLimit as String] = kSecMatchLimitOne
                    return self.copy(search).0
                },
                delete: delete
            )
            return
        }
        #endif
        var query = base
        query[kSecAttrAccessible as String] = accessible
        let existsStatus = copy(query).0
        if existsStatus == errSecSuccess {
            let updateStatus = update(query, [kSecValueData as String: data])
            guard updateStatus == errSecSuccess else { throw Failure(status: updateStatus) }
        } else if existsStatus == errSecItemNotFound {
            query[kSecValueData as String] = data
            let addStatus = add(query)
            guard addStatus == errSecSuccess else { throw Failure(status: addStatus) }
        } else {
            throw Failure(status: existsStatus)
        }
    }

    func create(_ data: Data, service: String, account: String, store: Store = .legacyShape, accessible: CFString = kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, allowDuplicate: Bool = false) throws {
        let base = Self.query(service: service, account: account, store: store)
        #if canImport(PasscodeCore)
        if #available(macOS 10.15, *), let localStore = resolveLocalStore(store: store) {
            if !allowDuplicate, localStore.contains(service: service, account: account) {
                throw Failure(status: errSecDuplicateItem)
            }
            guard localStore.write(data, service: service, account: account) else {
                throw Failure(status: errSecIO)
            }
            _ = localStore.legacyDeleteIfPresent(
                query: base,
                legacyExists: { query in
                    var search = query
                    search[kSecReturnAttributes as String] = true
                    search[kSecMatchLimit as String] = kSecMatchLimitOne
                    return self.copy(search).0
                },
                delete: delete
            )
            return
        }
        #endif
        var query = base
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = accessible
        let status = add(query)
        guard status == errSecSuccess || (allowDuplicate && status == errSecDuplicateItem) else {
            throw Failure(status: status)
        }
    }

    func contains(service: String, account: String, store: Store = .legacyShape) -> Bool {
        return lookup(service: service, account: account, store: store) ?? false
    }

    func lookup(service: String, account: String, store: Store = .legacyShape) -> Bool? {
        #if canImport(PasscodeCore)
        if #available(macOS 10.15, *), let localStore = resolveLocalStore(store: store),
           localStore.contains(service: service, account: account) {
            return true
        }
        #endif
        var query = Self.query(service: service, account: account, store: store)
        let authentication = LAContext()
        authentication.interactionNotAllowed = true
        query[kSecUseAuthenticationContext as String] = authentication
        let (status, _) = copy(query)
        switch status {
        case errSecSuccess, errSecInteractionNotAllowed:
            return true
        case errSecItemNotFound:
            return false
        default:
            return nil
        }
    }

    func remove(service: String, account: String, store: Store = .legacyShape) throws {
        let base = Self.query(service: service, account: account, store: store)
        #if canImport(PasscodeCore)
        if #available(macOS 10.15, *), let localStore = resolveLocalStore(store: store) {
            guard localStore.remove(service: service, account: account) else {
                throw Failure(status: errSecIO)
            }
            let status = localStore.legacyDeleteIfPresent(
                query: base,
                legacyExists: { query in
                    var search = query
                    search[kSecReturnAttributes as String] = true
                    search[kSecMatchLimit as String] = kSecMatchLimitOne
                    return self.copy(search).0
                },
                delete: delete
            )
            guard status == errSecSuccess || status == errSecItemNotFound || status == errSecNoSuchKeychain else {
                throw Failure(status: status)
            }
            return
        }
        #endif
        let status = delete(base)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
    }
}
