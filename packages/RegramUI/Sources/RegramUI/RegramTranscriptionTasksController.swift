import Cocoa
import InputDataUI
import Postbox
import RegramServices
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramTheme

public func RegramTranscriptionTasksController(context: any AccountContextProtocol, focusSetting: String? = nil) -> ViewController {
    let accountId = context.peerId.toInt64()
    let tasks = RegramTranscriptionTasks.shared
    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(tasks.signal(accountId: accountId), appearanceSignal) |> map { values, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let page = RegramLoomDeclarativePage()
        page.section(id: "tasks", header: regramString("transcription.tasksNotice"), footer: values.isEmpty ? regramString("transcription.tasksEmpty") : "") { rows in
            for value in values {
                let id = value.key.messageId
                let rowId = "transcription_task_\(id.peerId)_\(id.namespace)_\(id.id)"
                let openAction: () -> Void = {
                    RegramUIHooks.shared.openMessage(context, MessageId(peerId: PeerId(id.peerId), namespace: id.namespace, id: id.id), value.threadId)
                }
                let secondaryTitle = regramString(value.state == .running ? "cancel" : "transcription.retry")
                let secondaryAction: () -> Void = value.state == .running ? { tasks.cancel(value.key) } : { tasks.retry(value.key) }
                let options: [(value: String, title: String)] = [
                    ("open", regramString("transcription.openMessage")),
                    ("secondary", secondaryTitle)
                ]
                rows.append(page.selectorRow(
                    id: rowId,
                    title: regramString("transcription.message") + " #\(id.id)",
                    current: "",
                    options: options,
                    displayValue: regramString("transcription.state." + value.state.rawValue),
                    onSelect: { picked in
                        if picked == "open" { openAction() }
                        else if picked == "secondary" { secondaryAction() }
                    }
                ))
                if let error = value.error, !error.isEmpty {
                    rows.append(page.valueRow(id: rowId + "_err", title: error, color: "red"))
                }
            }
        }
        if values.contains(where: { $0.state != .running && $0.state != .interrupted }) {
            page.section(id: "clear") { rows in
                rows.append(page.actionRow(id: "transcription_tasks_clear", title: regramString("transcription.clearFinished"), action: {
                    tasks.clearFinished(accountId: accountId)
                }))
            }
        }
        return (page, page.buildState(focusItem: focusSetting))
    }
    return host.makeController(
        context: context,
        title: regramString("transcription.tasks"),
        identifier: "regram.transcriptionTasks",
        state: signal
    )
}
