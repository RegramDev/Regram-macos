import Cocoa
import Postbox
import TelegramCore
import TelegramContext
import TelegramTheme
import SwiftSignalKit
import TGUIKit
import InputDataUI
import RegramCore
import RegramSignals

public func RegramChatPreferencesController(context: any AccountContextProtocol, peerId: PeerId? = nil, focusSetting: String? = nil) -> InputDataController {
    let accountId = context.peerId.toInt64()
    let selectedValue = Atomic(value: peerId)
    let selected = ValuePromise<PeerId?>(peerId, ignoreRepeated: true)
    let selection = MetaDisposable()

    func currentPeerId() -> PeerId? {
        guard !context.isFrozen, context.peerId.toInt64() == accountId else { return nil }
        return selectedValue.with { $0 }
    }
    func saveCurrent(transform: (inout RGChatPreferences) -> Void) {
        guard let peerId = currentPeerId() else { return }
        RegramPreferences.shared.update(accountId: accountId) { settings in
            var values = (try? JSONDecoder().decode([String: RGChatPreferences].self, from: Data(settings["chatPreferences"].string.utf8))) ?? [:]
            var value = settings.chatPreferences(accountId: accountId, peerId: peerId.toInt64())
            transform(&value)
            values[RGChatPreferences.key(accountId: accountId, peerId: peerId.toInt64())] = value.isEmpty ? nil : value
            if let data = try? JSONEncoder().encode(values), let text = String(data: data, encoding: .utf8) { settings["chatPreferences"] = .string(text) }
        }
    }

    let signal = combineLatest(selected.get(), regramPreferenceChanges(accountId: accountId), appearanceSignal) |> mapToSignal { peerId, settings, _ in
        context.account.postbox.transaction { transaction -> (PeerId?, Peer?, RegramAccountSettings) in (peerId, peerId.flatMap { transaction.getPeer($0) }, settings) }
    } |> deliverOnMainQueue |> map { peerId, peer, settings -> InputDataSignalValue in
        var rows: [InputDataEntry] = [.sectionId(0, type: .normal)]
        rows.append(.general(sectionId: 1, index: 0, value: .none, error: nil, identifier: InputDataIdentifier("chatPreferences.selectChat"), data: .init(name: peer?.displayTitle ?? regramString("ChatPreferences.SelectChat"), color: theme.colors.text, type: .next, viewType: .singleItem, action: {
            guard !context.isFrozen, context.peerId.toInt64() == accountId else { return }
            selection.set((RegramUIHooks.shared.selectChat(context, currentPeerId()) |> deliverOnMainQueue).start(next: { peerId in
                guard !context.isFrozen, context.peerId.toInt64() == accountId else { return }
                _ = selectedValue.swap(peerId)
                selected.set(peerId)
            }))
        })))
        rows.append(.desc(sectionId: 1, index: 1, text: .plain(regramString("ChatPreferences.Notice")), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)))
        if let peerId {
            let preferences = settings.chatPreferences(accountId: accountId, peerId: peerId.toInt64())
            rows.append(.sectionId(1, type: .normal))
            let formats: [String?] = [nil, "none", "bold", "italic", "underline", "strikethrough", "spoiler"]
            let formatItems = formats.map { format in
                ContextMenuItem(regramString(format.map { "OutgoingFormatting." + $0 } ?? "ChatPreferences.Inherit"), handler: { saveCurrent { $0.formatting = format } }, state: preferences.formatting == format ? .on : .off)
            }
            rows.append(.general(sectionId: 2, index: 2, value: .none, error: nil, identifier: InputDataIdentifier("chatPreferences.formatting"), data: .init(name: regramString("OutgoingFormatting.Title"), color: theme.colors.text, type: .contextSelector(regramString(preferences.formatting.map { "OutgoingFormatting." + $0 } ?? "ChatPreferences.Inherit"), formatItems), viewType: .firstItem)))
            let pangu: [Bool?] = [nil, true, false]
            let panguItems = pangu.map { choice in
                ContextMenuItem(regramString(choice.map { $0 ? "ChatPreferences.On" : "ChatPreferences.Off" } ?? "ChatPreferences.Inherit"), handler: { saveCurrent { $0.panguSpacing = choice } }, state: preferences.panguSpacing == choice ? .on : .off)
            }
            rows.append(.general(sectionId: 2, index: 3, value: .none, error: nil, identifier: InputDataIdentifier("chatPreferences.panguSpacing"), data: .init(name: regramString("Pangu.Title"), color: theme.colors.text, type: .contextSelector(regramString(preferences.panguSpacing.map { $0 ? "ChatPreferences.On" : "ChatPreferences.Off" } ?? "ChatPreferences.Inherit"), panguItems), viewType: .innerItem)))
            rows.append(.general(sectionId: 2, index: 4, value: .none, error: nil, identifier: InputDataIdentifier("chatPreferences.reset"), data: .init(name: regramString("ChatPreferences.Reset"), color: theme.colors.accent, type: .none, viewType: .lastItem, enabled: !preferences.isEmpty, action: { saveCurrent { $0 = RGChatPreferences() } })))
            rows.append(.sectionId(2, type: .normal))
            let revealed = RegramTemporaryReveal.shared.isRevealed(accountId: accountId, peerId: peerId.toInt64())
            rows.append(.general(sectionId: 3, index: 5, value: .none, error: nil, identifier: InputDataIdentifier("chatPreferences.reveal"), data: .init(name: regramString(revealed ? "ChatPreferences.Reveal.End" : "ChatPreferences.Reveal"), color: theme.colors.accent, type: .none, viewType: .singleItem, action: {
                guard let peerId = currentPeerId() else { return }
                let revealed = RegramTemporaryReveal.shared.isRevealed(accountId: accountId, peerId: peerId.toInt64())
                RegramTemporaryReveal.shared.setRevealed(!revealed, accountId: accountId, peerId: peerId.toInt64())
            })))
            rows.append(.desc(sectionId: 3, index: 6, text: .plain(regramString("ChatPreferences.Reveal.Notice")), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)))
            if peerId.namespace == Namespaces.Peer.CloudGroup || peerId.namespace == Namespaces.Peer.CloudChannel {
                var adPage = RegramPageBuilder(page: "chatPreferences", sectionId: 3, index: 7)
                adPage.section()
                adPage.row("reSieve", title: regramString("ReSieve.Enable"), type: .switchable(settings.reSieveEnabled(for: peerId.toInt64())), enabled: settings["reSieveEnabled"].bool, action: {
                    guard currentPeerId() == peerId else { return }
                    RegramPreferences.shared.update(accountId: accountId) { $0.toggleReSieve(for: peerId.toInt64()) }
                })
                adPage.text(regramString("ReSieve.PerChat"))
                rows.append(contentsOf: adPage.entries)
            }
        }
        return InputDataSignalValue(entries: rows)
    }
    let controller = RegramFormController(dataSignal: signal, title: regramString("ChatPreferences.Title"), removeAfterDisappear: false, hasDone: false, identifier: "regram.chatPreferences")
    controller.onDeinit = { selection.dispose() }
    regramFocusSettings(controller, page: "chatPreferences", item: focusSetting)
    return controller
}
