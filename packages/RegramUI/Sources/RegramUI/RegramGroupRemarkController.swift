import Cocoa
import InputDataUI
import Localization
import Postbox
import RegramCore
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

private struct GroupRemarkState: Equatable {
    var name: String
    var inputSync = 0
}

public func RegramGroupRemarkController(context: any AccountContextProtocol, peerId: PeerId, focusSetting: String? = nil) -> ViewController {
    let accountId = context.peerId.toInt64()
    let initial = GroupRemarkState(name: RGGroupRemarks.shared.name(accountId: accountId, peerId: peerId.toInt64()) ?? "")
    let stateBox = Atomic(value: initial)
    let promise = ValuePromise(initial, ignoreRepeated: true)
    let canSave = Atomic(value: false)
    func update(_ transform: (inout GroupRemarkState) -> Void) {
        promise.set(stateBox.modify { current in var copy = current; transform(&copy); return copy })
    }
    func save() {
        guard canSave.with({ $0 }) else { return }
        RGGroupRemarks.shared.setName(stateBox.with { $0.name }, accountId: accountId, peerId: peerId.toInt64())
        context.bindings.rootNavigation().back()
    }

    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(context.account.postbox.peerView(id: peerId), promise.get(), appearanceSignal) |> map { view, state, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let peer = peerViewMainPeer(view)
        let title = (peer as? TelegramGroup)?.title ?? (peer as? TelegramChannel)?.title ?? ""
        let allowed = peer is TelegramGroup || peer is TelegramChannel
        _ = canSave.swap(allowed)
        let page = RegramLoomDeclarativePage()
        page.section(id: "remark", header: String(format: regramString("GroupRemark.OriginalName"), title), footer: regramString("GroupRemark.Notice")) { rows in
            rows.append(page.inputRow(
                id: "groupRemark.name",
                text: state.name,
                placeholder: title,
                limit: RGGroupRemarks.maximumLength,
                onChange: { value in update { $0.name = value } },
                onSubmit: save
            ))
        }
        page.section(id: "clear") { rows in
            rows.append(page.actionRow(id: "groupRemark.clear", title: regramString("GroupRemark.UseOriginalName"), action: {
                update {
                    $0.name = ""
                    $0.inputSync += 1
                }
            }))
        }
        let doneBar = RegramLoomDoneBar(title: L.modal.save, enabled: allowed, loading: false, hidden: false)
        return (page, page.buildState(doneBar: doneBar, focusItem: focusSetting, inputSync: state.inputSync))
    }
    return host.makeController(
        context: context,
        title: regramString("GroupRemark.Title"),
        identifier: "regram.groupRemark",
        state: signal,
        onDone: save
    )
}
