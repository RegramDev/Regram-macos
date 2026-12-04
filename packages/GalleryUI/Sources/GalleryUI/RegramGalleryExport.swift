import Postbox
import TelegramCore
import ChatHistoryModel
import TelegramContext
import SwiftSignalKit
import Cocoa
import TGUIKit
import MessageUtils
import FilePanels

extension GalleryEntry {
    func regramCanExport(accountId: Int64, cachedData: CachedPeerData? = nil) -> Bool {
        guard !paidMedia else { return false }
        if let message { return regramCanSaveMessage(message, accountId: accountId, cachedData: cachedData) }
        return !isProtected
    }
}

func regramValidateGalleryExport(context: any AccountContextProtocol, entry: GalleryEntry, permitsProtectedOverride: Bool = true) -> Signal<Bool, NoError> {
    guard let original = entry.message else { return .single(entry.regramCanExport(accountId: context.peerId.toInt64())) }
    return context.account.postbox.transaction { transaction in
        let target = transaction.getMessage(original.id) ?? original
        let cachedData = transaction.getPeerCachedData(peerId: target.id.peerId)
        guard permitsProtectedOverride || !target.isCopyProtected(cachedData: cachedData) else { return false }
        return regramCanSaveMessage(target, accountId: context.peerId.toInt64(), cachedData: cachedData)
    }
}

func regramSaveGalleryFile(path: String, defaultName: String? = nil, window: Window, isCurrent: @escaping () -> Bool, validate: @escaping () -> Signal<Bool, NoError>) {
    let panel = NSSavePanel()
    let linkURL = URL(fileURLWithPath: path)
    let source = linkURL.resolvingSymlinksInPath()
    let ext = linkURL.pathExtension
    let sanitizedDefault = defaultName?.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
    if let name = sanitizedDefault, !name.isEmpty {
        if name.nsstring.pathExtension.isEmpty && !ext.isEmpty {
            panel.nameFieldStringValue = "\(name).\(ext)"
        } else {
            panel.nameFieldStringValue = name
        }
    } else {
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let stamp = dateFormatter.string(from: Date())
        panel.nameFieldStringValue = ext.isEmpty ? stamp : "\(stamp).\(ext)"
    }
    let level = window.level
    window.level = .normal
    panel.begin { response in
        window.level = level
        guard isCurrent(), response == .OK, let destination = panel.url, source.standardizedFileURL != destination.standardizedFileURL else { return }
        _ = (validate() |> deliverOnMainQueue).startStandalone(next: { allowed in
            guard allowed else { return }
            DispatchQueue.global(qos: .userInitiated).async {
                let manager = FileManager.default
                do {
                    let replacementDir = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination, create: true)
                    defer { try? manager.removeItem(at: replacementDir) }
                    let temporary = replacementDir.appendingPathComponent(destination.lastPathComponent)
                    try MediaBoxContent.copyItem(atPath: source.path, toPath: temporary.path)
                    if (try? manager.attributesOfItem(atPath: destination.path)) != nil {
                        _ = try manager.replaceItemAt(destination, withItemAt: temporary)
                    } else {
                        try manager.moveItem(at: temporary, to: destination)
                    }
                    DispatchQueue.main.async {
                        delay(0.2, closure: {
                            FilePanelsHooks.shared?.showSavedPathSuccess(destination.path)
                        })
                    }
                } catch {
                    DispatchQueue.main.async {
                        NSAlert(error: error).beginSheetModal(for: window)
                    }
                }
            }
        })
    }
}
