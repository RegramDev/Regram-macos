import TelegramMediaImages
import MediaFetchPolicy
import Foundation
import FoundationUtils
import Cocoa
import TelegramCore
import Postbox
import SwiftSignalKit
import TGUIKit
import InAppSettings
import LockdownMode
import TelegramTheme

private let downloadsCopyQueue = Queue(name: "org.telegram.DownloadsCopy", qos: .userInitiated)
private let automaticDownloadsCopyQueue = Queue(name: "org.telegram.AutomaticDownloadsCopy", qos: .utility)

private func sanitizedDownloadComponent(_ value: String) -> String {
    value.trimmingCharacters(in: .whitespacesAndNewlines)
        .replacingOccurrences(of: "/", with: "-")
        .replacingOccurrences(of: ":", with: "-")
}

private func downloadedPathTimestamp(_ value: TimeInterval) -> Int32 {
    guard value.isFinite else {
        return 0
    }
    return Int32(min(max(value, Double(Int32.min)), Double(Int32.max)))
}

private func copyToUnusedPath(_ boxPath: String, _ preferred: String) -> String? {
    let resolvedSource = MediaImageExportValidation.resolveSourcePath(boxPath)
    let manager = FileManager.default
    let preferredURL = URL(fileURLWithPath: preferred)
    guard let stagingDirectory = try? MediaImageExportValidation.makeStagingDirectory(for: preferredURL) else {
        return nil
    }
    defer {
        try? manager.removeItem(at: stagingDirectory)
    }
    let temporaryURL = stagingDirectory.appendingPathComponent(preferredURL.lastPathComponent)
    do {
        try MediaBoxContent.copyItem(atPath: resolvedSource, toPath: temporaryURL.path)
        _ = try MediaImageExportValidation.validateExportedFile(at: temporaryURL, requireImageHeader: false)
    } catch {
        return nil
    }
    let base = preferred.nsstring.deletingPathExtension
    let ext = preferred.nsstring.pathExtension
    var candidate = preferred
    var index = 1
    while index < 10000 {
        if !manager.fileExists(atPath: candidate, isDirectory: nil) {
            do {
                try manager.moveItem(at: temporaryURL, to: URL(fileURLWithPath: candidate))
                return candidate
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
            } catch {
                return nil
            }
        }
        candidate = ext.isEmpty ? "\(base) (\(index))" : "\(base) (\(index)).\(ext)"
        index += 1
    }
    return nil
}

private func copyToWritableDownloadFolder(from boxPath: String, preferredFolder: String, baseName: String, ext: String) -> String? {
    let fallbackFolder = NSSearchPathForDirectoriesInDomains(.downloadsDirectory, .userDomainMask, true).first ?? AutomaticMediaDownloadSettings.defaultSettings.downloadFolder
    let folders = preferredFolder == fallbackFolder ? [preferredFolder] : [preferredFolder, fallbackFolder]
    let manager = FileManager.default
    let fileName = ext.isEmpty ? baseName : "\(baseName).\(ext)"
    for folder in folders where !folder.isEmpty {
        do {
            if !manager.fileExists(atPath: folder) {
                try manager.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: nil)
            }
            if let copied = copyToUnusedPath(boxPath, "\(folder)/\(fileName)") {
                return copied
            }
        } catch {
            continue
        }
    }
    return nil
}

public func copyToDownloads(_ file: TelegramMediaFile, postbox: Postbox, saveAnyway: Bool = false, automatic: Bool = false) -> Signal<String?, NoError>  {
    guard lockdownFileRule(file, scope: .extended) != .never else { return .single(nil) }
    let path = downloadFilePath(file, postbox)
    let queue = automatic ? automaticDownloadsCopyQueue : downloadsCopyQueue
    if LockdownMode.effectiveRule(for: .riskyFiles) != .allow {
        return path |> deliverOn(queue) |> map { paths -> String? in
            guard lockdownFileRule(file, scope: .extended) != .never, let (source, destination) = paths else { return nil }
            let resolvedSource = MediaImageExportValidation.resolveSourcePath(source)
            let temporary = TempBox.shared.tempFile(fileName: (destination as NSString).lastPathComponent)
            do {
                try MediaBoxContent.copyItem(atPath: resolvedSource, toPath: temporary.path)
                _ = try MediaImageExportValidation.validateExportedFile(at: URL(fileURLWithPath: temporary.path), requireImageHeader: false)
                FileQuarantine.mark(temporary.path)
                return temporary.path
            } catch {
                TempBox.shared.dispose(temporary)
                return nil
            }
        }
    }
    return combineLatest(queue: queue, path, downloadedFilePaths(postbox) |> take(1)) |> map { (expanded, paths) in
        guard lockdownFileRule(file, scope: .extended) != .never, case (let boxPath, let preferred)? = expanded else {
            return nil
        }
        let resolvedBoxPath = MediaImageExportValidation.resolveSourcePath(boxPath)
        let id = file.fileId
        if let path = paths.path(for: id), !saveAnyway {
            let lastModified = downloadedPathTimestamp(FileManager.default.modificationDateForFileAtPath(path: path.downloadedPath)?.timeIntervalSince1970 ?? 0)
            if fileSize(path.downloadedPath) == Int64(path.size), lastModified == path.lastModified {
                return path.downloadedPath
            }
        }
        let folder = preferred.nsstring.deletingLastPathComponent
        let lastComponent = preferred.nsstring.lastPathComponent
        let ext = lastComponent.nsstring.pathExtension
        let rawBase = ext.isEmpty ? lastComponent : lastComponent.nsstring.deletingPathExtension
        let baseName = rawBase.isEmpty ? "file" : rawBase
        guard let copiedPath = copyToWritableDownloadFolder(from: resolvedBoxPath, preferredFolder: folder, baseName: baseName, ext: ext) else {
            return nil
        }
        FileQuarantine.mark(copiedPath)
        
        let lastModified = FileManager.default.modificationDateForFileAtPath(path: copiedPath)?.timeIntervalSince1970 ?? FileManager.default.creationDateForFileAtPath(path: copiedPath)?.timeIntervalSince1970 ?? Date().timeIntervalSince1970
        
        let fs = MediaBoxContent.contentSize(path: resolvedBoxPath)
        let fileSize = fs ?? file.size ?? 0
        let path = DownloadedPath(id: id, downloadedPath: copiedPath, size: Int64(fileSize), lastModified: downloadedPathTimestamp(lastModified))
        
        _ = updateDownloadedFilePaths(postbox, {
            $0.withAddedPath(path)
        }).start()
        
        return copiedPath
    }
}

public func downloadFilePath(_ file: TelegramMediaFile, _ postbox: Postbox) -> Signal<(String, String)?, NoError> {
    return combineLatest(postbox.mediaBox.resourceData(file.resource), automaticDownloadSettings(postbox: postbox)) |> take(1) |> mapToSignal { data, settings -> Signal< (String, String)?, NoError> in
        if data.complete {
            let resolvedStoragePath = MediaImageExportValidation.resolveSourcePath(data.storagePath)
            let rawName = sanitizedDownloadComponent((file.fileName ?? "").fixedFileName)
            let fallbackName = sanitizedDownloadComponent(resolvedStoragePath.nsstring.lastPathComponent.fixedFileName)
            let fileName = rawName.isEmpty ? (fallbackName.isEmpty ? "file" : fallbackName) : rawName
            var ext = fileName.nsstring.pathExtension
            if ext.isEmpty {
                ext = fileExt(file.mimeType) ?? ""
            }
            if file.mimeType.hasPrefix("image/") || MediaImageFormat.allKnownImageExtensions.contains(ext.lowercased()),
               let header = MediaImageExportValidation.readHeaderBytes(atPath: resolvedStoragePath, limit: 64),
               let detected = MediaImageExportValidation.detectImageFormat(from: header) {
                if ext.isEmpty || (MediaImageFormat.allKnownImageExtensions.contains(ext.lowercased()) && !detected.validExtensions.contains(ext.lowercased())) {
                    ext = detected.preferredExtension
                }
            }
            let rawStem = fileName.nsstring.deletingPathExtension
            let stem = rawStem.isEmpty ? (fallbackName.isEmpty ? "file" : fallbackName) : rawStem
            if !ext.isEmpty {
                return .single((resolvedStoragePath, "\(settings.downloadFolder)/\(stem).\(ext)"))
            } else {
                return .single((resolvedStoragePath, "\(settings.downloadFolder)/\(stem)"))
            }
        } else {
            return .single(nil)
        }
    }
}

public func fileFinderPath(_ file: TelegramMediaFile, _ postbox: Postbox) -> Signal<String?, NoError> {
    guard lockdownFileRule(file, scope: .extended) != .never else { return .single(nil) }
    if LockdownMode.effectiveRule(for: .riskyFiles) != .allow {
        return downloadFilePath(file, postbox) |> map { $0?.0 }
    }
    return combineLatest(downloadFilePath(file, postbox), downloadedFilePaths(postbox)) |> map { (expanded, paths) in
        guard let (_, adopted) = expanded else {
            return nil
        }
        if let id = file.id {
            do {
                
                if let path = paths.path(for: id) {
                    let lastModified = downloadedPathTimestamp(FileManager.default.modificationDateForFileAtPath(path: path.downloadedPath)?.timeIntervalSince1970 ?? 0)
                    if fileSize(path.downloadedPath) == Int64(path.size), lastModified == path.lastModified {
                       return path.downloadedPath
                    }
                }
                
                return adopted
            }
        } else {
            return nil
        }
    }
}
