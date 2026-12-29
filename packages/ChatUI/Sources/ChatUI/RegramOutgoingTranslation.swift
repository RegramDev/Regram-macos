import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramTheme
import TelegramContext
import Localization
import InputDataUI
import InputView
import LoomCore
import LoomTelegram
import LoomUI
import RezaCore
import RezaServices
import ChatHistoryModel

enum RegramOutgoingAutoTranslateError: Error, Equatable {
    case notConfigured
    case empty
    case failed
}

private struct OutgoingTranslationState: Equatable {
    var busy = false
    var translated: ChatTextInputState?
    var error = ""
}

private func outgoingTranslationString(_ key: String) -> String { regramLocalizedString(key, languageCode: appCurrentLanguage.primaryLanguage.languageCode) }

private func outgoingTranslationInput(text: String, entities: [MessageTextEntity], original: ChatTextInputState) -> ChatTextInputState {
    let attributes = chatTextAttributes(from: TextEntitiesMessageAttribute(entities: entities)).map { attribute -> ChatTextInputAttribute in
        if case let .animated(range, _, fileId, _, _) = attribute {
            for original in original.attributes {
                if case let .animated(_, id, originalFileId, file, info) = original, fileId == originalFileId {
                    return .animated(range, id, fileId, file, info)
                }
            }
        }
        return attribute
    }
    let length = text.utf16.count
    return ChatTextInputState(inputText: text, selectionRange: length..<length, attributes: attributes)
}

private func outgoingTranslationContext(account: Account, peerId: PeerId, threadId: Int64?, settings: RegramAccountSettings) -> Signal<[String], NoError> {
    return account.postbox.transaction { transaction in
        regramLLMTranslationContext(transaction: transaction, peerId: peerId, threadId: threadId, settings: settings)
    }
}

func regramTranslateOutgoingInput(context: any AccountContextProtocol, peerId: PeerId, threadId: Int64?, input: ChatTextInputState, target: String, settings: RegramAccountSettings) -> Signal<ChatTextInputState, TranslateFetchError> {
    let entities = input.messageTextEntities()
    func external(_ configuration: RegramAccountSettings) -> Signal<ChatTextInputState, TranslateFetchError> {
        let ranges = entities.enumerated().map { RGTranslationLinkPlan.ProtectedRange(range: NSRange(location: $0.element.range.lowerBound, length: $0.element.range.count), id: $0.offset) }
        let protectedIds = regramProtectedTranslationEntityIds(in: input.inputText, entities: entities)
        return outgoingTranslationContext(account: context.account, peerId: peerId, threadId: threadId, settings: configuration) |> castError(TranslateFetchError.self) |> mapToSignal { history in
            regramProtectedTranslation(text: input.inputText, to: target, accountId: context.peerId.toInt64(), settings: configuration, ranges: ranges, protectedIds: protectedIds, context: history) |> map { result in
                let converted = result.ranges.compactMap { range -> MessageTextEntity? in
                    guard entities.indices.contains(range.id) else { return nil }
                    return MessageTextEntity(range: range.range.location..<(range.range.location + range.range.length), type: entities[range.id].type)
                }
                return outgoingTranslationInput(text: result.text, entities: converted, original: input)
            }
        }
    }
    if settings["translationBackend"].string != "default" { return external(settings) }
    let native = regramTranslateTelegramText(engine: context.engine, text: input.inputText, to: target, entities: entities) |> `catch` { _ -> Signal<(String, [MessageTextEntity])?, TranslationError> in
        return .single(nil)
    }
    return native |> mapError { _ in TranslateFetchError.network } |> mapToSignal { result in
        if let result, !result.0.isEmpty { return .single(outgoingTranslationInput(text: result.0, entities: result.1, original: input)) }
        var fallback = settings
        fallback["translationBackend"] = .string("google")
        return external(fallback)
    }
}

func regramShouldAutoTranslateOnEnter(
    triggeredByEnter: Bool,
    settings: RegramAccountSettings,
    accountId: Int64,
    peerId: PeerId,
    state: ChatState,
    hasEditState: Bool,
    abilityToSend: Bool,
    hasRichDraft: Bool,
    hasCustomChatContents: Bool,
    hasSuggestPost: Bool,
    hasAppliedAIEditorDraft: Bool,
    inputText: String
) -> String? {
    guard triggeredByEnter,
          state == .normal,
          !hasEditState,
          abilityToSend,
          peerId.namespace != Namespaces.Peer.SecretChat,
          !hasRichDraft,
          !hasCustomChatContents,
          !hasSuggestPost,
          !hasAppliedAIEditorDraft else {
        return nil
    }
    let trimmed = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, !trimmed.hasPrefix("/") else {
        return nil
    }
    return RegramOutgoingTranslationPolicy.effectiveAutoTranslateLanguage(
        settings: settings,
        accountId: accountId,
        peerId: peerId.toInt64()
    )
}

func regramTranslateOutgoingInputWithLLM(
    context: any AccountContextProtocol,
    peerId: PeerId,
    threadId: Int64?,
    input: ChatTextInputState,
    target: String,
    settings: RegramAccountSettings
) -> Signal<ChatTextInputState, RegramOutgoingAutoTranslateError> {
    guard RegramOutgoingTranslationPolicy.hasConfiguredLLM(settings: settings),
          (try? regramLLMConfiguration(settings: settings)) != nil else {
        return .fail(.notConfigured)
    }
    var llmSettings = settings
    llmSettings["translationBackend"] = .string("llm")
    return regramTranslateOutgoingInput(
        context: context,
        peerId: peerId,
        threadId: threadId,
        input: input,
        target: target,
        settings: llmSettings
    )
    |> mapError { _ in .failed }
    |> mapToSignal { translated in
        guard !translated.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .fail(.empty)
        }
        return .single(translated)
    }
}

public func regramPresentOutgoingTranslation(context: any AccountContextProtocol, interaction: ChatInteraction, input suppliedInput: ChatTextInputState? = nil, applyToDraft: Bool = false, completion: @escaping (ChatTextInputState) -> Void) -> Bool {
    let presentation = interaction.presentation
    let accountId = context.peerId.toInt64()
    let settings = RegramPreferences.shared.settings(accountId: accountId)
    let input = suppliedInput ?? presentation.effectiveInput
    guard suppliedInput != nil || presentation.abilityToSend, presentation.interfaceState.editState == nil, interaction.richTextDraft == nil,
          interaction.peerId.namespace != Namespaces.Peer.SecretChat, !input.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          let target = RegramOutgoingTranslationPolicy.language(settings: settings, accountId: accountId, peerId: interaction.peerId.toInt64()) else { return false }
    let action = interaction.captureDeferredSendAction()
    let state = Atomic(value: OutgoingTranslationState())
    let promise = ValuePromise(OutgoingTranslationState(), ignoreRepeated: true)
    let request = MetaDisposable()
    var generation = UUID()
    var close: (() -> Void)?
    func update(_ transform: (inout OutgoingTranslationState) -> Void) { promise.set(state.modify { value in var value = value; transform(&value); return value }) }
    func cancel() { generation = UUID(); request.set(nil); update { $0.busy = false } }
    func isCurrent() -> Bool {
        let current = RegramPreferences.shared.settings(accountId: accountId)
        return action.isAvailable && current.translationIdentity == settings.translationIdentity && RegramOutgoingTranslationPolicy.language(settings: current, accountId: accountId, peerId: interaction.peerId.toInt64()) == target
    }
    func translate() {
        guard !state.with({ $0.busy }) else { cancel(); return }
        guard isCurrent() else { update { $0.error = outgoingTranslationString("outgoingTranslation.outdated") }; return }
        let token = UUID()
        generation = token
        update { $0.busy = true; $0.error = ""; $0.translated = nil }
        request.set((regramTranslateOutgoingInput(context: context, peerId: interaction.peerId, threadId: interaction.chatLocation.threadId, input: input, target: target, settings: settings) |> timeout(180, queue: .mainQueue(), alternate: .fail(.network)) |> deliverOnMainQueue).start(next: { translated in
            guard generation == token else { return }
            guard isCurrent(), !translated.inputText.isEmpty else { update { $0.busy = false; $0.error = outgoingTranslationString("outgoingTranslation.outdated") }; return }
            update { $0.busy = false; $0.translated = translated }
        }, error: { _ in
            guard generation == token else { return }
            update { $0.busy = false; $0.error = outgoingTranslationString("outgoingTranslation.failed") }
        }))
    }
    func accept() {
        guard let translated = state.with({ $0.translated }), isCurrent(), action.takeIfCurrent() else { update { $0.error = outgoingTranslationString("outgoingTranslation.outdated") }; return }
        close?()
        completion(translated)
    }
    let language = Locale(identifier: appCurrentLanguage.primaryLanguage.languageCode).localizedString(forIdentifier: target) ?? target
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return false }
    let libraries = LoomLibraries([LoomTelegramLibraries.rezaChatForms])
    libraries.implementSource("rezaChatForms.outgoingTranslation") { _, _, update in
        let disposable = (combineLatest(promise.get(), appearanceSignal) |> deliverOnMainQueue).startStrict(next: { value, _ in
            update(.record([
                "targetHeader": .string(outgoingTranslationString("outgoingTranslation.target") + ": " + language),
                "originalText": .string(input.inputText),
                "translatedText": .string(value.translated?.inputText ?? ""),
                "error": .string(value.error),
                "busy": .bool(value.busy),
                "retryTitle": .string(outgoingTranslationString("outgoingTranslation.retry")),
                "cancelTitle": .string(outgoingTranslationString("cancel")),
                "canSend": .bool(!value.busy && value.translated != nil)
            ]))
        })
        return { disposable.dispose() }
    }
    libraries.implementAction("rezaChatForms.retryOutgoingTranslation") { _, _ in
        translate()
    }
    libraries.implementAction("rezaChatForms.acceptOutgoingTranslation") { _, _ in
        accept()
    }
    libraries.implementAction("rezaChatForms.cancelOutgoingTranslation") { _, _ in
        cancel()
    }
    guard let modal = LoomScreens.make(
        .bundled(id: "reza.outgoingtranslation", bundle: .module),
        environment: environment,
        account: context,
        title: outgoingTranslationString("outgoingTranslation.preview"),
        buttonTitle: applyToDraft ? L.translate.apply : outgoingTranslationString("outgoingTranslation.send"),
        libraries: libraries,
        onClose: {
            cancel()
            request.dispose()
        }
    ) as? ModalViewController else { return false }
    close = { [weak modal] in modal?.close() }
    showModal(with: modal, for: context.window)
    DispatchQueue.main.async(execute: translate)
    return true
}
