import Foundation
import Postbox
import TelegramCore
import MessageTextUtils
import RegramCore

public struct RegramMessageFilterPayload: Equatable {
    private struct RichPage {
        let page: InstantPage
        let blocks: [InstantPageBlock]
    }
    private let messageId: MessageId
    private let version: UInt32
    private let text: String
    private let authorId: PeerId?
    private let forwardedAuthorIds: [PeerId]
    private let incoming: Bool
    private let revoked: Bool
    private let authorIsBot: Bool
    private let richPages: [RichPage]

    fileprivate struct CacheIdentity {
        private final class WeakPage {
            weak var page: InstantPage?
            init(_ page: InstantPage) { self.page = page }
        }
        private let text: String
        private let authorId: PeerId?
        private let forwardedAuthorIds: [PeerId]
        private let incoming: Bool
        private let revoked: Bool
        private let authorIsBot: Bool
        private let pages: [WeakPage]
        let cost: Int

        init(_ payload: RegramMessageFilterPayload) {
            text = payload.text
            authorId = payload.authorId
            forwardedAuthorIds = payload.forwardedAuthorIds
            incoming = payload.incoming
            revoked = payload.revoked
            authorIsBot = payload.authorIsBot
            pages = payload.richPages.map { WeakPage($0.page) }
            cost = text.utf8.count + pages.count * 48 + forwardedAuthorIds.count * 8 + 128
        }

        func matches(_ payload: RegramMessageFilterPayload) -> Bool {
            guard text == payload.text, authorId == payload.authorId, forwardedAuthorIds == payload.forwardedAuthorIds, incoming == payload.incoming, revoked == payload.revoked, authorIsBot == payload.authorIsBot, pages.count == payload.richPages.count else { return false }
            return zip(pages, payload.richPages).allSatisfy { previous, current in
                guard let page = previous.page else { return false }
                return page === current.page || page.blocks == current.blocks
            }
        }
    }

    public init(_ message: Message) {
        messageId = message.id
        version = message.stableVersion
        text = message.text
        authorId = message.author?.id
        forwardedAuthorIds = regramForwardedPeerIds(message)
        incoming = message.flags.contains(.Incoming)
        revoked = message.rgIsRevoked
        authorIsBot = (message.author as? TelegramUser)?.botInfo != nil
        richPages = message.attributes.compactMap { attribute in
            guard let rich = attribute as? RichTextMessageAttribute else { return nil }
            let page = rich.fullInstantPage ?? rich.instantPage
            return RichPage(page: page, blocks: page.blocks)
        }
    }

    fileprivate func filterText() -> String {
        var result = text
        for page in richPages { result += "\n" + regramBlockText(page.blocks) }
        return result
    }

    public func shouldHide(accountId: Int64, filter: RegramFilterSnapshot, revision: Int64) -> Bool {
        if revoked && !filter.shouldRetainRevokedMessage(peerId: messageId.peerId.toInt64(), authorIsBot: authorIsBot) { return true }
        guard incoming, !filter.isEmpty else { return false }
        let key = RegramMessageVisibilityCache.Key(accountId: accountId, messageId: messageId)
        if let hidden = RegramMessageVisibilityCache.shared.value(key, version: version, revision: revision, payload: self) { return hidden }
        let decision = filter.decision(peerId: messageId.peerId.toInt64(), authorId: authorId?.toInt64(), forwardedAuthorIds: forwardedAuthorIds.map { $0.toInt64() }, incoming: true, text: { filterText() })
        let hidden = decision == .hide
        RegramMessageVisibilityCache.shared.store(hidden, key: key, version: version, revision: revision, payload: self)
        return hidden
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        guard lhs.messageId == rhs.messageId, lhs.version == rhs.version, lhs.text == rhs.text, lhs.authorId == rhs.authorId, lhs.forwardedAuthorIds == rhs.forwardedAuthorIds, lhs.incoming == rhs.incoming, lhs.revoked == rhs.revoked, lhs.authorIsBot == rhs.authorIsBot, lhs.richPages.count == rhs.richPages.count else { return false }
        return zip(lhs.richPages, rhs.richPages).allSatisfy { $0.page === $1.page || $0.blocks == $1.blocks }
    }
}

private final class RegramMessageVisibilityCache {
    struct Key: Hashable {
        let accountId: Int64
        let messageId: MessageId
    }
    struct Value {
        let version: UInt32
        let revision: Int64
        let payload: RegramMessageFilterPayload.CacheIdentity
        let hidden: Bool
    }
    static let shared = RegramMessageVisibilityCache()
    private let lock = NSLock()
    private var values: [Key: Value] = [:]
    private var cost = 0
    private var evictionKeys: [Key] = []
    private var evictionOffset = 0

    func value(_ key: Key, version: UInt32, revision: Int64, payload: RegramMessageFilterPayload) -> Bool? {
        lock.lock()
        let value = values[key]
        lock.unlock()
        guard let value, value.version == version, value.revision == revision, value.payload.matches(payload) else { return nil }
        return value.hidden
    }

    func store(_ hidden: Bool, key: Key, version: UInt32, revision: Int64, payload: RegramMessageFilterPayload) {
        let identity = RegramMessageFilterPayload.CacheIdentity(payload)
        guard identity.cost <= 64 * 1024 else { return }
        var removed: [Value] = []
        lock.lock()
        let isNew = values[key] == nil
        while (isNew && values.count >= 4096) || cost - (values[key]?.payload.cost ?? 0) + identity.cost > 4 * 1024 * 1024 {
            guard evictionOffset < evictionKeys.count else { break }
            let victim = evictionKeys[evictionOffset]
            evictionOffset += 1
            if victim == key {
                evictionKeys.append(victim)
            } else if let value = values.removeValue(forKey: victim) {
                cost -= value.payload.cost
                removed.append(value)
            }
        }
        let previous = values.updateValue(Value(version: version, revision: revision, payload: identity, hidden: hidden), forKey: key)
        if isNew { evictionKeys.append(key) }
        if evictionOffset > 512, evictionOffset * 2 > evictionKeys.count {
            evictionKeys.removeFirst(evictionOffset)
            evictionOffset = 0
        }
        cost += identity.cost - (previous?.payload.cost ?? 0)
        lock.unlock()
        withExtendedLifetime(removed) {}
        withExtendedLifetime(previous) {}
    }
}

private func regramJoinNonEmpty(_ parts: [String], separator: String = "\n") -> String {
    parts.filter { !$0.isEmpty }.joined(separator: separator)
}

private func regramBlockText(_ blocks: [InstantPageBlock], depth: Int = 0) -> String {
    guard depth < 64 else { return "" }
    return regramJoinNonEmpty(blocks.map { block -> String in
        switch block {
        case let .title(text), let .subtitle(text), let .header(text), let .subheader(text), let .paragraph(text), let .footer(text), let .kicker(text), let .thinking(text): return text.plainText
        case let .heading(text, _), let .preformatted(text, _), let .authorDate(text, _): return text.plainText
        case let .formula(latex): return latex
        case let .blockQuote(inner, caption, _): return regramJoinNonEmpty([regramBlockText(inner, depth: depth + 1), caption.plainText])
        case let .pullQuote(text, caption): return regramJoinNonEmpty([text.plainText, caption.plainText])
        case let .cover(inner): return regramBlockText([inner], depth: depth + 1)
        case let .list(items, _):
            return regramJoinNonEmpty(items.map { item -> String in
                switch item {
                case let .text(text, _, _): return text.plainText
                case let .blocks(inner, _, _): return regramBlockText(inner, depth: depth + 1)
                case .unknown: return ""
                }
            })
        case let .table(title, rows, _, _, _):
            let rowTexts = rows.map { row in
                row.cells.compactMap { $0.text?.plainText }.filter { !$0.isEmpty }.joined(separator: "\t")
            }
            return regramJoinNonEmpty([title.plainText] + rowTexts)
        case let .details(title, inner, _): return regramJoinNonEmpty([title.plainText, regramBlockText(inner, depth: depth + 1)])
        case let .postEmbed(_, _, _, _, _, inner, caption), let .collage(inner, caption), let .slideshow(inner, caption):
            return regramJoinNonEmpty([regramBlockText(inner, depth: depth + 1), caption.text.plainText, caption.credit.plainText])
        case let .image(_, caption, _, _, _), let .video(_, caption, _, _, _), let .audio(_, caption), let .document(_, caption), let .webEmbed(_, _, _, caption, _, _, _), let .map(_, _, _, _, caption):
            return regramJoinNonEmpty([caption.text.plainText, caption.credit.plainText])
        case let .buttonRow(_, buttons): return regramJoinNonEmpty(buttons.map { $0.text.plainText }, separator: " ")
        case let .relatedArticles(title, articles):
            let articleTexts = articles.map { regramJoinNonEmpty([$0.title ?? "", $0.description ?? ""]) }
            return regramJoinNonEmpty([title.plainText] + articleTexts)
        default: return ""
        }
    })
}

public func regramRichPlainText(from page: InstantPage) -> String {
    regramBlockText(page.blocks)
}

public func regramMessageText(_ message: Message) -> String {
    var parts: [String] = []
    if !message.text.isEmpty { parts.append(message.text) }
    for attribute in message.attributes {
        if let rich = attribute as? RichTextMessageAttribute {
            let richText = regramRichPlainText(from: rich.fullInstantPage ?? rich.instantPage)
            if !richText.isEmpty { parts.append(richText) }
        }
    }
    return parts.joined(separator: "\n")
}

public func regramForwardedPeerIds(_ message: Message) -> [PeerId] {
    guard let forwardInfo = message.forwardInfo else { return [] }
    var result: [PeerId] = []
    if let source = forwardInfo.source?.id {
        result.append(source)
    }
    if let sourceMessagePeerId = forwardInfo.sourceMessageId?.peerId, !result.contains(sourceMessagePeerId) {
        result.append(sourceMessagePeerId)
    }
    if let author = forwardInfo.author?.id, !result.contains(author) {
        result.append(author)
    }
    return result
}

public func regramShouldHideMessage(_ message: Message, accountId: Int64, temporaryReveal: Bool = true) -> Bool {
    let message = rgAdOriginalMessage(message)
    let peerId = message.id.peerId.toInt64()
    let captured = RegramPreferences.shared.captureFilter(accountId: accountId)
    if message.rgIsRevoked && !captured.filter.shouldRetainRevokedMessage(peerId: peerId, authorIsBot: (message.author as? TelegramUser)?.botInfo != nil) { return true }
    if temporaryReveal, RegramTemporaryReveal.shared.isRevealed(accountId: accountId, peerId: peerId) { return false }
    return regramShouldHideMessage(message, accountId: accountId, filter: captured.filter, revision: captured.revision)
}

public func regramShouldHideMessage(_ message: Message, accountId: Int64, filter: RegramFilterSnapshot, revision: Int64) -> Bool {
    let message = rgAdOriginalMessage(message)
    if !message.rgIsRevoked && (filter.isEmpty || !message.flags.contains(.Incoming)) { return false }
    let payload = RegramMessageFilterPayload(message)
    return payload.shouldHide(accountId: accountId, filter: filter, revision: revision)
}
