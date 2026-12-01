import Foundation
import Cocoa
import TelegramCore
import Postbox
import SwiftSignalKit
import TGUIKit
import InAppSettings
import TelegramTheme

private func sanitizedDownloadComponent(_ value: String) -> String {
    value.trimmingCharacters(in: .whitespacesAndNewlines)
        .replacingOccurrences(of: "/", with: "-")
        .replacingOccurrences(of: ":", with: "-")
}

private func uniqueDestinationPath(in folder: String, baseName: String, ext: String) -> String {
    var candidate = ext.isEmpty ? "\(folder)/\(baseName)" : "\(folder)/\(baseName).\(ext)"
    var i = 1
    while FileManager.default.fileExists(atPath: candidate) {
        candidate = ext.isEmpty ? "\(folder)/\(baseName) (\(i))" : "\(folder)/\(baseName) (\(i)).\(ext)"
        i += 1
    }
    return candidate
}

private func copyToWritableDownloadFolder(from sourcePath: String, preferredFolder: String, baseName: String, ext: String) -> String? {
    let resolvedSource = URL(fileURLWithPath: sourcePath).resolvingSymlinksInPath().path
    let fallbackFolder = NSSearchPathForDirectoriesInDomains(.downloadsDirectory, .userDomainMask, true).first ?? AutomaticMediaDownloadSettings.defaultSettings.downloadFolder
    let folders = preferredFolder == fallbackFolder ? [preferredFolder] : [preferredFolder, fallbackFolder]
    let manager = FileManager.default
    for folder in folders where !folder.isEmpty {
        do {
            if !manager.fileExists(atPath: folder) {
                try manager.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: nil)
            }
            let target = uniqueDestinationPath(in: folder, baseName: baseName, ext: ext)
            try manager.copyItem(atPath: resolvedSource, toPath: target)
            return target
        } catch {
            continue
        }
    }
    return nil
}

public func copyToDownloads(_ file: TelegramMediaFile, postbox: Postbox, saveAnyway: Bool = false) -> Signal<String?, NoError>  {
    let path = downloadFilePath(file, postbox)
    return combineLatest(queue: resourcesQueue, path, downloadedFilePaths(postbox) |> take(1)) |> map { (expanded, paths) in
        guard case (let boxPath, let adopted)? = expanded else {
            return nil
        }
        let id = file.fileId
        if let path = paths.path(for: id), !saveAnyway {
            let lastModified = Int32(FileManager.default.modificationDateForFileAtPath(path: path.downloadedPath)?.timeIntervalSince1970 ?? 0)
            if fileSize(path.downloadedPath) == Int64(path.size), lastModified == path.lastModified {
                return path.downloadedPath
            }
        }
        let folder = adopted.nsstring.deletingLastPathComponent
        let lastComponent = adopted.nsstring.lastPathComponent
        let ext = lastComponent.nsstring.pathExtension
        let rawBase = ext.isEmpty ? lastComponent : lastComponent.nsstring.deletingPathExtension
        let baseName = rawBase.isEmpty ? "file" : rawBase
        guard let copiedPath = copyToWritableDownloadFolder(from: boxPath, preferredFolder: folder, baseName: baseName, ext: ext) else {
            return nil
        }
        
        let lastModified = FileManager.default.modificationDateForFileAtPath(path: copiedPath)?.timeIntervalSince1970 ?? FileManager.default.creationDateForFileAtPath(path: copiedPath)?.timeIntervalSince1970 ?? Date().timeIntervalSince1970
        
        let fs = fileSize(boxPath)
        let fileSize = fs ?? file.size ?? 0
        let path = DownloadedPath(id: id, downloadedPath: copiedPath, size: Int64(fileSize), lastModified: Int32(lastModified))
        
        _ = updateDownloadedFilePaths(postbox, {
            $0.withAddedPath(path)
        }).start()
        
        return copiedPath
    }
}

public func downloadFilePath(_ file: TelegramMediaFile, _ postbox: Postbox) -> Signal<(String, String)?, NoError> {
    return combineLatest(postbox.mediaBox.resourceData(file.resource), automaticDownloadSettings(postbox: postbox)) |> take(1) |> mapToSignal { data, settings -> Signal< (String, String)?, NoError> in
        if data.complete {
            let rawName = sanitizedDownloadComponent((file.fileName ?? "").fixedFileName)
            let fallbackName = sanitizedDownloadComponent(data.path.nsstring.lastPathComponent.fixedFileName)
            let fileName = rawName.isEmpty ? (fallbackName.isEmpty ? "file" : fallbackName) : rawName
            var ext = fileName.nsstring.pathExtension
            if ext.isEmpty {
                ext = fileExt(file.mimeType) ?? ""
            }
            let rawStem = fileName.nsstring.deletingPathExtension
            let stem = rawStem.isEmpty ? (fallbackName.isEmpty ? "file" : fallbackName) : rawStem
            if !ext.isEmpty {
                return .single((data.path, "\(settings.downloadFolder)/\(stem).\(ext)"))
            } else {
                return .single((data.path, "\(settings.downloadFolder)/\(stem)"))
            }
        } else {
            return .single(nil)
        }
    }
}

public func fileFinderPath(_ file: TelegramMediaFile, _ postbox: Postbox) -> Signal<String?, NoError> {
    return combineLatest(downloadFilePath(file, postbox), downloadedFilePaths(postbox)) |> map { (expanded, paths) in
        guard let (_, adopted) = expanded else {
            return nil
        }
        if let id = file.id {
            do {
                
                if let path = paths.path(for: id) {
                    let lastModified = Int32(FileManager.default.modificationDateForFileAtPath(path: path.downloadedPath)?.timeIntervalSince1970 ?? 0)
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
