import Cocoa
import ChatHistoryModel
import ChatModeTypes
import Localization
import MessageUtils
import Postbox
import RezaCore
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore

struct RegramAuthorSelectionFetchResult {
    let messages: [Message]
    let failed: Bool
    let reachedLimit: Bool
}

enum RegramMessageSelectionPolicy {
    static let pageLimit: Int32 = 100
    static let maxSelectableMessages = 5000
    static let maxSearchPages = 60

    static func searchFromPeerId(chatPeerId: PeerId, authorId: PeerId) -> PeerId? {
        if chatPeerId.namespace == Namespaces.Peer.CloudGroup {
            return authorId
        }
        if chatPeerId.namespace == Namespaces.Peer.CloudChannel, authorId != chatPeerId {
            return authorId
        }
        return nil
    }

    static func canSelectAuthorMessages(
        peer: Peer?,
        mode: ChatMode,
        isLogInteraction: Bool,
        disableSelectAbility: Bool
    ) -> Bool {
        guard !disableSelectAbility,
              !isLogInteraction,
              peer != nil,
              mode.customChatContents == nil,
              mode == .history || mode.isThreadMode || mode.isTopicMode else {
            return false
        }
        return true
    }

    static func canSelectMyMessagesInGroup(
        peer: Peer?,
        mode: ChatMode,
        isLogInteraction: Bool,
        disableSelectAbility: Bool
    ) -> Bool {
        guard canSelectAuthorMessages(peer: peer, mode: mode, isLogInteraction: isLogInteraction, disableSelectAbility: disableSelectAbility),
              let peer else {
            return false
        }
        return (peer.isGroup || peer.isSupergroup) && !peer.isMonoForum
    }

    static func selectableAuthor(
        message: Message,
        peer: Peer?,
        mode: ChatMode,
        chatLocation: ChatLocation,
        isLogInteraction: Bool,
        disableSelectAbility: Bool
    ) -> Peer? {
        guard canSelectAuthorMessages(peer: peer, mode: mode, isLogInteraction: isLogInteraction, disableSelectAbility: disableSelectAbility),
              message.id.peerId == chatLocation.peerId,
              chatLocation.threadMsgId != message.id,
              !Namespaces.Message.allEphemeral.contains(message.id.namespace),
              !(message.extendedMedia is TelegramMediaAction),
              let author = message.author,
              author.id.id._internalGetInt64Value() != 0 else {
            return nil
        }
        return author
    }

    static func filterSelectableMessages(
        _ messages: [Message],
        peerId: PeerId,
        authorId: PeerId,
        threadId: Int64?,
        excludedMessageId: MessageId?,
        allowedNamespaces: Set<MessageId.Namespace> = [Namespaces.Message.Cloud]
    ) -> [Message] {
        messages.filter { message in
            message.id.peerId == peerId &&
            allowedNamespaces.contains(message.id.namespace) &&
            message.author?.id == authorId &&
            (threadId == nil || message.threadId == threadId) &&
            message.id != excludedMessageId &&
            chatHistoryCanSelect(message) &&
            !message.media.contains(where: { $0 is TelegramMediaAction })
        }
    }

    static func storeMessage(from message: Message) -> StoreMessage {
        StoreMessage(
            id: .Id(message.id),
            customStableId: nil,
            globallyUniqueId: message.globallyUniqueId,
            groupingKey: message.groupingKey,
            threadId: message.threadId,
            timestamp: message.timestamp,
            flags: StoreMessageFlags(message.flags),
            tags: message.tags,
            globalTags: message.globalTags,
            localTags: message.localTags,
            forwardInfo: message.forwardInfo.flatMap(StoreMessageForwardInfo.init),
            authorId: message.author?.id,
            text: message.text,
            attributes: message.attributes,
            media: message.media
        )
    }
}

func regramPersistSearchedMessages(_ messages: [Message], postbox: Postbox) -> Signal<[MessageId], NoError> {
    guard !messages.isEmpty else {
        return .single([])
    }
    return postbox.transaction { transaction -> [MessageId] in
        var missingPeersById: [PeerId: Peer] = [:]
        var storeMessages: [StoreMessage] = []
        var ids: [MessageId] = []
        ids.reserveCapacity(messages.count)
        for message in messages {
            ids.append(message.id)
            if transaction.getMessage(message.id) == nil {
                for (peerId, peer) in message.peers where missingPeersById[peerId] == nil && transaction.getPeer(peerId) == nil {
                    missingPeersById[peerId] = peer
                }
                if let author = message.author, missingPeersById[author.id] == nil && transaction.getPeer(author.id) == nil {
                    missingPeersById[author.id] = author
                }
                storeMessages.append(RegramMessageSelectionPolicy.storeMessage(from: message))
            }
        }
        if !missingPeersById.isEmpty {
            transaction.updatePeersInternal(Array(missingPeersById.values)) { current, updated in
                current ?? updated
            }
        }
        if !storeMessages.isEmpty {
            _ = transaction.addMessages(storeMessages, location: .Random)
        }
        return ids
    }
}

func regramFetchAllMessagesFromAuthor(
    context: any AccountContextProtocol,
    peerId: PeerId,
    authorId: PeerId,
    threadId: Int64?,
    excludedMessageId: MessageId?,
    maxCount: Int = RegramMessageSelectionPolicy.maxSelectableMessages
) -> Signal<RegramAuthorSelectionFetchResult, NoError> {
    let limit = max(1, maxCount)
    if peerId.namespace == Namespaces.Peer.SecretChat {
        return context.account.postbox.transaction { transaction -> RegramAuthorSelectionFetchResult in
            var collected: [Message] = []
            for namespace in [Namespaces.Message.Local, Namespaces.Message.Cloud] {
                transaction.withAllMessages(peerId: peerId, namespace: namespace) { message in
                    collected.append(message)
                    return true
                }
            }
            let filtered = RegramMessageSelectionPolicy.filterSelectableMessages(
                collected,
                peerId: peerId,
                authorId: authorId,
                threadId: threadId,
                excludedMessageId: excludedMessageId,
                allowedNamespaces: [Namespaces.Message.Local, Namespaces.Message.Cloud]
            ).sorted { $0.index > $1.index }
            let reachedLimit = filtered.count > limit
            return RegramAuthorSelectionFetchResult(
                messages: Array(filtered.prefix(limit)),
                failed: false,
                reachedLimit: reachedLimit
            )
        }
    }

    let searchFromId = RegramMessageSelectionPolicy.searchFromPeerId(chatPeerId: peerId, authorId: authorId)
    let location = SearchMessagesLocation.peer(
        peerId: peerId,
        fromId: searchFromId,
        tags: nil,
        reactions: nil,
        threadId: threadId,
        minDate: nil,
        maxDate: nil
    )

    return Signal { subscriber in
        let requestDisposable = MetaDisposable()
        let cancelled = Atomic(value: false)
        var collected: [MessageId: Message] = [:]
        var fetchedPages = 0

        func finish(failed: Bool, reachedLimit: Bool) {
            let sorted = collected.values.sorted { $0.index > $1.index }
            subscriber.putNext(RegramAuthorSelectionFetchResult(
                messages: Array(sorted.prefix(limit)),
                failed: failed,
                reachedLimit: reachedLimit
            ))
            subscriber.putCompletion()
        }

        func fetchNext(cursor: SearchMessagesState?) {
            guard !cancelled.with({ $0 }) else { return }
            let pageSignal = context.engine.messages.searchMessages(
                location: location,
                query: "",
                state: cursor,
                limit: RegramMessageSelectionPolicy.pageLimit
            )
            |> map { result, nextCursor -> (SearchMessagesResult, SearchMessagesState)? in
                (result, nextCursor)
            }
            |> take(1)
            |> timeout(25, queue: .concurrentDefaultQueue(), alternate: .single(nil))
            |> deliverOnMainQueue

            requestDisposable.set(pageSignal.start(next: { response in
                guard !cancelled.with({ $0 }) else { return }
                guard let (result, nextCursor) = response, !result.rgRequestFailed else {
                    finish(failed: true, reachedLimit: false)
                    return
                }
                fetchedPages += 1
                let matching = RegramMessageSelectionPolicy.filterSelectableMessages(
                    result.messages,
                    peerId: peerId,
                    authorId: authorId,
                    threadId: threadId,
                    excludedMessageId: excludedMessageId
                )
                for message in matching {
                    collected[message.id] = message
                }
                if collected.count >= limit {
                    finish(failed: false, reachedLimit: !result.completed || collected.count > limit)
                    return
                }
                if result.completed || nextCursor == cursor {
                    finish(failed: false, reachedLimit: false)
                    return
                }
                if fetchedPages >= RegramMessageSelectionPolicy.maxSearchPages {
                    finish(failed: false, reachedLimit: true)
                    return
                }
                fetchNext(cursor: nextCursor)
            }))
        }

        fetchNext(cursor: nil)

        return ActionDisposable {
            _ = cancelled.swap(true)
            requestDisposable.dispose()
        }
    }
}

func regramSelectAllMessagesFromAuthor(
    authorId: PeerId,
    interaction: ChatInteraction,
    isSelfAction: Bool = false
) {
    let context = interaction.interactionContext
    guard !context.isFrozen,
          RegramMessageSelectionPolicy.canSelectAuthorMessages(
              peer: interaction.peer,
              mode: interaction.mode,
              isLogInteraction: interaction.isLogInteraction,
              disableSelectAbility: interaction.disableSelectAbility
          ) else {
        return
    }
    let peerId = interaction.peerId
    let threadId = interaction.chatLocation.threadId
    let excludedMessageId = interaction.chatLocation.threadMsgId

    let signal = regramFetchAllMessagesFromAuthor(
        context: context,
        peerId: peerId,
        authorId: authorId,
        threadId: threadId,
        excludedMessageId: excludedMessageId
    )
    |> mapToSignal { result -> Signal<(ids: [MessageId], failed: Bool, reachedLimit: Bool), NoError> in
        regramPersistSearchedMessages(result.messages, postbox: context.account.postbox)
        |> map { ids in
            (ids: ids, failed: result.failed, reachedLimit: result.reachedLimit)
        }
    }
    |> deliverOnMainQueue

    interaction.regramSelectionDisposable.set(
        showModalProgress(signal: signal, for: context.window, timeout: 0.25).start(next: { [weak interaction] outcome in
            guard let interaction,
                  interaction.peerId == peerId,
                  interaction.chatLocation.threadId == threadId,
                  !interaction.disableSelectAbility else {
                return
            }
            let languageCode = appCurrentLanguage.primaryLanguage.languageCode
            guard !outcome.ids.isEmpty else {
                let key: String
                if outcome.failed {
                    key = "selection.selectAuthorFailed"
                } else if isSelfAction {
                    key = "selection.selectMyMessagesNone"
                } else {
                    key = "selection.selectAuthorNone"
                }
                showModalText(for: context.window, text: regramLocalizedString(key, languageCode: languageCode))
                return
            }
            let idSet = Set(outcome.ids)
            interaction.update { $0.withSelectionState().withUpdatedSelectedMessages(idSet) }
            if outcome.reachedLimit {
                let text = String(format: regramLocalizedString("selection.selectAuthorLimitReached", languageCode: languageCode), idSet.count)
                showModalText(for: context.window, text: text)
            } else if outcome.failed {
                let text = String(format: regramLocalizedString("selection.selectAuthorPartial", languageCode: languageCode), idSet.count)
                showModalText(for: context.window, text: text)
            }
        })
    )
}

func regramLoadedMessages(message: Message, interaction: ChatInteraction) -> [Message] {
    func findControllerView(_ view: NSView) -> ChatControllerView? {
        if let controllerView = view as? ChatControllerView, controllerView.chatInteraction === interaction {
            return controllerView
        }
        for child in view.subviews {
            if let found = findControllerView(child) { return found }
        }
        return nil
    }
    guard Thread.isMainThread, let contentView = interaction.interactionContext.window.contentView,
          let history = findControllerView(contentView)?.history else { return [] }
    var result: [Message] = []
    var ids = Set<MessageId>()
    history.enumerateItems { item in
        if let item = item as? ChatHistoryMessageRow, item.chatInteraction === interaction {
            for message in item.entry.messages where ids.insert(message.id).inserted { result.append(message) }
        }
        return true
    }
    return result.sorted { $0.index < $1.index }
}

func regramSelectMessagesFromSender(_ message: Message, interaction: ChatInteraction) -> [MessageId] {
    guard !interaction.disableSelectAbility, !interaction.isLogInteraction, let authorId = message.author?.id else { return [] }
    let threadId = interaction.chatLocation.threadId
    return Array(regramLoadedMessages(message: message, interaction: interaction).reversed().filter {
        $0.author?.id == authorId && $0.id.peerId == interaction.peerId && $0.id.namespace == Namespaces.Message.Cloud
            && (threadId == nil || $0.threadId == threadId) && !$0.media.contains(where: { $0 is TelegramMediaAction })
    }.prefix(100).map(\.id))
}

