import AlertsUI
import ChatHistoryModel
import ChatModeTypes
import Cocoa
import InputView
import Localization
import MessageUtils
import Postbox
import RezaCore
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

enum RegramForceForwardMediaKind {
    case none
    case image(TelegramMediaImage)
    case file(TelegramMediaFile)
    case passthrough(Media)
}

struct RegramForceForwardItem {
    let message: Message
    let mediaKind: RegramForceForwardMediaKind
}

private func regramForceForwardString(_ key: String) -> String {
    regramLocalizedString(key, languageCode: appCurrentLanguage.primaryLanguage.languageCode)
}

func regramFilterForceForwardableMessages(_ messages: [Message]) -> [RegramForceForwardItem] {
    var items: [RegramForceForwardItem] = []
    for message in messages {
        if message.id.namespace != Namespaces.Message.Cloud || message.id.peerId.namespace == Namespaces.Peer.SecretChat {
            continue
        }
        if message.containsSecretMedia
            || message.attributes.contains(where: { $0 is AutoremoveTimeoutMessageAttribute || $0 is AutoclearTimeoutMessageAttribute })
        {
            continue
        }
        if message.flags.isSending || message.flags.contains(.Failed) {
            continue
        }
        if message.media.contains(where: { $0 is TelegramMediaAction || $0 is TelegramMediaPaidContent || $0 is TelegramMediaExpiredContent }) {
            continue
        }

        var selectedKind: RegramForceForwardMediaKind = .none
        for media in message.media {
            if media is TelegramMediaWebpage {
                continue
            } else if let image = media as? TelegramMediaImage {
                selectedKind = .image(image)
                break
            } else if let file = media as? TelegramMediaFile {
                selectedKind = .file(file)
                break
            } else if media is TelegramMediaMap || media is TelegramMediaContact {
                selectedKind = .passthrough(media)
                break
            }
        }

        if case .none = selectedKind, message.text.isEmpty {
            continue
        }

        items.append(RegramForceForwardItem(message: message, mediaKind: selectedKind))
    }
    return items
}

func regramCanForceForwardSelection(_ state: ChatPresentationInterfaceState, accountId: Int64) -> Bool {
    guard state.reportMode == nil,
        !state.canInvokeBasicActions.forward,
        let selection = state.selectionState, !selection.selectedIds.isEmpty,
        state.peer?.id.namespace != Namespaces.Peer.SecretChat,
        RegramPreferences.shared.settings(accountId: accountId)["allowSavingProtectedContent"].bool,
        MessageActionsPanelView.restrictionText(for: state) != nil
    else { return false }
    return true
}

private func regramEnsureResourceCompleted(
    mediaBox: MediaBox,
    peerId: PeerId,
    mediaReference: AnyMediaReference,
    resource: MediaResource,
    contentType: MediaResourceUserContentType,
    timeoutSeconds: Double
) -> Signal<Bool, NoError> {
    if mediaBox.completedResourcePath(resource) != nil {
        return .single(true)
    }
    return Signal<Bool, NoError> { subscriber in
        let fetch = fetchedMediaResource(
            mediaBox: mediaBox,
            userLocation: .peer(peerId),
            userContentType: contentType,
            reference: mediaReference.resourceReference(resource)
        ).start(error: { _ in
            subscriber.putNext(false)
            subscriber.putCompletion()
        })
        let data = mediaBox.resourceData(resource, option: .complete(waitUntilFetchStatus: false)).start(next: { next in
            if next.complete {
                subscriber.putNext(true)
                subscriber.putCompletion()
            }
        })
        return ActionDisposable {
            fetch.dispose()
            data.dispose()
        }
    }
    |> take(1)
    |> timeout(timeoutSeconds, queue: Queue.concurrentDefaultQueue(), alternate: .single(false))
}

private func regramMaterializeLocalMedia(
    mediaBox: MediaBox,
    item: RegramForceForwardItem
) -> Signal<(RegramForceForwardItem, AnyMediaReference?), NoError> {
    switch item.mediaKind {
    case .none:
        return .single((item, nil))
    case let .passthrough(media):
        return .single((item, .standalone(media: media)))
    case let .image(image):
        guard let rep = largestImageRepresentation(image.representations) else {
            return .single((item, nil))
        }
        let sourceRef = AnyMediaReference.message(message: MessageReference(item.message), media: image)
        return regramEnsureResourceCompleted(
            mediaBox: mediaBox,
            peerId: item.message.id.peerId,
            mediaReference: sourceRef,
            resource: rep.resource,
            contentType: .image,
            timeoutSeconds: 60.0
        )
        |> map { completed -> (RegramForceForwardItem, AnyMediaReference?) in
            guard completed, let sourcePath = mediaBox.completedResourcePath(rep.resource) else {
                return (item, nil)
            }
            let fileSize = rep.resource.size ?? ((try? FileManager.default.attributesOfItem(atPath: sourcePath)[.size] as? NSNumber)?.int64Value)
            let localResource = LocalFileMediaResource(fileId: Int64.random(in: Int64.min...Int64.max), size: fileSize)
            mediaBox.copyResourceData(from: rep.resource.id, to: localResource.id, synchronous: true)
            guard mediaBox.completedResourcePath(localResource) != nil else {
                return (item, nil)
            }
            let localRep = TelegramMediaImageRepresentation(
                dimensions: rep.dimensions,
                resource: localResource,
                progressiveSizes: [],
                immediateThumbnailData: nil,
                hasVideo: false,
                isPersonal: false
            )
            let localImage = TelegramMediaImage(
                imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: Int64.random(in: Int64.min...Int64.max)),
                representations: [localRep],
                immediateThumbnailData: image.immediateThumbnailData,
                reference: nil,
                partialReference: nil,
                flags: []
            )
            return (item, .standalone(media: localImage))
        }
    case let .file(file):
        let sourceRef = AnyMediaReference.message(message: MessageReference(item.message), media: file)
        return regramEnsureResourceCompleted(
            mediaBox: mediaBox,
            peerId: item.message.id.peerId,
            mediaReference: sourceRef,
            resource: file.resource,
            contentType: MediaResourceUserContentType(file: file),
            timeoutSeconds: 120.0
        )
        |> map { completed -> (RegramForceForwardItem, AnyMediaReference?) in
            guard completed, let sourcePath = mediaBox.completedResourcePath(file.resource) else {
                return (item, nil)
            }
            let fileSize = file.size ?? file.resource.size ?? ((try? FileManager.default.attributesOfItem(atPath: sourcePath)[.size] as? NSNumber)?.int64Value)
            let localResource = LocalFileMediaResource(fileId: Int64.random(in: Int64.min...Int64.max), size: fileSize)
            mediaBox.copyResourceData(from: file.resource.id, to: localResource.id, synchronous: true)
            guard mediaBox.completedResourcePath(localResource) != nil else {
                return (item, nil)
            }

            var localPreviews: [TelegramMediaImageRepresentation] = []
            for preview in file.previewRepresentations {
                if mediaBox.completedResourcePath(preview.resource) != nil {
                    let previewLocal = LocalFileMediaResource(fileId: Int64.random(in: Int64.min...Int64.max), size: preview.resource.size)
                    mediaBox.copyResourceData(from: preview.resource.id, to: previewLocal.id, synchronous: true)
                    if mediaBox.completedResourcePath(previewLocal) != nil {
                        localPreviews.append(
                            TelegramMediaImageRepresentation(
                                dimensions: preview.dimensions,
                                resource: previewLocal,
                                progressiveSizes: [],
                                immediateThumbnailData: nil,
                                hasVideo: false,
                                isPersonal: false
                            ))
                    }
                }
            }

            let sanitizedAttributes: [TelegramMediaFileAttribute] = file.attributes.compactMap { attribute in
                switch attribute {
                case .HasLinkedStickers:
                    return nil
                case let .Sticker(displayText, _, maskData):
                    return .Sticker(displayText: displayText, packReference: nil, maskData: maskData)
                default:
                    return attribute
                }
            }

            let localFile = TelegramMediaFile(
                fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: Int64.random(in: Int64.min...Int64.max)),
                partialReference: nil,
                resource: localResource,
                previewRepresentations: localPreviews,
                videoThumbnails: [],
                immediateThumbnailData: file.immediateThumbnailData,
                mimeType: file.mimeType,
                size: fileSize,
                attributes: sanitizedAttributes,
                alternativeRepresentations: []
            )
            return (item, .standalone(media: localFile))
        }
    }
}

func regramBuildForceForwardEnqueueMessages(
    materialized: [(RegramForceForwardItem, AnyMediaReference?)],
    comment: ChatTextInputState?,
    threadId: Int64?,
    extraAttributes: [MessageAttribute] = []
) -> (messages: [EnqueueMessage], skippedMediaCount: Int) {
    var result: [EnqueueMessage] = []
    var skippedMediaCount = 0

    if let comment, !comment.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        var attributes = extraAttributes
        let entities = comment.messageTextEntities()
        if !entities.isEmpty {
            attributes.append(TextEntitiesMessageAttribute(entities: entities))
        }
        result.append(
            .message(
                text: comment.inputText,
                attributes: attributes,
                inlineStickers: [:],
                mediaReference: nil,
                threadId: threadId,
                replyToMessageId: nil,
                replyToStoryId: nil,
                localGroupingKey: nil,
                correlationId: nil,
                bubbleUpEmojiOrStickersets: []
            ))
    }

    var groupingKeyMap: [Int64: Int64] = [:]
    var groupingCount: [Int64: Int] = [:]
    for (item, mediaRef) in materialized {
        if let key = item.message.groupingKey, mediaRef != nil {
            groupingCount[key, default: 0] += 1
        }
    }

    for (item, mediaRef) in materialized {
        switch item.mediaKind {
        case .image, .file:
            if mediaRef == nil {
                skippedMediaCount += 1
                if item.message.text.isEmpty {
                    continue
                }
            }
        case .none, .passthrough:
            break
        }

        var attributes = extraAttributes
        if let entities = (item.message.attributes.first(where: { $0 is TextEntitiesMessageAttribute }) as? TextEntitiesMessageAttribute)?.entities,
            !entities.isEmpty
        {
            attributes.append(TextEntitiesMessageAttribute(entities: entities))
        }
        if mediaRef != nil, let spoiler = item.message.attributes.first(where: { $0 is MediaSpoilerMessageAttribute }) {
            attributes.append(spoiler)
        }
        if mediaRef != nil, let invertMedia = item.message.attributes.first(where: { $0 is InvertMediaMessageAttribute }) {
            attributes.append(invertMedia)
        }

        var inlineStickers: [MediaId: Media] = [:]
        for (mediaId, media) in item.message.associatedMedia where media is TelegramMediaFile {
            inlineStickers[mediaId] = media
        }

        var localGroupingKey: Int64? = nil
        if mediaRef != nil, let sourceKey = item.message.groupingKey, (groupingCount[sourceKey] ?? 0) > 1 {
            if let existing = groupingKeyMap[sourceKey] {
                localGroupingKey = existing
            } else {
                let generated = Int64.random(in: Int64.min...Int64.max)
                groupingKeyMap[sourceKey] = generated
                localGroupingKey = generated
            }
        }

        result.append(
            .message(
                text: item.message.text,
                attributes: attributes,
                inlineStickers: inlineStickers,
                mediaReference: mediaRef,
                threadId: threadId,
                replyToMessageId: nil,
                replyToStoryId: nil,
                localGroupingKey: localGroupingKey,
                correlationId: nil,
                bubbleUpEmojiOrStickersets: []
            ))
    }

    return (result, skippedMediaCount)
}

private func regramExecuteForceForward(
    context: any AccountContextProtocol,
    items: [RegramForceForwardItem],
    targets: [(peerId: PeerId, threadId: Int64?, extraAttributes: [MessageAttribute])],
    comment: ChatTextInputState?
) {
    guard !items.isEmpty, !targets.isEmpty else { return }
    let mediaBox = context.account.postbox.mediaBox

    let needsDownload = items.contains { item in
        switch item.mediaKind {
        case let .image(image):
            guard let rep = largestImageRepresentation(image.representations) else { return false }
            return mediaBox.completedResourcePath(rep.resource) == nil
        case let .file(file):
            return mediaBox.completedResourcePath(file.resource) == nil
        case .none, .passthrough:
            return false
        }
    }

    if needsDownload {
        showModalText(for: context.window, text: regramForceForwardString("ForceForward.Preparing"))
    }

    let materializeSignals = items.map { item in
        regramMaterializeLocalMedia(mediaBox: mediaBox, item: item)
            |> runOn(Queue.concurrentDefaultQueue())
    }

    _ = (combineLatest(materializeSignals) |> deliverOnMainQueue).startStandalone(next: { materialized in
        guard !context.isFrozen else { return }
        var totalSent = 0
        var anySkippedMedia = false

        for target in targets {
            let built = regramBuildForceForwardEnqueueMessages(
                materialized: materialized,
                comment: comment,
                threadId: target.threadId,
                extraAttributes: target.extraAttributes
            )
            if built.skippedMediaCount > 0 {
                anySkippedMedia = true
            }
            guard !built.messages.isEmpty else { continue }
            totalSent += built.messages.count
            _ = enqueueMessages(account: context.account, peerId: target.peerId, messages: built.messages).startStandalone()
        }

        guard totalSent > 0 else {
            showModalText(for: context.window, text: regramForceForwardString("ForceForward.Failed"))
            return
        }

        let isSavedMessages = targets.count == 1 && targets[0].peerId == context.peerId
        let toastText: String
        if anySkippedMedia {
            toastText = regramForceForwardString("ForceForward.DonePartial")
        } else if isSavedMessages {
            toastText = regramForceForwardString("ForceForward.DoneSaved")
        } else {
            toastText = regramForceForwardString("ForceForward.Done")
        }
        showModalText(for: context.window, text: toastText)
    })
}

private final class RegramForceForwardShareObject: ShareObject {
    private let items: [RegramForceForwardItem]
    private let onPerform: () -> Void

    init(_ context: any AccountContextProtocol, items: [RegramForceForwardItem], onPerform: @escaping () -> Void = {}) {
        self.items = items
        self.onPerform = onPerform
        super.init(context)
    }

    override var messagesCount: Int {
        items.count
    }

    override var interactionOk: String {
        regramForceForwardString("ContextMenu.ForceForward")
    }

    override var successText: String {
        ""
    }

    override func perform(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [PeerId: StarsAmount] = [:]) -> Signal<Never, String> {
        let targets = peerIds.map { peerId in
            (
                peerId: peerId,
                threadId: self.threadIds[peerId] ?? threadId,
                extraAttributes: self.attributes(peerId, sendPaidMessageStars: sendPaidMessageStars[peerId])
            )
        }
        onPerform()
        regramExecuteForceForward(context: context, items: items, targets: targets, comment: comment)
        return .complete()
    }
}

func regramForceForwardMessages(
    _ messages: [Message],
    interaction: ChatInteraction,
    directToSavedMessages: Bool = false,
    resetSelection: Bool = false
) {
    let context = interaction.interactionContext
    let sorted = messages.sorted { $0.id < $1.id }
    let items = regramFilterForceForwardableMessages(sorted)
    guard !items.isEmpty else {
        showModalText(for: context.window, text: regramForceForwardString("ForceForward.Unsupported"))
        return
    }
    if directToSavedMessages {
        if resetSelection {
            interaction.update { $0.withoutSelectionState() }
        }
        regramExecuteForceForward(
            context: context,
            items: items,
            targets: [(peerId: context.peerId, threadId: nil, extraAttributes: [])],
            comment: nil
        )
        return
    }
    let shareObject = RegramForceForwardShareObject(context, items: items, onPerform: { [weak interaction] in
        if resetSelection {
            interaction?.update { $0.withoutSelectionState() }
        }
    })
    if let modal = ChatUIHooks.shared.makeShareModal?(shareObject) {
        showModal(with: modal, for: context.window)
    }
}
