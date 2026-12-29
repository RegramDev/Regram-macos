import TelegramMediaImages
import MediaFetchPolicy
import Cocoa
import TelegramCore
import Postbox
import SwiftSignalKit
import InAppSettings
import TGUIKit
import TelegramTheme
import TelegramUtils
import FoundationUtils
import Localization
import LockdownMode
import TelegramContext

public func saveAs(_ file: TelegramMediaFile, account: Account) {
    let mediaBox = account.postbox.mediaBox
    let dataSignal = mediaBox.resourceData(file.resource) |> take(1) |> mapToSignal { data -> Signal<MediaResourceData, NoError> in
        if data.complete {
            return .single(data)
        }
        let fetch = fetchedMediaResource(mediaBox: mediaBox, userLocation: .other, userContentType: .init(file: file), reference: .media(media: .standalone(media: file), resource: file.resource), statsCategory: statsCategoryForFileWithAttributes(file.attributes))
        |> `catch` { _ -> Signal<FetchResourceSourceType, NoError> in
            return .complete()
        }
        |> mapToSignal { _ -> Signal<MediaResourceData, NoError> in
            return mediaBox.resourceData(file.resource) |> filter { $0.complete } |> take(1)
        }
        return showModalProgress(signal: fetch, for: mainWindow)
    }
    let name = dataSignal |> mapToSignal { data -> Signal<(String, String), NoError> in
        guard data.complete else {
            return .complete()
        }
        if let ext = file.fileName?.nsstring.pathExtension, !ext.isEmpty {
            return .single((data.storagePath, ext))
        }
        let ext = data.storagePath.nsstring.pathExtension
        return resourceType(mimeType: file.mimeType) |> map { type in
            return (data.storagePath, type == "*" || type == nil ? (ext.isEmpty ? "file" : ext) : type!)
        }
    } |> take(1) |> deliverOnMainQueue

    confirmLockdownFileExport(file, for: mainWindow) { confirmed in
        if confirmed {
            _ = name.start(next: { path, ext in
                guard lockdownFileRule(file, scope: .extended) != .never else { return }
                MediaFileSavingHooks.shared.savePanel(path, ext, mainWindow, file.fileName)
            })
        }
    }
}

public func saveAs(_ file: TelegramMediaFile, context: any AccountContextProtocol, message: Message, window: Window? = nil) {
    let targetWindow = window ?? context.window
    let extSignal: Signal<String, NoError>
    if let ext = file.fileName?.nsstring.pathExtension, !ext.isEmpty {
        extSignal = .single(ext)
    } else {
        extSignal = resourceType(mimeType: file.mimeType) |> map { type in
            return type == "*" || type == nil ? "file" : type!
        }
    }
    _ = (extSignal |> take(1) |> deliverOnMainQueue).start(next: { ext in
        let save = {
            guard lockdownFileRule(file, scope: .extended) != .never else {
                explainLockdownFileBlock(for: targetWindow)
                return
            }
            saveMediaAs(resource: file.resource, reference: .message(message: MessageReference(message), media: file), context: context, message: message, window: targetWindow, ext: ext, defaultName: file.fileName, contentType: .init(file: file), statsCategory: statsCategoryForFileWithAttributes(file.attributes), requireImageHeader: false, normalizeImageExtension: false)
        }
        let confirmation = context.account.postbox.mediaBox.resourceData(file.resource) |> take(1) |> mapToSignal { data -> Signal<Bool, NoError> in
            if lockdownFileRule(file, scope: .extended) == .never {
                return .single(false)
            }
            return data.complete ? .single(true) : confirmLockdownFileDownload(file, for: targetWindow)
        }
        if lockdownFileRule(file, scope: .extended) == .never {
            explainLockdownFileBlock(for: targetWindow)
        } else if lockdownFileRule(file) != .allow {
            _ = (confirmation |> deliverOnMainQueue).startStandalone(next: { confirmed in
                if confirmed { save() }
            })
        } else {
            save()
        }
    })
}

public func saveImageAs(_ image: TelegramMediaImage, context: any AccountContextProtocol, message: Message, window: Window? = nil, preferredResource: MediaResource? = nil) {
    guard let resource = preferredResource ?? MediaImageExportValidation.preferredImageRepresentation(for: image)?.resource else {
        return
    }
    let targetWindow = window ?? context.window
    let mediaBox = context.account.postbox.mediaBox
    _ = (mediaBox.resourceData(resource) |> take(1) |> deliverOnMainQueue).startStandalone(next: { data in
        let ext: String
        if data.complete {
            ext = MediaImageExportValidation.preferredImageExtension(atPath: data.storagePath, fallback: "jpg")
        } else {
            ext = "jpg"
        }
        saveMediaAs(resource: resource, reference: .message(message: MessageReference(message), media: image), context: context, message: message, window: targetWindow, ext: ext, contentType: .image, statsCategory: .image, requireImageHeader: true, normalizeImageExtension: true)
    })
}

private func fetchedSaveMediaData(data: Signal<MediaResourceData, NoError>, status: Signal<MediaResourceStatus, NoError>, fetch: Signal<FetchResourceSourceType, FetchResourceError>) -> Signal<MediaResourceData, FetchResourceError> {
    return Signal { subscriber in
        let disposables = DisposableSet()
        var finished = false

        func finish(_ value: MediaResourceData? = nil, error: FetchResourceError? = nil) {
            guard !finished else {
                return
            }
            finished = true
            disposables.dispose()
            if let value = value {
                subscriber.putNext(value)
            }
            if let error = error {
                subscriber.putError(error)
            } else {
                subscriber.putCompletion()
            }
        }

        disposables.add((data |> filter { $0.complete } |> take(1) |> deliverOnMainQueue).start(next: { value in
            finish(value)
        }))

        disposables.add((fetch |> deliverOnMainQueue).start(error: { error in
            finish(error: error)
        }, completed: {
            guard !finished else {
                return
            }
            let timeoutDisposable = MetaDisposable()
            disposables.add(timeoutDisposable)
            let timer = SwiftSignalKit.Timer(timeout: 5.0, repeat: false, completion: {
                if !finished {
                    finish(error: .generic)
                }
            }, queue: .mainQueue())
            timer.start()
            timeoutDisposable.set(ActionDisposable {
                timer.invalidate()
            })
        }))

        disposables.add((status |> deliverOnMainQueue).start(next: { _ in }))

        return ActionDisposable {
            finished = true
            disposables.dispose()
        }
    } |> runOn(.mainQueue())
}

public struct SaveMediaDestination {
    private struct FileIdentity: Equatable {
        let systemFileNumber: UInt64?
        let size: UInt64?
        let modificationDate: Date?
    }

    private let url: URL
    private let identity: FileIdentity?

    public init(url: URL) throws {
        self.url = url
        self.identity = try SaveMediaDestination.identity(at: url)
    }

    private static func identity(at url: URL) throws -> FileIdentity? {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            return FileIdentity(
                systemFileNumber: (attributes[.systemFileNumber] as? NSNumber)?.uint64Value,
                size: (attributes[.size] as? NSNumber)?.uint64Value,
                modificationDate: attributes[.modificationDate] as? Date
            )
        } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
            return nil
        }
    }

    public func copy(from path: String) throws {
        _ = try self.copy(from: path, requireImageHeader: false, normalizeImageExtension: false)
    }

    @discardableResult
    public func copy(from path: String, requireImageHeader: Bool, normalizeImageExtension: Bool) throws -> URL {
        return try MediaImageExportValidation.atomicCopyResolvedItem(
            from: path,
            to: self.url,
            requireImageHeader: requireImageHeader,
            normalizeImageExtension: normalizeImageExtension,
            verifyDestinationUnchanged: {
                let current = try SaveMediaDestination.identity(at: self.url)
                guard self.identity == current else {
                    throw CocoaError(.fileWriteFileExists)
                }
            },
            destinationExisted: self.identity != nil
        )
    }
}

private func saveMediaAs(resource: MediaResource, reference: AnyMediaReference, context: any AccountContextProtocol, message: Message, window: Window, ext: String, defaultName: String? = nil, contentType: MediaResourceUserContentType, statsCategory: MediaResourceStatsCategory, requireImageHeader: Bool, normalizeImageExtension: Bool) {
    let panel = NSSavePanel()
    panel.allowsOtherFileTypes = true
    panel.isExtensionHidden = false
    let dateFormatter = DateFormatter()
    dateFormatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
    let sanitizedDefault = defaultName?.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
    if let name = sanitizedDefault, !name.isEmpty {
        if name.nsstring.pathExtension.isEmpty && !ext.isEmpty {
            panel.nameFieldStringValue = "\(name).\(ext)"
        } else {
            panel.nameFieldStringValue = name
        }
    } else {
        panel.nameFieldStringValue = ext.isEmpty ? dateFormatter.string(from: Date()) : "\(dateFormatter.string(from: Date())).\(ext)"
    }
    let level = window.level
    window.level = .normal

    panel.begin { result in
        window.level = level
        guard result == .OK, let url = panel.url else {
            return
        }
        if let file = reference.media as? TelegramMediaFile, lockdownFileRule(file, scope: .extended) == .never {
            explainLockdownFileBlock(for: window)
            return
        }
        let destination: SaveMediaDestination
        do {
            destination = try SaveMediaDestination(url: url)
        } catch {
            showModalText(for: window, text: L.unscoped.unknownError)
            return
        }
        let mediaBox = context.account.postbox.mediaBox
        let disposable = MetaDisposable()
        let signal = mediaBox.resourceData(resource) |> take(1) |> castError(FetchResourceError.self) |> deliverOnMainQueue |> mapToSignal { data -> Signal<MediaResourceData, FetchResourceError> in
            if data.complete {
                return .single(data)
            }
            let fetchSignal = fetchedSaveMediaData(data: mediaBox.resourceData(resource), status: mediaBox.resourceStatus(resource), fetch: fetchedMediaResource(mediaBox: mediaBox, userLocation: .peer(message.id.peerId), userContentType: contentType, reference: reference.resourceReference(resource), statsCategory: statsCategory))
            return showModalProgress(signal: fetchSignal, for: window)
        } |> deliverOnMainQueue
        disposable.set(signal.start(next: { data in
            if let file = reference.media as? TelegramMediaFile, lockdownFileRule(file, scope: .extended) == .never {
                explainLockdownFileBlock(for: window)
                return
            }
            let storagePath = data.storagePath
            Queue.concurrentDefaultQueue().async {
                if let file = reference.media as? TelegramMediaFile, lockdownFileRule(file, scope: .extended) == .never {
                    return
                }
                let savedURL = try? destination.copy(from: storagePath, requireImageHeader: requireImageHeader, normalizeImageExtension: normalizeImageExtension)
                Queue.mainQueue().async {
                    if let savedURL {
                        delay(0.3, closure: {
                            MediaFileSavingHooks.shared.showSavedPathSuccess(savedURL.path)
                        })
                    } else {
                        showModalText(for: window, text: L.unscoped.unknownError)
                    }
                }
            }
        }, error: { _ in
            showModalText(for: window, text: L.unscoped.unknownError)
        }))
    }
}

public func showInFinder(_ file:TelegramMediaFile, account:Account)  {
    confirmLockdownFileExport(file, for: mainWindow) { confirmed in
        if confirmed {
            _ = (copyToDownloads(file, postbox: account.postbox) |> take(1) |> deliverOnMainQueue).startStandalone(next: { path in
                if let path, lockdownFileRule(file, scope: .extended) != .never {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                }
            })
        }
    }
}
