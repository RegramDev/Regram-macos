import Foundation

public enum RGKeywordMonitorMatchMode: String, Codable, CaseIterable {
    case contains
    case wholeWord
    case regex
}

public enum RGKeywordMonitorChatScope: String, Codable, CaseIterable {
    case groupsOnly
    case groupsAndChannels
    case allChats
}

public struct RGKeywordMonitorRule: Codable, Equatable, Identifiable {
    public var id: String
    public var name: String?
    public var keyword: String
    public var matchMode: RGKeywordMonitorMatchMode
    public var caseSensitive: Bool
    public var isEnabled: Bool
    public var peerIds: [Int64]
    public var excludedPeerIds: [Int64]

    public static let maximumNameLength = 120
    public static let maximumKeywordLength = 2048

    public init(
        id: String = UUID().uuidString,
        keyword: String,
        matchMode: RGKeywordMonitorMatchMode = .contains,
        caseSensitive: Bool = false,
        isEnabled: Bool = true,
        peerIds: [Int64] = [],
        excludedPeerIds: [Int64] = [],
        name: String? = nil
    ) {
        self.id = id
        self.name = Self.normalizedName(name)
        self.keyword = Self.normalizedKeyword(keyword)
        self.matchMode = matchMode
        self.caseSensitive = caseSensitive
        self.isEnabled = isEnabled
        self.peerIds = Self.uniqueIds(peerIds)
        self.excludedPeerIds = Self.uniqueIds(excludedPeerIds)
    }

    public static func normalizedName(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(maximumNameLength))
    }

    public static func normalizedKeyword(_ value: String) -> String {
        String(value.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maximumKeywordLength))
    }

    private static func uniqueIds(_ ids: [Int64]) -> [Int64] {
        var seen = Set<Int64>()
        return ids.filter { seen.insert($0).inserted }
    }

    public var displayName: String? {
        Self.normalizedName(name)
    }

    public var label: String {
        displayName ?? keyword
    }

    public var appliesToAllChats: Bool {
        peerIds.isEmpty
    }

    public var isValid: Bool {
        guard !keyword.isEmpty else { return false }
        if matchMode == .regex {
            return RGKeywordMonitorMatcher.compiledRegex(for: keyword, caseSensitive: caseSensitive) != nil
        }
        return true
    }

    public func hasSameDefinition(as other: RGKeywordMonitorRule) -> Bool {
        keyword == other.keyword
            && matchMode == other.matchMode
            && caseSensitive == other.caseSensitive
            && Set(peerIds) == Set(other.peerIds)
            && Set(excludedPeerIds) == Set(other.excludedPeerIds)
    }

    public func appliesTo(peerId: Int64?) -> Bool {
        if let peerId, excludedPeerIds.contains(peerId) {
            return false
        }
        if peerIds.isEmpty {
            return true
        }
        guard let peerId else { return false }
        return peerIds.contains(peerId)
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, keyword, matchMode, caseSensitive, isEnabled, peerIds, excludedPeerIds
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        name = Self.normalizedName(try values.decodeIfPresent(String.self, forKey: .name))
        keyword = Self.normalizedKeyword(try values.decode(String.self, forKey: .keyword))
        matchMode = try values.decodeIfPresent(RGKeywordMonitorMatchMode.self, forKey: .matchMode) ?? .contains
        caseSensitive = try values.decodeIfPresent(Bool.self, forKey: .caseSensitive) ?? false
        isEnabled = try values.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        peerIds = Self.uniqueIds(try values.decodeIfPresent([Int64].self, forKey: .peerIds) ?? [])
        excludedPeerIds = Self.uniqueIds(try values.decodeIfPresent([Int64].self, forKey: .excludedPeerIds) ?? [])
    }
}

public struct RGKeywordMonitorMatch: Equatable {
    public let rule: RGKeywordMonitorRule
    public let matchedText: String
    public let utf16Range: NSRange

    public init(rule: RGKeywordMonitorRule, matchedText: String, utf16Range: NSRange) {
        self.rule = rule
        self.matchedText = matchedText
        self.utf16Range = utf16Range
    }
}

public struct RGKeywordMonitorConfig: Equatable {
    public var enabled: Bool
    public var rules: [RGKeywordMonitorRule]
    public var chatScope: RGKeywordMonitorChatScope
    public var ignoreOwnMessages: Bool
    public var ignoreMutedChats: Bool
    public var ignoreActiveChat: Bool
    public var systemNotification: Bool
    public var inAppBanner: Bool
    public var sound: Bool
    public var excludedPeerIds: Set<Int64>

    public init(
        enabled: Bool = false,
        rules: [RGKeywordMonitorRule] = [],
        chatScope: RGKeywordMonitorChatScope = .groupsOnly,
        ignoreOwnMessages: Bool = true,
        ignoreMutedChats: Bool = false,
        ignoreActiveChat: Bool = true,
        systemNotification: Bool = true,
        inAppBanner: Bool = true,
        sound: Bool = true,
        excludedPeerIds: Set<Int64> = []
    ) {
        self.enabled = enabled
        self.rules = rules
        self.chatScope = chatScope
        self.ignoreOwnMessages = ignoreOwnMessages
        self.ignoreMutedChats = ignoreMutedChats
        self.ignoreActiveChat = ignoreActiveChat
        self.systemNotification = systemNotification
        self.inAppBanner = inAppBanner
        self.sound = sound
        self.excludedPeerIds = excludedPeerIds
    }

    public init(settings: RegramAccountSettings) {
        let values = settings.values
        let boolValue: (String, Bool) -> Bool = { key, fallback in
            if case let .bool(stored)? = values[key] { return stored }
            if let definition = RegramSetting.byKey[key] { return definition.defaultValue.bool }
            return fallback
        }
        let stringValue: (String, String) -> String = { key, fallback in
            if case let .string(stored)? = values[key] { return stored }
            if let definition = RegramSetting.byKey[key] { return definition.defaultValue.string }
            return fallback
        }
        let stringsValue: (String) -> [String] = { key in
            if case let .strings(stored)? = values[key] { return stored }
            return []
        }

        enabled = boolValue(RGKeywordMonitorSettings.enabledKey, false)
        rules = RGKeywordMonitorMatcher.decode(stringValue(RGKeywordMonitorSettings.rulesKey, "[]"))
        chatScope = RGKeywordMonitorChatScope(rawValue: stringValue(RGKeywordMonitorSettings.chatScopeKey, RGKeywordMonitorChatScope.groupsOnly.rawValue)) ?? .groupsOnly
        ignoreOwnMessages = boolValue(RGKeywordMonitorSettings.ignoreOwnKey, true)
        ignoreMutedChats = boolValue(RGKeywordMonitorSettings.ignoreMutedKey, false)
        ignoreActiveChat = boolValue(RGKeywordMonitorSettings.ignoreActiveChatKey, true)
        systemNotification = boolValue(RGKeywordMonitorSettings.systemNotificationKey, true)
        inAppBanner = boolValue(RGKeywordMonitorSettings.inAppBannerKey, true)
        sound = boolValue(RGKeywordMonitorSettings.soundKey, true)
        excludedPeerIds = Set(stringsValue(RGKeywordMonitorSettings.excludedPeerIdsKey).compactMap(Int64.init))
    }

    public var activeRules: [RGKeywordMonitorRule] {
        rules.filter { $0.isEnabled && $0.isValid }
    }

    public var isMonitoringActive: Bool {
        enabled && !activeRules.isEmpty
    }

    public var targetedPeerIds: Set<Int64> {
        var result = Set<Int64>()
        for rule in activeRules {
            result.formUnion(rule.peerIds)
        }
        return result
    }
}

public enum RGKeywordMonitorSettings {
    public static let enabledKey = "keywordMonitorEnabled"
    public static let rulesKey = "keywordMonitorRules"
    public static let chatScopeKey = "keywordMonitorChatScope"
    public static let ignoreOwnKey = "keywordMonitorIgnoreOwn"
    public static let ignoreMutedKey = "keywordMonitorIgnoreMuted"
    public static let ignoreActiveChatKey = "keywordMonitorIgnoreActiveChat"
    public static let systemNotificationKey = "keywordMonitorSystemNotification"
    public static let inAppBannerKey = "keywordMonitorInAppBanner"
    public static let soundKey = "keywordMonitorSound"
    public static let excludedPeerIdsKey = "keywordMonitorExcludedPeerIds"

    public static let allKeys: Set<String> = [
        enabledKey,
        rulesKey,
        chatScopeKey,
        ignoreOwnKey,
        ignoreMutedKey,
        ignoreActiveChatKey,
        systemNotificationKey,
        inAppBannerKey,
        soundKey,
        excludedPeerIdsKey
    ]

    public static let orderedKeys: [String] = [
        enabledKey,
        rulesKey,
        chatScopeKey,
        ignoreOwnKey,
        ignoreMutedKey,
        ignoreActiveChatKey,
        systemNotificationKey,
        inAppBannerKey,
        soundKey,
        excludedPeerIdsKey
    ]

    public static let definitions: [RegramSetting] = [
        .init(enabledKey, .tools, .bool(false)),
        .init(rulesKey, .tools, .string("[]")),
        .init(chatScopeKey, .tools, .string(RGKeywordMonitorChatScope.groupsOnly.rawValue), choices: RGKeywordMonitorChatScope.allCases.map { .string($0.rawValue) }),
        .init(ignoreOwnKey, .tools, .bool(true)),
        .init(ignoreMutedKey, .tools, .bool(false)),
        .init(ignoreActiveChatKey, .tools, .bool(true)),
        .init(systemNotificationKey, .tools, .bool(true)),
        .init(inAppBannerKey, .tools, .bool(true)),
        .init(soundKey, .tools, .bool(true)),
        .init(excludedPeerIdsKey, .tools, .strings([]))
    ]
}

public extension RegramAccountSettings {
    var keywordMonitorRules: [RGKeywordMonitorRule] {
        get { RGKeywordMonitorMatcher.decode(self[RGKeywordMonitorSettings.rulesKey].string) }
        set { self[RGKeywordMonitorSettings.rulesKey] = .string(RGKeywordMonitorMatcher.encode(newValue)) }
    }

    var keywordMonitorConfig: RGKeywordMonitorConfig {
        RGKeywordMonitorConfig(settings: self)
    }
}

public final class RGKeywordMonitorMatcher {
    public enum MatchResult: Equatable {
        case matched(String, NSRange)
        case notMatched
        case disabled
        case invalidRegex
        case timedOut
    }

    private struct RegexCacheKey: Hashable {
        let pattern: String
        let caseSensitive: Bool
    }

    public static let regexTimeBudget: TimeInterval = 0.005
    private static let maximumRegexCacheEntries = 1024
    private static let regexCacheLock = NSLock()
    private static var regexCache: [RegexCacheKey: NSRegularExpression?] = [:]
    private static var regexCacheOrder: [RegexCacheKey] = []

    public static func compiledRegex(for pattern: String, caseSensitive: Bool) -> NSRegularExpression? {
        let key = RegexCacheKey(pattern: pattern, caseSensitive: caseSensitive)
        regexCacheLock.lock()
        defer { regexCacheLock.unlock() }
        if let cached = regexCache[key] {
            return cached
        }
        let options: NSRegularExpression.Options = caseSensitive ? [] : [.caseInsensitive]
        let compiled = try? NSRegularExpression(pattern: pattern, options: options)
        if regexCacheOrder.count >= maximumRegexCacheEntries {
            regexCache.removeValue(forKey: regexCacheOrder.removeFirst())
        }
        regexCacheOrder.append(key)
        regexCache[key] = compiled
        return compiled
    }

    public static func matchResult(rule: RGKeywordMonitorRule, text: String) -> MatchResult {
        guard rule.isEnabled else { return .disabled }
        guard !rule.keyword.isEmpty, !text.isEmpty else { return .notMatched }
        let nsText = text as NSString
        switch rule.matchMode {
        case .regex:
            guard let regex = compiledRegex(for: rule.keyword, caseSensitive: rule.caseSensitive) else {
                return .invalidRegex
            }
            let deadline = ProcessInfo.processInfo.systemUptime + regexTimeBudget
            var outcome: MatchResult = .notMatched
            regex.enumerateMatches(in: text, options: [.reportProgress, .reportCompletion], range: NSRange(location: 0, length: nsText.length)) { match, flags, stop in
                if let match {
                    let range = match.range
                    let matchedText = range.location != NSNotFound && range.location + range.length <= nsText.length
                        ? nsText.substring(with: range)
                        : rule.keyword
                    outcome = .matched(matchedText, range)
                    stop.pointee = true
                } else if flags.contains(.internalError) || (flags.contains(.progress) && ProcessInfo.processInfo.systemUptime >= deadline) {
                    outcome = .timedOut
                    stop.pointee = true
                }
            }
            return outcome

        case .contains:
            let options: String.CompareOptions = rule.caseSensitive ? [] : [.caseInsensitive]
            guard let found = text.range(of: rule.keyword, options: options) else {
                return .notMatched
            }
            let nsRange = NSRange(found, in: text)
            return .matched(String(text[found]), nsRange)

        case .wholeWord:
            let options: String.CompareOptions = rule.caseSensitive ? [] : [.caseInsensitive]
            var cursor = text.startIndex
            while cursor < text.endIndex,
                  let found = text.range(of: rule.keyword, options: options, range: cursor..<text.endIndex) {
                if isWordBoundary(in: text, range: found) {
                    return .matched(String(text[found]), NSRange(found, in: text))
                }
                if found.lowerBound < text.endIndex {
                    cursor = text.index(after: found.lowerBound)
                } else {
                    break
                }
            }
            return .notMatched
        }
    }

    public static func matchAll(text: String, peerId: Int64, config: RGKeywordMonitorConfig) -> [RGKeywordMonitorMatch] {
        guard config.enabled, !text.isEmpty, !config.excludedPeerIds.contains(peerId) else {
            return []
        }
        return matchAll(text: text, peerId: peerId, rules: config.rules)
    }

    public static func matchAll(text: String, peerId: Int64?, rules: [RGKeywordMonitorRule]) -> [RGKeywordMonitorMatch] {
        guard !text.isEmpty, !rules.isEmpty else { return [] }
        var matches: [RGKeywordMonitorMatch] = []
        var timeoutCount = 0
        for rule in rules where rule.isEnabled && rule.appliesTo(peerId: peerId) {
            if rule.matchMode == .regex && timeoutCount >= 4 {
                continue
            }
            switch matchResult(rule: rule, text: text) {
            case let .matched(matchedText, range):
                matches.append(RGKeywordMonitorMatch(rule: rule, matchedText: matchedText, utf16Range: range))
            case .timedOut:
                timeoutCount += 1
            case .notMatched, .disabled, .invalidRegex:
                break
            }
        }
        return matches
    }

    public static func snippet(for text: String, matchRange: NSRange, maxLength: Int = 180) -> String {
        let trimmed = singleLine(text)
        guard !trimmed.isEmpty else { return "" }
        guard trimmed.count > maxLength, maxLength >= 24 else { return trimmed }

        let nsOriginal = text as NSString
        let matchedSubstring: String
        if matchRange.location != NSNotFound && matchRange.length > 0 && matchRange.location + matchRange.length <= nsOriginal.length {
            matchedSubstring = singleLine(nsOriginal.substring(with: matchRange))
        } else {
            matchedSubstring = ""
        }

        guard !matchedSubstring.isEmpty, let matchInTrimmed = trimmed.range(of: matchedSubstring, options: [.caseInsensitive]) else {
            return String(trimmed.prefix(maxLength - 1)).trimmingCharacters(in: .whitespaces) + "…"
        }

        let matchOffset = trimmed.distance(from: trimmed.startIndex, to: matchInTrimmed.lowerBound)
        let matchLength = trimmed.distance(from: matchInTrimmed.lowerBound, to: matchInTrimmed.upperBound)
        let contextBefore = max(16, (maxLength - matchLength) / 3)
        let windowStart = max(0, min(matchOffset - contextBefore, trimmed.count - maxLength))
        let windowEnd = min(trimmed.count, windowStart + maxLength)
        let startIndex = trimmed.index(trimmed.startIndex, offsetBy: windowStart)
        let endIndex = trimmed.index(trimmed.startIndex, offsetBy: windowEnd)
        var slice = String(trimmed[startIndex..<endIndex]).trimmingCharacters(in: .whitespaces)
        if windowStart > 0 {
            slice = "…" + slice
        }
        if windowEnd < trimmed.count {
            slice += "…"
        }
        return slice
    }

    public static func singleLine(_ text: String) -> String {
        let parts = text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        return parts.joined(separator: " ")
    }

    public static func encode(_ rules: [RGKeywordMonitorRule]) -> String {
        guard let data = try? JSONEncoder().encode(rules), let string = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return string
    }

    public static func decode(_ string: String) -> [RGKeywordMonitorRule] {
        guard let data = string.data(using: .utf8),
              let rules = try? JSONDecoder().decode([RGKeywordMonitorRule].self, from: data) else {
            return []
        }
        return rules
    }

    private static func isWordBoundary(in text: String, range: Range<String.Index>) -> Bool {
        let matched = text[range]
        guard let firstScalar = matched.unicodeScalars.first,
              let lastScalar = matched.unicodeScalars.last else {
            return false
        }
        if isNonCJKWordScalar(firstScalar), range.lowerBound > text.startIndex {
            let beforeIndex = text.unicodeScalars.index(before: range.lowerBound)
            if isNonCJKWordScalar(text.unicodeScalars[beforeIndex]) {
                return false
            }
        }
        if isNonCJKWordScalar(lastScalar), range.upperBound < text.endIndex {
            if isNonCJKWordScalar(text.unicodeScalars[range.upperBound]) {
                return false
            }
        }
        return true
    }

    private static func isNonCJKWordScalar(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.value == 95 { return true }
        if isCJKScalar(scalar) { return false }
        return CharacterSet.alphanumerics.contains(scalar)
    }

    private static func isCJKScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3040...0x30FF,
             0x31F0...0x31FF,
             0x3400...0x4DBF,
             0x4E00...0x9FFF,
             0xAC00...0xD7AF,
             0xF900...0xFAFF,
             0x20000...0x2FA1F:
            return true
        default:
            return false
        }
    }
}
