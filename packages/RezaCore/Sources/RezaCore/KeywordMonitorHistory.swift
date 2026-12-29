import Foundation

public struct RGKeywordMonitorRecord: Codable, Equatable, Identifiable {
    public let id: String
    public let messageId: RGBookmarkMessageId
    public let threadId: Int64?
    public let chatTitle: String
    public let senderName: String
    public let senderId: Int64?
    public let matchedKeywords: [String]
    public let matchedText: String
    public let snippet: String
    public let messageTimestamp: Int32
    public let matchedAt: TimeInterval
    public var isRead: Bool

    public static let maximumSnippetLength = 500
    public static let maximumKeywordsPerRecord = 5

    public init(
        messageId: RGBookmarkMessageId,
        threadId: Int64?,
        chatTitle: String,
        senderName: String,
        senderId: Int64?,
        matchedKeywords: [String],
        matchedText: String,
        snippet: String,
        messageTimestamp: Int32,
        matchedAt: TimeInterval = Date().timeIntervalSince1970,
        isRead: Bool = false
    ) {
        self.id = Self.makeId(for: messageId)
        self.messageId = messageId
        self.threadId = threadId
        self.chatTitle = String(chatTitle.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))
        self.senderName = String(senderName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))
        self.senderId = senderId
        self.matchedKeywords = Self.normalizedKeywords(matchedKeywords)
        self.matchedText = String(matchedText.prefix(160))
        self.snippet = String(snippet.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maximumSnippetLength))
        self.messageTimestamp = messageTimestamp
        self.matchedAt = matchedAt
        self.isRead = isRead
    }

    public static func makeId(for messageId: RGBookmarkMessageId) -> String {
        "\(messageId.peerId)_\(messageId.namespace)_\(messageId.id)"
    }

    private static func normalizedKeywords(_ keywords: [String]) -> [String] {
        var seen = Set<String>()
        return keywords.compactMap { raw -> String? in
            let trimmed = String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
            guard !trimmed.isEmpty else { return nil }
            let key = trimmed.folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            return seen.insert(key).inserted ? trimmed : nil
        }.prefix(maximumKeywordsPerRecord).map { $0 }
    }
}

public final class RGKeywordMonitorHistory {
    public static let shared = RGKeywordMonitorHistory()
    public static let didChange = Notification.Name("Regram.KeywordMonitorHistory.DidChange")
    public static let maximumRecordsPerAccount = 200
    private static let preferenceKey = "Regram.KeywordMonitorHistory.v1"

    private struct Storage: Codable {
        var schema = 1
        var accounts: [String: [RGKeywordMonitorRecord]]
    }

    private let defaults: UserDefaults
    private let notifications: NotificationCenter
    private let lock = NSLock()
    private var accounts: [String: [RGKeywordMonitorRecord]]

    public init(defaults: UserDefaults = regramSharedDefaults(), notifications: NotificationCenter = .default) {
        self.defaults = defaults
        self.notifications = notifications
        if let data = defaults.data(forKey: Self.preferenceKey),
           let storage = try? JSONDecoder().decode(Storage.self, from: data),
           storage.schema == 1 {
            self.accounts = storage.accounts
        } else {
            self.accounts = [:]
        }
    }

    public func records(accountId: Int64) -> [RGKeywordMonitorRecord] {
        lock.lock()
        defer { lock.unlock() }
        return (accounts[String(accountId)] ?? []).sorted { lhs, rhs in
            if lhs.matchedAt != rhs.matchedAt { return lhs.matchedAt > rhs.matchedAt }
            return lhs.messageTimestamp > rhs.messageTimestamp
        }
    }

    public func unreadCount(accountId: Int64) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return (accounts[String(accountId)] ?? []).reduce(0) { $0 + ($1.isRead ? 0 : 1) }
    }

    public func contains(accountId: Int64, messageId: RGBookmarkMessageId) -> Bool {
        let targetId = RGKeywordMonitorRecord.makeId(for: messageId)
        lock.lock()
        defer { lock.unlock() }
        return accounts[String(accountId)]?.contains(where: { $0.id == targetId }) == true
    }

    public func keywords(accountId: Int64) -> [String] {
        let all = records(accountId: accountId).flatMap(\.matchedKeywords)
        var seen = Set<String>()
        return all.filter {
            seen.insert($0.folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))).inserted
        }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    @discardableResult
    public func append(accountId: Int64, record: RGKeywordMonitorRecord) -> Bool {
        var inserted = false
        update(accountId: accountId) { values in
            guard !values.contains(where: { $0.id == record.id }) else { return }
            values.insert(record, at: 0)
            values.sort { lhs, rhs in
                if lhs.matchedAt != rhs.matchedAt { return lhs.matchedAt > rhs.matchedAt }
                return lhs.messageTimestamp > rhs.messageTimestamp
            }
            if values.count > Self.maximumRecordsPerAccount {
                values = Array(values.prefix(Self.maximumRecordsPerAccount))
            }
            inserted = true
        }
        return inserted
    }

    public func markRead(accountId: Int64, recordId: String) {
        update(accountId: accountId) { values in
            guard let index = values.firstIndex(where: { $0.id == recordId }), !values[index].isRead else { return }
            values[index].isRead = true
        }
    }

    public func markAllRead(accountId: Int64) {
        update(accountId: accountId) { values in
            for index in values.indices where !values[index].isRead {
                values[index].isRead = true
            }
        }
    }

    public func remove(accountId: Int64, recordId: String) {
        update(accountId: accountId) { values in
            values.removeAll { $0.id == recordId }
        }
    }

    public func clear(accountId: Int64) {
        update(accountId: accountId) { values in
            values.removeAll()
        }
    }

    private func update(accountId: Int64, change: (inout [RGKeywordMonitorRecord]) -> Void) {
        lock.lock()
        var values = accounts[String(accountId)] ?? []
        let previous = values
        change(&values)
        guard values != previous else {
            lock.unlock()
            return
        }
        var updated = accounts
        updated[String(accountId)] = values.isEmpty ? nil : values
        guard let data = try? JSONEncoder().encode(Storage(accounts: updated)) else {
            lock.unlock()
            return
        }
        defaults.set(data, forKey: Self.preferenceKey)
        accounts = updated
        lock.unlock()
        let notifications = self.notifications
        DispatchQueue.main.async {
            notifications.post(name: Self.didChange, object: accountId)
        }
    }
}
