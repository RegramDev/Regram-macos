import XCTest
@testable import RezaCore

final class RezaCoreTests: XCTestCase {
    func testNotificationFeaturesAreExcludedFromSettingsAndBackups() throws {
        XCTAssertFalse(RegramSettingsScope.includesNotifications)
        XCTAssertFalse(RegramBackupCategory.available.contains(.notifications))
        XCTAssertNil(RegramSettingsRoute(page: "notifications"))
        let data = Data("{\"version\":1,\"createdAt\":\"2026-10-25T00:00:00Z\",\"values\":{\"filterNotifications\":true,\"pinnedMessageNotifications\":\"disabled\"}}".utf8)
        let backup = try RegramSettingsBackup.decode(data)
        XCTAssertEqual(backup.skippedKeys, ["filterNotifications", "pinnedMessageNotifications"])
        XCTAssertTrue(backup.applying(to: RegramAccountSettings()).values.isEmpty)
    }

    func testQuickTranslationCancellationKeepsAccountsAndNewRequestsIsolated() throws {
        let tasks = RegramQuickTranslationTasks()
        let id = RGBookmarkMessageId(peerId: 20, namespace: 0, id: 1)
        let first = try XCTUnwrap(tasks.begin(accountId: 1, messageId: id, language: "en"))
        XCTAssertNil(tasks.begin(accountId: 1, messageId: id, language: "fr"))
        XCTAssertNotNil(tasks.begin(accountId: 2, messageId: id, language: "fr"))
        XCTAssertTrue(tasks.finish(accountId: 1, messageId: id, token: first))
        let replacement = try XCTUnwrap(tasks.begin(accountId: 1, messageId: id, language: "de"))
        XCTAssertFalse(tasks.finish(accountId: 1, messageId: id, token: first))
        XCTAssertEqual(tasks.task(accountId: 1, messageId: id)?.token, replacement)
        XCTAssertEqual(tasks.task(accountId: 2, messageId: id)?.language, "fr")
        for number in 2...3 { XCTAssertNotNil(tasks.begin(accountId: 1, messageId: RGBookmarkMessageId(peerId: 20, namespace: 0, id: Int32(number)), language: "en")) }
        XCTAssertNil(tasks.begin(accountId: 1, messageId: RGBookmarkMessageId(peerId: 20, namespace: 0, id: 4), language: "en"))
    }

    func testMenuOrderPreservesPermissionsAndConditionalActions() {
        var settings = RegramAccountSettings()
        settings["contextMenuOrder"] = .strings(["copy", "removed-action", "copy", "reply"])
        settings["contextMenuDisabledItems"] = .strings(["delete", "sendMoney"])
        let menu = RegramContextMenuConfiguration(settings: settings)
        XCTAssertEqual(Array(menu.order.prefix(2)), [.copy, .reply])
        XCTAssertEqual(Set(menu.order), Set(RGContextMenuItemId.allCases))
        XCTAssertEqual(menu.orderedItems([(.reply, "reply"), (.delete, "delete"), (.copy, "selected text"), (.copy, "message text")]), ["selected text", "message text", "reply"])
        XCTAssertFalse(menu.orderedItems([(.copy, "copy")]).contains("reply"))
        XCTAssertTrue(menu.isEnabled(.sendMoney))
        let reordered = menu.reorderingVisible([.reply, .copy])
        XCTAssertEqual(Array(reordered.prefix(2)), [.reply, .copy])
        XCTAssertEqual(Array(reordered.dropFirst(2)), Array(menu.order.dropFirst(2)))
    }

    func testSettingsLinksOnlyNavigateToKnownDestinations() throws {
        let route = try XCTUnwrap(RegramSettingsRoute(page: "privacy", item: "antiRevoke"))
        XCTAssertEqual(RegramSettingsRoute(url: route.url), route)
        for link in ["reza://settings?page=privacy&item=antiRevoke", "regram://settings?page=privacy&item=antiRevoke", "tg://reza/settings?page=privacy&item=antiRevoke"] {
            XCTAssertEqual(RegramSettingsRoute(url: try XCTUnwrap(URL(string: link))), route)
        }
        for link in ["regram://settings?page=privacy&clear=true", "regram://settings?page=privacy&page=tools", "regram://settings?page=privacy&item=panguSpacing", "https://settings?page=privacy", "regram://settings?page=unknown"] {
            XCTAssertNil(RegramSettingsRoute(url: try XCTUnwrap(URL(string: link))))
        }
    }

    func testExternalRezaAndRegramURLsNormalizeToTelegramLinks() {
        XCTAssertEqual(RegramSettingsRoute.normalizedExternalURL("reza://resolve?domain=durov"), "tg://resolve?domain=durov")
        XCTAssertEqual(RegramSettingsRoute.normalizedExternalURL("REGRAM://join?invite=AbC-123"), "tg://join?invite=AbC-123")
        XCTAssertEqual(RegramSettingsRoute.normalizedExternalURL("rg://privatepost?channel=12345&post=9"), "tg://privatepost?channel=12345&post=9")
        XCTAssertEqual(RegramSettingsRoute.normalizedExternalURL("reza://resolve?domain=test&text=你好"), "tg://resolve?domain=test&text=你好")
        XCTAssertEqual(RegramSettingsRoute.normalizedExternalURL("reza://settings?page=privacy&item=antiRevoke"), "reza://settings?page=privacy&item=antiRevoke")
        XCTAssertEqual(RegramSettingsRoute.normalizedExternalURL("regram://rg/settings?page=pro.home"), "regram://rg/settings?page=pro.home")
        XCTAssertNil(RegramSettingsRoute.normalizedExternalURL("reza://settings?page=unknown"))
        XCTAssertNil(RegramSettingsRoute.normalizedExternalURL("regram://rg/settings?page=unknown"))
        XCTAssertNil(RegramSettingsRoute.normalizedExternalURL("reza://"))
        XCTAssertEqual(RegramSettingsRoute.normalizedExternalURL("tg://resolve?domain=durov"), "tg://resolve?domain=durov")
        XCTAssertEqual(RegramSettingsRoute.normalizedExternalURL("https://t.me/durov"), "https://t.me/durov")
    }

    func testRetiredTranslationBackendsAndPreviewHostsMigrate() throws {
        for backend in ["googleCN", "microsoft", "gtranslate"] {
            let stored = RegramAccountSettings(values: ["translationBackend": .string(backend), "linkPreviewInstagramHost": .string("ddinstagram.com")])
            XCTAssertEqual(stored["translationBackend"].string, "google")
            XCTAssertEqual(stored["linkPreviewInstagramHost"].string, RGLinkPreviewRules.defaultInstagramHost)
            let data = Data("{\"version\":1,\"createdAt\":\"2026-11-22T00:00:00Z\",\"values\":{\"translationBackend\":\"\(backend)\",\"linkPreviewInstagramHost\":\"ddinstagram.com\"}}".utf8)
            let settings = try RegramSettingsBackup.decode(data).applying(to: RegramAccountSettings())
            XCTAssertEqual(settings.values["translationBackend"], .string("google"))
            XCTAssertEqual(settings.values["linkPreviewInstagramHost"], .string(RGLinkPreviewRules.defaultInstagramHost))
        }
    }

    func testBackupMigratesRemovedModesAndExcludesNonportablePremium() throws {
        let data = Data("{\"version\":1,\"createdAt\":\"2026-10-25T00:00:00Z\",\"values\":{\"translationBackend\":\"gtranslate\",\"downloadSpeedBoost\":\"maximum\",\"chatListLines\":\"3\",\"mediaLoadingExperiment\":true,\"localPremium\":true}}".utf8)
        let backup = try RegramSettingsBackup.decode(data)
        let settings = backup.applying(to: RegramAccountSettings())
        XCTAssertEqual(settings["translationBackend"].string, "google")
        XCTAssertEqual(settings["downloadSpeedBoost"].string, "medium")
        XCTAssertEqual(settings["chatListLines"].string, "2")
        XCTAssertFalse(settings["localPremium"].bool)
        XCTAssertNil(backup.values["localPremium"])
        XCTAssertFalse(settings["mediaLoadingExperiment"].bool)
        XCTAssertNil(backup.values["mediaLoadingExperiment"])
        XCTAssertTrue(backup.skippedKeys.isEmpty)
        let invalid = Data("{\"version\":1,\"createdAt\":\"2026-10-25T00:00:00Z\",\"values\":{\"messageFilterRules\":\"invalid\"}}".utf8)
        XCTAssertThrowsError(try RegramSettingsBackup.decode(invalid))
    }

    func testChatPreferencesShareCloudIdentifiersAndKeepSecretChatsSeparate() throws {
        let peer: Int64 = 9007199254740993
        let secretPeer: Int64 = (3 << 32) | 102
        let values = [
            RGChatPreferences.key(accountId: 1, peerId: peer): RGChatPreferences(formatting: "bold", panguSpacing: true),
            RGChatPreferences.key(accountId: 1, peerId: secretPeer): RGChatPreferences(formatting: "italic", panguSpacing: false)
        ]
        var settings = RegramAccountSettings()
        settings["chatPreferences"] = .string(String(decoding: try JSONEncoder().encode(values), as: UTF8.self))
        XCTAssertEqual(settings.chatPreferences(accountId: 1, peerId: peer).formatting, "bold")
        XCTAssertEqual(settings.chatPreferences(accountId: 2, peerId: peer).formatting, "bold")
        XCTAssertEqual(settings.chatPreferences(accountId: 1, peerId: secretPeer).formatting, "italic")
        XCTAssertNil(settings.chatPreferences(accountId: 2, peerId: secretPeer).formatting)
    }

    func testTransferPolicyPreservesSmallFilesAndAdaptiveScheduling() {
        XCTAssertEqual(RegramTransferPolicy.downloadPartSize(defaultValue: 131072, fileSize: 1024, enabled: true, adaptive: false), 131072)
        XCTAssertEqual(RegramTransferPolicy.downloadPartSize(defaultValue: 131072, fileSize: 2000000, enabled: true, adaptive: false), 524288)
        XCTAssertEqual(RegramTransferPolicy.downloadPartSize(defaultValue: 131072, fileSize: 2000000, enabled: true, adaptive: true), 131072)
        XCTAssertEqual(RegramTransferPolicy.pendingParts(defaultValue: 12, enabled: true, adaptive: true), 12)
    }

    func testKeepRuleDoesNotUnhideBlockedAuthorOrOutgoingMessages() {
        var settings = RegramAccountSettings()
        settings.filterRules = [RGMessageFilterRule(pattern: "spam"), RGMessageFilterRule(pattern: "trusted", isException: true)]
        XCTAssertTrue(settings.shouldHide(text: "SPAM", peerId: 20, authorId: 30, incoming: true))
        XCTAssertFalse(settings.shouldHide(text: "trusted spam", peerId: 20, authorId: 30, incoming: true))
        settings["blockedPeerIds"] = .strings(["30"])
        XCTAssertTrue(settings.shouldHide(text: "trusted spam", peerId: 20, authorId: 30, incoming: true))
        XCTAssertFalse(settings.shouldHide(text: "spam", peerId: 20, authorId: 30, incoming: false))
        settings["messageFilterDisabledPeerIds"] = .strings(["20"])
        XCTAssertTrue(settings.shouldHide(text: "trusted", peerId: 20, authorId: 30, incoming: true))
        XCTAssertFalse(settings.shouldHide(text: "spam", peerId: 20, authorId: 40, incoming: true))
    }

    func testLegacyRuleDefaultsAndExactPeerIdentifiers() throws {
        let raw = "[{\"id\":\"legacy\",\"pattern\":\"blocked\",\"isRegex\":false,\"peerIds\":[9007199254740993]}]"
        let rules = RGMessageFilter.decode(raw)
        XCTAssertEqual(rules.count, 1)
        XCTAssertEqual(rules.first?.peerIds, [9007199254740993])
        XCTAssertEqual(rules.first?.isEnabled, true)
        XCTAssertEqual(rules.first?.isException, false)
        XCTAssertTrue(RGMessageFilter.shouldHide(text: "blocked", peerId: 9007199254740993, rules: rules))
        XCTAssertFalse(RGMessageFilter.shouldHide(text: "blocked", peerId: 9007199254740992, rules: rules))
        XCTAssertFalse(RGMessageFilter.shouldHide(text: "blocked", peerId: nil, rules: rules))
    }

    func testInvalidAndDisabledRegexStayVisible() {
        XCTAssertEqual(RGMessageFilter.matchResult(rule: RGMessageFilterRule(pattern: "[", isRegex: true), text: "text"), .invalidRegex)
        XCTAssertEqual(RGMessageFilter.matchResult(rule: RGMessageFilterRule(pattern: ".*", isRegex: true, isEnabled: false), text: "text"), .disabled)
    }

    func testRuleNameNormalizationAndReplacingImport() throws {
        let longName = "  " + String(repeating: "a", count: 140) + "  "
        let named = RGMessageFilterRule(pattern: "spam", name: longName)
        XCTAssertEqual(named.displayName?.count, 120)
        let blank = RGMessageFilterRule(pattern: "ads", name: "   \n  ")
        XCTAssertNil(blank.displayName)

        let decoded = RGMessageFilter.decode(RGMessageFilter.encode([named, blank]))
        XCTAssertEqual(decoded.first?.displayName?.count, 120)
        XCTAssertNil(decoded.last?.displayName)

        let imported = [
            RGMessageFilterRule(id: "a", pattern: "promo", name: "Promo rule"),
            RGMessageFilterRule(id: "b", pattern: "promo", name: "Duplicate"),
            RGMessageFilterRule(id: "c", pattern: "casino", isRegex: true, name: "Casino")
        ]
        let replaced = RGMessageFilter.replacing(with: imported)
        XCTAssertEqual(replaced.count, 2)
        XCTAssertEqual(replaced.map(\.pattern), ["promo", "casino"])
        XCTAssertEqual(replaced.map(\.displayName), ["Promo rule", "Casino"])
        XCTAssertNotEqual(replaced[0].id, "a")
    }

    func testSettingsPersistAndResetAcrossAccounts() throws {
        let name = "RezaCoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = RegramPreferences(defaults: defaults)
        store.update(accountId: 10) { $0["panguSpacing"] = .bool(true) }
        store.update(accountId: 20) { $0["defaultOutgoingFormatting"] = .string("bold"); $0["showMessageId"] = .bool(true) }
        let restored = RegramPreferences(defaults: defaults)
        XCTAssertTrue(restored.settings(accountId: 10)["panguSpacing"].bool)
        XCTAssertTrue(restored.settings(accountId: 20)["panguSpacing"].bool)
        XCTAssertEqual(restored.settings(accountId: 20)["defaultOutgoingFormatting"].string, "bold")
        store.reset(accountId: 10, category: .input)
        XCTAssertFalse(store.settings(accountId: 10)["panguSpacing"].bool)
        XCTAssertEqual(store.settings(accountId: 20)["defaultOutgoingFormatting"].string, "none")
        XCTAssertTrue(store.settings(accountId: 20)["showMessageId"].bool)
    }

    func testSharedMigrationUsesPrimaryAccountAndPersistsAcrossSwitches() throws {
        let name = "RegramSharedMigrationTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let first = RegramAccountSettings(values: ["transcriptionBackend": .string("apple"), "showMessageId": .bool(false)])
        let peer: Int64 = (2 << 32) | 101
        let secret: Int64 = (3 << 32) | 101
        let primary = RegramAccountSettings(values: [
            "showMessageId": .bool(true),
            "chatPreferences": .string("{\"25:\(peer)\":{\"formatting\":\"bold\"},\"\(secret)\":{\"panguSpacing\":true}}"),
            "outgoingLanguageTranslation": .dictionary(["v2:25:\(peer)": "ja", "v2:25:\(secret)": "en"])
        ])
        defaults.set(try JSONEncoder().encode(first), forKey: "Regram.Preferences.v1.10")
        defaults.set(try JSONEncoder().encode(primary), forKey: "Regram.Preferences.v1.25")
        let store = RegramPreferences(defaults: defaults)
        store.prepareSharedSettings(preferredAccountId: 25)
        let migrated = store.settings(accountId: 10)
        XCTAssertEqual(store.legacySettingsAccountId, 25)
        XCTAssertTrue(migrated["showMessageId"].bool)
        XCTAssertEqual(migrated["transcriptionBackend"].string, "default")
        XCTAssertEqual(migrated.chatPreferences(accountId: 10, peerId: peer).formatting, "bold")
        XCTAssertEqual(migrated.chatPreferences(accountId: 25, peerId: secret).panguSpacing, true)
        XCTAssertNil(migrated.chatPreferences(accountId: 10, peerId: secret).panguSpacing)
        XCTAssertEqual(migrated["outgoingLanguageTranslation"], .dictionary(["peer:\(peer)": "ja", "v2:25:\(secret)": "en"]))
        let reopened = RegramPreferences(defaults: defaults)
        reopened.prepareSharedSettings(preferredAccountId: 10)
        XCTAssertEqual(reopened.settings(accountId: 10), migrated)
        XCTAssertEqual(reopened.settings(accountId: 30), migrated)
        XCTAssertEqual(reopened.legacySettingsAccountId, 25)
    }

    func testBackupRejectsUnsupportedVersionAndDoesNotImportCredentials() throws {
        let data = Data("{\"version\":1,\"createdAt\":\"2026-10-25T00:00:00Z\",\"values\":{\"panguSpacing\":true,\"apiKey\":\"fixture-only\",\"mobileOnly\":1.5}}".utf8)
        let backup = try RegramSettingsBackup.decode(data)
        XCTAssertTrue(backup.values.keys.allSatisfy { !["apiKey", "mobileOnly"].contains($0) })
        let applied = backup.applying(to: RegramAccountSettings(), categories: [.messages])
        XCTAssertTrue(applied["panguSpacing"].bool)
        XCTAssertNil(applied.values["apiKey"])
        XCTAssertThrowsError(try RegramSettingsBackup.decode(Data("{\"version\":5,\"createdAt\":\"2026-10-25T00:00:00Z\",\"values\":{}}".utf8)))
    }

    func testBackupCategorySelectionAndRoundTrip() throws {
        var settings = RegramAccountSettings()
        settings["panguSpacing"] = .bool(true)
        settings["ghostDontSendOnline"] = .bool(true)
        let backup = RegramSettingsBackup(settings: settings, categories: [.messages])
        let decoded = try RegramSettingsBackup.decode(backup.encoded())
        let restored = decoded.applying(to: RegramAccountSettings())
        XCTAssertTrue(restored["panguSpacing"].bool)
        XCTAssertFalse(restored["ghostDontSendOnline"].bool)
        XCTAssertNil(decoded.values["ghostDontSendOnline"])
    }

    func testPanguPreservesProtectedUtf16Ranges() {
        let text = "你好world 链接abc"
        let protected = (text as NSString).range(of: "链接abc")
        let transformed = RGFeaturePangu.transform(text, protectedUtf16Ranges: [protected.location..<(protected.location + protected.length)])
        XCTAssertTrue(transformed.text.contains("你好 world"))
        XCTAssertTrue(transformed.text.contains("链接abc"))
    }

    func testPanguAttributedProtectsLinksCodeDatesAndCodeBlockquotes() {
        final class QuoteStub: NSObject {
            let isCode: Bool
            init(isCode: Bool) { self.isCode = isCode }
        }
        let input = NSMutableAttributedString(string: "看abc 链接def 代码ghi 日期jkl 引用mno 代码块pqr")
        let ns = input.string as NSString
        input.addAttribute(.link, value: "https://example.com", range: ns.range(of: "链接def"))
        input.addAttribute(NSAttributedString.Key("Attribute__Code"), value: true, range: ns.range(of: "代码ghi"))
        input.addAttribute(NSAttributedString.Key("Attribute__FormattedDate"), value: 123, range: ns.range(of: "日期jkl"))
        input.addAttribute(NSAttributedString.Key("Attribute__Blockquote"), value: QuoteStub(isCode: false), range: ns.range(of: "引用mno"))
        input.addAttribute(NSAttributedString.Key("Attribute__Blockquote"), value: QuoteStub(isCode: true), range: ns.range(of: "代码块pqr"))
        let result = RGFeaturePangu.transform(input).string
        XCTAssertTrue(result.contains("看 abc"))
        XCTAssertTrue(result.contains("链接def"))
        XCTAssertTrue(result.contains("代码ghi"))
        XCTAssertTrue(result.contains("日期jkl"))
        XCTAssertTrue(result.contains("引用 mno"))
        XCTAssertTrue(result.contains("代码块pqr"))
    }

    func testPreviewRepairOnlyChangesTheRequestHost() {
        let original = "https://x.com/example/status/123?text=a%20b#media"
        XCTAssertEqual(RGLinkPreviewRules.repair(original, enabled: false, xHost: "fixupx.com", instagramHost: "ddinstagram.com"), original)
        let repaired = RGLinkPreviewRules.repair(original, enabled: true, xHost: "fixupx.com", instagramHost: "ddinstagram.com")
        XCTAssertEqual(URLComponents(string: repaired)?.host, "fixupx.com")
        XCTAssertEqual(URLComponents(string: repaired)?.path, "/example/status/123")
        XCTAssertEqual(URLComponents(string: repaired)?.fragment, "media")
        XCTAssertFalse(RGLinkPreviewRules.isValidHost("https://invalid.example/path"))
    }

    func testBookmarkTagsAndAccountIsolation() throws {
        let name = "RegramBookmarkTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = RGMessageBookmarks(defaults: defaults)
        let id = RGBookmarkMessageId(peerId: 40, namespace: 0, id: 9)
        store.save(accountId: 1, messageId: id, threadId: 3, tags: [" Tag ", "tag", "line\nbreak"])
        XCTAssertEqual(store.bookmarks(accountId: 1).first?.tags, ["Tag", "line break"])
        XCTAssertEqual(store.bookmarks(accountId: 1).first?.threadId, 3)
        XCTAssertTrue(store.bookmarks(accountId: 2).isEmpty)
        XCTAssertEqual(RGMessageBookmarks(defaults: defaults).bookmarks(accountId: 1).count, 1)
    }
}
