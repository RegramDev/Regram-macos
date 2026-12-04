import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import Localization
import ShortPeerRow
import InputDataUI
import LoomCore
import LoomUI
import LoomTelegram

public final class AltTabSwitcher {
    weak var controller: ViewController?
    private var input: ((Value) -> Void)?
    private var flagsMonitor: Any?
    private var seq = 0

    public func isLoaded() -> Bool {
        controller?.isLoaded() ?? false
    }

    public func selectNext() {
        send(delta: 1, released: false)
    }

    public func selectPrevious() {
        send(delta: -1, released: false)
    }

    deinit {
        stopInput()
    }

    fileprivate func startInput(_ update: @escaping (Value) -> Void) {
        stopInput()
        input = update
        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            if !event.modifierFlags.contains(.control) {
                self?.send(delta: 0, released: true)
            }
            return event
        }
    }

    fileprivate func stopInput() {
        if let flagsMonitor {
            NSEvent.removeMonitor(flagsMonitor)
        }
        flagsMonitor = nil
        input = nil
    }

    private func send(delta: Int, released: Bool) {
        seq += 1
        input?(.record(["seq": .int(seq), "delta": .int(delta), "released": .bool(released)]))
    }
}

enum AltTabSwitcherLoomLibrary {
    static func make(context: any AccountContextProtocol, entries: [AltTabSwitcherEntry], switcher: AltTabSwitcher) -> (libraries: LoomLibraries, images: LoomPeerAvatars) {
        let libraries = LoomLibraries([LoomTelegramLibraries.altTab])
        let images = LoomPeerAvatars(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages, placeholderFont: { _ in .avatar(22) })
        let accountPeerId = context.peerId
        libraries.implementSource("altTab.peers") { _, _, update in
            images.update(entries.map(\.peer))
            update(record(entries, accountPeerId: accountPeerId))
            return {}
        }
        libraries.implementSource("altTab.input") { _, _, update in
            switcher.startInput(update)
            return { switcher.stopInput() }
        }
        libraries.implementAction("altTab.open") { args, _ in
            guard let raw = args.first.flatMap({ Int64($0.text) }) else { return }
            AppActions.perform(.quickSwitcherNavigateToChat, context, (context.bindings.rootNavigation(), .peer(PeerId(raw))))
        }
        libraries.implementAction("altTab.announce") { args, _ in
            guard TGUIKitAccessibility.isEnabled, NSWorkspace.shared.isVoiceOverEnabled, let title = args.first?.text, !title.isEmpty else { return }
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: title, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
        return (libraries, images)
    }

    static func record(_ entries: [AltTabSwitcherEntry], accountPeerId: PeerId) -> Value {
        .record([
            "ready": .bool(true),
            "items": .list(entries.enumerated().map { index, entry in
                let peer = entry.peer
                let saved = entry.targetId == accountPeerId
                return .record([
                    "index": .int(index),
                    "id": .string(String(entry.targetId.toInt64())),
                    "title": .string(saved ? L.peer.savedMessages : peer.compactDisplayTitle),
                    "avatar": .string(saved ? LoomPeerAvatars.savedLookName(peer.id, accountPeerId: accountPeerId) : LoomPeerAvatars.name(peer.id)),
                ])
            }),
        ])
    }

    static func size(_ count: Int) -> NSSize {
        NSMakeSize(CGFloat(min(4, count)) * 80, CGFloat(count > 4 ? 2 : 1) * 80 + 10)
    }
}

public struct AltTabSwitcherEntry {
    public let peer: Peer
    public let targetId: PeerId

    public init(peer: Peer, targetId: PeerId) {
        self.peer = peer
        self.targetId = targetId
    }
}

public struct AltTabSwitcherData {
    public let entries: [AltTabSwitcherEntry]
    public var peers: [Peer] { entries.map(\.peer) }
    public let isEmpty: Bool

    public init(entries: [AltTabSwitcherEntry]) {
        self.entries = entries
        self.isEmpty = entries.isEmpty
    }

    public init(peers: [Peer]) {
        self.entries = peers.map { AltTabSwitcherEntry(peer: $0, targetId: $0.id) }
        self.isEmpty = peers.isEmpty
    }
}

public func preloadAltTabSwitcherData(context: any AccountContextProtocol) -> Signal<AltTabSwitcherData, NoError> {
    return context.recentlyUserPeerIds
        |> mapToSignal { [weak context] peerIds -> Signal<AltTabSwitcherData, NoError> in
            let recentPeerIds = Array(peerIds.prefix(8))

            guard !recentPeerIds.isEmpty, let context = context else {
                return .single(AltTabSwitcherData(entries: []))
            }

            return context.account.postbox.multiplePeersView(recentPeerIds)
                |> take(1)
                |> mapToSignal { view -> Signal<AltTabSwitcherData, NoError> in
                    let secretPartnerIds = recentPeerIds.compactMap { (view.peers[$0] as? TelegramSecretChat)?.associatedPeerId }
                    let partners: Signal<[PeerId: Peer], NoError> = secretPartnerIds.isEmpty ? .single([:]) : context.account.postbox.multiplePeersView(secretPartnerIds) |> take(1) |> map { $0.peers }
                    return partners |> map { partners in
                        var orderedEntries: [AltTabSwitcherEntry] = []
                        var seen = Set<PeerId>()
                        for peerId in recentPeerIds {
                            guard let peer = view.peers[peerId] else { continue }
                            if let secretChat = peer as? TelegramSecretChat {
                                if let associatedPeerId = secretChat.associatedPeerId, let associatedPeer = partners[associatedPeerId] ?? view.peers[associatedPeerId], seen.insert(secretChat.id).inserted {
                                    orderedEntries.append(AltTabSwitcherEntry(peer: associatedPeer, targetId: secretChat.id))
                                }
                            } else if seen.insert(peer.id).inserted {
                                orderedEntries.append(AltTabSwitcherEntry(peer: peer, targetId: peer.id))
                            }
                        }
                        return AltTabSwitcherData(entries: orderedEntries)
                    }
                }
        }
}
