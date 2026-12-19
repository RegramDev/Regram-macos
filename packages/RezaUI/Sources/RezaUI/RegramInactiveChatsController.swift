import AlertsUI
import Cocoa
import InputDataUI
import Postbox
import RezaCore
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme

private enum InactiveChatsFilter: String, CaseIterable {
    case all, groups, channels
}

private struct InactiveChatsState: Equatable {
    var thresholdDays: Int = 90
    var filter: InactiveChatsFilter = .all
    var includeArchived: Bool = true
    var searchQuery: String = ""
    var scanning: Bool = true
    var verifying: Bool = false
    var leaving: Bool = false
    var hasListHoles: Bool = false
    var candidates: [RGInactiveChatCandidate] = []
    var selectedPeerIds = Set<PeerId>()
    var verifiedCount: Int = 0
    var filteredActiveCount: Int = 0
}

public func RegramInactiveChatsController(context: any AccountContextProtocol) -> ViewController {
    let stateBox = Atomic(value: InactiveChatsState())
    let promise = ValuePromise(InactiveChatsState(), ignoreRepeated: true)
    let scanDisposable = MetaDisposable()
    let verifyDisposable = MetaDisposable()
    let leaveDisposable = MetaDisposable()
    let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()

    func update(_ change: (inout InactiveChatsState) -> Void) {
        promise.set(stateBox.modify { current in var copy = current; change(&copy); return copy })
    }

    func matchingCandidates(in state: InactiveChatsState) -> [RGInactiveChatCandidate] {
        let now = Int32(Date().timeIntervalSince1970)
        let cutoff = now - Int32(state.thresholdDays * 86_400)
        let query = state.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return state.candidates.filter { candidate in
            switch state.filter {
            case .all: break
            case .groups: if candidate.isChannel { return false }
            case .channels: if !candidate.isChannel { return false }
            }
            if candidate.lastMessageTimestamp > cutoff { return false }
            if !query.isEmpty {
                let titleMatch = candidate.title.lowercased().contains(query)
                let usernameMatch = candidate.username?.lowercased().contains(query) ?? false
                if !titleMatch && !usernameMatch { return false }
            }
            return true
        }
    }

    func rescan() {
        let includeArchived = stateBox.with { $0.includeArchived }
        update {
            $0.scanning = true
            $0.verifiedCount = 0
            $0.filteredActiveCount = 0
        }
        scanDisposable.set(
            (rgScanLocalInactiveChats(account: context.account, includeArchived: includeArchived) |> deliverOnMainQueue).start(next: { result in
                guard !context.isFrozen else { return }
                let validIds = Set(result.candidates.map(\.peerId))
                update {
                    $0.scanning = false
                    $0.candidates = result.candidates
                    $0.hasListHoles = result.hasListHoles
                    $0.selectedPeerIds = $0.selectedPeerIds.intersection(validIds)
                }
            })
        )
    }

    func verifyCurrentList() {
        let snapshot = stateBox.with { $0 }
        guard !snapshot.verifying, !snapshot.scanning, !snapshot.leaving else { return }
        let targets = matchingCandidates(in: snapshot).map(\.peerId)
        guard !targets.isEmpty else { return }
        let cutoff = Int32(Date().timeIntervalSince1970) - Int32(snapshot.thresholdDays * 86_400)
        update { $0.verifying = true }
        verifyDisposable.set(
            (rgVerifyInactiveChatsOnServer(account: context.account, peerIds: targets) |> deliverOnMainQueue).start(next: { infoByPeer in
                guard !context.isFrozen else { return }
                update { state in
                    state.verifying = false
                    var becameActive = 0
                    var nextCandidates: [RGInactiveChatCandidate] = []
                    for var candidate in state.candidates {
                        if let info = infoByPeer[candidate.peerId] {
                            if !info.stillMember {
                                state.selectedPeerIds.remove(candidate.peerId)
                                continue
                            }
                            if info.lastMessageTimestamp > 0 {
                                candidate.lastMessageTimestamp = max(candidate.lastMessageTimestamp, info.lastMessageTimestamp)
                                candidate.hasNoLocalMessages = false
                            } else if info.isEmptyDialog {
                                candidate.hasNoLocalMessages = true
                            }
                            candidate.unreadCount = info.unreadCount
                            candidate.serverVerified = true
                            if candidate.lastMessageTimestamp > cutoff {
                                becameActive += 1
                                state.selectedPeerIds.remove(candidate.peerId)
                            }
                        }
                        nextCandidates.append(candidate)
                    }
                    nextCandidates.sort { lhs, rhs in
                        if lhs.lastMessageTimestamp != rhs.lastMessageTimestamp {
                            return lhs.lastMessageTimestamp < rhs.lastMessageTimestamp
                        }
                        return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
                    }
                    state.candidates = nextCandidates
                    state.verifiedCount = infoByPeer.count
                    state.filteredActiveCount = becameActive
                }
            })
        )
    }

    func confirmLeaveSelected() {
        let snapshot = stateBox.with { $0 }
        guard !snapshot.leaving else { return }
        let visible = matchingCandidates(in: snapshot)
        let targets = visible.filter { snapshot.selectedPeerIds.contains($0.peerId) }
        guard !targets.isEmpty else { return }
        let riskyCount = targets.filter { !$0.isSafeToAutoSelect }.count
        let unverifiedCount = targets.filter { !$0.serverVerified }.count
        var parts = [regramString("InactiveChats.ConfirmMessage").replacingOccurrences(of: "%@", with: String(targets.count))]
        if riskyCount > 0 {
            parts.append(regramString("InactiveChats.ConfirmRiskWarning").replacingOccurrences(of: "%@", with: String(riskyCount)))
        }
        if unverifiedCount > 0 {
            parts.append(regramString("InactiveChats.ConfirmUnverifiedWarning").replacingOccurrences(of: "%@", with: String(unverifiedCount)))
        }
        let actionTitle = regramString("InactiveChats.ConfirmAction").replacingOccurrences(of: "%@", with: String(targets.count))
        verifyAlert(for: context.window, header: regramString("InactiveChats.Title"), information: parts.joined(separator: "\n\n"), ok: actionTitle, successHandler: { _ in
            let ids = targets.map(\.peerId)
            let idSet = Set(ids)
            update { $0.leaving = true }
            leaveDisposable.set(
                (rgLeaveInactiveChats(account: context.account, peerIds: ids) |> deliverOnMainQueue).start(next: { result in
                    guard !context.isFrozen else { return }
                    update { state in
                        state.leaving = false
                        state.candidates.removeAll { idSet.contains($0.peerId) }
                        state.selectedPeerIds.subtract(idSet)
                    }
                    let notice: String
                    if result.failed > 0 {
                        notice = String(format: regramString("InactiveChats.DonePartial"), String(result.left), String(result.failed))
                    } else {
                        notice = regramString("InactiveChats.Done").replacingOccurrences(of: "%@", with: String(result.left))
                    }
                    showModalText(for: context.window, text: notice)
                })
            )
        })
    }

    let thresholdOptions: [(value: Int, title: String)] = [
        (30, regramString("InactiveChats.Threshold.30")),
        (90, regramString("InactiveChats.Threshold.90")),
        (180, regramString("InactiveChats.Threshold.180")),
        (365, regramString("InactiveChats.Threshold.365"))
    ]

    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(promise.get(), appearanceSignal) |> map { state, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let page = RegramLoomDeclarativePage()
        let visible = matchingCandidates(in: state)
        let visibleIds = Set(visible.map(\.peerId))
        let selectedVisible = state.selectedPeerIds.intersection(visibleIds)
        let safeIds = Set(visible.filter(\.isSafeToAutoSelect).map(\.peerId))
        let busy = state.scanning || state.verifying || state.leaving
        let now = Int32(Date().timeIntervalSince1970)

        page.section(id: "options", footer: regramString("InactiveChats.Notice")) { rows in
            rows.append(page.selectorRow(
                id: "inactiveChats.threshold",
                title: regramString("InactiveChats.Threshold"),
                current: state.thresholdDays,
                options: thresholdOptions,
                enabled: !busy,
                onSelect: { days in
                    update { $0.thresholdDays = days }
                }
            ))
            rows.append(page.toggleRow(
                id: "inactiveChats.includeArchived",
                title: regramString("InactiveChats.IncludeArchived"),
                on: state.includeArchived,
                enabled: !busy,
                action: {
                    update { $0.includeArchived.toggle() }
                    rescan()
                }
            ))
        }

        var summaryLines: [String] = []
        if !state.scanning {
            summaryLines.append(String(format: regramString("InactiveChats.Summary"), String(visible.count), String(state.candidates.count)))
        }
        if state.hasListHoles {
            summaryLines.append(regramString("InactiveChats.HolesNotice"))
        }
        if state.verifiedCount > 0 {
            summaryLines.append(String(format: regramString("InactiveChats.VerifiedSummary"), String(state.verifiedCount), String(state.filteredActiveCount)))
        }

        page.section(id: "actions", footer: summaryLines.joined(separator: "\n")) { rows in
            rows.append(page.actionRow(
                id: "inactiveChats.verify",
                title: regramString("InactiveChats.VerifyServer"),
                loading: state.verifying,
                enabled: !busy && !visible.isEmpty,
                action: verifyCurrentList
            ))
            rows.append(page.actionRow(
                id: "inactiveChats.rescan",
                title: regramString("InactiveChats.Rescan"),
                loading: state.scanning,
                enabled: !busy,
                action: rescan
            ))
            if !visible.isEmpty {
                let allSafeSelected = !safeIds.isEmpty && safeIds.isSubset(of: selectedVisible)
                rows.append(page.actionRow(
                    id: "inactiveChats.selectSafe",
                    title: regramString(allSafeSelected ? "InactiveChats.ClearSelection" : "InactiveChats.SelectSafe"),
                    enabled: !busy && (allSafeSelected || !safeIds.isEmpty),
                    action: {
                        update {
                            if allSafeSelected {
                                $0.selectedPeerIds.subtract(visibleIds)
                            } else {
                                $0.selectedPeerIds.formUnion(safeIds)
                            }
                        }
                    }
                ))
                let leaveTitle = regramString("InactiveChats.LeaveSelected").replacingOccurrences(of: "%@", with: String(selectedVisible.count))
                rows.append(page.actionRow(
                    id: "inactiveChats.leave",
                    title: leaveTitle,
                    color: "red",
                    loading: state.leaving,
                    enabled: !busy && !selectedVisible.isEmpty,
                    action: confirmLeaveSelected
                ))
            }
        }

        page.section(id: "list") { rows in
            if state.scanning {
                rows.append(page.emptyRow(id: "inactiveChats.scanning", title: regramString("InactiveChats.Scanning"), loading: true))
            } else if visible.isEmpty {
                rows.append(page.emptyRow(id: "inactiveChats.empty", title: regramString("InactiveChats.Empty")))
            } else {
                for candidate in visible {
                    let kindKey = candidate.isChannel ? "InactiveChats.Kind.Channel" : (candidate.isSupergroup ? "InactiveChats.Kind.Supergroup" : "InactiveChats.Kind.Group")
                    var details: [String] = [regramString(kindKey)]
                    if let username = candidate.username, !username.isEmpty {
                        details.append("@" + username)
                    }
                    if candidate.lastMessageTimestamp > 0 {
                        let days = max(0, Int((now - candidate.lastMessageTimestamp) / 86_400))
                        let formatted = dateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(candidate.lastMessageTimestamp)))
                        details.append(String(format: regramString("InactiveChats.DaysAgo"), String(days), formatted))
                    } else {
                        details.append(regramString("InactiveChats.NoActivityDate"))
                    }
                    var tags: [String] = []
                    if candidate.isCreator { tags.append(regramString("InactiveChats.Risk.Creator")) }
                    else if candidate.isAdmin { tags.append(regramString("InactiveChats.Risk.Admin")) }
                    if candidate.isPinned { tags.append(regramString("InactiveChats.Risk.Pinned")) }
                    if candidate.unreadCount > 0 {
                        tags.append(regramString("InactiveChats.Risk.Unread").replacingOccurrences(of: "%@", with: String(candidate.unreadCount)))
                    }
                    if candidate.isArchived { tags.append(regramString("InactiveChats.Tag.Archived")) }
                    if candidate.serverVerified { tags.append(regramString("InactiveChats.Tag.Verified")) }
                    if candidate.hasNoLocalMessages { tags.append(regramString("InactiveChats.Tag.NoLocalHistory")) }

                    let peerId = candidate.peerId
                    let menu: [(id: String, title: String, destructive: Bool, handler: () -> Void)] = [
                        ("inspect", regramString("InactiveChats.Inspect"), false, {
                            RegramUIHooks.shared.openPeer(context, peerId)
                        })
                    ]
                    rows.append(page.messageRow(
                        id: "inactive." + String(peerId.toInt64()),
                        title: candidate.title,
                        desc: details.joined(separator: " · "),
                        footer: tags.joined(separator: " · "),
                        selecting: true,
                        selected: state.selectedPeerIds.contains(peerId),
                        menu: menu,
                        action: {
                            update {
                                if $0.selectedPeerIds.contains(peerId) {
                                    $0.selectedPeerIds.remove(peerId)
                                } else {
                                    $0.selectedPeerIds.insert(peerId)
                                }
                            }
                        }
                    ))
                }
            }
        }

        let tabs = [
            RegramLoomTab(id: InactiveChatsFilter.all.rawValue, title: regramString("InactiveChats.Filter.All")),
            RegramLoomTab(id: InactiveChatsFilter.groups.rawValue, title: regramString("InactiveChats.Filter.Groups")),
            RegramLoomTab(id: InactiveChatsFilter.channels.rawValue, title: regramString("InactiveChats.Filter.Channels"))
        ]
        let selectedTab = InactiveChatsFilter.allCases.firstIndex(of: state.filter) ?? 0
        return (page, page.buildState(
            showSearch: true,
            searchPlaceholder: regramString("InactiveChats.Search"),
            tabs: tabs,
            selectedTab: selectedTab
        ))
    }

    return host.makeController(
        context: context,
        title: regramString("InactiveChats.Title"),
        identifier: "regram.inactiveChats",
        state: signal,
        onAppear: {
            if stateBox.with({ $0.candidates.isEmpty && $0.scanning }) {
                rescan()
            }
        },
        onTab: { tabId in
            if let next = InactiveChatsFilter(rawValue: tabId) {
                update { $0.filter = next }
            }
        },
        onSearch: { query in
            update { $0.searchQuery = query }
        },
        onDeinit: {
            scanDisposable.dispose()
            verifyDisposable.dispose()
            leaveDisposable.dispose()
        }
    )
}
