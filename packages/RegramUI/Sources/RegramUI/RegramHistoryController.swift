import AlertsUI
import ChatHistoryModel
import Cocoa
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import RegramCore
import RegramSignals
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

private struct HistoryVersion {
    let index: Int
    let text: String
    let date: Int32
    let current: Bool
    let original: Bool
    let image: TelegramMediaImage?
    let data: Data?
    let spoiler: Bool
}

private struct HistoryPhotos: Equatable {
    var images: [Int: NSImage] = [:]
    var loading = Set<Int>()
    var failed = Set<Int>()
    var revealed = Set<Int>()
}

private final class RegramZoomPhotoControl: NSObject, LoomNativeControl {
    private let scroll = NSScrollView()
    private let imageView = NSImageView()
    private let image: NSImage

    var view: NSView { scroll }

    init(image: NSImage) {
        self.image = image
        super.init()
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.allowsMagnification = true
        scroll.minMagnification = 1
        scroll.maxMagnification = 5
        scroll.magnification = 1
        imageView.image = image
        imageView.imageScaling = .scaleProportionallyUpOrDown
        scroll.documentView = imageView
        let click = NSClickGestureRecognizer(target: self, action: #selector(doubleClicked))
        click.numberOfClicksRequired = 2
        scroll.addGestureRecognizer(click)
    }

    @objc private func doubleClicked() {
        scroll.setMagnification(scroll.magnification > 1 ? 1 : 2, centeredAt: NSPoint(x: imageView.bounds.midX, y: imageView.bounds.midY))
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        if scroll.magnification <= 1.001, imageView.frame.size != scroll.contentSize {
            imageView.frame = NSRect(origin: .zero, size: scroll.contentSize)
        }
    }
}

private func regramHistoryImageController(context: any AccountContextProtocol, image: NSImage) -> ViewController {
    let host = RegramLoomPageControllerHost()
    let media: LoomNativeControlFactory = { element, _ in
        guard element.style.image == "regram:zoomPhoto" else { return nil }
        return RegramZoomPhotoControl(image: image)
    }
    let signal = appearanceSignal |> map { _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let page = RegramLoomDeclarativePage()
        page.section(id: "photo") { rows in
            rows.append(.native(id: "history_image_detail", mediaName: "regram:zoomPhoto", height: 460))
        }
        return (page, page.buildState())
    }
    return host.makeController(
        context: context,
        title: regramString("EditHistory.ViewPhoto"),
        identifier: "regram.editHistory.photo",
        state: signal,
        media: media
    )
}

public func RegramEditHistoryController(context: any AccountContextProtocol, message: Message, focusSetting: String? = nil) -> ViewController? {
    guard let history = message.rgEditHistory else { return nil }
    let accountId = context.peerId.toInt64()
    let request = MetaDisposable()
    let initialImages = MetaDisposable()
    var preparedInitialImages = false
    let lifetime = Atomic(value: UUID())
    let expectedVersion = Atomic(value: message.stableVersion)
    var photoRequests: [Int: DisposableSet] = [:]
    let currentDate = message.attributes.compactMap { ($0 as? EditedMessageAttribute)?.date }.first ?? message.timestamp
    let currentRichImage = regramRichTranslationPage(message)?.media.values.compactMap { $0._asMedia() as? TelegramMediaImage }.first
    let currentImage = message.containsSecretMedia ? nil : (message.media.compactMap { $0 as? TelegramMediaImage }.first ?? currentRichImage)
    var versions = [HistoryVersion(index: history.entries.count, text: regramMessageText(message), date: currentDate, current: true, original: false, image: currentImage, data: nil, spoiler: message.attributes.contains { $0 is MediaSpoilerMessageAttribute })]
    for (index, entry) in history.entries.enumerated().reversed() {
        versions.append(HistoryVersion(index: index, text: entry.text, date: entry.date, current: false, original: index == 0 && entry.date == message.timestamp, image: entry.image, data: entry.imageData, spoiler: entry.imageHasSpoiler))
    }
    let initialPhotos = HistoryPhotos()
    let photos = Atomic(value: initialPhotos)
    let photoPromise = ValuePromise(initialPhotos, ignoreRepeated: true)
    func updatePhotos(_ transform: (inout HistoryPhotos) -> Void) {
        photoPromise.set(photos.modify { current in var copy = current; transform(&copy); return copy })
    }

    func validate() -> Signal<Bool, NoError> {
        context.account.postbox.transaction { transaction in
            guard let current = transaction.getMessage(message.id), current.stableVersion == expectedVersion.with({ $0 }) else { return false }
            let cached = transaction.getPeerCachedData(peerId: current.id.peerId)
            return regramCanSaveMessage(current, accountId: accountId, cachedData: cached)
        }
    }
    func copy(_ text: String) {
        let token = lifetime.with { $0 }
        request.set((validate() |> deliverOnMainQueue).start(next: { allowed in
            guard allowed, lifetime.with({ $0 == token }) else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }))
    }
    func refreshVersionAfterLocalCache() -> Signal<Never, NoError> {
        context.account.postbox.transaction { transaction in
            guard let current = transaction.getMessage(message.id), current.text == message.text,
                  current.textEntitiesAttribute?.entities == message.textEntitiesAttribute?.entities,
                  current.media.count == message.media.count,
                  zip(current.media, message.media).allSatisfy({ $0.isEqual(to: $1) }),
                  let updated = current.rgEditHistory, updated.entries.count == history.entries.count,
                  zip(updated.entries, history.entries).allSatisfy({ $0.text == $1.text && $0.entities == $1.entities && $0.date == $1.date && $0.image?.imageId == $1.image?.imageId && $0.imageHasSpoiler == $1.imageHasSpoiler }) else { return }
            _ = expectedVersion.swap(current.stableVersion)
        } |> ignoreValues
    }
    func loadPhoto(_ version: HistoryVersion) {
        guard let image = version.image, let representation = image.representations.max(by: { Int64($0.dimensions.width) * Int64($0.dimensions.height) < Int64($1.dimensions.width) * Int64($1.dimensions.height) }),
              !photos.with({ $0.loading.contains(version.index) }) else { return }
        let token = lifetime.with { $0 }
        let operation = DisposableSet()
        photoRequests[version.index]?.dispose()
        photoRequests[version.index] = operation
        updatePhotos { $0.loading.insert(version.index); $0.failed.remove(version.index) }
        func fail() {
            guard lifetime.with({ $0 == token }) else { return }
            operation.dispose()
            updatePhotos { $0.loading.remove(version.index); $0.failed.insert(version.index) }
        }
        operation.add((validate() |> deliverOnMainQueue).start(next: { allowed in
            guard allowed, lifetime.with({ $0 == token }) else { fail(); return }
            let data = context.account.postbox.mediaBox.resourceData(representation.resource) |> filter { $0.complete } |> take(1) |> timeout(120, queue: .concurrentDefaultQueue(), alternate: .complete()) |> mapToSignal { resource -> Signal<(Data, NSImage)?, NoError> in
                guard resource.size <= Int64(RGEditHistoryEntry.maximumImageBytes) else { return .single(nil) }
                return regramLoadHistoryImage(path: resource.storagePath, maximumBytes: RGEditHistoryEntry.maximumImageBytes, shouldLoad: { lifetime.with { $0 == token } })
            } |> deliverOnMainQueue
            var receivedData = false
            operation.add(data.start(next: { result in
                receivedData = true
                guard lifetime.with({ $0 == token }) else { return }
                guard let (data, loaded) = result else { fail(); return }
                operation.add((validate() |> deliverOnMainQueue).start(next: { allowed in
                    guard allowed, lifetime.with({ $0 == token }) else { fail(); return }
                    updatePhotos { $0.images[version.index] = loaded; $0.loading.remove(version.index); $0.failed.remove(version.index) }
                    if !version.current {
                        operation.add((rgSaveEditHistoryImageData(postbox: context.account.postbox, messageId: message.id, versionIndex: version.index, expectedImageId: image.imageId, data: data) |> then(refreshVersionAfterLocalCache())).start())
                    }
                }))
            }, completed: {
                if !receivedData, photos.with({ $0.loading.contains(version.index) }) { fail() }
            }))
            operation.add(fetchedMediaResource(mediaBox: context.account.postbox.mediaBox, userLocation: .peer(message.id.peerId), userContentType: .image, reference: .media(media: .standalone(media: image), resource: representation.resource)).start(error: { _ in DispatchQueue.main.async { fail() } }))
        }))
    }
    func needsOriginal(_ image: NSImage, version: HistoryVersion) -> Bool {
        guard let photo = version.image else { return false }
        let width = image.representations.map(\.pixelsWide).max() ?? 0
        let height = image.representations.map(\.pixelsHigh).max() ?? 0
        return photo.representations.contains { Int($0.dimensions.width) > width || Int($0.dimensions.height) > height }
    }
    func stop() {
        _ = lifetime.swap(UUID())
        request.set(nil)
        initialImages.set(nil)
        for operation in photoRequests.values { operation.dispose() }
        photoRequests.removeAll()
        updatePhotos { $0.loading = [] }
    }

    let permission = combineLatest(regramPreferenceChanges(accountId: accountId), context.account.postbox.peerView(id: message.id.peerId)) |> mapToSignal { _, _ in validate() }
    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(permission, photoPromise.get(), appearanceSignal) |> map { canExport, photoState, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let page = RegramLoomDeclarativePage()
        let showSpoilers = RegramPreferences.shared.settings(accountId: accountId)["automaticallyRevealSpoilers"].bool
        for (position, version) in versions.enumerated() {
            let isLast = position + 1 == versions.count
            let header = version.current ? regramString("EditHistory.Current") : (version.original ? regramString("EditHistory.Original") : "")
            let date = DateFormatter.localizedString(from: Date(timeIntervalSince1970: TimeInterval(version.date)), dateStyle: .medium, timeStyle: .medium)
            var footers = [date]
            if photoState.failed.contains(version.index) { footers.insert(regramString("EditHistory.PhotoUnavailable"), at: 0) }
            if isLast { footers.append(regramString("EditHistory.Notice")) }
            page.section(id: "version_\(version.index)", header: header, footer: footers.joined(separator: "\n")) { rows in
                if version.image != nil {
                    if let image = photoState.images[version.index],
                       let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                        let hidden = version.spoiler && !showSpoilers && !photoState.revealed.contains(version.index)
                        rows.append(page.photoRow(
                            id: "history_photo_\(version.index)",
                            photoKey: "hist_\(version.index)_\(cgImage.width)x\(cgImage.height)",
                            image: cgImage,
                            height: 260,
                            concealed: hidden,
                            concealedTitle: regramString("EditHistory.RevealPhoto"),
                            action: {
                                if hidden { updatePhotos { $0.revealed.insert(version.index) } }
                                else { context.bindings.rootNavigation().push(regramHistoryImageController(context: context, image: image)) }
                            }
                        ))
                        if !photoState.loading.contains(version.index), needsOriginal(image, version: version) {
                            rows.append(page.actionRow(id: "history_original_\(version.index)", title: regramString("EditHistory.LoadOriginal"), action: { loadPhoto(version) }))
                        }
                    } else if !photoState.loading.contains(version.index) {
                        rows.append(page.actionRow(id: "history_load_\(version.index)", title: regramString("EditHistory.LoadPhoto"), action: { loadPhoto(version) }))
                    }
                    if photoState.loading.contains(version.index) {
                        rows.append(page.valueRow(id: "history_loading_\(version.index)", title: regramString("EditHistory.LoadingPhoto"), color: "secondary", loading: true))
                    }
                }
                if !version.text.isEmpty || version.image == nil {
                    let menu: [(id: String, title: String, destructive: Bool, handler: () -> Void)] = (canExport && !version.text.isEmpty)
                        ? [("copy", regramString("EditHistory.Copy"), false, { copy(version.text) })]
                        : []
                    rows.append(page.textBlockRow(
                        id: "history_text_\(version.index)",
                        title: version.text.isEmpty ? regramString("EditHistory.EmptyText") : version.text,
                        color: version.text.isEmpty ? "secondary" : "text",
                        menu: menu
                    ))
                }
            }
        }
        return (page, page.buildState(focusItem: focusSetting))
    }

    return host.makeController(
        context: context,
        title: regramString("EditHistory.Title"),
        identifier: "regram.editHistory",
        state: signal,
        onAppear: {
            if preparedInitialImages {
                if let current = versions.first, current.image != nil, !photos.with({ $0.images[current.index] != nil }) { loadPhoto(current) }
                return
            }
            let token = lifetime.with { $0 }
            initialImages.set((regramPrepareHistoryImages({
                var data: [Int: Data] = [:]
                for version in versions {
                    if let imageData = version.data { data[version.index] = imageData }
                }
                if let current = versions.first, let image = current.image, let cached = rgEditHistoryCachedImageData(image: image, mediaBox: context.account.postbox.mediaBox) {
                    data[current.index] = cached
                }
                return data
            }, shouldLoad: { lifetime.with { $0 == token } }) |> deliverOnMainQueue).start(next: { images in
                guard lifetime.with({ $0 == token }) else { return }
                preparedInitialImages = true
                updatePhotos { state in
                    for (index, image) in images where state.images[index] == nil && !state.loading.contains(index) { state.images[index] = image }
                }
                if let current = versions.first, current.image != nil, !photos.with({ $0.images[current.index] != nil }) { loadPhoto(current) }
            }))
        },
        onDisappear: stop,
        onDeinit: {
            stop()
            request.dispose()
            initialImages.dispose()
        }
    )
}

private struct RetainedState: Equatable {
    var peerId: PeerId?
    var title = ""
    var query = ""
    var messages: [Message] = []
    var cursors: [Int32: MessageIndex] = [:]
    var ended = Set<Int32>()
    var scanned = 0
    var loading = false
    var generation = UUID()
    var inputSync = 0

    static func ==(lhs: Self, rhs: Self) -> Bool {
        lhs.peerId == rhs.peerId && lhs.title == rhs.title && lhs.query == rhs.query && lhs.messages.map(\.stableVersion) == rhs.messages.map(\.stableVersion) && lhs.messages.map(\.id) == rhs.messages.map(\.id) && lhs.scanned == rhs.scanned && lhs.loading == rhs.loading && lhs.ended == rhs.ended && lhs.generation == rhs.generation && lhs.inputSync == rhs.inputSync
    }
}

public func RegramRetainedMessagesController(context: any AccountContextProtocol, focusSetting: String? = nil) -> ViewController {
    let namespaces = [Namespaces.Message.Cloud, Namespaces.Message.Local, Namespaces.Message.SecretIncoming]
    let stateValue = Atomic(value: RetainedState())
    let statePromise = ValuePromise(RetainedState(), ignoreRepeated: true)
    let request = MetaDisposable()
    let selection = MetaDisposable()
    func update(_ transform: (inout RetainedState) -> Void) {
        statePromise.set(stateValue.modify { current in var state = current; transform(&state); return state })
    }
    func load() {
        let state = stateValue.with { $0 }
        guard let peerId = state.peerId, !state.loading, state.ended.count < namespaces.count else { return }
        update { $0.loading = true }
        request.set((context.account.postbox.transaction { transaction -> ([Message], [Int32: MessageIndex], Set<Int32>, Int) in
            var cursors = state.cursors
            var ended = state.ended
            var messages: [Message] = []
            var scanned = 0
            for namespace in namespaces where !ended.contains(namespace) {
                let from = cursors[namespace] ?? MessageIndex.upperBound(peerId: peerId, namespace: namespace)
                let page = transaction.getMessages(peerId: peerId, namespace: namespace, from: from, includeFrom: false, to: MessageIndex.lowerBound(peerId: peerId, namespace: namespace), limit: 150)
                scanned += page.count
                messages.append(contentsOf: page.filter { $0.rgIsRevoked })
                if let last = page.last { cursors[namespace] = last.index }
                if page.count < 150 { ended.insert(namespace) }
            }
            return (messages, cursors, ended, scanned)
        } |> deliverOnMainQueue).start(next: { messages, cursors, ended, scanned in
            guard stateValue.with({ $0.generation }) == state.generation else { return }
            update { value in
                let existing = Set(value.messages.map(\.id))
                value.messages.append(contentsOf: messages.filter { !existing.contains($0.id) })
                value.messages.sort { $0.index > $1.index }
                value.cursors = cursors
                value.ended = ended
                value.scanned += scanned
                value.loading = false
            }
        }))
    }

    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(statePromise.get(), appearanceSignal) |> map { state, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let visible = state.messages.filter { state.query.isEmpty || regramMessageText($0).localizedCaseInsensitiveContains(state.query) }
        let page = RegramLoomDeclarativePage()
        page.section(id: "select", footer: regramString("Revoked.Notice")) { rows in
            rows.append(page.linkRow(id: "revokedMessages.selectChat", title: state.title.isEmpty ? regramString("ChatPreferences.SelectChat") : state.title, action: {
                selection.set((RegramUIHooks.shared.selectChat(context, stateValue.with { $0.peerId }) |> mapToSignal { id in
                    context.account.postbox.transaction { $0.getPeer(id) }
                } |> deliverOnMainQueue).start(next: { peer in
                    guard let peer else { return }
                    request.set(nil)
                    update {
                        let nextSync = $0.inputSync + 1
                        $0 = RetainedState(peerId: peer.id, title: peer.displayTitle, inputSync: nextSync)
                    }
                    load()
                }))
            }))
            rows.append(page.inputRow(id: "revokedMessages.search", text: state.query, placeholder: regramString("Revoked.Search"), limit: 4096, onChange: { query in
                update { $0.query = query }
            }))
        }
        if !visible.isEmpty {
            page.section(id: "messages") { rows in
                for message in visible {
                    let date = DateFormatter.localizedString(from: Date(timeIntervalSince1970: TimeInterval(message.timestamp)), dateStyle: .medium, timeStyle: .none)
                    let text = regramMessageText(message)
                    rows.append(page.linkRow(id: "retained_\(message.id.namespace)_\(message.id.id)", title: String((text.isEmpty ? regramString("Revoked.Media") : text).prefix(400)), desc: date, action: {
                        RegramUIHooks.shared.openMessage(context, message.id, message.threadId)
                    }))
                }
            }
        }
        if state.peerId != nil {
            page.section(id: "status", footer: "\(state.scanned) " + regramString("Revoked.Scanned")) { rows in
                if state.loading {
                    rows.append(.loading(id: "revokedMessages.loading"))
                } else if state.ended.count < namespaces.count {
                    rows.append(page.actionRow(id: "revokedMessages.loadMore", title: regramString("Revoked.LoadMore"), action: load))
                } else if visible.isEmpty {
                    rows.append(page.emptyRow(id: "revokedMessages.empty", title: regramString("Revoked.Empty")))
                }
            }
            if !state.messages.isEmpty {
                page.section(id: "clear") { rows in
                    rows.append(page.actionRow(id: "revokedMessages.clearLoaded", title: regramString("Revoked.ClearLoaded"), color: "red", enabled: !state.loading, action: {
                        verifyAlert(for: context.window, header: regramString("Revoked.ClearLoaded"), information: regramString("Revoked.Clear.Notice"), successHandler: { _ in
                            guard stateValue.with({ $0.generation == state.generation && !$0.loading }) else { return }
                            update { $0.loading = true }
                            request.set((context.account.postbox.transaction { transaction in
                                guard stateValue.with({ $0.generation == state.generation }) else { return }
                                let ids = state.messages.map(\.id).filter { transaction.getMessage($0)?.rgIsRevoked == true }
                                context.engine.messages.deleteMessages(transaction: transaction, ids: ids)
                            } |> deliverOnMainQueue).start(next: { _ in
                                guard stateValue.with({ $0.generation }) == state.generation else { return }
                                update {
                                    $0.messages = []
                                    $0.loading = false
                                }
                            }))
                        })
                    }))
                }
            }
        }
        return (page, page.buildState(focusItem: focusSetting, inputSync: state.inputSync))
    }
    return host.makeController(
        context: context,
        title: regramString("Revoked.Title"),
        identifier: "regram.revokedMessages",
        state: signal,
        onDeinit: {
            update { $0.generation = UUID() }
            request.dispose()
            selection.dispose()
        }
    )
}
