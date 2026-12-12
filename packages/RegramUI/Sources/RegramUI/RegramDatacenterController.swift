import AlertsUI
import Cocoa
import InputDataUI
import Postbox
import RegramCore
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme

private struct RegramDatacenterState: Equatable {
    var results = Dictionary(uniqueKeysWithValues: (1...5).map { ($0, RegramDatacenterStatistics()) })
    var running = false
    var cancelled = false
    var route = "Diagnostics.Route.Direct"
    var connection = "Diagnostics.Connection.Waiting"
}

public func RegramDatacenterController(context: any AccountContextProtocol, focusSetting: String? = nil) -> ViewController {
    let initial = RegramDatacenterState()
    let stateBox = Atomic(value: initial)
    let promise = ValuePromise(initial, ignoreRepeated: true)
    let tests = MetaDisposable()
    let actions = DisposableSet()
    actions.add(tests)
    var generation = UUID()
    func update(_ transform: (inout RegramDatacenterState) -> Void) {
        promise.set(stateBox.modify { state in var copy = state; transform(&copy); return copy })
    }
    func cancel() {
        generation = UUID()
        tests.set(nil)
        update {
            if $0.running { $0.cancelled = true }
            $0.running = false
        }
    }
    func start() {
        cancel()
        update {
            $0.results = initial.results
            $0.running = true
            $0.cancelled = false
        }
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
                    } else if let milliseconds = sample.milliseconds {
                        state.results[dc]?.samples.append(milliseconds)
                    } else {
                        state.results[dc]?.failures += 1
                        if sample.timedOut { state.results[dc]?.timeouts += 1 }
                    }
                }
            }, completed: {
                guard generation == id else { return }
                update {
                    $0.results[dc]?.completed = true
                    if $0.results.values.allSatisfy(\.completed) { $0.running = false }
                }
            }))
        }
    }
    let proxies = context.sharedContext.accountManager.sharedData(keys: [SharedDataKeys.proxySettings])
        |> map { $0.entries[SharedDataKeys.proxySettings]?.get(ProxySettings.self) ?? .defaultSettings }
        |> distinctUntilChanged
        |> deliverOnMainQueue
    actions.add(proxies.start(next: { proxy in
        cancel()
        var route = "Diagnostics.Route.Direct"
        if proxy.enabled, let server = proxy.activeServer {
            switch server.connection {
            case .socks5: route = "Diagnostics.Route.SOCKS5"
            case .mtp: route = "Diagnostics.Route.MTProto"
            case .web: route = "Diagnostics.Route.Web"
            }
        }
        update { $0.route = route }
    }))
    actions.add((context.account.network.connectionStatus |> deliverOnMainQueue).start(next: { status in
        update { state in
            switch status {
            case .online: state.connection = "Diagnostics.Connection.Online"
            case .connecting: state.connection = "Diagnostics.Connection.Connecting"
            case .updating: state.connection = "Diagnostics.Connection.Updating"
            case .waitingForNetwork: state.connection = "Diagnostics.Connection.Waiting"
            }
        }
    }))
    let observer = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in cancel() }
    actions.add(ActionDisposable { NotificationCenter.default.removeObserver(observer) })

    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(promise.get(), appearanceSignal) |> map { state, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        func ms(_ value: Double?) -> String { value.map { String(format: "%.0f ms", $0) } ?? "—" }
        func dcName(_ dc: Int) -> String { "DC\(dc) · " + (dc == 5 ? "Singapore" : dc == 1 || dc == 3 ? "Miami" : "Amsterdam") }
        let page = RegramLoomDeclarativePage()
        page.section(id: "connection", header: regramString("Diagnostics.Connection.Title")) { rows in
            rows.append(page.valueRow(
                id: "datacenters.currentDC",
                title: regramString("Diagnostics.Connection.CurrentDC"),
                desc: regramString(state.route) + " · " + regramString(state.connection),
                value: dcName(context.account.network.datacenterId)
            ))
        }
        page.section(id: "control", footer: regramString("Diagnostics.DC.Notice")) { rows in
            rows.append(page.actionRow(id: "datacenters.start", title: regramString(state.running ? "Diagnostics.DC.Cancel" : "Diagnostics.DC.Start"), loading: state.running, action: {
                if stateBox.with({ $0.running }) { cancel() } else { start() }
            }))
        }
        page.section(id: "results", header: regramString("Diagnostics.DC.Title")) { rows in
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
                let title = dcName(dc) + (dc == context.account.network.datacenterId ? " ★" : "")
                let loading = state.running && !result.completed
                let failed = result.connectionFailed && result.samples.isEmpty
                rows.append(page.valueRow(
                    id: "datacenters.dc.\(dc)",
                    title: title,
                    desc: metrics.joined(separator: " · "),
                    value: loading ? "" : (failed ? connectionText : ms(result.average)),
                    valueColor: failed ? "red" : "secondary",
                    loading: loading
                ))
            }
        }
        let canCopy = !state.results.values.allSatisfy { $0.samples.isEmpty && !$0.completed }
        page.section(id: "copy", footer: state.cancelled ? regramString("Diagnostics.DC.Cancelled") : "") { rows in
            rows.append(page.actionRow(id: "datacenters.copy", title: regramString("Diagnostics.CopyAverages"), enabled: canCopy, action: {
                let results = stateBox.with { $0.results }
                let report = (1...5).map { dc in "DC\(dc): " + ms(results[dc]?.average) }.joined(separator: "\n")
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(report, forType: .string)
                showModalText(for: context.window, text: regramString("Common.Copied"))
            }))
        }
        return (page, page.buildState(focusItem: focusSetting))
    }
    return host.makeController(
        context: context,
        title: regramString("Diagnostics.DC.Title"),
        identifier: "regram.datacenters",
        state: signal,
        onDisappear: cancel,
        onDeinit: {
            cancel()
            actions.dispose()
        }
    )
}
