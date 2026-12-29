import AppKit
import FoundationUtils
import HiddenChats
import Localization
import MessageUtils
import Postbox
import RezaCore
import RezaSignals
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import TelegramUtils

public struct RegramKeywordMonitorHooks {
    public var isKeyWindow: (AccountRecordId) -> Bool?
    public var currentFocusedPeer: (AccountRecordId) -> PeerId?
    public var deliver: (NSUserNotification) -> Void
    public var presentBanner: (AccountRecordId, String, String, MessageId, Int64?) -> Void

    public init(
        isKeyWindow: @escaping (AccountRecordId) -> Bool? = { _ in nil },
        currentFocusedPeer: @escaping (AccountRecordId) -> PeerId? = { _ in nil },
        deliver: @escaping (NSUserNotification) -> Void = { _ in },
        presentBanner: @escaping (AccountRecordId, String, String, MessageId, Int64?) -> Void = { _, _, _, _, _ in }
    ) {
        self.isKeyWindow = isKeyWindow
        self.currentFocusedPeer = currentFocusedPeer
        self.deliver = deliver
        self.presentBanner = presentBanner
    }

    public static var shared = RegramKeywordMonitorHooks()
}

enum KeywordMonitorPeerKind: Equatable {
    case group
    case supergroup
    case channel
    case privateChat
    case secretChat
}

struct KeywordMonitorAlertDecision: Equatable {
    let systemNotification: Bool
    let inAppBanner: Bool
    let playSound: Bool
}

struct KeywordMonitorDeduplicator {
    private let maximumEntries: Int
    private var keys: Set<String> = []
    private var order: [String] = []

    init(maximumEntries: Int = 2000) {
        self.maximumEntries = max(1, maximumEntries)
    }

    func contains(_ key: String) -> Bool {
        keys.contains(key)
    }

    @discardableResult
    mutating func record(_ key: String) -> Bool {
        guard keys.insert(key).inserted else { return false }
        order.append(key)
        if order.count > maximumEntries {
            keys.remove(order.removeFirst())
        }
        return true
    }
}

func keywordMonitorPeerKind(for peer: Peer?) -> KeywordMonitorPeerKind? {
    guard let peer else { return nil }
    if let group = peer as? TelegramGroup {
        return group.membership == .Member ? .group : nil
    }
    if let channel = peer as? TelegramChannel {
        guard channel.participationStatus == .member else { return nil }
        switch channel.info {
        case .group:
            return .supergroup
        case .broadcast:
            return .channel
        }
    }
    if peer is TelegramUser {
        return .privateChat
    }
    if peer is TelegramSecretChat {
        return .secretChat
    }
    return nil
}

func keywordMonitorPeerMatchesScope(_ kind: KeywordMonitorPeerKind, scope: RGKeywordMonitorChatScope) -> Bool {
    switch scope {
    case .groupsOnly:
        return kind == .group || kind == .supergroup
    case .groupsAndChannels:
        return kind == .group || kind == .supergroup || kind == .channel
    case .allChats:
        return true
    }
}

func keywordMonitorShouldEvaluate(
    isIncoming: Bool,
    isOwnAuthor: Bool,
    isImported: Bool,
    wasScheduled: Bool,
    isMuted: Bool,
    peerKind: KeywordMonitorPeerKind?,
    config: RGKeywordMonitorConfig
) -> Bool {
    guard config.isMonitoringActive else { return false }
    guard !isImported, !wasScheduled else { return false }
    if config.ignoreOwnMessages && (!isIncoming || isOwnAuthor) {
        return false
    }
    if config.ignoreMutedChats && isMuted {
        return false
    }
    guard let peerKind else { return false }
    return keywordMonitorPeerMatchesScope(peerKind, scope: config.chatScope)
}

func keywordMonitorAlertDecision(
    isActiveChatFocused: Bool,
    screenIsLocked: Bool,
    config: RGKeywordMonitorConfig
) -> KeywordMonitorAlertDecision {
    if screenIsLocked {
        return KeywordMonitorAlertDecision(
            systemNotification: config.systemNotification,
            inAppBanner: false,
            playSound: false
        )
    }
    if isActiveChatFocused && config.ignoreActiveChat {
        return KeywordMonitorAlertDecision(
            systemNotification: false,
            inAppBanner: false,
            playSound: false
        )
    }
    return KeywordMonitorAlertDecision(
        systemNotification: config.systemNotification,
        inAppBanner: config.inAppBanner,
        playSound: config.sound
    )
}

func keywordMonitorExtractText(from message: Message) -> String {
    var parts: [String] = []
    if !message.text.isEmpty {
        parts.append(message.text)
    }
    for media in message.media {
        if let webpage = media as? TelegramMediaWebpage,
           case let .Loaded(content) = webpage.content {
            if let title = content.title, !title.isEmpty {
                parts.append(title)
            }
            if let text = content.text, !text.isEmpty {
                parts.append(text)
            }
        } else if let poll = media as? TelegramMediaPoll {
            if !poll.text.isEmpty {
                parts.append(poll.text)
            }
            for option in poll.options where !option.text.isEmpty {
                parts.append(option.text)
            }
        }
    }
    return parts.joined(separator: "\n")
}

private struct KeywordMonitorSubscriptionSpec: Equatable {
    let active: Bool
    let targetedPeerIds: [Int64]
}

private final class KeywordMonitorAccountTracker {
    let seedTimestamp: Int32
    var seededSources = Set<String>()
    var highWaterByPeer: [PeerId: MessageId] = [:]
    var deduplicator = KeywordMonitorDeduplicator()

    init(seedTimestamp: Int32 = Int32(Date().timeIntervalSince1970)) {
        self.seedTimestamp = seedTimestamp
    }
}

public final class RegramKeywordMonitorListener {
    private let screenLocked: Signal<Bool, NoError>
    private let preferenceDisposables = DisposableDict<AccountRecordId>()
    private let monitorDisposables = DisposableDict<AccountRecordId>()
    private let deliveryDisposables = DisposableSet()
    private let processingQueue = Queue(name: "org.reza.keywordMonitor", qos: .utility)
    private let stateLock = NSLock()
    private var activeAccountIds = Set<AccountRecordId>()
    private var activeAccountCount = 0

    public init(screenLocked: Signal<Bool, NoError>) {
        self.screenLocked = screenLocked
    }

    deinit {
        preferenceDisposables.dispose()
        monitorDisposables.dispose()
        deliveryDisposables.dispose()
    }

    public func updateAccounts(_ accounts: (primary: Account?, accounts: [(AccountRecordId, Account)])) {
        let nextIds = Set(accounts.accounts.map { $0.0 })
        stateLock.lock()
        let previousIds = activeAccountIds
        activeAccountIds = nextIds
        activeAccountCount = accounts.accounts.count
        stateLock.unlock()

        for removedId in previousIds where !nextIds.contains(removedId) {
            preferenceDisposables.set(nil, forKey: removedId)
            monitorDisposables.set(nil, forKey: removedId)
        }

        for (recordId, account) in accounts.accounts where !previousIds.contains(recordId) {
            startAccountPreferenceObserver(account: account)
        }
    }

    private func startAccountPreferenceObserver(account: Account) {
        let accountPeerId = account.peerId.toInt64()
        let specSignal = regramPreferenceChanges(accountId: accountPeerId, keys: RGKeywordMonitorSettings.allKeys)
            |> map { settings -> KeywordMonitorSubscriptionSpec in
                let config = settings.keywordMonitorConfig
                return KeywordMonitorSubscriptionSpec(
                    active: config.isMonitoringActive,
                    targetedPeerIds: config.targetedPeerIds.sorted()
                )
            }
            |> distinctUntilChanged

        preferenceDisposables.set((specSignal |> deliverOn(processingQueue)).start(next: { [weak self] spec in
            guard let self else { return }
            if spec.active {
                self.startPostboxMonitor(account: account, targetedPeerIds: spec.targetedPeerIds)
            } else {
                self.monitorDisposables.set(nil, forKey: account.id)
            }
        }), forKey: account.id)
    }

    private func startPostboxMonitor(account: Account, targetedPeerIds: [Int64]) {
        let tracker = KeywordMonitorAccountTracker()
        let disposables = DisposableSet()

        let rootTail = account.postbox.tailChatListView(
            groupId: .root,
            filterPredicate: nil,
            count: 200,
            summaryComponents: .init()
        )
        disposables.add((rootTail |> deliverOn(processingQueue)).start(next: { [weak self] view, _ in
            self?.processChatListView(view, sourceKey: "rootTail", account: account, tracker: tracker)
        }))

        let unpinnedUpperBound = ChatListIndex(pinningIndex: nil, messageIndex: MessageIndex.absoluteUpperBound())
        let rootUnpinned = account.postbox.aroundChatListView(
            groupId: .root,
            filterPredicate: nil,
            index: unpinnedUpperBound,
            count: 100,
            summaryComponents: .init()
        )
        disposables.add((rootUnpinned |> deliverOn(processingQueue)).start(next: { [weak self] view, _ in
            self?.processChatListView(view, sourceKey: "rootUnpinned", account: account, tracker: tracker)
        }))

        let archiveTail = account.postbox.tailChatListView(
            groupId: Namespaces.PeerGroup.archive,
            filterPredicate: nil,
            count: 50,
            summaryComponents: .init()
        )
        disposables.add((archiveTail |> deliverOn(processingQueue)).start(next: { [weak self] view, _ in
            self?.processChatListView(view, sourceKey: "archiveTail", account: account, tracker: tracker)
        }))

        if !targetedPeerIds.isEmpty {
            let peers = targetedPeerIds.map(PeerId.init)
            let targeted = account.postbox.combinedView(keys: [.topChatMessage(peerIds: peers)])
            disposables.add((targeted |> deliverOn(processingQueue)).start(next: { [weak self] combined in
                guard let view = combined.views[.topChatMessage(peerIds: peers)] as? TopChatMessageView else { return }
                self?.processTopMessages(view.messages, sourceKey: "targeted", account: account, tracker: tracker)
            }))
        }

        monitorDisposables.set(disposables, forKey: account.id)
    }

    private func processChatListView(_ view: ChatListView, sourceKey: String, account: Account, tracker: KeywordMonitorAccountTracker) {
        let isSeed = !tracker.seededSources.contains(sourceKey)
        var pendingBursts: [(peerId: PeerId, previous: MessageId, top: Message)] = []
        var immediateMessages: [Message] = []

        for entry in view.entries {
            guard case let .MessageEntry(data) = entry else { continue }
            guard let topMessage = data.messages.max(by: { $0.id < $1.id }) else { continue }
            guard topMessage.id.namespace == Namespaces.Message.Cloud else { continue }
            let peerId = topMessage.id.peerId

            if isSeed {
                if let existing = tracker.highWaterByPeer[peerId] {
                    if topMessage.id > existing {
                        tracker.highWaterByPeer[peerId] = topMessage.id
                    }
                } else {
                    tracker.highWaterByPeer[peerId] = topMessage.id
                }
                continue
            }

            let previous = tracker.highWaterByPeer[peerId]
            if let previous, topMessage.id <= previous {
                continue
            }
            tracker.highWaterByPeer[peerId] = topMessage.id

            if let previous {
                if topMessage.id.id > previous.id + 1 {
                    pendingBursts.append((peerId: peerId, previous: previous, top: topMessage))
                } else {
                    immediateMessages.append(contentsOf: data.messages.filter { $0.id.namespace == Namespaces.Message.Cloud && $0.id > previous })
                }
            } else if topMessage.timestamp >= tracker.seedTimestamp - 30 {
                immediateMessages.append(contentsOf: data.messages.filter { $0.id.namespace == Namespaces.Message.Cloud })
            }
        }

        if isSeed {
            tracker.seededSources.insert(sourceKey)
            return
        }

        if !immediateMessages.isEmpty {
            evaluateMessages(immediateMessages.sorted { $0.id < $1.id }, account: account, tracker: tracker)
        }

        if !pendingBursts.isEmpty {
            fetchAndEvaluateBursts(pendingBursts, account: account, tracker: tracker)
        }
    }

    private func processTopMessages(_ messages: [PeerId: Message], sourceKey: String, account: Account, tracker: KeywordMonitorAccountTracker) {
        let isSeed = !tracker.seededSources.contains(sourceKey)
        var pendingBursts: [(peerId: PeerId, previous: MessageId, top: Message)] = []
        var immediateMessages: [Message] = []

        for (peerId, topMessage) in messages {
            guard topMessage.id.namespace == Namespaces.Message.Cloud else { continue }
            if isSeed {
                if let existing = tracker.highWaterByPeer[peerId] {
                    if topMessage.id > existing {
                        tracker.highWaterByPeer[peerId] = topMessage.id
                    }
                } else {
                    tracker.highWaterByPeer[peerId] = topMessage.id
                }
                continue
            }

            let previous = tracker.highWaterByPeer[peerId]
            if let previous, topMessage.id <= previous {
                continue
            }
            tracker.highWaterByPeer[peerId] = topMessage.id

            if let previous {
                if topMessage.id.id > previous.id + 1 {
                    pendingBursts.append((peerId: peerId, previous: previous, top: topMessage))
                } else {
                    immediateMessages.append(topMessage)
                }
            } else if topMessage.timestamp >= tracker.seedTimestamp - 30 {
                immediateMessages.append(topMessage)
            }
        }

        if isSeed {
            tracker.seededSources.insert(sourceKey)
            return
        }

        if !immediateMessages.isEmpty {
            evaluateMessages(immediateMessages.sorted { $0.id < $1.id }, account: account, tracker: tracker)
        }

        if !pendingBursts.isEmpty {
            fetchAndEvaluateBursts(pendingBursts, account: account, tracker: tracker)
        }
    }

    private func fetchAndEvaluateBursts(_ bursts: [(peerId: PeerId, previous: MessageId, top: Message)], account: Account, tracker: KeywordMonitorAccountTracker) {
        let signal = account.postbox.transaction { transaction -> [Message] in
            var collected: [Message] = []
            for burst in bursts {
                let lowerBound = MessageIndex.lowerBound(peerId: burst.peerId, namespace: burst.top.id.namespace)
                let fetched = transaction.getMessages(
                    peerId: burst.peerId,
                    namespace: burst.top.id.namespace,
                    from: MessageIndex(burst.top),
                    includeFrom: true,
                    to: lowerBound,
                    limit: 32
                )
                let newer = fetched.filter { $0.id > burst.previous }
                if newer.isEmpty {
                    collected.append(burst.top)
                } else {
                    collected.append(contentsOf: newer)
                }
            }
            return collected
        }
        let token = MetaDisposable()
        deliveryDisposables.add(token)
        token.set((signal |> deliverOn(processingQueue)).start(next: { [weak self] messages in
            self?.evaluateMessages(messages.sorted { $0.id < $1.id }, account: account, tracker: tracker)
        }, completed: { [weak self, weak token] in
            if let token { self?.deliveryDisposables.remove(token) }
        }))
    }

    private func evaluateMessages(_ messages: [Message], account: Account, tracker: KeywordMonitorAccountTracker) {
        let accountPeerId = account.peerId.toInt64()
        let config = RegramPreferences.shared.settings(accountId: accountPeerId).keywordMonitorConfig
        guard config.isMonitoringActive else { return }

        let visibility = HiddenChatsContext.context(for: account).current

        for message in messages {
            guard message.timestamp >= tracker.seedTimestamp - 120 else { continue }
            guard visibility.allowsActivity(from: message) else { continue }

            let dedupKey = "\(accountPeerId)_\(message.id.string)"
            guard !tracker.deduplicator.contains(dedupKey) else { continue }

            let recordKey = RGBookmarkMessageId(
                peerId: message.id.peerId.toInt64(),
                namespace: message.id.namespace,
                id: message.id.id
            )
            guard !RGKeywordMonitorHistory.shared.contains(accountId: accountPeerId, messageId: recordKey) else {
                tracker.deduplicator.record(dedupKey)
                continue
            }

            let peer = message.peers[message.id.peerId]
            let peerKind = keywordMonitorPeerKind(for: peer)
            let isIncoming = message.flags.contains(.Incoming)
            let isOwnAuthor = message.author?.id == account.peerId

            guard keywordMonitorShouldEvaluate(
                isIncoming: isIncoming,
                isOwnAuthor: isOwnAuthor,
                isImported: message.isImported,
                wasScheduled: message.wasScheduled,
                isMuted: false,
                peerKind: peerKind,
                config: config
            ) else {
                continue
            }

            let text = keywordMonitorExtractText(from: message)
            guard !text.isEmpty else { continue }

            let matches = RGKeywordMonitorMatcher.matchAll(
                text: text,
                peerId: message.id.peerId.toInt64(),
                config: config
            )
            guard let firstMatch = matches.first else { continue }

            tracker.deduplicator.record(dedupKey)
            dispatchMatchedMessage(
                message: message,
                text: text,
                matches: matches,
                firstMatch: firstMatch,
                config: config,
                account: account
            )
        }
    }

    private func dispatchMatchedMessage(
        message: Message,
        text: String,
        matches: [RGKeywordMonitorMatch],
        firstMatch: RGKeywordMonitorMatch,
        config: RGKeywordMonitorConfig,
        account: Account
    ) {
        let accountPeerId = account.peerId.toInt64()
        let peerId = message.id.peerId

        let contextSignal = account.postbox.transaction { transaction -> (Peer?, Peer?, Bool) in
            let peer = transaction.getPeer(peerId) ?? message.peers[peerId]
            let accountPeer = transaction.getPeer(account.peerId)
            let peerSettings = transaction.getPeerNotificationSettings(id: peerId) as? TelegramPeerNotificationSettings
            let isMuted = peerSettings?.isMuted ?? false
            return (peer, accountPeer, isMuted)
        }

        let pipeline = combineLatest(contextSignal, screenLocked |> take(1))
            |> mapToSignal { peerData, screenIsLocked -> Signal<(Peer?, Peer?, Bool, CGImage?), NoError> in
                let (peer, accountPeer, isMuted) = peerData
                if config.ignoreMutedChats && isMuted {
                    return .complete()
                }
                if let avatarPeer = peer ?? message.author {
                    return peerAvatarImage(
                        account: account,
                        photo: .peer(
                            avatarPeer,
                            avatarPeer.smallProfileImage,
                            avatarPeer.namePeerColor,
                            TelegramUtilsHooks.shared.peerLetters(avatarPeer),
                            message,
                            nil
                        ),
                        genCap: false
                    )
                    |> take(1)
                    |> timeout(2.0, queue: self.processingQueue, alternate: .single((nil, false)))
                    |> map { imageData in
                        (peer, accountPeer, screenIsLocked, imageData.0)
                    }
                }
                return .single((peer, accountPeer, screenIsLocked, nil))
            }
            |> deliverOnMainQueue

        let token = MetaDisposable()
        deliveryDisposables.add(token)
        token.set(pipeline.start(next: { [weak self] peer, accountPeer, screenIsLocked, avatarImage in
            guard let self else { return }

            let language = appCurrentLanguage.primaryLanguage.languageCode
            let remark = RGGroupRemarks.shared.name(accountId: accountPeerId, peerId: peerId.toInt64())
            let chatTitle = remark ?? peer?.displayTitle ?? regramLocalizedString("KeywordMonitor.Title", languageCode: language)
            let senderName: String
            if let author = message.author, author.id != peerId {
                senderName = author.displayTitle
            } else if let peer {
                senderName = peer.displayTitle
            } else {
                senderName = regramLocalizedString("KeywordMonitor.UnknownSender", languageCode: language)
            }

            let snippet = RGKeywordMonitorMatcher.snippet(for: text, matchRange: firstMatch.utf16Range, maxLength: 180)
            let matchedKeywords = matches.map(\.rule.label)
            let recordId = RGBookmarkMessageId(
                peerId: peerId.toInt64(),
                namespace: message.id.namespace,
                id: message.id.id
            )
            let record = RGKeywordMonitorRecord(
                messageId: recordId,
                threadId: message.threadId,
                chatTitle: chatTitle,
                senderName: senderName,
                senderId: message.author?.id.toInt64(),
                matchedKeywords: matchedKeywords,
                matchedText: firstMatch.matchedText,
                snippet: snippet,
                messageTimestamp: message.timestamp
            )
            let inserted = RGKeywordMonitorHistory.shared.append(accountId: accountPeerId, record: record)
            guard inserted else { return }

            let hooks = RegramKeywordMonitorHooks.shared
            let isKeyWindow = hooks.isKeyWindow(account.id) == true
            let focusedPeer = hooks.currentFocusedPeer(account.id)
            let isActiveChatFocused = isKeyWindow && focusedPeer == peerId
            let decision = keywordMonitorAlertDecision(
                isActiveChatFocused: isActiveChatFocused,
                screenIsLocked: screenIsLocked,
                config: config
            )

            let keywordBadge = matchedKeywords.prefix(2).joined(separator: ", ")
            let accountCount = self.currentAccountCount()

            if decision.systemNotification {
                let notification = NSUserNotification()
                notification.identifier = "regram_kw_\(account.id.int64)_\(message.id.string)"

                if screenIsLocked {
                    notification.title = appName
                    notification.subtitle = nil
                    notification.informativeText = L.notification.lockedPreview
                    notification.contentImage = nil
                    notification.soundName = nil
                } else {
                    var title = "🔔 \(chatTitle)"
                    if accountCount > 1, let accountPeer {
                        title += " → \(accountPeer.addressName ?? accountPeer.displayTitle)"
                    }
                    let subtitle: String
                    if let author = message.author, author.id != peerId {
                        subtitle = "\(senderName) · [\(keywordBadge)]"
                    } else {
                        subtitle = "[\(keywordBadge)]"
                    }
                    notification.title = title
                    notification.subtitle = subtitle
                    notification.informativeText = snippet
                    if let avatarImage {
                        notification.contentImage = NSImage(cgImage: avatarImage, size: NSMakeSize(50, 50))
                    }
                    notification.soundName = decision.playSound ? "default" : nil
                }

                notification.hasReplyButton = false
                notification.hasActionButton = false
                notification.userInfo = keywordMonitorUserInfo(
                    accountId: account.id,
                    messageId: message.id,
                    threadId: message.threadId,
                    timestamp: Int32(Date().timeIntervalSince1970)
                )

                let visibility = HiddenChatsContext.context(for: account).current
                if visibility.allowsActivity(from: peerId) {
                    if visibility.hiddenPeerIds.contains(peerId) {
                        notification.title = appName
                        notification.subtitle = nil
                        notification.informativeText = L.notification.lockedPreview
                        notification.contentImage = nil
                    }
                    hooks.deliver(notification)
                }
            }

            if decision.inAppBanner {
                let bannerTitle = "\(chatTitle) · [\(keywordBadge)]"
                let bannerBody: String
                if let author = message.author, author.id != peerId {
                    bannerBody = "\(senderName): \(snippet)"
                } else {
                    bannerBody = snippet
                }
                hooks.presentBanner(account.id, bannerTitle, bannerBody, message.id, message.threadId)
            }
        }, completed: { [weak self, weak token] in
            if let token { self?.deliveryDisposables.remove(token) }
        }))
    }

    private func currentAccountCount() -> Int {
        stateLock.lock()
        defer { stateLock.unlock() }
        return activeAccountCount
    }
}
