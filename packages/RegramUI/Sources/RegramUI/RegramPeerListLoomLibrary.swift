import AlertsUI
import Cocoa
import InputDataUI
import LoomCore
import LoomPeerImages
import LoomTelegram
import LoomUI
import Postbox
import RegramCore
import RegramSignals
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

private func recordChangeSignal(_ name: Notification.Name, accountId: Int64) -> Signal<Void, NoError> {
    Signal { subscriber in
        let observer = NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { notification in
            guard notification.object as? Int64 == accountId else { return }
            subscriber.putNext(())
        }
        subscriber.putNext(())
        return ActionDisposable { NotificationCenter.default.removeObserver(observer) }
    }
}

public func RegramRecentChatsController(context: any AccountContextProtocol) -> ViewController {
    makeRegramPeerListController(context: context, mode: .recent)
}

public func RegramHiddenPeersController(context: any AccountContextProtocol, focusSetting: String? = nil) -> ViewController {
    makeRegramPeerListController(context: context, mode: .hidden)
}

public func RegramAntiRevokeChatsController(context: any AccountContextProtocol, focusSetting: String? = nil) -> ViewController {
    makeRegramPeerListController(context: context, mode: .antiRevoke)
}

private enum RegramPeerListMode {
    case hidden
    case antiRevoke
    case recent

    var modeId: String {
        switch self {
        case .hidden: return "hidden"
        case .antiRevoke: return "antiRevoke"
        case .recent: return "recent"
        }
    }

    var identifier: String {
        switch self {
        case .hidden: return "regram.hiddenUsers"
        case .antiRevoke: return "regram.antiRevokeChats"
        case .recent: return "regram.recent"
        }
    }

    var titleKey: String {
        switch self {
        case .hidden: return "HiddenUsers.Title"
        case .antiRevoke: return "AntiRevoke.Chats.Title"
        case .recent: return "recent"
        }
    }

    var preferenceKey: String? {
        switch self {
        case .hidden: return "blockedPeerIds"
        case .antiRevoke: return "antiRevokePeerIds"
        case .recent: return nil
        }
    }
}

private func makeRegramPeerListController(context: any AccountContextProtocol, mode: RegramPeerListMode) -> ViewController {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else {
        return ViewController()
    }
    let accountId = context.peerId.toInt64()
    let clearInputRevision = ValuePromise<Int>(0, ignoreRepeated: true)
    let clearRevisionCounter = Atomic<Int>(value: 0)
    let actionDisposable = MetaDisposable()
    let avatars = LoomPeerAvatars(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
    let libraries = LoomLibraries([LoomTelegramLibraries.regramPeerList])

    libraries.implementSource("regramPeerList.state") { _, _, update in
        let entriesSignal: Signal<[(Int64, Peer?)], NoError>
        switch mode {
        case .recent:
            entriesSignal = combineLatest(recordChangeSignal(RegramRecentChats.didChange, accountId: accountId), regramRemarkChanges(accountId: accountId), appearanceSignal)
                |> mapToSignal { _, _, _ in
                    context.account.postbox.transaction { transaction -> [(Int64, Peer?)] in
                        RegramRecentChats.shared.peers(accountId: accountId).compactMap { rawId in
                            guard let peer = transaction.getPeer(PeerId(rawId)) else { return nil }
                            return (rawId, peer)
                        }
                    }
                }
        case .hidden, .antiRevoke:
            let key = mode.preferenceKey ?? "blockedPeerIds"
            entriesSignal = combineLatest(regramPreferenceChanges(accountId: accountId, keys: [key]), regramRemarkChanges(accountId: accountId), appearanceSignal)
                |> mapToSignal { settings, _, _ in
                    context.account.postbox.transaction { transaction -> [(Int64, Peer?)] in
                        var seen = Set<Int64>()
                        let rawIds: [Int64]
                        if mode == .hidden {
                            rawIds = settings[key].strings.compactMap(RegramPeerId.parseStoredBlockedId)
                        } else {
                            rawIds = settings[key].strings.compactMap(Int64.init)
                        }
                        let records: [(Int64, Peer?)] = rawIds.filter { seen.insert($0).inserted }.map { ($0, transaction.getPeer(PeerId($0))) }
                        return records.sorted {
                            ($0.1?.displayTitle ?? RegramPeerId.formattedDisplayId(for: $0.0))
                                .localizedCaseInsensitiveCompare($1.1?.displayTitle ?? RegramPeerId.formattedDisplayId(for: $1.0)) == .orderedAscending
                        }
                    }
                }
        }

        let disposable = (combineLatest(entriesSignal, clearInputRevision.get(), appearanceSignal) |> deliverOnMainQueue).startStrict(next: { entries, revision, _ in
            avatars.replacePeers(entries.compactMap(\.1))
            let peerRecords: [Value] = entries.map { rawId, peer in
                let peerId = PeerId(rawId)
                let remark = RGGroupRemarks.shared.name(accountId: accountId, peerId: rawId)
                let displayId = RegramPeerId.formattedDisplayId(for: rawId)
                let title = remark ?? peer?.displayTitle ?? "ID \(displayId)"
                let subtitle: String
                if mode == .recent {
                    subtitle = ""
                } else if peer != nil {
                    subtitle = displayId
                } else {
                    subtitle = String(rawId) != displayId ? "ID \(rawId)" : ""
                }
                return .record([
                    "id": .string(String(rawId)),
                    "hasPeer": .bool(peer != nil),
                    "avatar": .string(peer != nil ? LoomPeerAvatars.name(peerId) : ""),
                    "title": .string(title),
                    "subtitle": .string(subtitle),
                    "canRemove": .bool(mode != .recent)
                ])
            }

            let kindOptions: [Value] = RegramPeerIdInputKind.allCases.map { kind in
                .record([
                    "id": .string(kind.rawValue),
                    "title": .string(regramString("HiddenUsers.AddById.Kind." + kind.rawValue))
                ])
            }

            let notice: String
            let empty: String
            switch mode {
            case .hidden:
                notice = regramString("HiddenUsers.Notice")
                empty = regramString("HiddenUsers.Empty")
            case .antiRevoke:
                notice = regramString("AntiRevoke.Chats.Notice")
                empty = regramString("AntiRevoke.Chats.Empty")
            case .recent:
                notice = ""
                empty = regramString("recent.empty")
            }

            update(.record([
                "mode": .string(mode.modeId),
                "notice": .string(notice),
                "empty": .string(empty),
                "deleteTitle": .string(regramString("MessageFilter.Rule.Delete")),
                "showManualAdd": .bool(mode == .hidden),
                "showPickFromChats": .bool(mode == .hidden || mode == .antiRevoke),
                "manualHeader": .string(regramString("HiddenUsers.AddById.Header")),
                "manualPlaceholder": .string(regramString("HiddenUsers.AddById.Placeholder")),
                "manualKindLabel": .string(regramString("HiddenUsers.AddById.Kind")),
                "manualKindOptions": .list(kindOptions),
                "manualAddButton": .string(regramString("HiddenUsers.AddById.Action")),
                "manualPickButton": .string(regramString("HiddenUsers.AddFromChats")),
                "manualNotice": .string(regramString("HiddenUsers.AddById.Notice")),
                "showClear": .bool(mode == .recent),
                "clearTitle": .string(regramString("clearRecent")),
                "clearConfirm": .string(regramString("recent.empty")),
                "clearEnabled": .bool(!entries.isEmpty),
                "peers": .list(peerRecords),
                "clearInputRevision": .int(revision)
            ]))
        })
        return { disposable.dispose() }
    }

    libraries.implementAction("regramPeerList.open") { args, _ in
        guard let raw = args.first?.asString, let rawId = Int64(raw) else { return }
        let peerId = PeerId(rawId)
        if mode == .recent || mode == .antiRevoke {
            RegramUIHooks.shared.openPeer(context, peerId)
        } else {
            RegramUIHooks.shared.openPeerInfo(context, peerId)
        }
    }

    libraries.implementAction("regramPeerList.remove") { args, _ in
        guard let key = mode.preferenceKey, let raw = args.first?.asString, let targetId = Int64(raw) else { return }
        RegramPreferences.shared.update(accountId: accountId) { settings in
            let filtered = settings[key].strings.filter { entry in
                if mode == .hidden {
                    return RegramPeerId.parseStoredBlockedId(entry) != targetId
                }
                return Int64(entry) != targetId
            }
            settings[key] = .strings(filtered)
        }
    }

    libraries.implementAction("regramPeerList.pickFromChats") { _, _ in
        guard let key = mode.preferenceKey else { return }
        let existing = RegramPreferences.shared.settings(accountId: accountId)[key].strings
            .compactMap { mode == .hidden ? RegramPeerId.parseStoredBlockedId($0) : Int64($0) }
            .map(PeerId.init)
        actionDisposable.set((RegramUIHooks.shared.selectChats(context, existing) |> deliverOnMainQueue).start(next: { selected in
            guard !selected.isEmpty else { return }
            RegramPreferences.shared.update(accountId: accountId) { settings in
                var current = settings[key].strings
                var existingSet = Set(current.compactMap { mode == .hidden ? RegramPeerId.parseStoredBlockedId($0) : Int64($0) })
                for peerId in selected {
                    let raw = peerId.toInt64()
                    if existingSet.insert(raw).inserted {
                        current.append(String(raw))
                    }
                }
                settings[key] = .strings(current)
            }
        }))
    }

    libraries.implementAction("regramPeerList.addById") { args, _ in
        guard mode == .hidden, let rawInput = args.first?.asString else { return }
        let kindRaw = args.count > 1 ? (args[1].asString ?? "auto") : "auto"
        let kind = RegramPeerIdInputKind(rawValue: kindRaw) ?? .auto
        guard let parsed = RegramPeerId.parseInput(rawInput, kind: kind) else {
            alert(for: context.window, info: regramString("HiddenUsers.AddById.Invalid"))
            return
        }
        let resolveSignal: Signal<Int64?, NoError>
        switch parsed {
        case let .exact(peerId):
            resolveSignal = .single(peerId)
        case let .rawPositive(rawId):
            resolveSignal = context.account.postbox.transaction { transaction -> Int64? in
                let candidates: [Int64] = [
                    RegramPeerId.encode(namespace: .cloudChannel, rawId: rawId),
                    RegramPeerId.encode(namespace: .cloudUser, rawId: rawId),
                    RegramPeerId.encode(namespace: .cloudGroup, rawId: rawId)
                ].compactMap { $0 }
                for candidate in candidates {
                    if transaction.getPeer(PeerId(candidate)) != nil {
                        return candidate
                    }
                }
                if rawId > 0xffffffff && RegramPeerId.isValidPostboxPeerId(rawId) {
                    return rawId
                }
                return RegramPeerId.encode(namespace: .cloudUser, rawId: rawId)
            }
        }
        actionDisposable.set((resolveSignal |> deliverOnMainQueue).start(next: { resolved in
            guard let peerId = resolved else {
                alert(for: context.window, info: regramString("HiddenUsers.AddById.Invalid"))
                return
            }
            var added = false
            RegramPreferences.shared.update(accountId: accountId) { settings in
                var ids = settings["blockedPeerIds"].strings
                let existing = Set(ids.compactMap(RegramPeerId.parseStoredBlockedId))
                if !existing.contains(peerId) {
                    ids.append(String(peerId))
                    settings["blockedPeerIds"] = .strings(ids)
                    added = true
                }
            }
            if added {
                let next = clearRevisionCounter.modify { $0 + 1 }
                clearInputRevision.set(next)
                showModalText(for: context.window, text: regramString("HiddenUsers.AddById.Added"))
            } else {
                showModalText(for: context.window, text: regramString("HiddenUsers.AddById.Duplicate"))
            }
        }))
    }

    libraries.implementAction("regramPeerList.clear") { _, _ in
        guard mode == .recent else { return }
        RegramRecentChats.shared.clear(accountId: accountId)
    }

    guard let controller = LoomScreens.make(
        .bundled(id: "regram.peerlist", bundle: .module),
        environment: environment,
        account: context,
        title: regramString(mode.titleKey),
        libraries: libraries,
        images: avatars
    ) else {
        return ViewController()
    }
    tagRegramLoomScreen(controller, identifier: mode.identifier)
    let previousDeinit = controller.onDeinit
    controller.onDeinit = {
        actionDisposable.dispose()
        previousDeinit?()
    }
    return controller
}
