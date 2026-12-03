import Cocoa
import Postbox
import TelegramCore
import TelegramContext
import SwiftSignalKit
import AlertsUI
import Localization
import RegramCore
import TGUIKit

private enum RegramStorySaveError: Error {
    case unavailable
}

private func regramStoryDefaultFileName(file: TelegramMediaFile, timestamp: Int32) -> String {
    let fallbackExt: String
    switch file.mimeType.lowercased() {
    case "video/mp4": fallbackExt = "mp4"
    case "video/quicktime": fallbackExt = "mov"
    case "image/png": fallbackExt = "png"
    case "image/webp": fallbackExt = "webp"
    case "image/jpeg", "image/jpg": fallbackExt = "jpeg"
    default: fallbackExt = file.isVideo ? "mp4" : "jpeg"
    }
    let rawName = file.fileName?.trimmingCharacters(in: .whitespacesAndNewlines)
        .replacingOccurrences(of: "/", with: "-")
        .replacingOccurrences(of: ":", with: ".")
    if let name = rawName, !name.isEmpty {
        if name.nsstring.pathExtension.isEmpty {
            return "\(name).\(fallbackExt)"
        }
        return name
    }
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
    let date = formatter.string(from: Date(timeIntervalSince1970: TimeInterval(timestamp)))
    return "Story \(date).\(fallbackExt)"
}

func regramSaveStoryMedia(context: any AccountContextProtocol, file: TelegramMediaFile, peerId: PeerId, original: EngineStoryItem, isCurrent: @escaping () -> Bool, onFinished: @escaping () -> Void = {}) -> Disposable {
    let cancelled = Atomic(value: false)
    let finished = Atomic(value: false)
    let notifyFinished: () -> Void = {
        if !finished.swap(true) {
            Queue.mainQueue().async {
                onFinished()
            }
        }
    }
    let requests = DisposableSet()
    func validate() -> Signal<Bool, NoError> {
        context.account.postbox.transaction { transaction -> Bool in
            guard !cancelled.with({ $0 }) else { return false }
            let stored = transaction.getStory(id: StoryId(peerId: peerId, id: original.id)) ?? transaction.getStoryItems(peerId: peerId).first(where: { $0.id == original.id })?.value
            let raw: Stories.Item?
            if let item = stored?.get(Stories.StoredItem.self), case let .item(value) = item {
                raw = value
            } else {
                raw = rgCachedStoryItem(transaction: transaction, peerId: peerId, id: original.id)
            }
            guard let raw else { return original.isMy }
            guard raw.timestamp == original.timestamp, let media = raw.media, media.isEqual(to: original.media._asMedia()) else { return false }
            let override = RegramPreferences.shared.settings(accountId: context.peerId.toInt64())["allowDownloadingStories"].bool
            let premium = (transaction.getPeer(context.peerId) as? TelegramUser)?.flags.contains(.isPremium) ?? false
            return original.isMy || override || (!raw.isForwardingDisabled && premium)
        }
    }
    let resource = validate() |> castError(RegramStorySaveError.self) |> deliverOnMainQueue |> mapToSignal { allowed -> Signal<MediaResourceData, RegramStorySaveError> in
        guard allowed, !cancelled.with({ $0 }), isCurrent() else { return .fail(.unavailable) }
        return context.account.postbox.transaction { transaction -> PeerReference? in
            guard let peer = transaction.getPeer(peerId) else { return nil }
            return PeerReference(peer)
        } |> castError(RegramStorySaveError.self) |> deliverOnMainQueue |> mapToSignal { reference in
            Signal { subscriber in
                let operations = DisposableSet()
                let fetch = MetaDisposable()
                operations.add(fetch)
                var fetching = false
                operations.add((context.account.postbox.mediaBox.resourceData(file.resource) |> deliverOnMainQueue).start(next: { data in
                    guard !cancelled.with({ $0 }), isCurrent() else { subscriber.putError(.unavailable); return }
                    if data.complete {
                        subscriber.putNext(data)
                        subscriber.putCompletion()
                    } else if !fetching {
                        fetching = true
                        guard let reference else { subscriber.putError(.unavailable); return }
                        fetch.set(fetchedMediaResource(mediaBox: context.account.postbox.mediaBox, userLocation: .peer(peerId), userContentType: .story, reference: .media(media: .story(peer: reference, id: original.id, media: original.media._asMedia()), resource: file.resource), range: nil).start(error: { _ in
                            subscriber.putError(.unavailable)
                        }))
                    }
                }))
                return operations
            }
        }
    } |> timeout(180, queue: .mainQueue(), alternate: .fail(.unavailable))
    requests.add(showModalProgress(signal: resource, for: context.window).start(next: { data in
        guard data.complete, !cancelled.with({ $0 }), isCurrent() else { notifyFinished(); return }
        requests.add((validate() |> deliverOnMainQueue).start(next: { allowed in
            guard !cancelled.with({ $0 }), isCurrent() else { notifyFinished(); return }
            guard allowed else {
                notifyFinished()
                alert(for: context.window, info: L.unscoped.unknownError)
                return
            }
            let panel = NSSavePanel()
            panel.nameFieldStringValue = regramStoryDefaultFileName(file: file, timestamp: original.timestamp)
            panel.beginSheetModal(for: context.window) { response in
                guard response == .OK, let destination = panel.url, !cancelled.with({ $0 }) else {
                    notifyFinished()
                    return
                }
                requests.add((validate() |> deliverOnMainQueue).start(next: { allowed in
                    guard !cancelled.with({ $0 }) else { notifyFinished(); return }
                    guard allowed else {
                        notifyFinished()
                        alert(for: context.window, info: L.unscoped.unknownError)
                        return
                    }
                    let source = URL(fileURLWithPath: data.path).resolvingSymlinksInPath()
                    DispatchQueue.global(qos: .userInitiated).async {
                        let manager = FileManager.default
                        do {
                            let replacementDir = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination, create: true)
                            defer { try? manager.removeItem(at: replacementDir) }
                            let temporary = replacementDir.appendingPathComponent(destination.lastPathComponent)
                            try manager.copyItem(at: source, to: temporary)
                            if (try? manager.attributesOfItem(atPath: destination.path)) != nil {
                                _ = try manager.replaceItemAt(destination, withItemAt: temporary)
                            } else {
                                try manager.moveItem(at: temporary, to: destination)
                            }
                            notifyFinished()
                        } catch {
                            notifyFinished()
                            DispatchQueue.main.async {
                                alert(for: context.window, info: error.localizedDescription)
                            }
                        }
                    }
                }))
            }
        }))
    }, error: { _ in
        notifyFinished()
        guard !cancelled.with({ $0 }), isCurrent() else { return }
        alert(for: context.window, info: L.unscoped.unknownError)
    }))
    return ActionDisposable {
        _ = cancelled.swap(true)
        requests.dispose()
        notifyFinished()
    }
}
