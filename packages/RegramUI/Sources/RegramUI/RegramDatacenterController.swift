import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import TelegramContext
import TelegramTheme
import InputDataUI
import RegramCore

private struct RegramDatacenterState: Equatable {
    var results = Dictionary(uniqueKeysWithValues: (1...5).map { ($0, RegramDatacenterStatistics()) })
    var running = false
    var cancelled = false
    var route = "Diagnostics.Route.Direct"
    var connection = "Diagnostics.Connection.Waiting"
}

public func RegramDatacenterController(context: any AccountContextProtocol, focusSetting: String? = nil) -> InputDataController {
    let initial = RegramDatacenterState()
    let value = Atomic(value: initial)
    let promise = ValuePromise(initial, ignoreRepeated: true)
    let tests = MetaDisposable()
    let actions = DisposableSet()
    actions.add(tests)
    var generation = UUID()
    func update(_ transform: (inout RegramDatacenterState) -> Void) { promise.set(value.modify { state in var state = state; transform(&state); return state }) }
    func cancel() {
        generation = UUID()
        tests.set(nil)
        update { if $0.running { $0.cancelled = true }; $0.running = false }
    }
    func start() {
        cancel()
        update { $0.results = initial.results; $0.running = true; $0.cancelled = false }
        let id = UUID()
        generation = id
        let requests = DisposableSet()
        tests.set(requests)
        for dc in 1...5 {
            requests.add((context.account.network.regramTestDatacenter(dc) |> deliverOnMainQueue).start(next: { sample in
                guard generation == id else { return }
                update { state in
                    if sample.index == 0 {
                        state.results[dc]?.connectionMilliseconds = sample.milliseconds
                        state.results[dc]?.connectionFailed = sample.milliseconds == nil
                        state.results[dc]?.connectionTimedOut = sample.timedOut
                    } else if let milliseconds = sample.milliseconds { state.results[dc]?.samples.append(milliseconds) }
                    else { state.results[dc]?.failures += 1; if sample.timedOut { state.results[dc]?.timeouts += 1 } }
                }
            }, completed: {
                guard generation == id else { return }
                update { $0.results[dc]?.completed = true; if $0.results.values.allSatisfy(\.completed) { $0.running = false } }
            }))
        }
    }
    let proxies = context.sharedContext.accountManager.sharedData(keys: [SharedDataKeys.proxySettings]) |> map { $0.entries[SharedDataKeys.proxySettings]?.get(ProxySettings.self) ?? .defaultSettings } |> distinctUntilChanged |> deliverOnMainQueue
    actions.add(proxies.start(next: { proxy in
        cancel()
        var route = "Diagnostics.Route.Direct"
        if proxy.enabled, let server = proxy.activeServer {
            switch server.connection { case .socks5: route = "Diagnostics.Route.SOCKS5"; case .mtp: route = "Diagnostics.Route.MTProto"; case .web: route = "Diagnostics.Route.Web" }
        }
        update { $0.route = route }
    }))
    actions.add((context.account.network.connectionStatus |> deliverOnMainQueue).start(next: { status in
        update { state in
            switch status { case .online: state.connection = "Diagnostics.Connection.Online"; case .connecting: state.connection = "Diagnostics.Connection.Connecting"; case .updating: state.connection = "Diagnostics.Connection.Updating"; case .waitingForNetwork: state.connection = "Diagnostics.Connection.Waiting" }
        }
    }))
    let observer = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in cancel() }
    actions.add(ActionDisposable { NotificationCenter.default.removeObserver(observer) })
    let signal = combineLatest(promise.get(), appearanceSignal) |> map { state, _ -> InputDataSignalValue in
        func ms(_ value: Double?) -> String { value.map { String(format: "%.0f ms", $0) } ?? "—" }
        func title(_ dc: Int) -> String { "DC\(dc) · " + (dc == 5 ? "Singapore" : dc == 1 || dc == 3 ? "Miami" : "Amsterdam") }
        var page = RegramPageBuilder(page: "datacenters")
        page.section("Diagnostics.Connection.Title")
        page.row("currentDC", title: regramString("Diagnostics.Connection.CurrentDC"), type: .context(title(context.account.network.datacenterId)), description: regramString(state.route) + " · " + regramString(state.connection))
        page.section()
        page.row("start", title: regramString(state.running ? "Diagnostics.DC.Cancel" : "Diagnostics.DC.Start"), type: state.running ? .loading : .none, action: { if state.running { cancel() } else { start() } })
        page.text(regramString("Diagnostics.DC.Notice"))
        page.section("Diagnostics.DC.Title")
        for dc in 1...5 {
            guard let result = state.results[dc] else { continue }
            let connectionText = result.connectionFailed ? regramString(result.connectionTimedOut ? "Diagnostics.DC.Timeout" : "Diagnostics.DC.Failed") : ms(result.connectionMilliseconds)
            var metrics = [
                regramString("Diagnostics.DC.Minimum") + ": " + ms(result.minimum),
                regramString("Diagnostics.DC.Variation") + ": " + ms(result.variation),
                regramString("Diagnostics.DC.Connection") + ": " + connectionText,
                regramString("Diagnostics.DC.Samples") + ": \(result.samples.count)/3"
            ]
            if result.failures > 0 { metrics.append(regramString("Diagnostics.DC.Failures") + ": \(result.failures)/3") }
            if result.timeouts > 0 { metrics.append(regramString("Diagnostics.DC.Timeouts") + ": \(result.timeouts)") }
            let dcTitle = title(dc) + (dc == context.account.network.datacenterId ? " ★" : "")
            let valueType: GeneralInteractedType
            if state.running && !result.completed { valueType = .loading }
            else if result.connectionFailed && result.samples.isEmpty { valueType = .contextColored(connectionText, theme.colors.redUI) }
            else { valueType = .context(ms(result.average)) }
            page.row("dc.\(dc)", title: dcTitle, type: valueType, description: metrics.joined(separator: " · "))
        }
        page.section()
        if state.cancelled { page.text(regramString("Diagnostics.DC.Cancelled")) }
        page.row("copy", title: regramString("Diagnostics.CopyAverages"), enabled: !state.results.values.allSatisfy { $0.samples.isEmpty && !$0.completed }, action: {
            let results = value.with { $0.results }
            let report = (1...5).map { dc in "DC\(dc): " + ms(results[dc]?.average) }.joined(separator: "\n")
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(report, forType: .string)
            showModalText(for: context.window, text: regramString("Common.Copied"))
        })
        return InputDataSignalValue(entries: page.entries)
    }
    let controller = RegramFormController(dataSignal: signal, title: regramString("Diagnostics.DC.Title"), afterDisappear: cancel, removeAfterDisappear: false, hasDone: false, identifier: "regram.datacenters")
    controller.onDeinit = { cancel(); actions.dispose() }
    regramFocusSettings(controller, page: "datacenters", item: focusSetting)
    return controller
}
