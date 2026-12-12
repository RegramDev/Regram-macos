import RegramCore
import Foundation
import SwiftSignalKit
import TelegramCore

public struct RegramMetadataPageRule: Codable, Equatable {
    public let regex: String
    public let replace: String
}

public struct RegramMetadataPageDomain: Codable, Equatable {
    public let domain: String
    public let rules: [RegramMetadataPageRule]
    public let regex: Bool?
}

public struct RegramMetadataInlineRule: Codable, Equatable {
    public let username: String
    public let rules: [String]
}

private struct PagePreviewPayload: Codable {
    let domains: [RegramMetadataPageDomain]
}

private struct InlineBotPayload: Codable {
    let data: [RegramMetadataInlineRule]
}

public final class RegramLinkMetadata {
    public static let shared = RegramLinkMetadata()

    private static let channelName = "nagram_remote_metadata"
    private static let cacheKey = "rg.linkMetadata.cache.v1"
    private static let updateKey = "rg.linkMetadata.updatedAt.v1"
    private static let ttl: TimeInterval = 15.0 * 60.0

    private let lock = NSLock()
    private var pagePreviewDomains: [RegramMetadataPageDomain]
    private var inlineRules: [RegramMetadataInlineRule]
    private var regexCache: [String: NSRegularExpression] = [:]
    private var refreshDisposable: MetaDisposable?

    private static let regexTimeBudget: TimeInterval = 0.005

    private func cachedRegex(_ pattern: String, options: NSRegularExpression.Options = []) -> NSRegularExpression? {
        let key = "\(options.rawValue):\(pattern)"
        lock.lock()
        if let existing = regexCache[key] {
            lock.unlock()
            return existing
        }
        lock.unlock()
        guard let compiled = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
        lock.lock()
        if regexCache.count >= 256 { regexCache.removeAll(keepingCapacity: true) }
        regexCache[key] = compiled
        lock.unlock()
        return compiled
    }

    private func boundedFirstMatch(_ expression: NSRegularExpression, in text: String) -> NSTextCheckingResult? {
        let deadline = ProcessInfo.processInfo.systemUptime + Self.regexTimeBudget
        var found: NSTextCheckingResult?
        expression.enumerateMatches(in: text, options: [.reportProgress], range: NSRange(text.startIndex..., in: text)) { match, flags, stop in
            if let match {
                found = match
                stop.pointee = true
            } else if flags.contains(.progress), ProcessInfo.processInfo.systemUptime >= deadline {
                stop.pointee = true
            }
        }
        return found
    }

    private init() {
        let cached = Self.decodeMessages(regramSharedDefaults().stringArray(forKey: Self.cacheKey) ?? [])
        self.pagePreviewDomains = Self.mergedWithDefaults(cached.pages)
        self.inlineRules = cached.inline.isEmpty ? Self.defaultInlineBotRules : cached.inline
    }

    public func previewUrl(_ value: String, settings: RegramAccountSettings) -> String {
        guard settings["fixLinkPreviews"].bool else { return value }
        let customHost = settings["linkPreviewXHost"].string != RGLinkPreviewRules.defaultXHost || settings["linkPreviewInstagramHost"].string != RGLinkPreviewRules.defaultInstagramHost
        if customHost {
            let qualified = value.contains("://") ? value : "https://" + value
            let host = URLComponents(string: qualified)?.host?.lowercased() ?? ""
            let hasOverride = (["x.com", "www.x.com", "twitter.com", "www.twitter.com"].contains(host) && settings["linkPreviewXHost"].string != RGLinkPreviewRules.defaultXHost)
                || (["instagram.com", "www.instagram.com"].contains(host) && settings["linkPreviewInstagramHost"].string != RGLinkPreviewRules.defaultInstagramHost)
            if hasOverride { return RGLinkPreviewRules.repair(value, enabled: true, xHost: settings["linkPreviewXHost"].string, instagramHost: settings["linkPreviewInstagramHost"].string) }
        }
        let parsedValue = value.range(of: "://") == nil ? "https://\(value)" : value
        guard var components = URLComponents(string: parsedValue), ["http", "https"].contains(components.scheme?.lowercased() ?? ""), let host = components.host?.lowercased() else {
            return value
        }
        components.scheme = "https"
        components.host = host
        self.lock.lock()
        let domains = self.pagePreviewDomains
        self.lock.unlock()
        guard let domain = domains.first(where: { item in
            return item.domain.lowercased() == host
        }) else {
            return RGLinkPreviewRules.repair(value, enabled: true, xHost: settings["linkPreviewXHost"].string, instagramHost: settings["linkPreviewInstagramHost"].string)
        }
        let keepsQuery = domain.rules.contains(where: { $0.regex.contains("\\?") || $0.regex.contains("?") })
        if !keepsQuery { components.query = nil }
        if !domain.rules.contains(where: { $0.regex.contains("#") }) { components.fragment = nil }
        guard let sanitizedValue = components.string else {
            return value
        }
        var result = sanitizedValue
        for rule in domain.rules {
            guard let expression = cachedRegex(rule.regex, options: [.caseInsensitive]),
                  let match = boundedFirstMatch(expression, in: result) else { continue }
            let replacement = expression.replacementString(for: match, in: result, offset: 0, template: rule.replace)
            result = (result as NSString).replacingCharacters(in: match.range, with: replacement)
        }
        if keepsQuery, var cleaned = URLComponents(string: result) {
            cleaned.query = nil
            if let withoutQuery = cleaned.string { result = withoutQuery }
        }
        guard result != sanitizedValue, let resultComponents = URLComponents(string: result), resultComponents.scheme?.lowercased() == "https", resultComponents.host != nil, resultComponents.user == nil, resultComponents.password == nil else {
            return value
        }
        return result
    }

    public func currentInlineBotRules() -> [RegramMetadataInlineRule] {
        self.lock.lock()
        let result = self.inlineRules
        self.lock.unlock()
        return result
    }

    public func inlineBot(for text: String) -> RegramMetadataInlineRule? {
        for item in self.currentInlineBotRules() {
            for pattern in item.rules {
                if let expression = cachedRegex(pattern, options: [.caseInsensitive]), boundedFirstMatch(expression, in: text) != nil {
                    return item
                }
            }
        }
        return nil
    }

    public func inlineQuery(_ text: String, enabled: Bool) -> (username: String, query: String)? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard enabled, !value.isEmpty, value.utf8.count <= 2048,
              value.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              let url = URLComponents(string: value), let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme), let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, let rule = inlineBot(for: value) else { return nil }
        return (rule.username, value)
    }

    public func refreshIfNeeded(engine: TelegramEngine) {
        let updatedAt = regramSharedDefaults().double(forKey: Self.updateKey)
        guard Date().timeIntervalSince1970 - updatedAt >= Self.ttl else { return }
        self.lock.lock()
        guard self.refreshDisposable == nil else {
            self.lock.unlock()
            return
        }
        let holder = MetaDisposable()
        self.refreshDisposable = holder
        self.lock.unlock()

        let signal = engine.peers.resolvePeerByName(name: Self.channelName, referrer: nil, ageLimit: 60)
        |> mapToSignal { result -> Signal<EnginePeer.Id?, NoError> in
            guard case let .result(peer) = result else { return .complete() }
            return .single(peer?.id)
        }
        |> mapToSignal { peerId -> Signal<[String], NoError> in
            guard let peerId else { return .single([]) }
            return engine.messages.searchMessages(location: .peer(peerId: peerId, fromId: nil, tags: nil, reactions: nil, threadId: nil, minDate: nil, maxDate: nil), query: "#", state: nil, limit: 20)
            |> map { result, _ in result.messages.map(\.text) }
        }
        holder.set(signal.start(next: { [weak self] messages in
            guard let self else { return }
            regramSharedDefaults().set(Date().timeIntervalSince1970, forKey: Self.updateKey)
            guard !messages.isEmpty else { return }
            let decoded = Self.decodeMessages(messages)
            guard !decoded.pages.isEmpty || !decoded.inline.isEmpty else { return }
            self.lock.lock()
            if !decoded.pages.isEmpty { self.pagePreviewDomains = Self.mergedWithDefaults(decoded.pages) }
            if !decoded.inline.isEmpty { self.inlineRules = decoded.inline }
            self.lock.unlock()
            regramSharedDefaults().set(messages, forKey: Self.cacheKey)
            DispatchQueue.main.async { NotificationCenter.default.post(name: RGLinkPreviewRules.didChangeNotification, object: nil) }
        }, completed: { [weak self] in
            self?.lock.lock()
            if self?.refreshDisposable === holder { self?.refreshDisposable = nil }
            self?.lock.unlock()
            holder.dispose()
        }))
    }

    private static func mergedWithDefaults(_ pages: [RegramMetadataPageDomain]) -> [RegramMetadataPageDomain] {
        let named = Set(pages.map { $0.domain.lowercased() })
        return pages + Self.defaultPagePreviewDomains.filter { !named.contains($0.domain.lowercased()) }
    }

    private static func decodeMessages(_ messages: [String]) -> (pages: [RegramMetadataPageDomain], inline: [RegramMetadataInlineRule]) {
        var pages: [RegramMetadataPageDomain] = []
        var inline: [RegramMetadataInlineRule] = []
        let decoder = JSONDecoder()
        for message in messages {
            if pages.isEmpty, message.hasPrefix("#pagepreview"), let data = String(message.dropFirst("#pagepreview".count)).data(using: .utf8), let payload = try? decoder.decode(PagePreviewPayload.self, from: data) {
                pages = payload.domains.filter(Self.isValidPagePreviewDomain)
            } else if inline.isEmpty, message.hasPrefix("#inlinebot"), let data = String(message.dropFirst("#inlinebot".count)).data(using: .utf8), let payload = try? decoder.decode(InlineBotPayload.self, from: data) {
                inline = payload.data.filter(Self.isValidInlineBotRule)
            }
            if !pages.isEmpty && !inline.isEmpty { break }
        }
        return (pages, inline)
    }

    private static func isValidPagePreviewDomain(_ item: RegramMetadataPageDomain) -> Bool {
        guard item.regex != true, !item.domain.isEmpty, item.domain.count <= 253, !item.rules.isEmpty, item.rules.count <= 8,
              let components = URLComponents(string: "https://\(item.domain)"), components.host?.lowercased() == item.domain.lowercased(), components.path.isEmpty else {
            return false
        }
        return item.rules.allSatisfy { rule in
            if RGLinkPreviewRules.retiredInstagramHosts.contains(where: { rule.replace.lowercased().contains($0) }) { return false }
            guard !rule.regex.isEmpty, rule.regex.count <= 512, rule.replace.count <= 512, !rule.replace.contains("\n"), !rule.replace.contains("\r") else {
                return false
            }
            return (try? NSRegularExpression(pattern: rule.regex)) != nil
        }
    }

    private static func isValidInlineBotRule(_ item: RegramMetadataInlineRule) -> Bool {
        guard !item.username.isEmpty, item.username.count <= 64,
              let first = item.username.unicodeScalars.first, CharacterSet.letters.contains(first),
              item.username.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || $0 == "_" }),
              !item.rules.isEmpty, item.rules.count <= 32 else {
            return false
        }
        return item.rules.allSatisfy { pattern in
            guard !pattern.isEmpty, pattern.count <= 512 else { return false }
            return (try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])) != nil
        }
    }

    private static let defaultPagePreviewDomains: [RegramMetadataPageDomain] = [
        .init(domain: "x.com", rules: [.init(regex: "x\\.com", replace: RGLinkPreviewRules.defaultXHost)], regex: false),
        .init(domain: "twitter.com", rules: [.init(regex: "twitter\\.com", replace: RGLinkPreviewRules.defaultXHost)], regex: false),
        .init(domain: "coolapk.com", rules: [.init(regex: "coolapk\\.com", replace: "coolapk1s.com")], regex: false),
        .init(domain: "www.coolapk.com", rules: [.init(regex: "coolapk\\.com", replace: "coolapk1s.com")], regex: false),
        .init(domain: "www.instagram.com", rules: [.init(regex: "www\\.instagram\\.com", replace: RGLinkPreviewRules.defaultInstagramHost)], regex: false),
        .init(domain: "instagram.com", rules: [.init(regex: "instagram\\.com", replace: RGLinkPreviewRules.defaultInstagramHost)], regex: false),
        .init(domain: "vm.tiktok.com", rules: [.init(regex: "vm\\.tiktok\\.com", replace: "vm.vxtiktok.com")], regex: false),
        .init(domain: "www.tiktok.com", rules: [.init(regex: "www\\.tiktok\\.com", replace: "www.vxtiktok.com")], regex: false),
        .init(domain: "www.reddit.com", rules: [.init(regex: "www\\.reddit\\.com", replace: "www.vxreddit.com")], regex: false),
        .init(domain: "reddit.com", rules: [.init(regex: "reddit\\.com", replace: "vxreddit.com")], regex: false),
        .init(domain: "bsky.app", rules: [.init(regex: "bsky\\.app", replace: "fxbsky.app")], regex: false),
        .init(domain: "www.pixiv.net", rules: [.init(regex: "www\\.pixiv\\.net", replace: "www.phixiv.net")], regex: false),
        .init(domain: "www.miyoushe.com", rules: [.init(regex: "www\\.miyoushe\\.com", replace: "www.miyoushe.pp.ua")], regex: false),
        .init(domain: "m.miyoushe.com", rules: [.init(regex: "m\\.miyoushe\\.com", replace: "www.miyoushe.pp.ua"), .init(regex: "(/#)|(\\?.*?/#)", replace: ""), .init(regex: "#/", replace: "/")], regex: false),
        .init(domain: "www.hoyolab.com", rules: [.init(regex: "www\\.hoyolab\\.com", replace: "www.hoyolab.pp.ua")], regex: false),
        .init(domain: "m.moec.top", rules: [.init(regex: "m\\.moec\\.top/notes", replace: "t.me/iv?rhash=06c9960651c612&url=https://m.moec.top/notes")], regex: false),
        .init(domain: "sir.social", rules: [.init(regex: "sir\\.social", replace: "t.me/iv?rhash=f71a01ee06ddcd&url=https://sir.social")], regex: false),
    ]

    private static let defaultInlineBotRules: [RegramMetadataInlineRule] = [
        .init(username: "twitter_loli_bot", rules: ["https?://(?:www\\.)?twitter\\.com/(\\w+/status/\\d+)", "https?://(?:www\\.)?x\\.com/(\\w+/status/\\d+)"]),
        .init(username: "Pixiv_bot", rules: ["https?://www\\.pixiv\\.net(?:/\\w+)?/artworks/\\S+"]),
        .init(username: "Music163bot", rules: ["https?://music\\.163\\.com/song\\?id=(\\d+)"]),
        .init(username: "autoivbot", rules: [
            "https?://www\\.ithome\\.com/\\S+", "https?://(?:.*?\\.)?v2ex\\.com/t/\\S+", "https?://www\\.nodeseek\\.com/\\S+", "https?://linux\\.do/t/topic/\\S+", "(?!\\S+\\.git)https?://github\\.com/[\\w-]+/[\\w.\\-]+(?:\\?\\S+)?$", "https?://(?:www\\.)?instagram\\.com/(p|reel)/([\\w-]+)/?", "https?://bsky\\.app/(profile/\\S+/post/\\S+)", "https?://(www\\.hoyolab|www\\.miyoushe)\\.com((?:/\\w+)?/article/\\d+)", "https?://m\\.(hoyolab|miyoushe)\\.com(/\\w+)?(?:\\?)?.*#(.*)"
        ]),
    ]
}
