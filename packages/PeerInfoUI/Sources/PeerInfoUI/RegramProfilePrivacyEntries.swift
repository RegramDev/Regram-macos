import Cocoa
import FeatureNavigation
import TelegramCore
import Postbox
import HostedRows
import TGUIKit
import TelegramContext
import TelegramTheme
import TelegramUtils
import Localization
import InputDataUI
import RegramCore

private enum RegramProfilePrivacyEntry: PeerInfoEntry {
    case separator(Int)
    case toggle(Int, String, String, Bool, PeerId, viewType: PeerInfoViewType = .singleItem, enabled: Bool = true)
    case notice(Int, String)
    case remark(Int, String, PeerId, viewType: PeerInfoViewType = .singleItem)
    case link(Int, String, String, viewType: PeerInfoViewType = .singleItem)

    private var index: Int {
        switch self {
        case let .separator(index), let .toggle(index, _, _, _, _, _, _), let .notice(index, _), let .remark(index, _, _, _), let .link(index, _, _, _): return index
        }
    }

    var stableId: PeerInfoEntryStableId { IntPeerInfoEntryStableId(value: -81_000 - index) }

    func isEqual(to: PeerInfoEntry) -> Bool {
        guard let other = to as? RegramProfilePrivacyEntry else { return false }
        switch (self, other) {
        case let (.separator(a), .separator(b)): return a == b
        case let (.toggle(a, b, c, d, e, viewType, enabled), .toggle(f, g, h, i, j, otherViewType, otherEnabled)):
            return a == f && b == g && c == h && d == i && e == j && viewType == otherViewType && enabled == otherEnabled
        case let (.notice(a, b), .notice(c, d)): return a == c && b == d
        case let (.remark(a, b, c, viewType), .remark(d, e, f, otherViewType)): return a == d && b == e && c == f && viewType == otherViewType
        case let (.link(a, b, c, viewType), .link(d, e, f, otherViewType)): return a == d && b == e && c == f && viewType == otherViewType
        default: return false
        }
    }

    func isOrderedBefore(_ entry: PeerInfoEntry) -> Bool { false }

    func item<Context: AccountContextProtocol>(initialSize: NSSize, arguments: PeerInfoArguments<Context>) -> HostedRowItem {
        func string(_ key: String) -> String { regramLocalizedString(key, languageCode: appCurrentLanguage.primaryLanguage.languageCode) }
        switch self {
        case .separator:
            return PeerInfoRowItem(initialSize, height: PeerInfoView<Context>.profileSectionSpacing, stableId: stableId.hashValue, viewType: .separator, backgroundColor: .clear)
        case let .notice(_, key):
            return PeerInfoSectionTextItem.make(initialSize, stableId: stableId.hashValue, text: string(key), viewType: .textBottomItem)
        case let .toggle(_, key, title, value, peerId, viewType, enabled):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: string(title), type: .switchable(value), viewType: viewType, action: {
                RegramPreferences.shared.update(accountId: arguments.context.peerId.toInt64()) { settings in
                    if key == "reSieveDisabledPeerIds" {
                        guard settings["reSieveEnabled"].bool else { return }
                        settings.toggleReSieve(for: peerId.toInt64())
                        return
                    }
                    guard key != "antiRevokePeerIds" || !settings["antiRevoke"].bool else { return }
                    let target = peerId.toInt64()
                    let id = String(target)
                    var ids = settings[key].strings
                    if key == "blockedPeerIds" {
                        let exists = ids.contains { RegramPeerId.parseStoredBlockedId($0) == target }
                        if exists {
                            ids.removeAll { RegramPeerId.parseStoredBlockedId($0) == target }
                        } else {
                            ids.append(id)
                        }
                    } else if ids.contains(id) {
                        ids.removeAll { $0 == id }
                    } else {
                        ids.append(id)
                    }
                    settings[key] = .strings(ids)
                }
            }, enabled: enabled)
        case let .link(_, title, route, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: string(title), type: .next, viewType: viewType, action: {
                if let controller = FeatureNavigationHooks.shared.makeRegramController(arguments.context, route) { arguments.pushViewController(controller) }
            })
        case let .remark(_, value, peerId, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: string("GroupRemark.Title"), type: .nextContext(value), viewType: viewType, action: {
                if let controller = FeatureNavigationHooks.shared.makeRegramController(arguments.context, "remark/\(peerId.toInt64())") { arguments.pushViewController(controller) }
            })
        }
    }
}

func regramProfilePrivacyEntries<Context: AccountContextProtocol>(_ original: [PeerInfoEntry], view: PeerView, arguments: PeerInfoArguments<Context>) -> [PeerInfoEntry] {
    guard let peer = peerViewMainPeer(view), peer.id != arguments.context.peerId else { return original }
    let accountId = arguments.context.peerId.toInt64()
    let settings = RegramPreferences.shared.settings(accountId: accountId)
    var entries = original
    let localBlocked = settings["blockedPeerIds"].strings.contains { RegramPeerId.parseStoredBlockedId($0) == peer.id.toInt64() }
    if peer is TelegramUser {
        if let groupIndex = entries.firstIndex(where: { entry in
            guard let group = entry as? PeerInfoLoomRowsEntry else { return false }
            return group.rows.contains { ($0 as? UserInfoEntry<Context>).map { if case .block = $0 { return true }; return false } ?? false }
        }), let group = entries[groupIndex] as? PeerInfoLoomRowsEntry,
           let blockIndex = group.rows.firstIndex(where: { ($0 as? UserInfoEntry<Context>).map { if case .block = $0 { return true }; return false } ?? false }),
           let blockEntry = group.rows[blockIndex] as? UserInfoEntry<Context> {
            var rows = group.rows
            rows[blockIndex] = blockEntry.withUpdatedViewType(blockEntry.viewType == .singleItem || blockEntry.viewType == .firstItem ? .firstItem : .innerItem)
            rows.insert(RegramProfilePrivacyEntry.toggle(1, "blockedPeerIds", "BlockUser.Block", localBlocked, peer.id, viewType: .lastItem), at: blockIndex + 1)
            rows.insert(RegramProfilePrivacyEntry.notice(2, "BlockUser.Notice"), at: blockIndex + 2)
            if let updated = PeerInfoLoomRowsEntry.make(rows, id: group.id, arguments: arguments, preservesLegacyActions: group.preservesLegacyActions) {
                entries[groupIndex] = updated
            }
        } else if let block = entries.firstIndex(where: { ($0 as? UserInfoEntry<Context>).map { if case .block = $0 { return true }; return false } ?? false }),
                  let entry = entries[block] as? UserInfoEntry<Context> {
            let rows: [PeerInfoEntry] = [
                entry.withUpdatedViewType(entry.viewType == .singleItem || entry.viewType == .firstItem ? .firstItem : .innerItem),
                RegramProfilePrivacyEntry.toggle(1, "blockedPeerIds", "BlockUser.Block", localBlocked, peer.id, viewType: .lastItem),
                RegramProfilePrivacyEntry.notice(2, "BlockUser.Notice")
            ]
            if let card = PeerInfoLoomRowsEntry.make(rows, id: -81_001, arguments: arguments, preservesLegacyActions: true) {
                entries[block] = card
            }
        } else {
            let media = entries.firstIndex { entry in
                if let entry = entry as? UserInfoEntry<Context>, case .media = entry { return true }
                return false
            } ?? entries.count
            let hidden: [PeerInfoEntry] = [
                RegramProfilePrivacyEntry.toggle(1, "blockedPeerIds", "BlockUser.Block", localBlocked, peer.id, viewType: .singleItem),
                RegramProfilePrivacyEntry.notice(2, "BlockUser.Notice")
            ]
            if let card = PeerInfoLoomRowsEntry.make(hidden, id: -81_001, arguments: arguments, preservesLegacyActions: true) {
                let section: [PeerInfoEntry] = [RegramProfilePrivacyEntry.separator(11), card]
                entries.insert(contentsOf: section, at: media)
            }
        }
    }
    var additions: [PeerInfoEntry] = []
    var primaryCard: [PeerInfoEntry] = []
    let hasRemark = peer is TelegramGroup || peer is TelegramChannel
    if hasRemark {
        let value = RGGroupRemarks.shared.name(accountId: accountId, peerId: peer.id.toInt64()) ?? regramLocalizedString("GroupRemark.NotSet", languageCode: appCurrentLanguage.primaryLanguage.languageCode)
        primaryCard.append(RegramProfilePrivacyEntry.remark(4, value, peer.id, viewType: .firstItem))
    }
    let filtered = !settings["messageFilterDisabledPeerIds"].strings.contains(String(view.peerId.toInt64()))
    primaryCard.append(RegramProfilePrivacyEntry.toggle(5, "messageFilterDisabledPeerIds", "MessageFilter.PerChat.Title", filtered, view.peerId, viewType: hasRemark ? .innerItem : .singleItem))
    if hasRemark {
        primaryCard.append(RegramProfilePrivacyEntry.toggle(14, "blockedPeerIds", "BlockUser.Block", localBlocked, peer.id, viewType: .innerItem))
        primaryCard.append(RegramProfilePrivacyEntry.toggle(12, "reSieveDisabledPeerIds", "ReSieve.Enable", settings.reSieveEnabled(for: peer.id.toInt64()), peer.id, viewType: .innerItem, enabled: settings["reSieveEnabled"].bool))
        primaryCard.append(RegramProfilePrivacyEntry.link(13, "AdSamples.PerChat.Records", "reSieveRecords/\(peer.id.toInt64())", viewType: .lastItem))
    }
    primaryCard.append(RegramProfilePrivacyEntry.notice(6, "MessageFilter.PerChat.Notice"))
    if settings["antiRevoke"].bool {
        primaryCard.append(RegramProfilePrivacyEntry.notice(7, "AntiRevoke.PerChat.AllChats"))
    }
    if let card = PeerInfoLoomRowsEntry.make(primaryCard, id: -81_003, arguments: arguments, preservesLegacyActions: true) {
        additions.append(RegramProfilePrivacyEntry.separator(3))
        additions.append(card)
    }
    if !settings["antiRevoke"].bool {
        let antiRevokeCard: [PeerInfoEntry] = [
            RegramProfilePrivacyEntry.toggle(9, "antiRevokePeerIds", "AntiRevoke.PerChat.Title", settings["antiRevokePeerIds"].strings.contains(String(view.peerId.toInt64())), view.peerId),
            RegramProfilePrivacyEntry.notice(10, "AntiRevoke.PerChat.Notice")
        ]
        if let card = PeerInfoLoomRowsEntry.make(antiRevokeCard, id: -81_008, arguments: arguments, preservesLegacyActions: true) {
            additions.append(RegramProfilePrivacyEntry.separator(8))
            additions.append(card)
        }
    }
    entries.insert(contentsOf: additions, at: min(1, entries.count))
    return entries
}
