import Cocoa
import TelegramTheme
import AppAnalytics

public let mediaExts:[String] = ["png","jpg","jpeg","tiff", "heic","mp4","mov","avi", "gif", "m4v"]
public let photoExts:[String] = ["png","jpg","jpeg","tiff", "heic"]
public let videoExts:[String] = ["mp4","mov","avi", "m4v"]
public let audioExts:[String] = ["mp3","wav", "m4a", "ogg"]

public func filePanel(with exts:[String]? = nil, allowMultiple:Bool = true, canChooseDirectories: Bool = false, for window:NSWindow, appearance: NSAppearance? = theme.appearance, completion:@escaping ([String]?)->Void) {
    filePanel(with: exts, allowMultiple: allowMultiple, canChooseDirectories: canChooseDirectories, for: window, appearance: appearance, analyticsContext: nil, completion: completion)
}

public func filePanel(with exts:[String]? = nil, allowMultiple:Bool = true, canChooseDirectories: Bool = false, for window:NSWindow, appearance: NSAppearance? = theme.appearance, analyticsContext: AnalyticsContext?, completion:@escaping ([String]?)->Void) {
    presentFilePanel(with: exts, allowMultiple: allowMultiple, canChooseDirectories: canChooseDirectories, for: window, appearance: appearance, analyticsContext: analyticsContext, cancelled: nil, completion: completion)
}

public func filePanel(with exts:[String]? = nil, allowMultiple:Bool = true, canChooseDirectories: Bool = false, for window:NSWindow, appearance: NSAppearance? = theme.appearance, analyticsContext: AnalyticsContext?, cancelled: @escaping () -> Void, completion:@escaping ([String]?)->Void) {
    presentFilePanel(with: exts, allowMultiple: allowMultiple, canChooseDirectories: canChooseDirectories, for: window, appearance: appearance, analyticsContext: analyticsContext, cancelled: cancelled, completion: completion)
}

private func presentFilePanel(with exts: [String]?, allowMultiple: Bool, canChooseDirectories: Bool, for window: NSWindow, appearance: NSAppearance?, analyticsContext: AnalyticsContext?, cancelled: (() -> Void)?, completion: @escaping ([String]?) -> Void) {
    let analyticsContext = analyticsContext ?? Analytics.shared.unresolvedContext()
    let analyticsPresentation = analyticsContext.beginPresentation()
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.01, execute: {
        var result:[String] = []
        let panel:NSOpenPanel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = canChooseDirectories
        panel.appearance = appearance
        panel.canCreateDirectories = true
        panel.allowedFileTypes = exts
        panel.allowsMultipleSelection = allowMultiple
        Analytics.shared.screens.showStandalone(.systemFilePicker, owner: panel, context: analyticsContext)
        panel.beginSheetModal(for: window) { (response) in
            defer { analyticsPresentation.end() }
            Analytics.shared.screens.hideStandalone(owner: panel)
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
    selectFolder(for: window, analyticsContext: nil, completion: completion)
}

public func selectFolder(for window:NSWindow, analyticsContext: AnalyticsContext?, completion:@escaping (String)->Void) {
    let analyticsContext = analyticsContext ?? Analytics.shared.unresolvedContext()
    let analyticsPresentation = analyticsContext.beginPresentation()
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.01, execute: {
        var result:[String] = []
        let panel:NSOpenPanel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        Analytics.shared.screens.showStandalone(.systemFolderPicker, owner: panel, context: analyticsContext)
        panel.beginSheetModal(for: window) { (response) in
            defer { analyticsPresentation.end() }
            Analytics.shared.screens.hideStandalone(owner: panel)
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

private func atomicCopyFileForSavePanel(sourcePath: String, destinationURL: URL, completion: @escaping (Result<Void, Error>) -> Void) {
    let sourceURL = URL(fileURLWithPath: sourcePath).resolvingSymlinksInPath()
    if sourceURL.standardizedFileURL == destinationURL.standardizedFileURL {
        completion(.success(()))
        return
    }
    DispatchQueue.global(qos: .userInitiated).async {
        let manager = FileManager.default
        do {
            let replacementDir = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destinationURL, create: true)
            defer {
                try? manager.removeItem(at: replacementDir)
            }
            let temporary = replacementDir.appendingPathComponent(destinationURL.lastPathComponent)
            try FilePanelsHooks.copyItem(atPath: sourcePath, toPath: temporary.path)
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
    savePanel(file: file, ext: ext, for: window, defaultName: defaultName, analyticsContext: nil, completion: completion)
}

public func savePanel(file:String, ext:String, for window:NSWindow, defaultName: String? = nil, analyticsContext: AnalyticsContext?, completion:((String?)->Void)? = nil) {
    
    let analyticsContext = analyticsContext ?? Analytics.shared.unresolvedContext()
    let analyticsPresentation = analyticsContext.beginPresentation()
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.01, execute: {
        let savePanel:NSSavePanel = NSSavePanel()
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
        
        Analytics.shared.screens.showStandalone(.systemFileSave, owner: savePanel, context: analyticsContext)
        savePanel.begin { (result) in
            defer { analyticsPresentation.end() }
            Analytics.shared.screens.hideStandalone(owner: savePanel)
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
                        NSAlert(error: error).beginSheetModal(for: window)
                    }
                }
            } else {
                completion?(nil)
            }
        }
        
    })
}

public func savePanel(file:String, named:String, for window:NSWindow, completion:((String)->Void)? = nil) {
    savePanel(file: file, named: named, for: window, analyticsContext: nil, completion: completion)
}

public func savePanel(file:String, named:String, for window:NSWindow, analyticsContext: AnalyticsContext?, completion:((String)->Void)? = nil) {
    
    let analyticsContext = analyticsContext ?? Analytics.shared.unresolvedContext()
    let analyticsPresentation = analyticsContext.beginPresentation()
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.01, execute: {
        let savePanel:NSSavePanel = NSSavePanel()
        let sanitized = named.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        savePanel.nameFieldStringValue = sanitized.isEmpty ? "file" : sanitized
        Analytics.shared.screens.showStandalone(.systemFileSave, owner: savePanel, context: analyticsContext)
        savePanel.beginSheetModal(for: window, completionHandler: {(result) in
            defer { analyticsPresentation.end() }
            Analytics.shared.screens.hideStandalone(owner: savePanel)
            
            if result == NSApplication.ModalResponse.OK, let saveUrl = savePanel.url {
                atomicCopyFileForSavePanel(sourcePath: file, destinationURL: saveUrl) { copyResult in
                    switch copyResult {
                    case .success:
                        completion?(saveUrl.path)
                    case let .failure(error):
                        NSAlert(error: error).beginSheetModal(for: window)
                    }
                }
            }
        })
    })
    
}
