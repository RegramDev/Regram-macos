import Foundation
import Postbox
import TelegramCore
import SwiftSignalKit
import MessageUtils
import RegramCore
import RegramServices

public enum ChatHistoryTranslationSource {
    case richMessage(MessageId?, InstantPage?)
    case poll(MessageId?)
    case message(MessageId?)
    case selectedText
    case transcription(MessageId?)

    public var messageId: MessageId? {
        switch self {
        case let .richMessage(id, _), let .poll(id), let .message(id), let .transcription(id): return id
        case .selectedText: return nil
        }
    }
}

public func regramSupportsSelectedTranslationProvider(_ message: Message) -> Bool {
    regramSupportsSelectedTranslationProvider(message, cachedData: nil)
}

public func regramSupportsSelectedTranslationProvider(_ message: Message, cachedData: CachedPeerData?) -> Bool {
    message.id.peerId.namespace != Namespaces.Peer.SecretChat && !message.containsSecretMedia && !message.isCopyProtected(cachedData: cachedData) && !message.media.contains { $0 is TelegramMediaPaidContent || $0 is TelegramMediaExpiredContent } && !message.attributes.contains { $0 is AutoremoveTimeoutMessageAttribute || $0 is AutoclearTimeoutMessageAttribute || $0 is RGRevokedMessageAttribute }
}

func regramUsesNativeTranslation(_ message: Message) -> Bool {
    !regramSupportsSelectedTranslationProvider(message)
}

func regramTranslationCacheIdentity(_ identity: String, tone: TranslationTone = .neutral) -> String {
    identity + "\nselected-provider-v2:" + tone.rawValue
}

final class RegramTranslationPresentation {
    private let settings: RegramAccountSettings
    private let tone: TranslationTone
    private lazy var identity = settings.translationIdentity
    private lazy var selectedIdentity = regramTranslationCacheIdentity(identity, tone: tone)

    init(settings: RegramAccountSettings, tone: TranslationTone = .neutral) {
        self.settings = settings
        self.tone = tone
    }

    func matches(_ message: Message) -> Bool {
        guard let stamp = message.attributes.first(where: { $0 is RegramTranslationMessageAttribute }) as? RegramTranslationMessageAttribute else { return false }
        return stamp.configuration == selectedIdentity
    }

    func quickLanguage(_ message: Message) -> String? {
        guard let stamp = message.attributes.first(where: { $0 is RegramTranslationMessageAttribute }) as? RegramTranslationMessageAttribute,
              let language = stamp.quickToLang, !language.isEmpty, stamp.configuration == identity,
              message.translationAttribute(toLang: language) != nil else { return nil }
        return language
    }

    func hidesQuickTranslation(_ message: Message) -> Bool {
        guard let stamp = message.attributes.first(where: { $0 is RegramTranslationMessageAttribute }) as? RegramTranslationMessageAttribute,
              stamp.quickToLang == "" else { return false }
        return stamp.configuration == identity
    }
}

func regramTranslationMatches(_ message: Message, settings: RegramAccountSettings, tone: TranslationTone = .neutral) -> Bool {
    RegramTranslationPresentation(settings: settings, tone: tone).matches(message)
}

public func regramQuickTranslationLanguage(_ message: Message, settings: RegramAccountSettings) -> String? {
    RegramTranslationPresentation(settings: settings).quickLanguage(message)
}

public func regramPanguInstantPage(_ page: InstantPage) -> InstantPage {
    guard let blocks = try? page.blocks.map({ block in
        try regramMapInstantPageBlock(block, depth: 0) { RGFeaturePangu.transform($0).text }
    }) else {
        return page
    }
    return InstantPage(blocks: blocks, media: page.media, isComplete: page.isComplete, rtl: page.rtl, url: page.url, views: page.views)
}

private enum RegramTranslationPlanError: Error {
    case invalid
}

private func regramMapRichText(_ value: RichText, depth: Int, transform: (String) throws -> String) throws -> RichText {
    guard depth <= 64 else { throw RegramTranslationPlanError.invalid }
    func map(_ text: RichText) throws -> RichText { try regramMapRichText(text, depth: depth + 1, transform: transform) }
    switch value {
    case let .plain(text): return .plain(try transform(text))
    case let .bold(text): return .bold(try map(text))
    case let .italic(text): return .italic(try map(text))
    case let .underline(text): return .underline(try map(text))
    case let .strikethrough(text): return .strikethrough(try map(text))
    case let .url(text, url, webpageId): return .url(text: try map(text), url: url, webpageId: webpageId)
    case let .concat(texts): return .concat(try texts.map(map))
    case let .subscript(text): return .subscript(try map(text))
    case let .superscript(text): return .superscript(try map(text))
    case let .marked(text): return .marked(try map(text))
    case let .anchor(text, name): return .anchor(text: try map(text), name: name)
    case let .textSpoiler(text): return .textSpoiler(text: try map(text))
    case let .textButton(button): return .textButton(InstantPageButton(text: try map(button.text), action: button.action, color: button.color, isLink: button.isLink))
    case let .email(text, email): return text.plainText.caseInsensitiveCompare(email) == .orderedSame ? value : .email(text: try map(text), email: email)
    case let .phone(text, phone): return text.plainText == phone ? value : .phone(text: try map(text), phone: phone)
    case .empty, .fixed, .image, .formula, .textCustomEmoji, .textAutoEmail, .textAutoPhone, .textAutoUrl, .textBankCard, .textTonAddress, .textBotCommand, .textCashtag, .textHashtag, .textMention, .textMentionName, .textDate:
        return value
    }
}

private func regramMapInstantPageBlock(_ value: InstantPageBlock, depth: Int, transform: (String) throws -> String) throws -> InstantPageBlock {
    guard depth <= 64 else { throw RegramTranslationPlanError.invalid }
    func rich(_ text: RichText) throws -> RichText { try regramMapRichText(text, depth: depth + 1, transform: transform) }
    func block(_ value: InstantPageBlock) throws -> InstantPageBlock { try regramMapInstantPageBlock(value, depth: depth + 1, transform: transform) }
    func caption(_ value: InstantPageCaption) throws -> InstantPageCaption { try InstantPageCaption(text: rich(value.text), credit: rich(value.credit)) }
    switch value {
    case let .title(text): return .title(try rich(text))
    case let .subtitle(text): return .subtitle(try rich(text))
    case let .header(text): return .header(try rich(text))
    case let .subheader(text): return .subheader(try rich(text))
    case let .heading(text, level): return .heading(text: try rich(text), level: level)
    case let .paragraph(text): return .paragraph(try rich(text))
    case let .footer(text): return .footer(try rich(text))
    case let .list(items, ordered): return .list(items: try items.map { item in
        switch item {
        case .unknown: return .unknown
        case let .text(text, number, checked): return .text(try rich(text), number, checked)
        case let .blocks(blocks, number, checked): return .blocks(try blocks.map(block), number, checked)
        }
    }, ordered: ordered)
    case let .blockQuote(blocks, text, collapsed): return .blockQuote(blocks: try blocks.map(block), caption: try rich(text), collapsed: collapsed)
    case let .pullQuote(text, textCaption): return .pullQuote(text: try rich(text), caption: try rich(textCaption))
    case let .image(id, valueCaption, url, webpageId, spoiler): return .image(id: id, caption: try caption(valueCaption), url: url, webpageId: webpageId, spoiler: spoiler)
    case let .video(id, valueCaption, autoplay, loop, spoiler): return .video(id: id, caption: try caption(valueCaption), autoplay: autoplay, loop: loop, spoiler: spoiler)
    case let .audio(id, valueCaption): return .audio(id: id, caption: try caption(valueCaption))
    case let .document(id, valueCaption): return .document(id: id, caption: try caption(valueCaption))
    case let .buttonRow(alignment, buttons): return .buttonRow(alignment: alignment, buttons: try buttons.map { button in InstantPageButton(text: try rich(button.text), action: button.action, color: button.color, isLink: button.isLink) })
    case let .cover(value): return .cover(try block(value))
    case let .webEmbed(url, html, dimensions, valueCaption, stretchToWidth, allowScrolling, coverId): return .webEmbed(url: url, html: html, dimensions: dimensions, caption: try caption(valueCaption), stretchToWidth: stretchToWidth, allowScrolling: allowScrolling, coverId: coverId)
    case let .postEmbed(url, webpageId, avatarId, author, date, blocks, valueCaption): return .postEmbed(url: url, webpageId: webpageId, avatarId: avatarId, author: author, date: date, blocks: try blocks.map(block), caption: try caption(valueCaption))
    case let .collage(items, valueCaption): return .collage(items: try items.map(block), caption: try caption(valueCaption))
    case let .slideshow(items, valueCaption): return .slideshow(items: try items.map(block), caption: try caption(valueCaption))
    case let .kicker(text): return .kicker(try rich(text))
    case let .thinking(text): return .thinking(try rich(text))
    case let .table(title, rows, bordered, striped, compact): return .table(title: try rich(title), rows: try rows.map { row in
        InstantPageTableRow(cells: try row.cells.map { cell in
            InstantPageTableCell(text: try cell.text.map(rich), header: cell.header, alignment: cell.alignment, verticalAlignment: cell.verticalAlignment, colspan: cell.colspan, rowspan: cell.rowspan)
        })
    }, bordered: bordered, striped: striped, compact: compact)
    case let .details(title, blocks, expanded): return .details(title: try rich(title), blocks: try blocks.map(block), expanded: expanded)
    case let .relatedArticles(title, articles): return .relatedArticles(title: try rich(title), articles: try articles.map { article in
        InstantPageRelatedArticle(url: article.url, webpageId: article.webpageId, title: try article.title.map(transform), description: try article.description.map(transform), photoId: article.photoId, author: article.author, date: article.date)
    })
    case let .map(latitude, longitude, zoom, dimensions, valueCaption): return .map(latitude: latitude, longitude: longitude, zoom: zoom, dimensions: dimensions, caption: try caption(valueCaption))
    case .unsupported, .authorDate, .formula, .preformatted, .divider, .anchor, .channelBanner:
        return value
    }
}

struct RegramMessageTranslationPlan {
    struct Text {
        let text: String
        let entities: [MessageTextEntity]
    }
    private enum Content {
        case plain
        case rich(InstantPage)
        case poll(Int, Bool)
    }
    let texts: [Text]
    private let content: Content

    private static func isTranslatableRichLeaf(_ text: String) -> Bool {
        text.unicodeScalars.contains(where: CharacterSet.letters.contains)
    }

    init(message: Message) throws {
        if let rich = message.attributes.compactMap({ $0 as? RichTextMessageAttribute }).first {
            let page = rich.fullInstantPage ?? rich.instantPage
            var texts: [Text] = []
            var length = 0
            _ = try page.blocks.map { block in
                try regramMapInstantPageBlock(block, depth: 0) { text in
                    length += text.utf16.count
                    guard length <= 25_000 else { throw RegramTranslationPlanError.invalid }
                    guard Self.isTranslatableRichLeaf(text) else { return text }
                    guard texts.count < 1024 else { throw RegramTranslationPlanError.invalid }
                    texts.append(Text(text: text, entities: []))
                    return text
                }
            }
            self.texts = texts
            self.content = .rich(page)
        } else if let poll = message.media.compactMap({ $0 as? TelegramMediaPoll }).first {
            var texts = [Text(text: poll.text, entities: poll.textEntities)] + poll.options.map { Text(text: $0.text, entities: $0.entities) }
            if let solution = poll.results.solution { texts.append(Text(text: solution.text, entities: solution.entities)) }
            guard texts.count <= 256, texts.reduce(0, { $0 + $1.text.utf16.count }) <= 25_000 else { throw RegramTranslationPlanError.invalid }
            self.texts = texts
            self.content = .poll(poll.options.count, poll.results.solution != nil)
        } else {
            guard message.text.utf16.count <= 25_000 else { throw RegramTranslationPlanError.invalid }
            self.texts = [Text(text: message.text, entities: message.attributes.compactMap { $0 as? TextEntitiesMessageAttribute }.first?.entities ?? [])]
            self.content = .plain
        }
    }

    var hasContent: Bool {
        texts.contains { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    func attribute(translations: [TranslationMessageAttribute.Additional], toLang: String) throws -> TranslationMessageAttribute {
        guard translations.count == texts.count,
              zip(texts, translations).allSatisfy({ source, result in source.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { throw RegramTranslationPlanError.invalid }
        switch content {
        case .plain:
            guard let first = translations.first else { throw RegramTranslationPlanError.invalid }
            return TranslationMessageAttribute(text: first.text, entities: first.entities, toLang: toLang)
        case let .poll(options, hasSolution):
            return TranslationMessageAttribute(text: translations[0].text, entities: translations[0].entities, additional: Array(translations[1..<(options + 1)]), pollSolution: hasSolution ? translations.last : nil, toLang: toLang)
        case let .rich(page):
            var index = 0
            let blocks = try page.blocks.map { block in
                try regramMapInstantPageBlock(block, depth: 0) { source in
                    guard Self.isTranslatableRichLeaf(source) else { return source }
                    guard index < translations.count else { throw RegramTranslationPlanError.invalid }
                    defer { index += 1 }
                    return translations[index].text
                }
            }
            guard index == translations.count else { throw RegramTranslationPlanError.invalid }
            let rtl = Locale.characterDirection(forLanguage: RegramChatLanguagePolicy.targetCode(toLang)) == .rightToLeft
            let translated = InstantPage(blocks: blocks, media: page.media, isComplete: page.isComplete, rtl: rtl, url: page.url, views: page.views)
            return TranslationMessageAttribute(text: "", entities: [], toLang: toLang, instantPage: translated)
        }
    }
}

private func regramSplitSurroundingWhitespace(_ text: String) -> (leading: String, core: String, trailing: String) {
    let scalars = text.unicodeScalars
    var start = scalars.startIndex
    while start < scalars.endIndex, CharacterSet.whitespacesAndNewlines.contains(scalars[start]) {
        start = scalars.index(after: start)
    }
    var end = scalars.endIndex
    while end > start {
        let previous = scalars.index(before: end)
        guard CharacterSet.whitespacesAndNewlines.contains(scalars[previous]) else { break }
        end = previous
    }
    return (String(scalars[..<start]), String(scalars[start..<end]), String(scalars[end..<scalars.endIndex]))
}

private func regramRestoreSurroundingWhitespace(_ translated: String, source: (leading: String, core: String, trailing: String)) -> String {
    guard !source.leading.isEmpty || !source.trailing.isEmpty else { return translated }
    let trimmed = regramSplitSurroundingWhitespace(translated).core
    guard !trimmed.isEmpty else { return translated }
    return source.leading + trimmed + source.trailing
}

public func regramMergeRichTranslationMedia(translated: InstantPage, original: InstantPage) -> InstantPage {
    let media = original.media.merging(translated.media, uniquingKeysWith: { _, new in new })
    let url = translated.url.isEmpty ? original.url : translated.url
    return InstantPage(blocks: translated.blocks, media: media, isComplete: translated.isComplete, rtl: translated.rtl, url: url, views: translated.views ?? original.views)
}

func regramHasSelectedTranslationContent(_ message: Message) -> Bool {
    (try? RegramMessageTranslationPlan(message: message).hasContent) ?? false
}

func regramTranslateMessageBatch(messages: [Message], to: String, isCurrent: @escaping () -> Bool, concurrency: Int = regramTranslationDefaultConcurrency, translate: @escaping (Message, RegramMessageTranslationPlan.Text) -> Signal<TranslationMessageAttribute.Additional, TranslateFetchError>, commit: @escaping (Message, TranslationMessageAttribute) -> Signal<Bool, NoError>) -> Signal<Void, TranslateFetchError> {
    let signals = messages.map { message -> Signal<Void, TranslateFetchError> in
        deferred { () -> Signal<Void, TranslateFetchError> in
            guard isCurrent() else { return .fail(.outdated) }
            guard let plan = try? RegramMessageTranslationPlan(message: message), plan.hasContent else { return .single(()) }
            let parts = plan.texts.map { part -> Signal<TranslationMessageAttribute.Additional, TranslateFetchError> in
                deferred {
                    guard isCurrent() else { return .fail(.outdated) }
                    if part.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        return .single(TranslationMessageAttribute.Additional(text: part.text, entities: part.entities))
                    }
                    return translate(message, part) |> take(1)
                }
            }
            return regramTranslateConcurrently(parts, limit: concurrency, chunkTimeout: 600, failure: .network) |> mapToSignal { results -> Signal<Void, TranslateFetchError> in
                guard isCurrent() else { return .fail(.outdated) }
                guard let attribute = try? plan.attribute(translations: results, toLang: to) else { return .fail(.network) }
                return commit(message, attribute) |> take(1) |> castError(TranslateFetchError.self) |> mapToSignal { applied in
                    applied && isCurrent() ? .single(()) : .fail(.outdated)
                }
            } |> `catch` { _ in
                isCurrent() ? .single(()) : .fail(.outdated)
            }
        }
    }
    return regramTranslateConcurrently(signals, limit: concurrency, chunkTimeout: 900, failure: .network)
    |> map { _ in () }
    |> filter { _ in false }
    |> then(deferred { isCurrent() ? .single(()) : .fail(.outdated) })
}

func regramCommitMessageTranslation(transaction: Transaction, original: Message, attribute: TranslationMessageAttribute, context: [String], settings: RegramAccountSettings, configurationIdentity: String, tone: TranslationTone, isCurrent: () -> Bool) -> Bool {
    guard isCurrent(), settings.translationIdentity == configurationIdentity,
          let current = transaction.getMessage(original.id), current.stableVersion == original.stableVersion,
          regramSupportsSelectedTranslationProvider(current, cachedData: transaction.getPeerCachedData(peerId: current.id.peerId)),
          regramLLMTranslationContext(transaction: transaction, message: current, settings: settings) == context else { return false }
    transaction.updateMessage(original.id) { current in
        var attributes = current.attributes.filter { !($0 is TranslationMessageAttribute || $0 is RegramTranslationMessageAttribute) }
        attributes.append(attribute)
        attributes.append(RegramTranslationMessageAttribute(configuration: regramTranslationCacheIdentity(configurationIdentity, tone: tone)))
        return .update(StoreMessage(id: current.id, customStableId: nil, globallyUniqueId: current.globallyUniqueId, groupingKey: current.groupingKey, threadId: current.threadId, timestamp: current.timestamp, flags: StoreMessageFlags(current.flags), tags: current.tags, globalTags: current.globalTags, localTags: current.localTags, forwardInfo: current.forwardInfo.flatMap(StoreMessageForwardInfo.init), authorId: current.author?.id, text: current.text, attributes: attributes, media: current.media))
    }
    return true
}

public func regramProtectedTranslationEntityIds(in text: String, entities: [MessageTextEntity]) -> Set<Int> {
    let nsText = text as NSString
    return Set(entities.enumerated().compactMap { index, entity -> Int? in
        switch entity.type {
        case .Url, .Email, .Code, .Pre, .Mention, .TextMention, .Hashtag, .BotCommand, .CustomEmoji, .PhoneNumber, .BankCard, .TonAddress, .FormattedDate:
            return index
        case .TextUrl:
            let lower = entity.range.lowerBound
            let count = entity.range.count
            if lower >= 0, count > 0, lower + count <= nsText.length {
                let anchor = nsText.substring(with: NSRange(location: lower, length: count)).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if anchor.hasPrefix("http://") || anchor.hasPrefix("https://") || anchor.hasPrefix("t.me/") || anchor.hasPrefix("tg://") {
                    return index
                }
            }
            return nil
        default:
            return nil
        }
    })
}

func regramTranslateMessages(account: Account, messageIds: [MessageId], to: String, settings: RegramAccountSettings, configurationIdentity: String? = nil, isCurrent: @escaping () -> Bool, tone: TranslationTone = .neutral) -> Signal<Void, TranslateFetchError> {
    let identity = configurationIdentity ?? settings.translationIdentity
    let current: () -> Bool = {
        isCurrent() && RegramPreferences.shared.settings(accountId: account.peerId.toInt64()).translationIdentity == identity
    }
    return account.postbox.transaction { transaction in
        messageIds.compactMap { transaction.getMessage($0) }.filter { message in
            regramSupportsSelectedTranslationProvider(message, cachedData: transaction.getPeerCachedData(peerId: message.id.peerId))
        }.map { message in (message, regramLLMTranslationContext(transaction: transaction, message: message, settings: settings)) }
    }
    |> castError(TranslateFetchError.self)
    |> mapToSignal { messages in
        let contexts = Dictionary(messages.map { ($0.0.id, $0.1) }, uniquingKeysWith: { first, _ in first })
        let concurrency = regramTranslationConcurrency(backend: settings["translationBackend"].string)
        func runBatch(_ batchMessages: [Message], backendSettings: RegramAccountSettings) -> Signal<Void, TranslateFetchError> {
            guard !batchMessages.isEmpty else { return .single(()) }
            return regramTranslateMessageBatch(messages: batchMessages, to: to, isCurrent: current, concurrency: concurrency, translate: { message, part in
                let context = contexts[message.id] ?? []
                let permission: () -> Signal<Bool, NoError> = {
                    account.postbox.transaction { transaction in
                        let currentSettings = RegramPreferences.shared.settings(accountId: account.peerId.toInt64())
                        guard current(), currentSettings.translationIdentity == identity,
                              let current = transaction.getMessage(message.id), current.stableVersion == message.stableVersion,
                              regramSupportsSelectedTranslationProvider(current, cachedData: transaction.getPeerCachedData(peerId: current.id.peerId)),
                              regramLLMTranslationContext(transaction: transaction, message: current, settings: currentSettings) == context else { return false }
                        return true
                    }
                }
                let telegramTranslate: (String, String) -> Signal<String, TranslateFetchError> = { text, language in
                    TelegramEngine(account: account).messages.translate(text: text, toLang: RegramChatLanguagePolicy.targetCode(language), entities: [], tone: tone)
                    |> mapError { _ in TranslateFetchError.network }
                    |> mapToSignal { result in
                        guard let result else { return .fail(.network) }
                        return .single(result.0)
                    }
                }
                if part.entities.isEmpty, regramRichTranslationPage(message) != nil {
                    let split = regramSplitSurroundingWhitespace(part.text)
                    return regramProtectedTranslation(text: split.core, to: to, accountId: account.peerId.toInt64(), settings: backendSettings, ranges: [], protectedIds: [], context: context, permitsNetworkFallback: permission, telegramTranslate: telegramTranslate)
                    |> map { result in
                        TranslationMessageAttribute.Additional(text: regramRestoreSurroundingWhitespace(result.text, source: split), entities: [])
                    }
                }
                let entities = part.entities
                let ranges = entities.enumerated().map { RGTranslationLinkPlan.ProtectedRange(range: NSRange(location: $0.element.range.lowerBound, length: $0.element.range.count), id: $0.offset) }
                let protected = regramProtectedTranslationEntityIds(in: part.text, entities: entities)
                return regramProtectedTranslation(text: part.text, to: to, accountId: account.peerId.toInt64(), settings: backendSettings, ranges: ranges, protectedIds: protected, context: context, permitsNetworkFallback: permission, telegramTranslate: telegramTranslate)
                |> map { result in
                    let converted = result.ranges.compactMap { range -> MessageTextEntity? in
                        guard range.id >= 0, range.id < entities.count else { return nil }
                        return MessageTextEntity(range: range.range.location..<(range.range.location + range.range.length), type: entities[range.id].type)
                    }
                    return TranslationMessageAttribute.Additional(text: result.text, entities: converted)
                }
            }, commit: { message, attribute in
                account.postbox.transaction { transaction in
                    let currentSettings = RegramPreferences.shared.settings(accountId: account.peerId.toInt64())
                    return regramCommitMessageTranslation(transaction: transaction, original: message, attribute: attribute, context: contexts[message.id] ?? [], settings: currentSettings, configurationIdentity: identity, tone: tone, isCurrent: current)
                }
            })
        }
        guard settings["translationBackend"].string == "default" else {
            return runBatch(messages.map(\.0), backendSettings: settings)
        }
        let richMessages = messages.map(\.0).filter { regramRichTranslationPage($0) != nil }
        let otherMessages = messages.map(\.0).filter { regramRichTranslationPage($0) == nil }
        guard !richMessages.isEmpty else {
            return runBatch(otherMessages, backendSettings: settings)
        }
        var fallbackSettings = settings
        fallbackSettings["translationBackend"] = .string("google")
        let target = RegramChatLanguagePolicy.targetCode(to)
        let richSignals = richMessages.map { message -> Signal<Void, TranslateFetchError> in
            deferred { () -> Signal<Void, TranslateFetchError> in
                guard current() else { return .fail(.outdated) }
                guard let originalPage = regramRichTranslationPage(message) else { return .single(()) }
                return TelegramEngine(account: account).messages.translateRichMessage(messageId: message.id, toLang: target, tone: tone, storeTranslation: false)
                |> mapError { _ in TranslateFetchError.network }
                |> `catch` { _ -> Signal<InstantPage?, TranslateFetchError> in .single(nil) }
                |> mapToSignal { page -> Signal<Void, TranslateFetchError> in
                    guard current() else { return .fail(.outdated) }
                    if let page {
                        let merged = regramMergeRichTranslationMedia(translated: page, original: originalPage)
                        let attribute = TranslationMessageAttribute(text: "", entities: [], toLang: to, instantPage: merged)
                        return account.postbox.transaction { transaction in
                            let currentSettings = RegramPreferences.shared.settings(accountId: account.peerId.toInt64())
                            return regramCommitMessageTranslation(transaction: transaction, original: message, attribute: attribute, context: contexts[message.id] ?? [], settings: currentSettings, configurationIdentity: identity, tone: tone, isCurrent: current)
                        } |> castError(TranslateFetchError.self) |> mapToSignal { applied in
                            applied && current() ? .single(()) : .fail(.outdated)
                        }
                    }
                    return runBatch([message], backendSettings: fallbackSettings)
                }
                |> `catch` { _ in current() ? .single(()) : .fail(.outdated) }
            }
        }
        var work: [Signal<Void, TranslateFetchError>] = richSignals
        if !otherMessages.isEmpty { work.append(runBatch(otherMessages, backendSettings: settings)) }
        return regramTranslateConcurrently(work, limit: concurrency, chunkTimeout: 900, failure: .network)
        |> map { _ in () }
        |> filter { _ in false }
        |> then(deferred { current() ? .single(()) : .fail(.outdated) })
    }
}

public func regramRichTranslationPage(_ message: Message) -> InstantPage? {
    guard let rich = message.attributes.compactMap({ $0 as? RichTextMessageAttribute }).first else { return nil }
    return rich.fullInstantPage ?? rich.instantPage
}

public func regramTranslateRichMessage(account: Account, messageId: MessageId, to: String, settings: RegramAccountSettings, isCurrent: @escaping () -> Bool = { true }, tone: TranslationTone = .neutral) -> Signal<InstantPage, TranslateFetchError> {
    let accountId = account.peerId.toInt64()
    return account.postbox.transaction { transaction -> (Message, [String])? in
        guard let message = transaction.getMessage(messageId), regramSupportsSelectedTranslationProvider(message, cachedData: transaction.getPeerCachedData(peerId: messageId.peerId)), regramRichTranslationPage(message) != nil else { return nil }
        return (message, regramLLMTranslationContext(transaction: transaction, message: message, settings: settings))
    }
    |> castError(TranslateFetchError.self)
    |> mapToSignal { value -> Signal<InstantPage, TranslateFetchError> in
        guard let (message, context) = value, isCurrent(), let plan = try? RegramMessageTranslationPlan(message: message), plan.hasContent else { return .fail(.network) }
        let permission: () -> Signal<Bool, NoError> = {
            account.postbox.transaction { transaction in
                guard isCurrent(), let current = transaction.getMessage(messageId), current.stableVersion == message.stableVersion,
                      regramSupportsSelectedTranslationProvider(current, cachedData: transaction.getPeerCachedData(peerId: messageId.peerId)) else { return false }
                return true
            }
        }
        let telegramTranslate: (String, String) -> Signal<String, TranslateFetchError> = { text, language in
            TelegramEngine(account: account).messages.translate(text: text, toLang: RegramChatLanguagePolicy.targetCode(language), entities: [], tone: tone)
            |> mapError { _ in TranslateFetchError.network }
            |> mapToSignal { result in
                guard let result else { return .fail(.network) }
                return .single(result.0)
            }
        }
        let parts = plan.texts.map { part -> Signal<TranslationMessageAttribute.Additional, TranslateFetchError> in
            deferred {
                guard isCurrent() else { return .fail(.outdated) }
                if part.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .single(.init(text: part.text, entities: [])) }
                let split = regramSplitSurroundingWhitespace(part.text)
                return regramProtectedTranslation(text: split.core, to: to, accountId: accountId, settings: settings, ranges: [], protectedIds: [], context: context, permitsNetworkFallback: permission, telegramTranslate: telegramTranslate)
                |> map { TranslationMessageAttribute.Additional(text: regramRestoreSurroundingWhitespace($0.text, source: split), entities: []) }
            }
        }
        return regramTranslateConcurrently(parts, limit: regramTranslationConcurrency(backend: settings["translationBackend"].string), chunkTimeout: 600, failure: .network)
        |> mapToSignal { results -> Signal<InstantPage, TranslateFetchError> in
            guard isCurrent(), let attribute = try? plan.attribute(translations: results, toLang: to), let translated = attribute.instantPage else { return .fail(.network) }
            return .single(translated)
        }
    }
}
