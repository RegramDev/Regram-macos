import Cocoa
import TelegramCore

import Postbox
import SwiftSignalKit
import TGUIKit
import Localization
import TelegramTheme
import TelegramContext
import TelegramUtils
import ChatModeTypes
import ChatHistoryModel
import LocalAnimations
import TelegramMediaImages
import MediaFetchPolicy
import MediaFileSaving
import MediaPlayerCore
import MessageUtils
import ColorPalette
import InAppSettings
import FoundationUtils
import ObjcUtils

public class MGalleryPhotoItem: MGalleryItem {
    
    public let media:TelegramMediaImage
    public let secureIdAccessContext: SecureIdAccessContext?
    let representation:TelegramMediaImageRepresentation
    private let livePhotoVideo: TelegramMediaFile?
    private var livePhotoPlayer: MediaPlayer?
    private weak var livePhotoPlayerView: MediaPlayerView?
    private var didAutoplayLivePhoto: Bool = false
    private var isRotated: Bool = false
    public private(set) var isLivePlaybackActive: Bool = false
    private var isLiveAutoplaying: Bool = false
    private let livePlaying = ValuePromise<Bool>(false, ignoreRepeated: true)
    private let livePhotoViewDisposable = MetaDisposable()
    private let livePhotoStatusDisposable = MetaDisposable()
    private let livePhotoRotateDisposable = MetaDisposable()
    private let livePhotoFetching = MetaDisposable()
    private let sourceFile: TelegramMediaFile?
    private let sourceWebpage: TelegramMediaWebpage?
    private let livePhotoRetention = GalleryPlaybackRetention()
    private var livePhotoPlayerUsed: Bool = false
    public override init(_ context: any AccountContextProtocol, _ entry: GalleryEntry, _ pagerSize: NSSize) {
        var originalResource: MediaResource?
        var resolvedSourceFile: TelegramMediaFile?
        var resolvedSourceWebpage: TelegramMediaWebpage?
        let fallbackDimensions = PixelDimensions(width: max(1, Int32(pagerSize.width)), height: max(1, Int32(pagerSize.height)))
        let emptyFallbackRepresentation = TelegramMediaImageRepresentation(dimensions: fallbackDimensions, resource: LocalFileMediaResource(fileId: 0), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
        let emptyFallbackImage = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: [emptyFallbackRepresentation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        switch entry {
        case .message(let entry):
            let messageMedia = entry.message?.anyMedia ?? entry.message?.effectiveMedia.first(where: { value in
                if value is TelegramMediaImage { return true }
                if let file = value as? TelegramMediaFile { return file.isGraphicFile }
                return false
            }) ?? entry.message?.effectiveMedia.first
            if let webpage = messageMedia as? TelegramMediaWebpage {
                if case let .Loaded(content) = webpage.content, let image = content.image {
                    self.media = image
                } else if case let .Loaded(content) = webpage.content, let media = content.file {
                    originalResource = media.resource
                    resolvedSourceFile = media
                    resolvedSourceWebpage = webpage
                    let dims = [media.dimensions, media.previewRepresentations.last?.dimensions].compactMap { $0 }.first(where: { $0.width > 0 && $0.height > 0 }) ?? fallbackDimensions
                    let representation = TelegramMediaImageRepresentation(dimensions: dims, resource: media.resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
                    var representations = media.previewRepresentations
                    representations.append(representation)
                    self.media = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: representations, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                } else {
                    self.media = emptyFallbackImage
                }
            } else if let media = messageMedia as? TelegramMediaFile {
                originalResource = media.resource
                resolvedSourceFile = media
                let dims = [media.dimensions, media.previewRepresentations.last?.dimensions].compactMap { $0 }.first(where: { $0.width > 0 && $0.height > 0 }) ?? fallbackDimensions
                let representation = TelegramMediaImageRepresentation(dimensions: dims, resource: media.resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
                var representations = media.previewRepresentations
                representations.append(representation)
                self.media = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: representations, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            } else if let image = messageMedia as? TelegramMediaImage {
                self.media = image
            } else {
                self.media = emptyFallbackImage
            }
            secureIdAccessContext = nil
        case .instantMedia(let media, _):
            if let image = media.media as? TelegramMediaImage {
                self.media = image
            } else if let file = media.media as? TelegramMediaFile {
                originalResource = file.resource
                resolvedSourceFile = file
                let dims = [file.dimensions, file.previewRepresentations.last?.dimensions].compactMap { $0 }.first(where: { $0.width > 0 && $0.height > 0 }) ?? fallbackDimensions
                var representations = file.previewRepresentations
                representations.append(TelegramMediaImageRepresentation(dimensions: dims, resource: file.resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
                self.media = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: representations, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            } else {
                self.media = emptyFallbackImage
            }
            secureIdAccessContext = nil
        case let .secureIdDocument(document, _):
            self.media = document.image
            self.secureIdAccessContext = document.context
        case .media(let media, _, _):
            if let file = media as? TelegramMediaFile {
                originalResource = file.resource
                resolvedSourceFile = file
                let dims = [file.dimensions, file.previewRepresentations.last?.dimensions].compactMap { $0 }.first(where: { $0.width > 0 && $0.height > 0 }) ?? fallbackDimensions
                var representations = file.previewRepresentations
                representations.append(TelegramMediaImageRepresentation(dimensions: dims, resource: file.resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
                self.media = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: representations, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            } else if let image = media as? TelegramMediaImage {
                self.media = image
            } else {
                self.media = emptyFallbackImage
            }
            secureIdAccessContext = nil
        case let .photo(_, _, photo, _, _, _, _, _, _):
            self.media = photo
            secureIdAccessContext = nil
        }
        self.sourceFile = resolvedSourceFile
        self.sourceWebpage = resolvedSourceWebpage
        
        self.representation = galleryFullImageRepresentation(media.representations, preferredResource: originalResource) ?? emptyFallbackRepresentation
        if let message = entry.message, !message.containsSecretMedia {
            self.livePhotoVideo = media.video
        } else {
            self.livePhotoVideo = nil
        }
        super.init(context, entry, pagerSize)

        if let video = livePhotoVideo {
            let player = makeLivePhotoPlayer(video)
            self.livePhotoPlayer = player

            livePhotoViewDisposable.set(view.get().start(next: { [weak self] view in
                if let playerView = view.subviews.compactMap({ $0 as? MediaPlayerView }).first {
                    self?.livePhotoPlayerView = playerView
                    self?.livePhotoPlayer?.attachPlayerView(playerView)
                }
            }))

            livePhotoRotateDisposable.set(rotate.get().start(next: { [weak self] orientation in
                self?.isRotated = orientation != nil
                if orientation != nil {
                    self?.stopLivePhoto(animated: false)
                }
            }))
        }
    }

    private func makeLivePhotoPlayer(_ video: TelegramMediaFile) -> MediaPlayer {
        let fileReference = entry.fileReference(video)
        let player = MediaPlayer(postbox: context.account.postbox, userLocation: fileReference.userLocation, userContentType: fileReference.userContentType, reference: fileReference.resourceReference(video.resource), streamable: video.isStreamable, video: true, preferSoftwareDecoding: false, enableSound: false, fetchAutomatically: false, appliesContentFilter: false)
        player.actionAtEnd = .stop
        livePhotoStatusDisposable.set((player.status |> deliverOnMainQueue).start(next: { [weak self] status in
            switch status.status {
            case .playing:
                self?.setLivePhotoVideoVisible(true, animated: true)
            case .paused:
                self?.setLivePhotoVideoVisible(false, animated: true)
            case .buffering:
                break
            }
        }))
        return player
    }

    private static func makeLivePhotoPlayerView(frame: NSRect) -> MediaPlayerView {
        let playerView = MediaPlayerView(backgroundThread: true)
        playerView.setVideoLayerGravity(.resizeAspectFill)
        playerView.autoresizingMask = [.width, .height]
        playerView.frame = frame
        playerView.layer?.opacity = 0
        playerView.layer?.zPosition = 1
        return playerView
    }

    private func releaseLivePhotoPlayerIfDistant() {
        guard let video = livePhotoVideo else {
            return
        }
        livePhotoRetention.requestRelease(isLoaded: livePhotoPlayerUsed, isPictureInPicture: false, isFullscreen: false, position: {
            return (0, 0)
        }, release: {
            let previous = self.livePhotoPlayer
            let player = makeLivePhotoPlayer(video)
            self.livePhotoPlayer = player
            self.livePhotoPlayerUsed = false
            self.isLivePlaybackActive = false
            self.isLiveAutoplaying = false
            self.updateLivePlaying()
            previous?.pause()
            if let current = self.livePhotoPlayerView, let superview = current.superview {
                let playerView = MGalleryPhotoItem.makeLivePhotoPlayerView(frame: current.frame)
                superview.replaceSubview(current, with: playerView)
                self.livePhotoPlayerView = playerView
                player.attachPlayerView(playerView)
            }
            _ = self.livePhotoRetention.restore()
        })
    }

    public var isLivePhoto: Bool {
        return livePhotoVideo != nil
    }

    public var isLivePlaying: Bool {
        return isLivePlaybackActive || isLiveAutoplaying
    }

    public var livePlayingValue: Signal<Bool, NoError> {
        return livePlaying.get()
    }

    private func updateLivePlaying() {
        livePlaying.set(isLivePlaying)
    }

    public func toggleLivePlayback() {
        if isLivePlaying {
            stopLivePhoto(animated: true)
        } else {
            setLivePlayback(true)
        }
    }

    private func finishLiveAutoplay() {
        guard isLiveAutoplaying else {
            return
        }
        isLiveAutoplaying = false
        updateLivePlaying()
    }

    public func setLivePlayback(_ active: Bool) {
        guard let player = livePhotoPlayer, isLivePlaybackActive != active else {
            return
        }
        if active {
            guard !isRotated else {
                return
            }
            isLivePlaybackActive = true
            isLiveAutoplaying = false
            livePhotoPlayerUsed = true
            updateLivePlaying()
            player.actionAtEnd = .loop(nil)
            player.playOnceWithSound(playAndRecord: false)
        } else {
            stopLivePhoto(animated: true)
        }
    }

    private func stopLivePhoto(animated: Bool) {
        guard let player = livePhotoPlayer, livePhotoPlayerUsed || isLivePlaybackActive else {
            return
        }
        isLivePlaybackActive = false
        isLiveAutoplaying = false
        updateLivePlaying()
        player.actionAtEnd = .stop
        player.setSoundEnabled(false)
        player.seek(timestamp: 0, play: false)
        setLivePhotoVideoVisible(false, animated: animated)
    }

    private func setLivePhotoVideoVisible(_ visible: Bool, animated: Bool) {
        guard let layer = livePhotoPlayerView?.layer else {
            return
        }
        let opacity: Float = visible ? 1 : 0
        guard layer.opacity != opacity else {
            return
        }
        layer.opacity = opacity
        if animated {
            layer.animateAlpha(from: visible ? 0 : 1, to: CGFloat(opacity), duration: 0.2)
        }
    }

    public override func singleView() -> NSView {
        let view = super.singleView()
        if livePhotoVideo != nil {
            view.addSubview(MGalleryPhotoItem.makeLivePhotoPlayerView(frame: view.bounds))
        }
        return view
    }

    public override func appear(for view: NSView?) {
        super.appear(for: view)
        livePhotoRetention.appeared()
        if let player = livePhotoPlayer, !didAutoplayLivePhoto, !isRotated {
            didAutoplayLivePhoto = true
            isLiveAutoplaying = true
            livePhotoPlayerUsed = true
            updateLivePlaying()
            player.actionAtEnd = .action({ [weak self] in
                Queue.mainQueue().async {
                    self?.finishLiveAutoplay()
                }
            })
            player.seek(timestamp: 0, play: true)
        }
    }

    public override func disappear(for view: NSView?) {
        super.disappear(for: view)
        stopLivePhoto(animated: false)
        if livePhotoRetention.disappeared() {
            releaseLivePhotoPlayerIfDistant()
        }
    }
    
    
    public override var sizeValue: NSSize {
        if let modifiedSize = modifiedSize, modifiedSize.width > 0, modifiedSize.height > 0 {
            return modifiedSize.fitted(pagerSize)
        }
        let dims = representation.dimensions.size
        if dims.width > 0 && dims.height > 0 {
            return dims.fitted(pagerSize)
        }
        return pagerSize
    }
    
    public override func smallestValue(for size: NSSize) -> NSSize {
        let dims = representation.dimensions.size
        if let modifiedSize = modifiedSize, modifiedSize.width > 0, modifiedSize.height > 0 {
            if dims.width > 0 && dims.height > 0 {
                let lhsProportion = modifiedSize.width / modifiedSize.height
                let rhsProportion = dims.width / dims.height
                if lhsProportion != rhsProportion {
                    return modifiedSize.fitted(size)
                }
            } else {
                return modifiedSize.fitted(size)
            }
        }
        if dims.width > 0 && dims.height > 0 {
            return dims.fitted(size)
        }
        return pagerSize
    }
    
    public override var status:Signal<MediaResourceStatus, NoError> {
        return context.account.postbox.mediaBox.resourceStatus(representation.resource)
    }
    
    private var hasRequested: Bool = false
    
    public override func request(immediately: Bool) {
        if let file = entry.file, lockdownFileRule(file, scope: .extended) != .allow { return }
        super.request(immediately: immediately)
        livePhotoRetention.cancelPendingRelease()
        
        if !hasRequested {
            let context = self.context
            let entry = self.entry
            let media = self.media
            let secureIdAccessContext = self.secureIdAccessContext
                        
            let sizeValue: Signal<NSSize, NoError> = size.get() |> map { size in
                return NSMakeSize(floorToScreenPixels(System.backingScale, size.width), floorToScreenPixels(System.backingScale, size.height))
            } |> distinctUntilChanged(isEqual: { lhs, rhs -> Bool in
                return lhs == rhs
            })
            
            let rotateValue = rotate.get() |> distinctUntilChanged(isEqual: { lhs, rhs -> Bool in
                return lhs == rhs
            })
            
            
            let signal = combineLatest(sizeValue, rotateValue) |> mapToSignal { [weak self] size, orientation -> Signal<(NSSize, ImageOrientation?), NoError> in
                guard let `self` = self else {return .complete()}
                
                var size = size
                if self.sizeValue.width > self.sizeValue.height && size.width < size.height
                    || self.sizeValue.width < self.sizeValue.height && size.width > size.height {
                    size = NSMakeSize(size.height, size.width)
                }
                
                var newSize = self.smallestValue(for: size)
                if let orientation = orientation {
                    if orientation == .right || orientation == .left {
                        newSize = self.rotatedSize(newSize)
                    }
                }
                return .single((newSize, orientation))
                
            }
            
            class Data {
                let image: NSImage?
                let orientation: ImageOrientation?
                init(_ image: NSImage?, _ orientation: ImageOrientation?) {
                    self.image = image
                    self.orientation = orientation
                }
            }
            
            let fullRepresentation = representation
            let result = combineLatest(signal, self.magnify.get() |> distinctUntilChanged, displayScale.get()) |> mapToSignal { [weak self] data, magnify, scale -> Signal<Data, NoError> in
                
                let (size, orientation) = data
                return chatGalleryPhoto(account: context.account, imageReference: entry.imageReference(media), toRepresentationSize: fullRepresentation.dimensions.size, scale: scale, secureIdAccessContext: secureIdAccessContext, synchronousLoad: true, drawChessboard: true, fullRepresentation: fullRepresentation)
                    |> deliverOn(graphicsThreadPool)
                    |> map { [weak self] transform in
                        
                        var size = NSMakeSize(ceil(size.width * magnify), ceil(size.height * magnify))
                        let image = transform(TransformImageArguments(corners: ImageCorners(), imageSize: size, boundingSize: size, intrinsicInsets: NSEdgeInsets()))
                        
                        if let image = image, orientation == nil {
                            let newSize = image.size.aspectFitted(size)
                            if newSize != size {
                                size = newSize
                                let modifiedSize = image.size
                                Queue.mainQueue().async {
                                    self?.modifiedSize = modifiedSize
                                }
                            }
                        }
                        
                        if let orientation = orientation {
                            let transformed = image?.createMatchingBackingDataWithImage(orienation: orientation, keepColorSpace: true)
                            if let transformed = transformed {
                                return Data(NSImage(cgImage: transformed, size: size), orientation)
                            }
                        }
                        if let image = image {
                            return Data(NSImage(cgImage: image, size: size), orientation)
                        } else {
                            return Data(nil, orientation)
                        }
                }
                
            }
            
            path.set(context.account.postbox.mediaBox.resourceData(representation.resource) |> mapToSignal { resource -> Signal<String, NoError> in
                if resource.complete {
                    let resolvedPath = MediaImageExportValidation.resolveSourcePath(resource.storagePath)
                    let ext = MediaImageExportValidation.preferredImageExtension(atPath: resolvedPath, fallback: kMediaImageExt)
                    return .single(link(path: resolvedPath, ext: ext) ?? resolvedPath)
                }
                return .never()
            })
            
            self.image.set(result |> map { GPreviewValueClass(.image($0.image, $0.orientation)) } |> deliverOnMainQueue)
            
            
            fetch()
            
            hasRequested = true
        }
        
    }
    
    public override var backgroundColor: NSColor {
        if !entry.regramCanExport(accountId: context.peerId.toInt64(), cachedData: cachedPeerData) {
            return .clear
        } else {
            return theme.colors.transparentBackground
        }
    }
    
    public override func fetch() -> Void {
        if let file = self.sourceFile {
            if let webpage = self.sourceWebpage {
                fetching.set(freeMediaFileInteractiveFetched(context: context, fileReference: .webPage(webPage: WebpageReference(webpage), media: file)).start())
            } else if let message = entry.message {
                fetching.set(messageMediaFileInteractiveFetched(context: context, messageId: message.id, messageReference: .init(message), file: file, userInitiated: true).start())
            } else {
                fetching.set(freeMediaFileInteractiveFetched(context: context, fileReference: .standalone(media: file)).start())
            }
        } else {
            let reference = entry.imageReference(media)
            fetching.set(fetchedMediaResource(mediaBox: context.account.postbox.mediaBox, userLocation: reference.userLocation, userContentType: reference.userContentType, reference: reference.resourceReference(representation.resource), statsCategory: .image).start())
        }
        if let video = livePhotoVideo, let message = entry.message {
            livePhotoFetching.set(messageMediaFileInteractiveFetched(context: context, messageId: message.id, messageReference: .init(message), file: video, userInitiated: true).start())
        }
    }
    
    public override func cancel() -> Void {
        super.cancel()
        livePhotoFetching.set(nil)
        if let file = self.sourceFile {
            if self.sourceWebpage != nil {
                cancelFreeMediaFileInteractiveFetch(context: context, resource: file.resource)
            } else if let message = entry.message {
                messageMediaFileCancelInteractiveFetch(context: context, messageId: message.id, file: file)
            } else {
                cancelFreeMediaFileInteractiveFetch(context: context, resource: file.resource)
            }
        }
        context.account.postbox.mediaBox.cancelInteractiveResourceFetch(representation.resource)
    }

    public override func releaseResources() {
        releaseLivePhotoPlayerIfDistant()
        stopLivePhoto(animated: false)
        guard hasRequested else {
            return
        }
        hasRequested = false
        releaseDisplayedImage()
    }
    
    
    deinit {
        var bp:Int = 0
        bp += 1
        livePhotoViewDisposable.dispose()
        livePhotoStatusDisposable.dispose()
        livePhotoRotateDisposable.dispose()
        livePhotoFetching.dispose()
    }
    
}
