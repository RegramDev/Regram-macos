import Cocoa
import FeatureNavigation
import HostedRows
import InputDataUI
import Localization
import Postbox
import RezaCore
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

private enum RegramProfilePrivacyEntry: PeerInfoEntry {
    case separator(Int)
    case link(Int, String, String, String, viewType: PeerInfoViewType = .singleItem)

    private var index: Int {
        switch self {
        case let .separator(index), let .link(index, _, _, _, _): return index
        }
    }

    var stableId: PeerInfoEntryStableId { IntPeerInfoEntryStableId(value: -81_000 - index) }

    func isEqual(to: PeerInfoEntry) -> Bool {
        guard let other = to as? RegramProfilePrivacyEntry else { return false }
        switch (self, other) {
        case let (.separator(a), .separator(b)): return a == b
        case let (.link(a, b, c, d, viewType), .link(e, f, g, h, otherViewType)):
            return a == e && b == f && c == g && d == h && viewType == otherViewType
        default: return false
        }
    }

    func isOrderedBefore(_ entry: PeerInfoEntry) -> Bool { false }

    func item<Context: AccountContextProtocol>(initialSize: NSSize, arguments: PeerInfoArguments<Context>) -> HostedRowItem {
        func string(_ key: String) -> String { regramLocalizedString(key, languageCode: appCurrentLanguage.primaryLanguage.languageCode) }
        switch self {
        case .separator:
            return PeerInfoRowItem(initialSize, height: PeerInfoView<Context>.profileSectionSpacing, stableId: stableId.hashValue, viewType: .separator, backgroundColor: .clear)
        case let .link(_, title, value, route, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: string(title), type: value.isEmpty ? .next : .nextContext(value), viewType: viewType, action: {
                if let controller = FeatureNavigationHooks.shared.makeRegramController(arguments.context, route) { arguments.pushViewController(controller) }
            })
        }
    }
}

func regramProfilePrivacyEntries<Context: AccountContextProtocol>(_ original: [PeerInfoEntry], view: PeerView, arguments: PeerInfoArguments<Context>) -> [PeerInfoEntry] {
    guard let peer = peerViewMainPeer(view), peer.id != arguments.context.peerId else { return original }
    let accountId = arguments.context.peerId.toInt64()
    let rawPeerId = peer.id.toInt64()
    let peerIdString = String(rawPeerId)
    let settings = RegramPreferences.shared.settings(accountId: accountId)
    let isGroupOrChannel = peer is TelegramGroup || peer is TelegramChannel

    var configuredCount = 0
    if isGroupOrChannel, RGGroupRemarks.shared.name(accountId: accountId, peerId: rawPeerId) != nil {
        configuredCount += 1
    }
    if settings["blockedPeerIds"].strings.contains(where: { RegramPeerId.parseStoredBlockedId($0) == rawPeerId }) {
        configuredCount += 1
    }
    if settings["messageFilterDisabledPeerIds"].strings.contains(peerIdString) {
        configuredCount += 1
    }
    if isGroupOrChannel, settings["reSieveEnabled"].bool, !settings.reSieveEnabled(for: rawPeerId) {
        configuredCount += 1
    }
    if isGroupOrChannel, !settings.reSieveRecordingEnabled(accountId: accountId, peerId: rawPeerId) {
        configuredCount += 1
    }
    if !settings["antiRevoke"].bool, settings["antiRevokePeerIds"].strings.contains(peerIdString) {
        configuredCount += 1
    }
    let chatPrefs = settings.chatPreferences(accountId: accountId, peerId: rawPeerId)
    if chatPrefs.formatting != nil || chatPrefs.panguSpacing != nil {
        configuredCount += 1
    }

    let language = appCurrentLanguage.primaryLanguage.languageCode
    let summary = configuredCount > 0
        ? regramLocalizedString("Profile.RezaPro.SummaryCount", languageCode: language).replacingOccurrences(of: "%@", with: String(configuredCount))
        : ""
    var entries = original
    let rows: [PeerInfoEntry] = [
        RegramProfilePrivacyEntry.link(20, "Profile.RezaPro.Title", summary, "peerPro/\(rawPeerId)", viewType: .singleItem)
    ]
    if let card = PeerInfoLoomRowsEntry.make(rows, id: -81_003, arguments: arguments, preservesLegacyActions: true) {
        let additions: [PeerInfoEntry] = [RegramProfilePrivacyEntry.separator(3), card]
        entries.insert(contentsOf: additions, at: min(1, entries.count))
    }
    return entries
}
