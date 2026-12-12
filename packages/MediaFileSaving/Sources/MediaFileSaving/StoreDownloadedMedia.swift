import TelegramMediaImages
import Foundation
import SwiftSignalKit
import TelegramCore
import Postbox
import InAppSettings
import RegramCore

private final class DownloadedMediaStoreContext {
    private let queue: Queue
    private var disposable: Disposable?
    
    public init(queue: Queue) {
        self.queue = queue
    }
    
    deinit {
        self.disposable?.dispose()
    }
    
    public func start(postbox: Postbox, storeSettings: Signal<AutomaticMediaDownloadSettings, NoError>, timestamp: Int32, media: AnyMediaReference, completed: @escaping () -> Void) {
        guard let file = media.media as? TelegramMediaFile,
              !file.isMusic, !file.isAnimated, !file.isVideo, !file.isVoice, !file.isInstantVideo, !file.isSticker else {
            completed()
            return
        }
        let resource: TelegramMediaResource = file.resource
        self.disposable = (storeSettings
            |> map { storeSettings -> Bool in
                return storeSettings.automaticSaveDownloadedFiles
            }
            |> take(1)
            |> mapToSignal { store -> Signal<Bool, NoError> in
                guard store else {
                    return .single(false)
                }
                if case let .message(messageRef, _) = media, let messageId = messageRef.id {
                    if messageId.peerId.namespace == Namespaces.Peer.SecretChat {
                        return .single(false)
                    }
                    return postbox.transaction { transaction -> Bool in
                        guard let message = transaction.getMessage(messageId) else {
                            return false
                        }
                        if message.containsSecretMedia {
                            return false
                        }
                        let allowProtected = RegramAccountScope.shared.accountId(for: postbox).map {
                            RegramPreferences.shared.settings(accountId: $0)["allowSavingProtectedContent"].bool
                        } ?? false
                        if !allowProtected {
                            if message.isCopyProtected() {
                                return false
                            }
                            if let cachedUserData = transaction.getPeerCachedData(peerId: messageId.peerId) as? CachedUserData,
                               cachedUserData.flags.contains(.copyProtectionEnabled) || cachedUserData.flags.contains(.myCopyProtectionEnabled) {
                                return false
                            }
                        }
                        return true
                    }
                }
                return .single(true)
            }
            |> mapToSignal { store -> Signal<MediaResourceData, NoError> in
                if !store {
                    return .complete()
                } else {
                    return postbox.mediaBox.resourceData(resource) |> filter { $0.complete } |> take(1)
                }
            }
            |> deliverOn(queue)).start(next: { data in
                if !data.complete {
                    return
                }
                let storeAsset: () -> Void = {
                    if let file = media.media as? TelegramMediaFile {
                        if !file.isMusic && !file.isAnimated && !file.isVideo && !file.isVoice && !file.isInstantVideo && !file.isSticker {
                            _ = (copyToDownloads(file, postbox: postbox, automatic: true) |> take(1)).start()
                        }
                    }
                }
                
                storeAsset()

                completed()
            }, completed: {
                completed()
            })
    }
}

private final class DownloadedMediaStoreManagerPrivateImpl {
    private let queue: Queue
    private let postbox: Postbox
    
    private var storeContexts: [MediaId: DownloadedMediaStoreContext] = [:]
    
    private let storeSettings = Promise<AutomaticMediaDownloadSettings>()
    
    public init(queue: Queue, postbox: Postbox, accountManager: AccountManager<TelegramAccountManagerTypes>) {
        self.queue = queue
        self.postbox = postbox
        
        self.storeSettings.set(automaticDownloadSettings(postbox: postbox))
    }
    
    deinit {
        assert(self.queue.isCurrent())
    }
    
    public func store(_ media: AnyMediaReference, timestamp: Int32) {
        guard let id = media.media.id else {
            return
        }
        
        if self.storeContexts[id] == nil {
            let context = DownloadedMediaStoreContext(queue: self.queue)
            self.storeContexts[id] = context
            context.start(postbox: self.postbox, storeSettings: self.storeSettings.get(), timestamp: timestamp, media: media, completed: { [weak self, weak context] in
                guard let strongSelf = self, let context = context else {
                    return
                }
                assert(strongSelf.queue.isCurrent())
                if strongSelf.storeContexts[id] === context {
                    strongSelf.storeContexts.removeValue(forKey: id)
                }
            })
        }
    }
}

public final class DownloadedMediaStoreManagerImpl {
    private let queue = Queue()
    private let impl: QueueLocalObject<DownloadedMediaStoreManagerPrivateImpl>
    
    public init(postbox: Postbox, accountManager: AccountManager<TelegramAccountManagerTypes>) {
        let queue = self.queue
        self.impl = QueueLocalObject(queue: queue, generate: {
            return DownloadedMediaStoreManagerPrivateImpl(queue: queue, postbox: postbox, accountManager: accountManager)
        })
    }
    
    public func store(_ media: AnyMediaReference, timestamp: Int32) {
        self.impl.with { impl in
            impl.store(media, timestamp: timestamp)
        }
    }
}
