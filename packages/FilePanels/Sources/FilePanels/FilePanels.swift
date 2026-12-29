import Cocoa
import TelegramTheme

public let mediaExts:[String] = ["png","jpg","jpeg","tiff", "heic","mp4","mov","avi", "gif", "m4v"]
public let photoExts:[String] = ["png","jpg","jpeg","tiff", "heic"]
public let videoExts:[String] = ["mp4","mov","avi", "m4v"]
public let audioExts:[String] = ["mp3","wav", "m4a", "ogg"]

public func filePanel(with exts:[String]? = nil, allowMultiple:Bool = true, canChooseDirectories: Bool = false, for window:NSWindow, appearance: NSAppearance? = theme.appearance, completion:@escaping ([String]?)->Void) {
    filePanel(with: exts, allowMultiple: allowMultiple, canChooseDirectories: canChooseDirectories, for: window, appearance: appearance, presentation: nil, completion: completion)
}

public func filePanel(with exts:[String]? = nil, allowMultiple:Bool = true, canChooseDirectories: Bool = false, for window:NSWindow, appearance: NSAppearance? = theme.appearance, presentation: FilePanelPresentationProvider?, completion:@escaping ([String]?)->Void) {
    presentFilePanel(with: exts, allowMultiple: allowMultiple, canChooseDirectories: canChooseDirectories, for: window, appearance: appearance, presentation: presentation, cancelled: nil, completion: completion)
}

public func filePanel(with exts:[String]? = nil, allowMultiple:Bool = true, canChooseDirectories: Bool = false, for window:NSWindow, appearance: NSAppearance? = theme.appearance, presentation: FilePanelPresentationProvider?, cancelled: @escaping () -> Void, completion:@escaping ([String]?)->Void) {
    presentFilePanel(with: exts, allowMultiple: allowMultiple, canChooseDirectories: canChooseDirectories, for: window, appearance: appearance, presentation: presentation, cancelled: cancelled, completion: completion)
}

private func presentFilePanel(with exts: [String]?, allowMultiple: Bool, canChooseDirectories: Bool, for window: NSWindow, appearance: NSAppearance?, presentation: FilePanelPresentationProvider?, cancelled: (() -> Void)?, completion: @escaping ([String]?) -> Void) {
    let presentation = (presentation ?? FilePanelsHooks.shared?.beginPresentation)?(.filePicker)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.01, execute: {
        var result:[String] = []
        let panel:NSOpenPanel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = canChooseDirectories
        panel.appearance = appearance
        panel.canCreateDirectories = true
        panel.allowedFileTypes = exts
        panel.allowsMultipleSelection = allowMultiple
        presentation?.show(panel)
        panel.beginSheetModal(for: window) { (response) in
            defer { presentation?.end() }
            presentation?.hide(panel)
            if response == .OK {
                for url in panel.urls {
                    let path:String = url.path
                    if let exts = exts {
                        let ext = (path as NSString).pathExtension.lowercased()
                        var isDirectory: ObjCBool = false
                        if !exts.contains(ext), canChooseDirectories {
                            _ = FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
                        }
                        if exts.contains(ext) || isDirectory.boolValue {
                            result.append(path)
                        }
                    } else {
                        result.append(path)
                    }
                }
                completion(result)
            } else {
                if response == .cancel { cancelled?() }
                completion(nil)
            }
        }
    })
}

public func selectFolder(for window:NSWindow, completion:@escaping (String)->Void) {
    selectFolder(for: window, presentation: nil, completion: completion)
}

public func selectFolder(for window:NSWindow, presentation: FilePanelPresentationProvider?, completion:@escaping (String)->Void) {
    let presentation = (presentation ?? FilePanelsHooks.shared?.beginPresentation)?(.folderPicker)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.01, execute: {
        var result:[String] = []
        let panel:NSOpenPanel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        presentation?.show(panel)
        panel.beginSheetModal(for: window) { (response) in
            defer { presentation?.end() }
            presentation?.hide(panel)
            if response == .OK {
                for url in panel.urls {
                    let path:String = url.path
                    result.append(path)
                }
                if let first = result.first {
                    completion(first)
                }
            }
        }
    })
}

private let encryptedMediaBoxHeaderMagic: [UInt8] = [0x54, 0x47, 0x4D, 0x42, 0x45, 0x4E, 0x43, 0x31]

private func makeSavePanelStagingDirectory(for destinationURL: URL) throws -> URL {
    let manager = FileManager.default
    if let replacement = try? manager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destinationURL, create: true) {
        return replacement
    }
    let sibling = destinationURL.deletingLastPathComponent().appendingPathComponent(".reza-save-\(UUID().uuidString)", isDirectory: true)
    try manager.createDirectory(at: sibling, withIntermediateDirectories: true, attributes: nil)
    return sibling
}

private func validateCopiedSavePanelFile(at url: URL) throws {
    let manager = FileManager.default
    var isDirectory: ObjCBool = false
    guard manager.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
        throw CocoaError(.fileReadNoSuchFile)
    }
    if isDirectory.boolValue {
        return
    }
    let attributes = try manager.attributesOfItem(atPath: url.path)
    let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
    guard size > 0 else {
        throw CocoaError(.fileWriteUnknown)
    }
    guard let handle = FileHandle(forReadingAtPath: url.path) else {
        throw CocoaError(.fileReadUnknown)
    }
    defer {
        handle.closeFile()
    }
    let prefix = Array(handle.readData(ofLength: encryptedMediaBoxHeaderMagic.count))
    if prefix == encryptedMediaBoxHeaderMagic {
        throw CocoaError(.fileReadCorruptFile)
    }
}

private func presentSavePanelError(_ error: Error, for window: NSWindow) {
    let alert = NSAlert(error: error)
    if window.styleMask.contains(.borderless) {
        _ = alert.runModal()
    } else {
        alert.beginSheetModal(for: window)
    }
}

private func atomicCopyFileForSavePanel(sourcePath: String, destinationURL: URL, completion: @escaping (Result<Void, Error>) -> Void) {
    let sourceURL = URL(fileURLWithPath: sourcePath).resolvingSymlinksInPath()
    if sourceURL.standardizedFileURL == destinationURL.standardizedFileURL {
        completion(.success(()))
        return
    }
    DispatchQueue.global(qos: .userInitiated).async {
        let manager = FileManager.default
        do {
            let replacementDir = try makeSavePanelStagingDirectory(for: destinationURL)
            defer {
                try? manager.removeItem(at: replacementDir)
            }
            let temporary = replacementDir.appendingPathComponent(destinationURL.lastPathComponent)
            try FilePanelsHooks.copyItem(atPath: sourceURL.path, toPath: temporary.path)
            try validateCopiedSavePanelFile(at: temporary)
            if (try? manager.attributesOfItem(atPath: destinationURL.path)) != nil {
                _ = try manager.replaceItemAt(destinationURL, withItemAt: temporary)
            } else {
                try manager.moveItem(at: temporary, to: destinationURL)
            }
            DispatchQueue.main.async {
                completion(.success(()))
            }
        } catch {
            DispatchQueue.main.async {
                completion(.failure(error))
            }
        }
    }
}

public func savePanel(file:String, ext:String, for window:NSWindow, defaultName: String? = nil, completion:((String?)->Void)? = nil) {
    savePanel(file: file, ext: ext, for: window, defaultName: defaultName, presentation: nil, completion: completion)
}

public func savePanel(file:String, ext:String, for window:NSWindow, defaultName: String? = nil, presentation: FilePanelPresentationProvider?, completion:((String?)->Void)? = nil) {
    
    let presentation = (presentation ?? FilePanelsHooks.shared?.beginPresentation)?(.fileSave)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.01, execute: {
        let savePanel:NSSavePanel = NSSavePanel()
        savePanel.allowsOtherFileTypes = true
        savePanel.isExtensionHidden = false
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let trimmedDefault = defaultName?.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        if let name = trimmedDefault, !name.isEmpty {
            if (name as NSString).pathExtension.isEmpty && !ext.isEmpty {
                savePanel.nameFieldStringValue = "\(name).\(ext)"
            } else {
                savePanel.nameFieldStringValue = name
            }
        } else {
            savePanel.nameFieldStringValue = ext.isEmpty ? dateFormatter.string(from: Date()) : "\(dateFormatter.string(from: Date())).\(ext)"
        }
        
        let wLevel = window.level
        window.level = .normal
        
        presentation?.show(savePanel)
        savePanel.begin { (result) in
            defer { presentation?.end() }
            presentation?.hide(savePanel)
            window.level = wLevel
            if result == NSApplication.ModalResponse.OK, let saveUrl = savePanel.url {
                atomicCopyFileForSavePanel(sourcePath: file, destinationURL: saveUrl) { copyResult in
                    switch copyResult {
                    case .success:
                        completion?(saveUrl.path)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: {
                            FilePanelsHooks.shared?.showSavedPathSuccess(saveUrl.path)
                        })
                    case let .failure(error):
                        completion?(nil)
                        presentSavePanelError(error, for: window)
                    }
                }
            } else {
                completion?(nil)
            }
        }
        
    })
}

public func savePanel(file:String, named:String, for window:NSWindow, completion:((String)->Void)? = nil) {
    savePanel(file: file, named: named, for: window, presentation: nil, completion: completion)
}

public func savePanel(file:String, named:String, for window:NSWindow, presentation: FilePanelPresentationProvider?, completion:((String)->Void)? = nil) {
    
    let presentation = (presentation ?? FilePanelsHooks.shared?.beginPresentation)?(.fileSave)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.01, execute: {
        let savePanel:NSSavePanel = NSSavePanel()
        savePanel.allowsOtherFileTypes = true
        savePanel.isExtensionHidden = false
        let sanitized = named.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        savePanel.nameFieldStringValue = sanitized.isEmpty ? "file" : sanitized
        presentation?.show(savePanel)
        savePanel.beginSheetModal(for: window, completionHandler: {(result) in
            defer { presentation?.end() }
            presentation?.hide(savePanel)
            
            if result == NSApplication.ModalResponse.OK, let saveUrl = savePanel.url {
                atomicCopyFileForSavePanel(sourcePath: file, destinationURL: saveUrl) { copyResult in
                    switch copyResult {
                    case .success:
                        completion?(saveUrl.path)
                    case let .failure(error):
                        presentSavePanelError(error, for: window)
                    }
                }
            }
        })
    })
    
}
