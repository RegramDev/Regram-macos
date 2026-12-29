import XCTest
@testable import RezaCore

final class RegramKeywordMonitorTests: XCTestCase {
    func testContainsMatchingHandlesCaseSensitivityAndCJK() {
        let insensitive = RGKeywordMonitorRule(keyword: "airdrop", matchMode: .contains, caseSensitive: false)
        let sensitive = RGKeywordMonitorRule(keyword: "AirDrop", matchMode: .contains, caseSensitive: true)
        let chinese = RGKeywordMonitorRule(keyword: "优惠券", matchMode: .contains, caseSensitive: false)

        if case let .matched(text, _) = RGKeywordMonitorMatcher.matchResult(rule: insensitive, text: "New AIRDROP live now") {
            XCTAssertEqual(text, "AIRDROP")
        } else {
            XCTFail("Expected case-insensitive substring match")
        }

        XCTAssertEqual(RGKeywordMonitorMatcher.matchResult(rule: sensitive, text: "new airdrop live"), .notMatched)
        if case let .matched(text, _) = RGKeywordMonitorMatcher.matchResult(rule: sensitive, text: "Official AirDrop") {
            XCTAssertEqual(text, "AirDrop")
        } else {
            XCTFail("Expected case-sensitive substring match")
        }

        if case let .matched(text, _) = RGKeywordMonitorMatcher.matchResult(rule: chinese, text: "群里发优惠券啦") {
            XCTAssertEqual(text, "优惠券")
        } else {
            XCTFail("Expected CJK substring match")
        }
    }

    func testWholeWordMatchingRespectsLatinWordBoundariesAndMixedCJK() {
        let latin = RGKeywordMonitorRule(keyword: "ai", matchMode: .wholeWord, caseSensitive: false)
        XCTAssertEqual(RGKeywordMonitorMatcher.matchResult(rule: latin, text: "Please wait for my email"), .notMatched)
        XCTAssertEqual(RGKeywordMonitorMatcher.matchResult(rule: latin, text: "ai_model"), .notMatched)

        if case let .matched(text, _) = RGKeywordMonitorMatcher.matchResult(rule: latin, text: "Check out [AI] release!") {
            XCTAssertEqual(text, "AI")
        } else {
            XCTFail("Expected whole-word match inside brackets")
        }

        if case let .matched(text, _) = RGKeywordMonitorMatcher.matchResult(rule: latin, text: "今天AI新闻很多") {
            XCTAssertEqual(text, "AI")
        } else {
            XCTFail("Expected whole-word match next to CJK characters")
        }

        let version = RGKeywordMonitorRule(keyword: "v2", matchMode: .wholeWord, caseSensitive: false)
        XCTAssertEqual(RGKeywordMonitorMatcher.matchResult(rule: version, text: "v2ray config"), .notMatched)
        XCTAssertEqual(RGKeywordMonitorMatcher.matchResult(rule: version, text: "dev2 build"), .notMatched)
        if case let .matched(text, _) = RGKeywordMonitorMatcher.matchResult(rule: version, text: "新版v2上线了") {
            XCTAssertEqual(text, "v2")
        } else {
            XCTFail("Expected mixed CJK + alphanumeric whole-word match")
        }

        let cjk = RGKeywordMonitorRule(keyword: "空投", matchMode: .wholeWord, caseSensitive: false)
        if case let .matched(text, _) = RGKeywordMonitorMatcher.matchResult(rule: cjk, text: "今晚有空投活动") {
            XCTAssertEqual(text, "空投")
        } else {
            XCTFail("Expected CJK whole-word match")
        }
    }

    func testRegexMatchingValidationDisabledAndReDoSGuard() {
        let valid = RGKeywordMonitorRule(keyword: "promo\\s+#\\d+", matchMode: .regex, caseSensitive: false)
        XCTAssertTrue(valid.isValid)
        if case let .matched(text, _) = RGKeywordMonitorMatcher.matchResult(rule: valid, text: "Code PROMO #42 active") {
            XCTAssertEqual(text, "PROMO #42")
        } else {
            XCTFail("Expected regex match")
        }

        let invalid = RGKeywordMonitorRule(keyword: "[unclosed", matchMode: .regex)
        XCTAssertFalse(invalid.isValid)
        XCTAssertEqual(RGKeywordMonitorMatcher.matchResult(rule: invalid, text: "anything"), .invalidRegex)

        let disabled = RGKeywordMonitorRule(keyword: "alert", isEnabled: false)
        XCTAssertEqual(RGKeywordMonitorMatcher.matchResult(rule: disabled, text: "alert"), .disabled)

        let evil = RGKeywordMonitorRule(keyword: "(a+)+$", matchMode: .regex)
        let catastrophicInput = String(repeating: "a", count: 40) + "!"
        let outcome = RGKeywordMonitorMatcher.matchResult(rule: evil, text: catastrophicInput)
        XCTAssertTrue(outcome == .timedOut || outcome == .notMatched)
    }

    func testRuleScopePeerInclusionAndExclusions() {
        let groupA: Int64 = 1001
        let groupB: Int64 = 1002
        let groupC: Int64 = 1003

        let scopedRule = RGKeywordMonitorRule(keyword: "sale", peerIds: [groupA, groupB], excludedPeerIds: [groupB])
        let globalRule = RGKeywordMonitorRule(keyword: "urgent")

        let config = RGKeywordMonitorConfig(
            enabled: true,
            rules: [scopedRule, globalRule],
            excludedPeerIds: [groupC]
        )

        XCTAssertEqual(RGKeywordMonitorMatcher.matchAll(text: "urgent sale", peerId: groupA, config: config).map(\.rule.id), [scopedRule.id, globalRule.id])
        XCTAssertEqual(RGKeywordMonitorMatcher.matchAll(text: "urgent sale", peerId: groupB, config: config).map(\.rule.id), [globalRule.id])
        XCTAssertTrue(RGKeywordMonitorMatcher.matchAll(text: "urgent sale", peerId: groupC, config: config).isEmpty)

        var disabledConfig = config
        disabledConfig.enabled = false
        XCTAssertTrue(RGKeywordMonitorMatcher.matchAll(text: "urgent sale", peerId: groupA, config: disabledConfig).isEmpty)
    }

    func testSnippetCentersAroundMatchedKeywordAndNormalizesNewlines() {
        let prefix = String(repeating: "alpha ", count: 40)
        let suffix = String(repeating: "omega ", count: 40)
        let text = prefix + "\n\nTARGET_WORD\n" + suffix
        let range = (text as NSString).range(of: "TARGET_WORD")
        let snippet = RGKeywordMonitorMatcher.snippet(for: text, matchRange: range, maxLength: 80)

        XCTAssertTrue(snippet.contains("TARGET_WORD"))
        XCTAssertFalse(snippet.contains("\n"))
        XCTAssertTrue(snippet.hasPrefix("…"))
        XCTAssertTrue(snippet.hasSuffix("…"))
        XCTAssertLessThanOrEqual(snippet.count, 84)
    }

    func testRuleEncodingDecodingAndDefinitionEquality() {
        let rule = RGKeywordMonitorRule(
            keyword: "  btc  ",
            matchMode: .wholeWord,
            caseSensitive: true,
            isEnabled: true,
            peerIds: [10, 20, 10],
            excludedPeerIds: [30, 30],
            name: "  Crypto Alert  "
        )
        XCTAssertEqual(rule.keyword, "btc")
        XCTAssertEqual(rule.displayName, "Crypto Alert")
        XCTAssertEqual(rule.peerIds, [10, 20])
        XCTAssertEqual(rule.excludedPeerIds, [30])

        let decoded = RGKeywordMonitorMatcher.decode(RGKeywordMonitorMatcher.encode([rule]))
        XCTAssertEqual(decoded, [rule])

        let sameDefinition = RGKeywordMonitorRule(
            keyword: "btc",
            matchMode: .wholeWord,
            caseSensitive: true,
            isEnabled: false,
            peerIds: [20, 10],
            excludedPeerIds: [30],
            name: "Different Label"
        )
        XCTAssertTrue(rule.hasSameDefinition(as: sameDefinition))
    }

    func testHistoryPersistenceDeduplicationEvictionAndAccountIsolation() throws {
        let suite = "RegramKeywordMonitorHistoryTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = RGKeywordMonitorHistory(defaults: defaults)
        let id1 = RGBookmarkMessageId(peerId: 500, namespace: 0, id: 1)
        let record1 = RGKeywordMonitorRecord(
            messageId: id1,
            threadId: 9,
            chatTitle: "Deals Group",
            senderName: "Alice",
            senderId: 42,
            matchedKeywords: ["Coupon", "coupon", "Flash"],
            matchedText: "Coupon",
            snippet: "Flash Coupon inside",
            messageTimestamp: 1000,
            matchedAt: 1000
        )

        XCTAssertTrue(store.append(accountId: 1, record: record1))
        XCTAssertFalse(store.append(accountId: 1, record: record1))
        XCTAssertEqual(store.records(accountId: 1).first?.matchedKeywords, ["Coupon", "Flash"])
        XCTAssertEqual(store.unreadCount(accountId: 1), 1)
        XCTAssertTrue(store.records(accountId: 2).isEmpty)

        store.markRead(accountId: 1, recordId: record1.id)
        XCTAssertEqual(store.unreadCount(accountId: 1), 0)

        for index in 2...215 {
            let record = RGKeywordMonitorRecord(
                messageId: RGBookmarkMessageId(peerId: 500, namespace: 0, id: Int32(index)),
                threadId: nil,
                chatTitle: "Deals Group",
                senderName: "Bob",
                senderId: 43,
                matchedKeywords: ["k\(index % 5)"],
                matchedText: "k",
                snippet: "msg \(index)",
                messageTimestamp: Int32(1000 + index),
                matchedAt: TimeInterval(1000 + index)
            )
            XCTAssertTrue(store.append(accountId: 1, record: record))
        }

        let reloaded = RGKeywordMonitorHistory(defaults: defaults)
        XCTAssertEqual(reloaded.records(accountId: 1).count, RGKeywordMonitorHistory.maximumRecordsPerAccount)
        XCTAssertEqual(reloaded.records(accountId: 1).first?.messageId.id, 215)
        XCTAssertFalse(reloaded.contains(accountId: 1, messageId: id1))

        reloaded.markAllRead(accountId: 1)
        XCTAssertEqual(reloaded.unreadCount(accountId: 1), 0)

        reloaded.clear(accountId: 1)
        XCTAssertTrue(reloaded.records(accountId: 1).isEmpty)
    }

    func testRoutesAndCatalogEntriesExistForKeywordMonitor() throws {
        XCTAssertEqual(RegramSettingsRoute(page: "keywordMonitor")?.destination, "keywordMonitor")
        XCTAssertEqual(RegramSettingsRoute(page: "keywordMonitor", item: "enabled")?.destination, "keywordMonitor/enabled")
        XCTAssertEqual(RegramSettingsRoute(page: "keywordMonitorHistory")?.destination, "keywordMonitorHistory")
        XCTAssertEqual(RegramSettingsRoute(page: "pro.tools", item: "keywordMonitor")?.destination, "pro.tools/keywordMonitor")

        let entries = RegramSettingsCatalog.entries
        XCTAssertTrue(entries.contains { $0.destination == "pro.tools/keywordMonitor" })
        XCTAssertTrue(entries.contains { $0.destination == "keywordMonitor/enabled" })
        XCTAssertTrue(entries.contains { $0.destination == "keywordMonitor/history" })
        XCTAssertTrue(RegramSettingsCatalog.results(query: "关键词 监控", language: "zh-Hans").contains { $0.destination == "pro.tools/keywordMonitor" })
        XCTAssertTrue(RegramSettingsCatalog.results(query: "keyword monitor", language: "en").contains { $0.destination == "pro.tools/keywordMonitor" })
    }

    func testPreferencesAndBackupPortabilityForKeywordMonitorSettings() throws {
        var settings = RegramAccountSettings()
        settings[RGKeywordMonitorSettings.enabledKey] = .bool(true)
        settings[RGKeywordMonitorSettings.chatScopeKey] = .string(RGKeywordMonitorChatScope.groupsAndChannels.rawValue)
        settings[RGKeywordMonitorSettings.ignoreMutedKey] = .bool(true)
        settings[RGKeywordMonitorSettings.excludedPeerIdsKey] = .strings(["1001", "1002"])
        let rule = RGKeywordMonitorRule(keyword: "discount", matchMode: .wholeWord, caseSensitive: false, peerIds: [555], name: "Deals")
        settings.keywordMonitorRules = [rule]

        XCTAssertEqual(settings.keywordMonitorConfig.enabled, true)
        XCTAssertEqual(settings.keywordMonitorConfig.chatScope, .groupsAndChannels)
        XCTAssertEqual(settings.keywordMonitorConfig.ignoreMutedChats, true)
        XCTAssertEqual(settings.keywordMonitorConfig.excludedPeerIds, [1001, 1002])
        XCTAssertEqual(settings.keywordMonitorConfig.rules, [rule])

        let backup = RegramSettingsBackup(settings: settings, categories: [.messages])
        let decoded = try RegramSettingsBackup.decode(backup.encoded())
        let restored = decoded.applying(to: RegramAccountSettings())

        XCTAssertEqual(restored.keywordMonitorConfig, settings.keywordMonitorConfig)

        let invalidRules = Data("{\"version\":1,\"createdAt\":\"2026-10-25T00:00:00Z\",\"values\":{\"keywordMonitorRules\":\"not-json\"}}".utf8)
        XCTAssertThrowsError(try RegramSettingsBackup.decode(invalidRules))

        let invalidScope = Data("{\"version\":1,\"createdAt\":\"2026-10-25T00:00:00Z\",\"values\":{\"keywordMonitorChatScope\":\"unknown\"}}".utf8)
        XCTAssertThrowsError(try RegramSettingsBackup.decode(invalidScope))
    }
}
