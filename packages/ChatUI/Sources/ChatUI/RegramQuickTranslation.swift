import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramTheme
import TelegramContext
import Localization
import Translate
import ChatHistoryModel
import MessageUtils
import RegramCore
import RegramServices
import AlertsUI

private final class RegramQuickTranslationLanguageCache {
    static let shared = RegramQuickTranslationLanguageCache()
    private let cache: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 2048
        return cache
    }()

    func detectLanguage(message: Message, source: String) -> String? {
        let key = "\(message.id.peerId.toInt64())_\(message.id.namespace)_\(message.id.id)_\(message.stableVersion)_\(source.utf16.count)_\(source.hashValue)" as NSString
        if let cached = cache.object(forKey: key) {
            let value = cached as String
            return value.isEmpty ? nil : value
        }
        let detected = Translate.detectLanguage(for: source)
        cache.setObject((detected ?? "") as NSString, forKey: key)
        return detected
    }
}

private func quickTranslationString(_ key: String) -> String {
    regramLocalizedString(key, languageCode: appCurrentLanguage.primaryLanguage.languageCode)
}

private func quickTranslationKey(_ message: Message) -> RGBookmarkMessageId {
    RGBookmarkMessageId(peerId: message.id.peerId.toInt64(), namespace: message.id.namespace, id: message.id.id)
}

private func quickTranslationSourceText(_ message: Message) -> String {
    if let page = regramRichTranslationPage(message) { return regramRichPlainText(from: page) }
    return message.text
}

private func regramQuickTranslationIsActive(_ item: any ChatHistoryMessageRow, message: Message, settings: RegramAccountSettings) -> Bool {
    if regramQuickTranslationLanguage(message, settings: settings) != nil { return true }
    if case .complete = item.entry.additionalData.translate { return true }
    return false
}

private func regramQuickTranslationCanProcess(message rawMessage: Message?, interaction: ChatInteraction) -> Bool {
    guard let rawMessage, !rgAdTextWasFiltered(rawMessage) else { return false }
    let message = rgAdOriginalMessage(rawMessage)
    guard message.id.namespace == Namespaces.Message.Cloud,
          regramSupportsSelectedTranslationProvider(message, cachedData: interaction.presentation.cachedData),
          !quickTranslationSourceText(message).isEmpty,
          message.adAttribute == nil,
          !message.media.contains(where: { $0 is TelegramMediaAction }) else { return false }
    return true
}

private func regramQuickTranslationCanProcess(_ item: any ChatHistoryMessageRow) -> Bool {
    regramQuickTranslationCanProcess(message: item.regramTranslatableMessage, interaction: item.chatInteraction)
}

func regramQuickTranslationIsAvailable(message rawMessage: Message?, isIncoming: Bool, interaction: ChatInteraction) -> Bool {
    guard let rawMessage, isIncoming, regramQuickTranslationCanProcess(message: rawMessage, interaction: interaction) else { return false }
    let message = rgAdOriginalMessage(rawMessage)
    let context = interaction.interactionContext
    let accountId = context.peerId.toInt64()
    let settings = RegramPreferences.shared.settings(accountId: accountId)
    if regramQuickTranslationLanguage(message, settings: settings) != nil || RegramQuickTranslationTasks.shared.task(accountId: accountId, messageId: quickTranslationKey(message)) != nil { return true }
    let source = quickTranslationSourceText(message)
    guard settings["quickTranslateButton"].bool, source.unicodeScalars.contains(where: CharacterSet.letters.contains) else { return false }
    let excluded: [NSRange]
    if regramRichTranslationPage(message) == nil {
        excluded = (message.textEntitiesAttribute?.entities ?? []).compactMap { entity -> NSRange? in
            switch entity.type {
            case .Pre, .Code, .Url, .Email, .Mention, .Hashtag, .BotCommand:
                return NSRange(location: entity.range.lowerBound, length: entity.range.count)
            default: return nil
            }
        }
    } else {
        excluded = []
    }
    let recognitionSource = RegramChatLanguagePolicy.recognitionText(.init(text: source, incoming: true, excludedRanges: excluded))
    guard !recognitionSource.isEmpty else { return false }
    let currentLanguage = appCurrentLanguage
    let language = RegramQuickTranslationLanguageCache.shared.detectLanguage(message: message, source: recognitionSource)
    let interfaceLanguage = RegramChatLanguagePolicy.interfaceCode(primary: currentLanguage.primaryLanguage.languageCode, base: currentLanguage.baseLanguageCode)
    return RegramChatLanguagePolicy.canTranslateMessage(source: language, interfaceLanguage: interfaceLanguage, configured: context.sharedContext.baseSettings.doNotTranslate)
}

func regramQuickTranslationIsAvailable(_ item: any ChatHistoryMessageRow) -> Bool {
    regramQuickTranslationIsAvailable(message: item.regramTranslatableMessage, isIncoming: item.isIncoming, interaction: item.chatInteraction)
}

func regramToggleQuickTranslation(_ item: any ChatHistoryMessageRow) {
    guard let rawMessage = item.regramTranslatableMessage else { return }
    let message = rgAdOriginalMessage(rawMessage)
    let interaction = item.chatInteraction
    let context = item.context
    let accountId = context.peerId.toInt64()
    let settings = RegramPreferences.shared.settings(accountId: accountId)
    let key = quickTranslationKey(message)
    let tasks = RegramQuickTranslationTasks.shared
    if let pending = tasks.task(accountId: accountId, messageId: key) {
        tasks.finish(accountId: accountId, messageId: key, token: pending.token)
        interaction.regramQuickTranslationRequests.removeValue(forKey: message.id)?.dispose()
        return
    }
    if regramQuickTranslationIsActive(item, message: message, settings: settings) {
        _ = context.account.postbox.transaction { transaction in
            transaction.updateMessage(message.id) { current in
                var attributes = current.attributes.filter { !($0 is RegramTranslationMessageAttribute) }
                attributes.append(RegramTranslationMessageAttribute(configuration: settings.translationIdentity, quickToLang: ""))
                return .update(quickTranslationStoreMessage(current, attributes: attributes))
            }
        }.startStandalone()
        return
    }
    guard regramQuickTranslationCanProcess(item) else { return }
    let appearance = appAppearance
    let target = RegramChatLanguagePolicy.interfaceCode(primary: appearance.language.primaryLanguage.languageCode, base: appearance.languageCode)
    guard let token = tasks.begin(accountId: accountId, messageId: key, language: target) else {
        showModalText(for: context.window, text: quickTranslationString("quickTranslate.busy"))
        return
    }
    let configuration = settings.translationIdentity
    let isCurrent = {
        tasks.task(accountId: accountId, messageId: key)?.token == token && RegramPreferences.shared.settings(accountId: accountId).translationIdentity == configuration
    }
    if regramRichTranslationPage(message) != nil {
        regramToggleRichQuickTranslation(item, message: message, target: target, token: token, configuration: configuration, isCurrent: isCurrent)
        return
    }
    let entities = message.textEntitiesAttribute?.entities ?? []
    let external = settings["translationBackend"].string != "default"
    func externalRequest(_ configuration: RegramAccountSettings) -> Signal<(String, [MessageTextEntity]), TranslateFetchError> {
        let ranges = entities.enumerated().map { RGTranslationLinkPlan.ProtectedRange(range: NSRange(location: $0.element.range.lowerBound, length: $0.element.range.count), id: $0.offset) }
        let protected = regramProtectedTranslationEntityIds(in: message.text, entities: entities)
        return context.account.postbox.transaction { transaction -> [String]? in
            guard let current = transaction.getMessage(message.id), current.stableVersion == message.stableVersion,
                  regramSupportsSelectedTranslationProvider(current, cachedData: transaction.getPeerCachedData(peerId: current.id.peerId)) else { return nil }
            return regramLLMTranslationContext(transaction: transaction, message: current, settings: configuration)
        } |> castError(TranslateFetchError.self) |> mapToSignal { history -> Signal<(String, [MessageTextEntity]), TranslateFetchError> in
        guard let history, isCurrent() else { return .fail(.outdated) }
        return regramProtectedTranslation(text: message.text, to: target, accountId: accountId, settings: configuration, ranges: ranges, protectedIds: protected, context: history, permitsNetworkFallback: {
            context.account.postbox.transaction { transaction -> Bool in
                guard isCurrent(), let current = transaction.getMessage(message.id), current.stableVersion == message.stableVersion,
                      regramSupportsSelectedTranslationProvider(current, cachedData: transaction.getPeerCachedData(peerId: current.id.peerId)) else { return false }
                return true
            }
        }) |> map { result in
            let restored = result.ranges.compactMap { range -> MessageTextEntity? in
                guard entities.indices.contains(range.id) else { return nil }
                return MessageTextEntity(range: range.range.location..<(range.range.location + range.range.length), type: entities[range.id].type)
            }
            return (result.text, restored)
        }
        }
    }
    let translated: Signal<(String, [MessageTextEntity]), TranslateFetchError>
    if external {
        translated = externalRequest(settings)
    } else {
        let native: Signal<(String, [MessageTextEntity])?, TranslationError> = regramTranslateTelegramText(engine: context.engine, text: message.text, to: target, entities: entities) |> `catch` { _ -> Signal<(String, [MessageTextEntity])?, TranslationError> in
            return .single(nil)
        }
        translated = native |> mapError { _ in TranslateFetchError.network } |> mapToSignal { result -> Signal<(String, [MessageTextEntity]), TranslateFetchError> in
            if let result, !result.0.isEmpty { return .single(result) }
            var fallback = settings
            fallback["translationBackend"] = .string("google")
            return externalRequest(fallback)
        }
    }
    let postbox = context.account.postbox
    let signal = translated |> mapToSignal { text, entities -> Signal<Void, TranslateFetchError> in
        guard isCurrent() else { return .fail(.outdated) }
        guard !text.isEmpty else { return .fail(.network) }
        return postbox.transaction { transaction -> Bool in
            var applied = false
            transaction.updateMessage(message.id) { current in
                guard current.stableVersion == message.stableVersion, isCurrent(),
                      regramSupportsSelectedTranslationProvider(current, cachedData: transaction.getPeerCachedData(peerId: current.id.peerId)) else { return .skip }
                var attributes = current.attributes.filter { !($0 is TranslationMessageAttribute || $0 is RegramTranslationMessageAttribute) }
                attributes.append(TranslationMessageAttribute(text: text, entities: entities, toLang: target))
                attributes.append(RegramTranslationMessageAttribute(configuration: configuration, quickToLang: target))
                applied = true
                return .update(quickTranslationStoreMessage(current, attributes: attributes))
            }
            return applied
        } |> castError(TranslateFetchError.self) |> mapToSignal { applied -> Signal<Void, TranslateFetchError> in
            applied ? .single(()) : .fail(.outdated)
        }
    } |> afterDisposed { tasks.finish(accountId: accountId, messageId: key, token: token) }
    let holder = MetaDisposable()
    interaction.regramQuickTranslationRequests[message.id] = holder
    holder.set((signal |> deliverOnMainQueue).start(error: { [weak context, weak interaction, weak holder] error in
        if let context { showModalText(for: context.window, text: quickTranslationString({ if case .outdated = error { return "quickTranslate.outdated" }; return "quickTranslate.failed" }())) }
        tasks.finish(accountId: accountId, messageId: key, token: token)
        if interaction?.regramQuickTranslationRequests[message.id] === holder { interaction?.regramQuickTranslationRequests.removeValue(forKey: message.id) }
    }, completed: { [weak interaction, weak holder] in
        tasks.finish(accountId: accountId, messageId: key, token: token)
        if interaction?.regramQuickTranslationRequests[message.id] === holder { interaction?.regramQuickTranslationRequests.removeValue(forKey: message.id) }
    }))
}

private func regramToggleRichQuickTranslation(_ item: any ChatHistoryMessageRow, message: Message, target: String, token: UUID, configuration: String, isCurrent: @escaping () -> Bool) {
    let interaction = item.chatInteraction
    let context = item.context
    let accountId = context.peerId.toInt64()
    let key = quickTranslationKey(message)
    let tasks = RegramQuickTranslationTasks.shared
    let settings = RegramPreferences.shared.settings(accountId: accountId)
    let originalPage = regramRichTranslationPage(message)
    let originalEdited = message.editedAttribute
    let viaProvider: (RegramAccountSettings) -> Signal<InstantPage, TranslateFetchError> = { settings in
        regramTranslateRichMessage(account: context.account, messageId: message.id, to: target, settings: settings, isCurrent: isCurrent)
    }
    var fallback = settings
    fallback["translationBackend"] = .string("google")
    let translated: Signal<InstantPage, TranslateFetchError>
    if settings["translationBackend"].string == "default" {
        translated = context.engine.messages.translateRichMessage(messageId: message.id, toLang: RegramChatLanguagePolicy.targetCode(target), storeTranslation: false)
        |> mapError { _ in TranslateFetchError.network }
        |> `catch` { _ -> Signal<InstantPage?, TranslateFetchError> in .single(nil) }
        |> mapToSignal { page -> Signal<InstantPage, TranslateFetchError> in
            guard isCurrent() else { return .fail(.outdated) }
            if let page {
                return .single(originalPage.map { regramMergeRichTranslationMedia(translated: page, original: $0) } ?? page)
            }
            return viaProvider(fallback)
        }
    } else {
        translated = viaProvider(settings)
    }
    let postbox = context.account.postbox
    let signal = translated |> mapToSignal { page -> Signal<Void, TranslateFetchError> in
        guard isCurrent() else { return .fail(.outdated) }
        return postbox.transaction { transaction -> Bool in
            var applied = false
            transaction.updateMessage(message.id) { current in
                guard isCurrent(),
                      regramSupportsSelectedTranslationProvider(current, cachedData: transaction.getPeerCachedData(peerId: current.id.peerId)),
                      regramRichTranslationPage(current) == originalPage,
                      current.editedAttribute?.date == originalEdited?.date else { return .skip }
                var attributes = current.attributes.filter { !($0 is TranslationMessageAttribute || $0 is RegramTranslationMessageAttribute) }
                attributes.append(TranslationMessageAttribute(text: "", entities: [], toLang: target, instantPage: page))
                attributes.append(RegramTranslationMessageAttribute(configuration: configuration, quickToLang: target))
                applied = true
                return .update(quickTranslationStoreMessage(current, attributes: attributes))
            }
            return applied
        } |> castError(TranslateFetchError.self) |> mapToSignal { applied -> Signal<Void, TranslateFetchError> in
            applied ? .single(()) : .fail(.outdated)
        }
    } |> afterDisposed { tasks.finish(accountId: accountId, messageId: key, token: token) }
    let holder = MetaDisposable()
    interaction.regramQuickTranslationRequests[message.id] = holder
    holder.set((signal |> deliverOnMainQueue).start(error: { [weak context, weak interaction, weak holder] error in
        if let context { showModalText(for: context.window, text: quickTranslationString({ if case .outdated = error { return "quickTranslate.outdated" }; return "quickTranslate.failed" }())) }
        tasks.finish(accountId: accountId, messageId: key, token: token)
        if interaction?.regramQuickTranslationRequests[message.id] === holder { interaction?.regramQuickTranslationRequests.removeValue(forKey: message.id) }
    }, completed: { [weak interaction, weak holder] in
        tasks.finish(accountId: accountId, messageId: key, token: token)
        if interaction?.regramQuickTranslationRequests[message.id] === holder { interaction?.regramQuickTranslationRequests.removeValue(forKey: message.id) }
    }))
}

private func quickTranslationStoreMessage(_ message: Message, attributes: [MessageAttribute]) -> StoreMessage {
    StoreMessage(id: message.id, customStableId: nil, globallyUniqueId: message.globallyUniqueId, groupingKey: message.groupingKey, threadId: message.threadId, timestamp: message.timestamp, flags: StoreMessageFlags(message.flags), tags: message.tags, globalTags: message.globalTags, localTags: message.localTags, forwardInfo: message.forwardInfo.flatMap(StoreMessageForwardInfo.init), authorId: message.author?.id, text: message.text, attributes: attributes, media: message.media)
}

final class RegramQuickTranslationButton: ImageButton {
    private let progress = ProgressIndicator(frame: NSMakeRect(0, 0, 16, 16))

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        progress.isEventLess = true
        addSubview(progress)
        scaleOnClick = true
        layer?.cornerRadius = frameRect.height / 2
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(_ item: any ChatHistoryMessageRow) {
        guard let rawMessage = item.regramTranslatableMessage else { return }
        let message = rgAdOriginalMessage(rawMessage)
        let accountId = item.context.peerId.toInt64()
        let loading = RegramQuickTranslationTasks.shared.task(accountId: accountId, messageId: quickTranslationKey(message)) != nil
        let active = regramQuickTranslationIsActive(item, message: message, settings: RegramPreferences.shared.settings(accountId: accountId))
        backgroundColor = item.presentation.colors.grayBackground
        set(image: item.presentation.icons.chat_header_translate, for: .Normal)
        imageView.isHidden = loading
        progress.isHidden = !loading
        progress.progressColor = item.presentation.colors.accent
        setAccessibilityLabel(quickTranslationString(loading ? "quickTranslate.cancel" : active ? "quickTranslate.original" : "quickTranslate.action"))
        appTooltip = active && !loading ? nil : quickTranslationString(loading ? "quickTranslate.cancel" : "quickTranslate.action")
        removeAllHandlers()
        set(handler: { [weak item] _ in if let item { regramToggleQuickTranslation(item) } }, for: .Click)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = frame.height / 2
        progress.center()
    }
}
