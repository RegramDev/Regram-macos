import Foundation
import TelegramContext
import Security
import SwiftSignalKit
import TelegramCore


public final class WebAppSecureStorage {
    public enum Error {
        case quotaExceeded
        case canRestore
        case storageNotEmpty
        case keyInvalid
        case valueInvalid
        case unknown
    }
    
    public struct StorageValue: Codable {
          public let timestamp: Int32
          public let accountName: String
          public let value: String
    }
    
    static private let maxKeyCount = 10
    static private let queue = Queue(name: "org.telegram.WebAppSecureStorage")
    
    private init() {
    }
    
    static private func keyPrefix(uuid: String, botId: EnginePeer.Id) -> String {
        return WebAppSecureStorageKey.prefix(uuid: uuid, botId: UInt64(bitPattern: botId.toInt64()))
    }
    
    static private func countKeys(uuid: String, botId: EnginePeer.Id) -> Int {
        guard let accounts = try? WebAppKeychain.live.accounts(service: WebAppSecureStorageTransfer.service) else {
            return 0
        }
        let relevantPrefix = self.keyPrefix(uuid: uuid, botId: botId)
        return accounts.filter { $0.hasPrefix(relevantPrefix) }.count
    }
    
    public static func setValue(context: any AccountContextProtocol, botId: EnginePeer.Id, key: String, value: String?) -> Signal<Never, WebAppSecureStorage.Error> {
        switch WebAppSecureStorageKey.validate(key: key, value: value) {
        case .key:
            return .fail(.keyInvalid)
        case .value:
            return .fail(.valueInvalid)
        case nil:
            break
        }
        return combineLatest(
            context.engine.peers.secureBotStorageUuid(),
            context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
        )
        |> castError(WebAppSecureStorage.Error.self)
        |> deliverOn(queue)
        |> mapToSignal { uuid, accountPeer in
            WebAppKeychain.lock.lock()
            defer { WebAppKeychain.lock.unlock() }
            let keychain = WebAppKeychain.live
            let identifier = keyPrefix(uuid: uuid, botId: botId) + key
            guard let value else {
                do {
                    try keychain.remove(service: WebAppSecureStorageTransfer.service, account: identifier)
                    return .complete()
                } catch {
                    return .fail(.unknown)
                }
            }

            let storageValue = StorageValue(
                timestamp: Int32(CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970),
                accountName: accountPeer?._asPeer().displayTitle ?? "",
                value: value
            )

            guard let storageValueData = try? JSONEncoder().encode(storageValue) else {
                return .fail(.unknown)
            }

            let existing = (try? keychain.accounts(service: WebAppSecureStorageTransfer.service)) ?? []
            if !existing.contains(identifier) {
                let relevantPrefix = keyPrefix(uuid: uuid, botId: botId)
                let currentCount = existing.filter { $0.hasPrefix(relevantPrefix) }.count
                if currentCount >= maxKeyCount {
                    return .fail(.quotaExceeded)
                }
            }

            do {
                try keychain.write(storageValueData, service: WebAppSecureStorageTransfer.service, account: identifier)
                return .complete()
            } catch {
                return .fail(.unknown)
            }
        }
    }
    
    public static func getValue(context: any AccountContextProtocol, botId: EnginePeer.Id, key: String) -> Signal<String?, WebAppSecureStorage.Error> {
        return context.engine.peers.secureBotStorageUuid()
        |> castError(WebAppSecureStorage.Error.self)
        |> deliverOn(queue)
        |> mapToSignal { uuid in
            let identifier = keyPrefix(uuid: uuid, botId: botId) + key
            do {
                if let storageValueData = try WebAppKeychain.live.read(service: WebAppSecureStorageTransfer.service, account: identifier) {
                    if let storageValue = try? JSONDecoder().decode(StorageValue.self, from: storageValueData) {
                        return .single(storageValue.value)
                    }
                    return .fail(.unknown)
                }
                return findRestorableKeys(context: context, botId: botId, key: key)
                |> castError(WebAppSecureStorage.Error.self)
                |> mapToSignal { restorableKeys in
                    if !restorableKeys.isEmpty {
                        return .fail(.canRestore)
                    } else {
                        return .single(nil)
                    }
                }
            } catch {
                return .fail(.unknown)
            }
        }
    }
    
    public static func checkRestoreAvailability(context: any AccountContextProtocol, botId: EnginePeer.Id, key: String) -> Signal<[ExistingKey], WebAppSecureStorage.Error> {
        return combineLatest(context.engine.peers.secureBotStorageUuid(), activeUuids(context: context))
        |> castError(WebAppSecureStorage.Error.self)
        |> deliverOn(queue)
        |> mapToSignal { uuid, activeUuids in
            do {
                try WebAppSecureStorageTransfer().recover(toPrefix: keyPrefix(uuid: uuid, botId: botId), activeUuids: activeUuids)
            } catch {
                return .fail(.unknown)
            }
            guard countKeys(uuid: uuid, botId: botId) == 0 else {
                return .fail(.storageNotEmpty)
            }
            return findRestorableKeys(context: context, botId: botId, key: key)
            |> castError(WebAppSecureStorage.Error.self)
        }
    }
    
    private static func findRestorableKeys(context: any AccountContextProtocol, botId: EnginePeer.Id, key: String) -> Signal<[ExistingKey], NoError> {
        let storedKeys = getAllStoredKeys(botId: botId, key: key)
        guard !storedKeys.isEmpty else {
            return .single([])
        }
        return activeUuids(context: context)
        |> map { activeUuids in
            return storedKeys.filter { !activeUuids.contains($0.uuid) }
        }
    }

    private static func activeUuids(context: any AccountContextProtocol) -> Signal<Set<String>, NoError> {
        return context.sharedContext.activeAccounts
        |> take(1)
        |> mapToSignal { _, accountContexts, _ in
            let signals = accountContexts.map { TelegramEngine(account: $0.1).peers.secureBotStorageUuid() }
            return combineLatest(signals)
            |> map { Set($0) }
        }
    }
    
    public static func transferAllValues(context: any AccountContextProtocol, fromUuid: String, botId: EnginePeer.Id) -> Signal<Never, WebAppSecureStorage.Error> {
        guard WebAppSecureStorageKey.isValidUuid(fromUuid) else {
            return .fail(.unknown)
        }
        return combineLatest(context.engine.peers.secureBotStorageUuid(), activeUuids(context: context))
        |> castError(WebAppSecureStorage.Error.self)
        |> deliverOn(queue)
        |> mapToSignal { toUuid, activeUuids in
            do {
                try WebAppSecureStorageTransfer().transfer(fromPrefix: keyPrefix(uuid: fromUuid, botId: botId), toPrefix: keyPrefix(uuid: toUuid, botId: botId), activeUuids: activeUuids)
                return .complete()
            } catch {
                return .fail(.unknown)
            }
        }
    }
    
    public struct ExistingKey: Equatable {
        public let uuid: String
        public let accountName: String
        public let timestamp: Int32
    }
    
    private static func getAllStoredKeys(botId: EnginePeer.Id, key: String) -> [ExistingKey] {
        guard let accounts = try? WebAppKeychain.live.accounts(service: WebAppSecureStorageTransfer.service) else {
            return []
        }
        var storedKeys: [ExistingKey] = []
        for account in accounts {
            guard let parsed = WebAppSecureStorageKey.parse(account: account, botId: UInt64(bitPattern: botId.toInt64())),
                  parsed.key == key else {
                continue
            }
            if let valueData = try? WebAppKeychain.live.read(service: WebAppSecureStorageTransfer.service, account: account),
               let value = try? JSONDecoder().decode(StorageValue.self, from: valueData) {
                storedKeys.append(ExistingKey(uuid: parsed.uuid, accountName: value.accountName, timestamp: value.timestamp))
            }
        }
        return storedKeys
    }

    public static func clearStorage(context: any AccountContextProtocol, botId: EnginePeer.Id) -> Signal<Never, WebAppSecureStorage.Error> {
        return context.engine.peers.secureBotStorageUuid()
        |> castError(WebAppSecureStorage.Error.self)
        |> deliverOn(queue)
        |> mapToSignal { uuid in
            return clearStorage(uuid: uuid, botId: botId)
        }
    }
    
    public static func clearStorage(uuid: String, botId: EnginePeer.Id) -> Signal<Never, WebAppSecureStorage.Error> {
        WebAppKeychain.lock.lock()
        defer { WebAppKeychain.lock.unlock() }
        do {
            let keychain = WebAppKeychain.live
            let prefix = keyPrefix(uuid: uuid, botId: botId)
            for account in try keychain.accounts(service: WebAppSecureStorageTransfer.service) where account.hasPrefix(prefix) {
                try keychain.remove(service: WebAppSecureStorageTransfer.service, account: account)
            }
            try keychain.remove(service: WebAppSecureStorageTransfer.journalService, account: prefix)
            return .complete()
        } catch {
            return .fail(.unknown)
        }
    }
}
