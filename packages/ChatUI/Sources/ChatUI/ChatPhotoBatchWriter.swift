import Foundation
import Postbox
import TelegramMediaUtils

struct ChatPhotoBatchWriter {
    struct File {
        let source: URL
        let name: String
    }

    static func copy(_ files: [File], to directory: URL, cancelled: () -> Bool = { false }) throws -> [URL] {
        guard !files.isEmpty else { return [] }
        let manager = FileManager.default
        let staging = directory.appendingPathComponent(".telegram-photos-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: staging) }

        var resolvedNames: [String] = []
        resolvedNames.reserveCapacity(files.count)
        for (index, file) in files.enumerated() {
            if cancelled() { throw CocoaError(.userCancelled) }
            guard !file.name.isEmpty, file.name == (file.name as NSString).lastPathComponent, file.name != ".", file.name != ".." else {
                throw CocoaError(.fileWriteInvalidFileName)
            }
            let resolvedSourcePath = MediaImageExportValidation.resolveSourcePath(file.source.path)
            let stagedURL = staging.appendingPathComponent("\(index)")
            try MediaBoxContent.copyItem(atPath: resolvedSourcePath, toPath: stagedURL.path)
            let detectedFormat = try MediaImageExportValidation.validateExportedFile(at: stagedURL, requireImageHeader: true)
            let currentName = file.name as NSString
            let currentExt = currentName.pathExtension.lowercased()
            let finalName: String
            if let detectedFormat, !detectedFormat.validExtensions.contains(currentExt) {
                let stem = currentExt.isEmpty ? file.name : currentName.deletingPathExtension
                finalName = "\(stem).\(detectedFormat.preferredExtension)"
            } else {
                finalName = file.name
            }
            resolvedNames.append(finalName)
        }

        var saved: [URL] = []
        do {
            for (index, targetName) in resolvedNames.enumerated() {
                if cancelled() { throw CocoaError(.userCancelled) }
                let name = targetName as NSString
                var suffix = 0
                while true {
                    let candidate: String
                    if suffix == 0 {
                        candidate = targetName
                    } else {
                        let ext = name.pathExtension
                        candidate = "\(name.deletingPathExtension) (\(suffix))" + (ext.isEmpty ? "" : ".\(ext)")
                    }
                    let destination = directory.appendingPathComponent(candidate)
                    do {
                        try manager.moveItem(at: staging.appendingPathComponent("\(index)"), to: destination)
                        FileQuarantine.mark(destination.path)
                        saved.append(destination)
                        break
                    } catch {
                        let error = error as NSError
                        guard error.domain == NSCocoaErrorDomain, error.code == NSFileWriteFileExistsError else { throw error }
                        suffix += 1
                    }
                }
            }
            return saved
        } catch {
            for destination in saved { try? manager.removeItem(at: destination) }
            throw error
        }
    }
}
