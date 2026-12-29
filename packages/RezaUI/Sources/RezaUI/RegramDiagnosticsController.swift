import AlertsUI
import Cocoa
import InputDataUI
import RezaCore
import RezaSignals
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramTheme

private struct RegramDiagnosticsState: Equatable {
    var revision: Int64 = 0
    var testing = false
    var timing: Double?
    var submittingFeedback = false
    var feedbackStatus: String?
}

private func regramFeedbackString(_ key: String, fallback: String) -> String {
    let value = regramString(key)
    return value == key ? fallback : value
}

private struct RegramDiagnosticsFeedbackPayload {
    let summary: String
    let issueURL: URL
    let reportURLs: [URL]
}

private enum RegramDiagnosticsFeedback {
    private static let issuesURLString = "https://github.com/RegramDev/Regram-macos/issues/new"
    private static let maxQueryBodyCharacters = 2800

    static func collect(filterRuleCount: Int, receivedBytes: Int64) -> RegramDiagnosticsFeedbackPayload {
        let home = NSHomeDirectory()
        let user = NSUserName()
        let info = Bundle.main.infoDictionary
        let appVersion = (info?["CFBundleShortVersionString"] as? String) ?? "unknown"
        let buildVersion = (info?["CFBundleVersion"] as? String) ?? ""
        let versionLabel = buildVersion.isEmpty ? appVersion : "\(appVersion) (\(buildVersion))"
        let executablePath = Bundle.main.executablePath ?? ""
        let processName = URL(fileURLWithPath: executablePath).lastPathComponent
        let acceptedNames = Set([processName, "Reza", "Telegram"].filter { !$0.isEmpty })

        let reportURLs = scanRecentCrashLogs(acceptedNames: acceptedNames, executablePath: executablePath, homeDirectory: home, limit: 5)
        let title = reportURLs.isEmpty
            ? "Feedback: Reza \(versionLabel)"
            : "Crash Report: Reza \(versionLabel) (\(reportURLs.count) logs)"

        #if arch(arm64)
        let arch = "arm64"
        #elseif arch(x86_64)
        let arch = "x86_64"
        #else
        let arch = "unknown"
        #endif

        var sections: [String] = []
        let env = [
            "### Environment",
            "- App: Reza \(versionLabel)",
            "- macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "- Architecture: \(arch)",
            "- Filter rules: \(filterRuleCount)",
            "- Session received: \(ByteCountFormatter.string(fromByteCount: receivedBytes, countStyle: .file))",
        ].joined(separator: "\n")
        sections.append(env)
        sections.append("### Description\nDescribe what happened and how to reproduce the issue.\n")

        if !reportURLs.isEmpty {
            var crashLines = ["### Recent Crash Reports (\(reportURLs.count))"]
            for url in reportURLs.prefix(3) {
                crashLines.append(extractExcerpt(from: url, homeDirectory: home, username: user) ?? "- File: `\(url.lastPathComponent)`")
            }
            sections.append(crashLines.joined(separator: "\n\n"))
        }

        let summary = sanitize(sections.joined(separator: "\n\n"), homeDirectory: home, username: user)
        let queryBody: String
        if summary.count > maxQueryBodyCharacters {
            queryBody = String(summary.prefix(maxQueryBodyCharacters)) + "\n\n_(Full diagnostic summary was copied to your clipboard.)_"
        } else {
            queryBody = summary
        }
        var components = URLComponents(string: issuesURLString)
        components?.queryItems = [
            URLQueryItem(name: "title", value: title),
            URLQueryItem(name: "body", value: queryBody),
        ]
        let issueURL = components?.url ?? URL(string: issuesURLString)!
        return RegramDiagnosticsFeedbackPayload(summary: summary, issueURL: issueURL, reportURLs: reportURLs)
    }

    private static func sanitize(_ text: String, homeDirectory: String, username: String) -> String {
        var result = text
        if !homeDirectory.isEmpty {
            result = result.replacingOccurrences(of: homeDirectory, with: "/Users/USER")
        }
        if !username.isEmpty && username != "USER" {
            result = result.replacingOccurrences(of: "/Users/\(username)", with: "/Users/USER")
        }
        return result
    }

    private static func scanRecentCrashLogs(acceptedNames: Set<String>, executablePath: String, homeDirectory: String, limit: Int) -> [URL] {
        let directory = URL(fileURLWithPath: homeDirectory).appendingPathComponent("Library/Logs/DiagnosticReports")
        guard let contents = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) else {
            return []
        }
        let bundleId = Bundle.main.bundleIdentifier
        let anonymizedExecutable = (!homeDirectory.isEmpty && executablePath.hasPrefix(homeDirectory + "/"))
            ? "/Users/USER" + executablePath.dropFirst(homeDirectory.count)
            : executablePath

        var matches: [(URL, Date)] = []
        for url in contents where url.pathExtension == "ips" && acceptedNames.contains(where: { url.lastPathComponent.hasPrefix($0 + "-") }) {
            guard let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                  let data = try? Data(contentsOf: url),
                  let newline = data.firstIndex(of: UInt8(ascii: "\n")),
                  let header = (try? JSONSerialization.jsonObject(with: data[data.startIndex ..< newline])) as? [String: Any],
                  header["bug_type"] as? String == "309",
                  let body = (try? JSONSerialization.jsonObject(with: data[data.index(after: newline)...])) as? [String: Any],
                  let procPath = body["procPath"] as? String else {
                continue
            }
            let reportBundleId = (body["bundleInfo"] as? [String: Any])?["CFBundleIdentifier"] as? String
            let matchesApp = procPath == executablePath
                || procPath == anonymizedExecutable
                || (bundleId != nil && reportBundleId == bundleId)
            if matchesApp {
                matches.append((url, date))
            }
        }
        matches.sort { $0.1 > $1.1 }
        return Array(matches.prefix(limit).map(\.0))
    }

    private static func extractExcerpt(from url: URL, homeDirectory: String, username: String) -> String? {
        guard let data = try? Data(contentsOf: url),
              let newline = data.firstIndex(of: UInt8(ascii: "\n")),
              let header = (try? JSONSerialization.jsonObject(with: data[data.startIndex ..< newline])) as? [String: Any],
              let body = (try? JSONSerialization.jsonObject(with: data[data.index(after: newline)...])) as? [String: Any] else {
            return nil
        }
        var lines = ["- File: `\(url.lastPathComponent)`"]
        if let incident = header["incident_id"] as? String, !incident.isEmpty {
            lines.append("- Incident: `\(incident)`")
        }
        if let exception = body["exception"] as? [String: Any] {
            let parts = [exception["type"] as? String, exception["signal"] as? String, exception["subtype"] as? String].compactMap { $0 }.filter { !$0.isEmpty }
            if !parts.isEmpty {
                lines.append("- Exception: `\(parts.joined(separator: " / "))`")
            }
        }
        let usedImages = (body["usedImages"] as? [[String: Any]]) ?? []
        if let faulting = body["faultingThread"] as? Int,
           let threads = body["threads"] as? [[String: Any]],
           faulting >= 0,
           faulting < threads.count {
            let frames = (threads[faulting]["frames"] as? [[String: Any]]) ?? []
            var frameLines: [String] = []
            for (index, frame) in frames.prefix(8).enumerated() {
                let imageIndex = frame["imageIndex"] as? Int ?? -1
                let imageName = (imageIndex >= 0 && imageIndex < usedImages.count ? usedImages[imageIndex]["name"] as? String : nil) ?? "unknown"
                if let symbol = frame["symbol"] as? String, !symbol.isEmpty {
                    frameLines.append("\(index) \(imageName) \(symbol)")
                } else if let offset = frame["imageOffset"] as? Int {
                    frameLines.append("\(index) \(imageName) + \(offset)")
                }
            }
            if !frameLines.isEmpty {
                lines.append("```text")
                lines.append(contentsOf: frameLines)
                lines.append("```")
            }
        }
        return sanitize(lines.joined(separator: "\n"), homeDirectory: homeDirectory, username: username)
    }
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
        let feedbackHeader = regramFeedbackString("Diagnostics.Feedback.Header", fallback: "Feedback & Crash Reports")
        let feedbackFooter = regramFeedbackString("Diagnostics.Feedback.Notice", fallback: "Collects sanitized app version, macOS info, and recent crash logs, copies the summary to your clipboard, and opens GitHub Issues.")
        page.section(id: "feedback", header: feedbackHeader, footer: feedbackFooter) { rows in
            rows.append(page.actionRow(
                id: "diagnostics.feedback",
                title: regramFeedbackString(state.submittingFeedback ? "Diagnostics.Feedback.Preparing" : "Diagnostics.Feedback.Submit", fallback: state.submittingFeedback ? "Preparing Feedback..." : "Submit Feedback / Crash Logs"),
                loading: state.submittingFeedback,
                action: {
                    guard !stateBox.with({ $0.submittingFeedback }) else { return }
                    let ruleCount = settings.filterRules.count
                    let received = snapshot.receivedBytes
                    update {
                        $0.submittingFeedback = true
                        $0.feedbackStatus = regramFeedbackString("Diagnostics.Feedback.StatusPreparing", fallback: "Preparing...")
                    }
                    Queue.concurrentDefaultQueue().async {
                        let payload = RegramDiagnosticsFeedback.collect(filterRuleCount: ruleCount, receivedBytes: received)
                        Queue.mainQueue().async {
                            let pasteboard = NSPasteboard.general
                            pasteboard.clearContents()
                            let copied = pasteboard.setString(payload.summary, forType: .string)
                            if !payload.reportURLs.isEmpty {
                                NSWorkspace.shared.activateFileViewerSelecting(payload.reportURLs)
                            }
                            let opened = NSWorkspace.shared.open(payload.issueURL)
                            update {
                                $0.submittingFeedback = false
                                if opened {
                                    $0.feedbackStatus = regramFeedbackString("Diagnostics.Feedback.StatusOpened", fallback: "Opened in Browser")
                                } else if copied {
                                    $0.feedbackStatus = regramFeedbackString("Diagnostics.Feedback.StatusCopiedOnly", fallback: "Copied to Clipboard (Browser Failed)")
                                } else {
                                    $0.feedbackStatus = regramFeedbackString("Diagnostics.Feedback.StatusFailed", fallback: "Submission Failed")
                                }
                            }
                            if opened {
                                let header = regramFeedbackString("Feedback.SuccessTitle", fallback: "Feedback Page Opened")
                                let info = payload.reportURLs.isEmpty
                                    ? regramFeedbackString("Feedback.SuccessNoLogs", fallback: "The diagnostic summary has been copied to your clipboard and the GitHub feedback page has opened in your browser.")
                                    : regramFeedbackString("Feedback.SuccessWithLogs", fallback: "The diagnostic summary has been copied to your clipboard, the GitHub feedback page has opened in your browser, and the crash log files have been revealed in Finder so you can attach them.")
                                alert(for: context.window, header: header, info: info)
                            } else {
                                let header = regramFeedbackString("Feedback.FailedTitle", fallback: "Could Not Open Feedback Page")
                                let info = copied
                                    ? regramFeedbackString("Feedback.FailedCopied", fallback: "Could not open your browser automatically. The diagnostic summary has been copied to your clipboard—please submit it at https://github.com/RegramDev/Regram-macos/issues/new.")
                                    : regramFeedbackString("Feedback.FailedInfo", fallback: "Could not open the feedback page or copy diagnostic details. Please try again or visit https://github.com/RegramDev/Regram-macos/issues/new.")
                                alert(for: context.window, header: header, info: info)
                            }
                        }
                    }
                }
            ))
            rows.append(page.valueRow(
                id: "diagnostics.feedbackStatus",
                title: regramFeedbackString("Diagnostics.Feedback.Status", fallback: "Last Submission"),
                value: state.feedbackStatus ?? regramFeedbackString("Diagnostics.Feedback.StatusIdle", fallback: "Ready")
            ))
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
