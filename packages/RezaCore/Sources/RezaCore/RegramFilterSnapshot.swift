import Foundation

public struct RegramFilterSnapshot {
    private let rules: [RGMessageFilterRule]
    private let hiddenAuthors: Set<Int64>
    private let ignoredChats: Set<Int64>
    private let hasEnabledRules: Bool
    private let retainRevokedMessages: Bool
    private let retainedChats: Set<Int64>
    private let excludeRevokedBots: Bool

    public init(settings: RegramAccountSettings) {
        rules = settings.filterRules
        hasEnabledRules = rules.contains { $0.isEnabled && !$0.pattern.isEmpty }
        hiddenAuthors = Set(settings["blockedPeerIds"].strings.compactMap(RegramPeerId.parseStoredBlockedId))
        ignoredChats = Set(settings["messageFilterDisabledPeerIds"].strings.compactMap(Int64.init))
        retainRevokedMessages = settings["antiRevoke"].bool
        retainedChats = Set(settings["antiRevokePeerIds"].strings.compactMap(Int64.init))
        excludeRevokedBots = settings["antiRevokeSkipBots"].bool
    }

    public var isEmpty: Bool { hiddenAuthors.isEmpty && !hasEnabledRules }

    public func shouldRetainRevokedMessage(peerId: Int64, authorIsBot: Bool) -> Bool {
        (retainRevokedMessages || retainedChats.contains(peerId)) && (!excludeRevokedBots || !authorIsBot)
    }

    public func shouldHide(text: String, peerId: Int64, authorId: Int64?, forwardedAuthorIds: [Int64] = [], incoming: Bool) -> Bool {
        shouldHide(peerId: peerId, authorId: authorId, forwardedAuthorIds: forwardedAuthorIds, incoming: incoming, text: { text })
    }

    public func shouldHide(peerId: Int64, authorId: Int64?, forwardedAuthorIds: [Int64] = [], incoming: Bool, text: () -> String) -> Bool {
        decision(peerId: peerId, authorId: authorId, forwardedAuthorIds: forwardedAuthorIds, incoming: incoming, text: text) == .hide
    }

    public func decision(peerId: Int64, authorId: Int64?, forwardedAuthorIds: [Int64] = [], incoming: Bool, text: () -> String) -> RGMessageFilter.Decision {
        guard incoming else { return .show }
        if let authorId, hiddenAuthors.contains(authorId) { return .hide }
        if forwardedAuthorIds.contains(where: { hiddenAuthors.contains($0) }) { return .hide }
        guard !ignoredChats.contains(peerId), hasEnabledRules else { return .show }
        return RGMessageFilter.decision(text: text(), peerId: peerId, rules: rules)
    }
}

public final class RegramTemporaryReveal {
    public static let shared = RegramTemporaryReveal()
    public static let preferenceKey = "regram.temporaryReveal"
    private let lock = NSLock()
    private var deadlines: [String: TimeInterval] = [:]

    public func activeRevealedPeerIds(accountId: Int64) -> Set<Int64> {
        let now = ProcessInfo.processInfo.systemUptime
        let prefix = "\(accountId):"
        lock.lock()
        defer { lock.unlock() }
        var result = Set<Int64>()
        for (entry, deadline) in deadlines where deadline > now && entry.hasPrefix(prefix) {
            if let peerId = Int64(entry.dropFirst(prefix.count)) {
                result.insert(peerId)
            }
        }
        return result
    }

    public func isRevealed(accountId: Int64, peerId: Int64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return (deadlines[key(accountId, peerId)] ?? 0) > ProcessInfo.processInfo.systemUptime
    }

    public func withUnrevealed<T>(accountId: Int64, peerId: Int64, _ body: () -> T) -> T? {
        lock.lock()
        defer { lock.unlock() }
        guard (deadlines[key(accountId, peerId)] ?? 0) <= ProcessInfo.processInfo.systemUptime else { return nil }
        return body()
    }

    public func setRevealed(_ enabled: Bool, accountId: Int64, peerId: Int64) {
        let key = key(accountId, peerId)
        let deadline = ProcessInfo.processInfo.systemUptime + 300
        lock.lock()
        deadlines[key] = enabled ? deadline : nil
        lock.unlock()
        NotificationCenter.default.post(name: RegramPreferences.didChange, object: accountId, userInfo: [RegramPreferences.changedKeysUserInfoKey: Set([Self.preferenceKey])])
        guard enabled else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 300) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            guard self.deadlines[key] == deadline else { self.lock.unlock(); return }
            self.deadlines.removeValue(forKey: key)
            self.lock.unlock()
            NotificationCenter.default.post(name: RegramPreferences.didChange, object: accountId, userInfo: [RegramPreferences.changedKeysUserInfoKey: Set([Self.preferenceKey])])
        }
    }

    private func key(_ accountId: Int64, _ peerId: Int64) -> String { "\(accountId):\(peerId)" }

    public func clear(accountId: Int64) {
        lock.lock()
        deadlines = deadlines.filter { !$0.key.hasPrefix("\(accountId):") }
        lock.unlock()
        NotificationCenter.default.post(name: RegramPreferences.didChange, object: accountId, userInfo: [RegramPreferences.changedKeysUserInfoKey: Set([Self.preferenceKey])])
    }
}
