import Foundation
import SwiftSignalKit

public let crashReportsBotUsername = "macos_stable_updater_bot"
public let rezaFeedbackIssuesURLString = "https://github.com/RegramDev/Regram-macos/issues/new"

public struct CrashReport: Equatable {
    public let url: URL
    public let date: Date
    public let incidentId: String
    public let appVersion: String
    public let buildVersion: String

    public init(url: URL, date: Date, incidentId: String, appVersion: String, buildVersion: String) {
        self.url = url
        self.date = date
        self.incidentId = incidentId
        self.appVersion = appVersion
        self.buildVersion = buildVersion
    }
}

public struct CrashFeedbackPayload: Equatable {
    public let title: String
    public let summary: String
    public let issueURL: URL
    public let reportURLs: [URL]

    public init(title: String, summary: String, issueURL: URL, reportURLs: [URL]) {
        self.title = title
        self.summary = summary
        self.issueURL = issueURL
        self.reportURLs = reportURLs
    }
}

public final class CrashReportStore {
    private static let rescanDelays: [Double] = [0, 15, 45, 120, 300]
    private static let maxReports = 5
    private static let maxQueryBodyCharacters = 2800

    private let directory: URL
    private let executablePath: String
    private let anonymizedExecutablePath: String
    private let processNames: [String]
    private let bundleIdentifier: String?
    private let handledKey: String
    private let defaults: UserDefaults
    private let queue = Queue(name: "org.telegram.crashReports")
    private let reportsPromise = ValuePromise<[CrashReport]>([], ignoreRepeated: true)
    private var started = false

    public init(handledKey: String, directory: URL = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Logs/DiagnosticReports"), executablePath: String = Bundle.main.executablePath ?? "", homeDirectory: String = NSHomeDirectory(), defaults: UserDefaults = .standard, now: Date = Date()) {
        self.directory = directory
        self.executablePath = executablePath
        if !homeDirectory.isEmpty, executablePath.hasPrefix(homeDirectory + "/") {
            self.anonymizedExecutablePath = "/Users/USER" + executablePath.dropFirst(homeDirectory.count)
        } else {
            self.anonymizedExecutablePath = executablePath
        }
        self.processNames = [URL(fileURLWithPath: executablePath).lastPathComponent]
        self.bundleIdentifier = nil
        self.handledKey = handledKey
        self.defaults = defaults
        if defaults.object(forKey: handledKey) == nil {
            defaults.set(now.timeIntervalSince1970, forKey: handledKey)
        }
    }

    public init(handledKey: String, processName: String, formerNames: [String] = [], bundleIdentifier: String, directory: URL = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Logs/DiagnosticReports"), defaults: UserDefaults = .standard, now: Date = Date()) {
        self.directory = directory
        self.executablePath = ""
        self.anonymizedExecutablePath = ""
        self.processNames = [processName] + formerNames
        self.bundleIdentifier = bundleIdentifier
        self.handledKey = handledKey
        self.defaults = defaults
        if defaults.object(forKey: handledKey) == nil {
            defaults.set(now.timeIntervalSince1970, forKey: handledKey)
        }
    }

    public var reports: Signal<[CrashReport], NoError> {
        self.queue.async {
            guard !self.started else {
                return
            }
            self.started = true
            for delay in CrashReportStore.rescanDelays {
                self.queue.after(delay, { [weak self] in
                    self?.rescan()
                })
            }
        }
        return self.reportsPromise.get()
    }

    public func markHandled(_ reports: [CrashReport]) {
        guard let newest = reports.map({ $0.date }).max() else {
            return
        }
        self.queue.async {
            let handled = self.defaults.double(forKey: self.handledKey)
            self.defaults.set(max(handled, newest.timeIntervalSince1970), forKey: self.handledKey)
            self.rescan()
        }
    }

    public func markHandledIfSucceeded(_ reports: [CrashReport], succeeded: Bool) {
        guard succeeded else {
            return
        }
        self.markHandled(reports)
    }

    public func rescan() {
        self.reportsPromise.set(self.scan())
    }

    public func scan() -> [CrashReport] {
        let handled = self.defaults.double(forKey: self.handledKey)
        return self.scanReports(since: handled, limit: CrashReportStore.maxReports)
    }

    public func recentReports(limit: Int = 5) -> [CrashReport] {
        return self.scanReports(since: nil, limit: max(1, limit))
    }

    private func scanReports(since cutoff: TimeInterval?, limit: Int) -> [CrashReport] {
        guard let contents = try? FileManager.default.contentsOfDirectory(at: self.directory, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) else {
            return []
        }
        var reports: [CrashReport] = []
        for url in contents where url.pathExtension == "ips" && self.processNames.contains(where: { url.lastPathComponent.hasPrefix($0 + "-") }) {
            guard let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else {
                continue
            }
            if let cutoff, date.timeIntervalSince1970 <= cutoff {
                continue
            }
            if let report = self.parse(url: url, date: date) {
                reports.append(report)
            }
        }
        reports.sort(by: { $0.date > $1.date })
        return Array(reports.prefix(limit))
    }

    private func parse(url: URL, date: Date) -> CrashReport? {
        guard let data = try? Data(contentsOf: url), let newline = data.firstIndex(of: UInt8(ascii: "\n")) else {
            return nil
        }
        guard let header = (try? JSONSerialization.jsonObject(with: data[data.startIndex ..< newline])) as? [String: Any], header["bug_type"] as? String == "309" else {
            return nil
        }
        guard let body = (try? JSONSerialization.jsonObject(with: data[data.index(after: newline)...])) as? [String: Any], let procPath = body["procPath"] as? String else {
            return nil
        }
        if let bundleIdentifier = self.bundleIdentifier {
            guard (body["bundleInfo"] as? [String: Any])?["CFBundleIdentifier"] as? String == bundleIdentifier, self.processNames.contains(URL(fileURLWithPath: procPath).lastPathComponent) else {
                return nil
            }
        } else if procPath != self.executablePath && procPath != self.anonymizedExecutablePath {
            return nil
        }
        return CrashReport(url: url, date: date, incidentId: header["incident_id"] as? String ?? url.lastPathComponent, appVersion: header["app_version"] as? String ?? "", buildVersion: header["build_version"] as? String ?? "")
    }

    public static func currentArchitecture() -> String {
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return "unknown"
        #endif
    }

    public static func sanitizeForFeedback(_ text: String, homeDirectory: String = NSHomeDirectory(), username: String = NSUserName()) -> String {
        var result = text
        if !homeDirectory.isEmpty {
            result = result.replacingOccurrences(of: homeDirectory, with: "/Users/USER")
        }
        if !username.isEmpty && username != "USER" {
            result = result.replacingOccurrences(of: "/Users/\(username)", with: "/Users/USER")
        }
        return result
    }

    public static func extractCrashExcerpt(from url: URL, homeDirectory: String = NSHomeDirectory(), username: String = NSUserName()) -> String? {
        guard let data = try? Data(contentsOf: url), let newline = data.firstIndex(of: UInt8(ascii: "\n")) else {
            return nil
        }
        guard let header = (try? JSONSerialization.jsonObject(with: data[data.startIndex ..< newline])) as? [String: Any],
              let body = (try? JSONSerialization.jsonObject(with: data[data.index(after: newline)...])) as? [String: Any] else {
            return nil
        }
        var lines: [String] = []
        lines.append("- File: `\(url.lastPathComponent)`")
        if let incidentId = header["incident_id"] as? String, !incidentId.isEmpty {
            lines.append("- Incident: `\(incidentId)`")
        }
        if let exception = body["exception"] as? [String: Any] {
            let type = exception["type"] as? String ?? ""
            let signal = exception["signal"] as? String ?? ""
            let subtype = exception["subtype"] as? String ?? ""
            let parts = [type, signal, subtype].filter { !$0.isEmpty }
            if !parts.isEmpty {
                lines.append("- Exception: `\(parts.joined(separator: " / "))`")
            }
        }
        if let termination = body["termination"] as? [String: Any] {
            let namespace = termination["namespace"] as? String ?? ""
            let indicator = termination["indicator"] as? String ?? ""
            let parts = [namespace, indicator].filter { !$0.isEmpty }
            if !parts.isEmpty {
                lines.append("- Termination: `\(parts.joined(separator: " - "))`")
            }
        }
        let usedImages = (body["usedImages"] as? [[String: Any]]) ?? []
        if let faultingIndex = body["faultingThread"] as? Int,
           let threads = body["threads"] as? [[String: Any]],
           faultingIndex >= 0,
           faultingIndex < threads.count {
            let thread = threads[faultingIndex]
            let frames = (thread["frames"] as? [[String: Any]]) ?? []
            var frameLines: [String] = []
            for (index, frame) in frames.prefix(10).enumerated() {
                let imageIndex = frame["imageIndex"] as? Int ?? -1
                let imageName: String
                if imageIndex >= 0, imageIndex < usedImages.count, let name = usedImages[imageIndex]["name"] as? String {
                    imageName = name
                } else {
                    imageName = "unknown"
                }
                let symbol = frame["symbol"] as? String
                let offset = frame["imageOffset"] as? Int
                if let symbol, !symbol.isEmpty {
                    frameLines.append("\(index) \(imageName) \(symbol)")
                } else if let offset {
                    frameLines.append("\(index) \(imageName) + \(offset)")
                } else {
                    frameLines.append("\(index) \(imageName)")
                }
            }
            if !frameLines.isEmpty {
                lines.append("```text")
                lines.append(contentsOf: frameLines)
                lines.append("```")
            }
        }
        return sanitizeForFeedback(lines.joined(separator: "\n"), homeDirectory: homeDirectory, username: username)
    }

    public static func buildFeedbackPayload(
        reports: [CrashReport],
        appName: String = "Reza",
        appVersion: String,
        buildVersion: String,
        channel: String,
        osVersion: String = ProcessInfo.processInfo.operatingSystemVersionString,
        architecture: String = currentArchitecture(),
        additionalDetails: [String] = [],
        homeDirectory: String = NSHomeDirectory(),
        username: String = NSUserName(),
        baseIssuesURL: String = rezaFeedbackIssuesURLString
    ) -> CrashFeedbackPayload {
        let versionLabel = buildVersion.isEmpty ? appVersion : "\(appVersion) (\(buildVersion))"
        let title: String
        if let newest = reports.first {
            let prefix = String(newest.incidentId.prefix(8))
            title = "Crash Report: \(appName) \(versionLabel) [\(prefix)]"
        } else {
            title = "Feedback: \(appName) \(versionLabel)"
        }

        var sections: [String] = []
        var envLines = [
            "### Environment",
            "- App: \(appName) \(versionLabel) [\(channel)]",
            "- macOS: \(osVersion)",
            "- Architecture: \(architecture)",
        ]
        for detail in additionalDetails where !detail.isEmpty {
            envLines.append("- \(detail)")
        }
        sections.append(envLines.joined(separator: "\n"))
        sections.append("### Description\nDescribe what happened and how to reproduce the issue.\n")

        if !reports.isEmpty {
            var crashLines: [String] = ["### Crash Reports (\(reports.count))"]
            for report in reports.prefix(3) {
                if let excerpt = extractCrashExcerpt(from: report.url, homeDirectory: homeDirectory, username: username) {
                    crashLines.append(excerpt)
                } else {
                    crashLines.append("- File: `\(report.url.lastPathComponent)` (Incident: `\(report.incidentId)`)")
                }
            }
            sections.append(crashLines.joined(separator: "\n\n"))
        }

        let summary = sanitizeForFeedback(sections.joined(separator: "\n\n"), homeDirectory: homeDirectory, username: username)

        let queryBody: String
        if summary.count > maxQueryBodyCharacters {
            let truncated = String(summary.prefix(maxQueryBodyCharacters))
            queryBody = truncated + "\n\n_(Full diagnostic summary was copied to your clipboard.)_"
        } else {
            queryBody = summary
        }

        var components = URLComponents(string: baseIssuesURL)
        components?.queryItems = [
            URLQueryItem(name: "title", value: title),
            URLQueryItem(name: "body", value: queryBody),
        ]
        let fallbackURL = URL(string: baseIssuesURL) ?? URL(string: rezaFeedbackIssuesURLString)!
        let issueURL = components?.url ?? fallbackURL

        let existingReportURLs = reports.map { $0.url }.filter { FileManager.default.fileExists(atPath: $0.path) }
        return CrashFeedbackPayload(title: title, summary: summary, issueURL: issueURL, reportURLs: existingReportURLs)
    }
}
