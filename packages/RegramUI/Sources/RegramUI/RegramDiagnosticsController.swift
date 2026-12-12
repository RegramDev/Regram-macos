import Cocoa
import InputDataUI
import RegramCore
import RegramSignals
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramTheme

private struct RegramDiagnosticsState: Equatable {
    var revision: Int64 = 0
    var testing = false
    var timing: Double?
}

public func RegramDiagnosticsController(context: any AccountContextProtocol, focusSetting: String? = nil) -> ViewController {
    let stateBox = Atomic(value: RegramDiagnosticsState())
    let promise = ValuePromise(RegramDiagnosticsState(), ignoreRepeated: true)
    let benchmark = RGFilterBenchmarkSession()
    func update(_ transform: (inout RegramDiagnosticsState) -> Void) {
        promise.set(stateBox.modify { state in var copy = state; transform(&copy); return copy })
    }
    var visible = false
    var timerRunning = false
    let timer = SwiftSignalKit.Timer(timeout: 1, repeat: true, completion: {
        guard visible, NSApp.isActive else { return }
        update { $0.revision &+= 1 }
    }, queue: .mainQueue())
    func cancel() {
        benchmark.cancel()
        update { $0.testing = false }
    }
    func updateTimer() {
        let shouldRun = visible && NSApp.isActive
        guard shouldRun != timerRunning else { return }
        timerRunning = shouldRun
        timer.invalidate()
        if shouldRun {
            update { $0.revision &+= 1 }
            timer.start()
        }
    }
    func stop() {
        visible = false
        updateTimer()
        cancel()
    }
    let observer = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
        updateTimer()
        cancel()
    }
    let activeObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
        updateTimer()
    }
    let host = RegramLoomPageControllerHost()
    let resolvedFocus = focusSetting == "transfer" ? "speed" : focusSetting
    let signal = combineLatest(promise.get(), regramPreferenceChanges(accountId: context.peerId.toInt64()), appearanceSignal) |> map { state, settings, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let snapshot = RegramTransferStatistics.shared.snapshot()
        let page = RegramLoomDeclarativePage()
        page.section(id: "dc") { rows in
            rows.append(page.linkRow(id: "diagnostics.datacenters", title: regramString("Diagnostics.DC.Title"), action: {
                context.bindings.rootNavigation().push(RegramDatacenterController(context: context))
            }))
        }
        let downloadFooter = regramString(settings["downloadSpeedBoost"].string == "medium" ? "Diagnostics.Boost.On" : "Diagnostics.Boost.Off") + "\n" + regramString("Diagnostics.Download.Notice")
        page.section(id: "download", header: regramString("Diagnostics.Download"), footer: downloadFooter) { rows in
            rows.append(page.valueRow(id: "diagnostics.speed", title: regramString("Diagnostics.Speed"), value: ByteCountFormatter.string(fromByteCount: snapshot.roundedBytesPerSecond, countStyle: .file) + "/s"))
            rows.append(page.valueRow(id: "diagnostics.received", title: regramString("Diagnostics.Received"), value: ByteCountFormatter.string(fromByteCount: snapshot.receivedBytes, countStyle: .file)))
        }
        let filterFooter = "\(settings.filterRules.count) " + regramString("Diagnostics.Rules") + "\n" + regramString("Diagnostics.Filter.Notice")
        page.section(id: "filter", header: regramString("Diagnostics.Filter"), footer: filterFooter) { rows in
            rows.append(page.actionRow(id: "diagnostics.filter", title: regramString(state.testing ? "Common.Cancel" : "Diagnostics.Filter.Run"), loading: state.testing, action: {
                if stateBox.with({ $0.testing }) {
                    cancel()
                    return
                }
                let token = benchmark.begin()
                let rules = RegramPreferences.shared.settings(accountId: context.peerId.toInt64()).filterRules
                update { $0.testing = true }
                Queue.concurrentDefaultQueue().async {
                    let result = RGFilterBenchmark.measure(rules: rules, shouldContinue: { benchmark.isActive(token) })
                    Queue.mainQueue().async {
                        guard benchmark.finish(token) else { return }
                        update {
                            $0.timing = result?.averageMilliseconds
                            $0.testing = false
                        }
                    }
                }
            }))
            rows.append(page.valueRow(id: "diagnostics.average", title: regramString("Diagnostics.Filter.Average"), value: state.timing.map { String(format: "%.2f ms", $0) } ?? "—"))
        }
        return (page, page.buildState(focusItem: resolvedFocus))
    }
    return host.makeController(
        context: context,
        title: regramString("Diagnostics.Title"),
        identifier: "regram.diagnostics",
        state: signal,
        onAppear: {
            visible = true
            updateTimer()
        },
        onDisappear: stop,
        onDeinit: {
            stop()
            timer.invalidate()
            NotificationCenter.default.removeObserver(observer)
            NotificationCenter.default.removeObserver(activeObserver)
        }
    )
}
