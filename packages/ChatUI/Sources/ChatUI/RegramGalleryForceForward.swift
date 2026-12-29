import AlertsUI
import ChatHistoryModel
import ChatModeTypes
import Cocoa
import InputView
import Localization
import Postbox
import RezaCore
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils

private func galleryForceForwardString(_ key: String) -> String {
    regramLocalizedString(key, languageCode: appCurrentLanguage.primaryLanguage.languageCode)
}

private func galleryEnsureResourceCompleted(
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

private func galleryMaterializeLocalMedia(
    mediaBox: MediaBox,
    item: RegramForceForwardItem
) -> Signal<(RegramForceForwardItem, AnyMediaReference?), NoError> {
    switch item.mediaKind {
    case .none:
        return .single((item, nil))
    case let .passthrough(media):
        return .single((item, .standalone(media: media)))
    case let .image(image):
        guard let rep = MediaImageExportValidation.preferredImageRepresentation(for: image) else {
            return .single((item, nil))
        }
        let sourceRef = AnyMediaReference.message(message: MessageReference(item.message), media: image)
        return galleryEnsureResourceCompleted(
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
        return galleryEnsureResourceCompleted(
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
                            )
                        )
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

private func galleryExecuteForceForward(
    context: any AccountContextProtocol,
    window: Window,
    items: [RegramForceForwardItem],
    targets: [(peerId: PeerId, threadId: Int64?, extraAttributes: [MessageAttribute])],
    comment: ChatTextInputState?
) {
    guard !context.isFrozen, !items.isEmpty, !targets.isEmpty else { return }
    let mediaBox = context.account.postbox.mediaBox

    let needsDownload = items.contains { item in
        switch item.mediaKind {
        case let .image(image):
            guard let rep = MediaImageExportValidation.preferredImageRepresentation(for: image) else { return false }
            return mediaBox.completedResourcePath(rep.resource) == nil
        case let .file(file):
            return mediaBox.completedResourcePath(file.resource) == nil
        case .none, .passthrough:
            return false
        }
    }

    if needsDownload {
        showModalText(for: window, text: galleryForceForwardString("ForceForward.Preparing"))
    }

    let materializeSignals = items.map { item in
        galleryMaterializeLocalMedia(mediaBox: mediaBox, item: item)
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
            showModalText(for: window, text: galleryForceForwardString("ForceForward.Failed"))
            return
        }

        let isSavedMessages = targets.count == 1 && targets[0].peerId == context.peerId
        let toastText: String
        if anySkippedMedia {
            toastText = galleryForceForwardString("ForceForward.DonePartial")
        } else if isSavedMessages {
            toastText = galleryForceForwardString("ForceForward.DoneSaved")
        } else {
            toastText = galleryForceForwardString("ForceForward.Done")
        }
        showModalText(for: window, text: toastText)
    })
}

private final class RegramGalleryForceForwardShareObject: ShareObject {
    private let items: [RegramForceForwardItem]
    private weak var targetWindow: Window?

    init(_ context: any AccountContextProtocol, window: Window, items: [RegramForceForwardItem]) {
        self.items = items
        self.targetWindow = window
        super.init(context)
    }

    override var messagesCount: Int {
        items.count
    }

    override var interactionOk: String {
        galleryForceForwardString("ContextMenu.ForceForward")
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
        let presentationWindow = targetWindow ?? context.window
        galleryExecuteForceForward(context: context, window: presentationWindow, items: items, targets: targets, comment: comment)
        return .complete()
    }
}

public func regramForceForwardFromGallery(context: any AccountContextProtocol, messages: [Message], window: Window) {
    let sorted = messages.sorted { $0.id < $1.id }
    let items = regramFilterForceForwardableMessages(sorted)
    guard !items.isEmpty else {
        showModalText(for: window, text: galleryForceForwardString("ForceForward.Unsupported"))
        return
    }
    let shareObject = RegramGalleryForceForwardShareObject(context, window: window, items: items)
    if let modal = ChatUIHooks.shared.makeShareModal?(shareObject) {
        showModal(with: modal, for: window)
    }
}
