import XCTest
@testable import RezaCore

final class RegramLanguagePackTests: XCTestCase {
    func testPlatformOverridesApplyToCompatibilityKeys() {
        for language in ["en", "zh-Hans", "zh-Hant"] {
            for key in ["Summary.EnabledNotice", "LLMTranslation.ConnectionNotice", "MessageFilter.Rules.Notice", "Settings.SendWithReturnKey"] {
                XCTAssertEqual(regramLocalizedString("ios." + key, languageCode: language), regramLocalizedString(key, languageCode: language))
            }
        }
    }

    func testChineseVariantsAndFallback() {
        for code in ["zh-Hant", "zh_TW", "zh-HK-raw", "zh-MO"] {
            XCTAssertEqual(RegramLanguagePack.language(code), "zh-Hant")
            XCTAssertEqual(regramLocalizedString("Settings.FolderTags", languageCode: code), "標籤檢視")
        }
        for code in ["zh", "zh_CN", "zh-SG", "zh-Hans-raw", "regram-zh-hans", "regram-zh-hans-raw", "zhcncc"] {
            XCTAssertEqual(RegramLanguagePack.language(code), "zh-Hans")
            XCTAssertEqual(regramLocalizedString("profile.dataCenter", languageCode: code), "数据中心")
        }
        XCTAssertEqual(regramLocalizedString("LanguagePack.Name", languageCode: "en-US"), "Reza English")
        XCTAssertEqual(regramLocalizedString("Settings.FolderTags", languageCode: "unknown"), "Folder Tags")
        XCTAssertEqual(regramLocalizedString("missing.fixture", languageCode: "zh"), "missing.fixture")
    }

    func testNativeSupplementDoesNotReplaceOtherLanguages() {
        XCTAssertEqual(RegramLanguagePack.nativeMacOSStrings(languageCode: "zh-Hans")["ChatExport.MenuTitle"], "导出聊天记录…")
        XCTAssertEqual(RegramLanguagePack.nativeMacOSStrings(languageCode: "regram-zh-hans")["ChatExport.MenuTitle"], "导出聊天记录…")
        XCTAssertEqual(RegramLanguagePack.nativeMacOSStrings(languageCode: "zh-Hant")["ChatExport.Title"], "匯出聊天")
        for month in 1...12 {
            let key = "Time.PreciseDate_m\(month)"
            for code in ["zh-Hans", "zh-CN", "regram-zh-hans", "zhcncc", "zh-Hant", "zh-TW"] {
                XCTAssertEqual(RegramLanguagePack.nativeMacOSStrings(languageCode: code)[key], "%2$@年\(month)月%1$@日 %3$@")
            }
            let english = RegramLanguagePack.nativeMacOSStrings(languageCode: "en")[key]
            XCTAssertNotNil(english)
            XCTAssertTrue(english?.contains("%1$@, %2$@ at %3$@") == true)
        }
        XCTAssertTrue(RegramLanguagePack.nativeMacOSStrings(languageCode: "fr").isEmpty)
        let reference = Set(RegramLanguagePack.strings(languageCode: "en").keys)
        XCTAssertFalse(reference.isEmpty)
        XCTAssertEqual(Set(RegramLanguagePack.strings(languageCode: "zh-Hans").keys), reference)
        XCTAssertEqual(Set(RegramLanguagePack.strings(languageCode: "zh-Hant").keys), reference)
    }

    func testEveryContextMenuItemHasLocalizedTitleInAllLanguages() {
        for language in ["en", "zh-Hans", "zh-Hant"] {
            for item in RGContextMenuItemId.allCases {
                let key = "menu." + item.rawValue
                let value = regramLocalizedString(key, languageCode: language)
                XCTAssertNotEqual(value, key, "Missing \(key) in \(language)")
                XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty \(key) in \(language)")
            }
        }
        XCTAssertEqual(regramLocalizedString("menu.saveStickerToCameraRoll", languageCode: "zh-Hans"), "保存贴纸")
        XCTAssertEqual(regramLocalizedString("menu.speak", languageCode: "zh-Hans"), "朗读")
        XCTAssertEqual(regramLocalizedString("menu.saveToFiles", languageCode: "zh-Hans"), "存储到文件")
        XCTAssertEqual(regramLocalizedString("menu.selectFromUser", languageCode: "zh-Hans"), "选择此人所有消息")
        XCTAssertEqual(regramLocalizedString("menu.restrict", languageCode: "zh-Hans"), "限制用户")
        XCTAssertEqual(regramLocalizedString("menu.otherMessagesFromUser", languageCode: "zh-Hans"), "此用户的其他消息")
        XCTAssertEqual(regramLocalizedString("menu.otherMessagesFromUser", languageCode: "zh-Hant"), "此使用者的其他訊息")
        XCTAssertEqual(regramLocalizedString("menu.otherMessagesFromUser", languageCode: "en"), "Other Messages from This User")
        XCTAssertEqual(regramLocalizedString("menu.selectMyMessages", languageCode: "zh-Hans"), "选中自己在本群的所有消息")
        XCTAssertEqual(regramLocalizedString("menu.selectMyMessages", languageCode: "zh-Hant"), "選取自己在本群的所有訊息")
        XCTAssertEqual(regramLocalizedString("menu.selectMyMessages", languageCode: "en"), "Select All My Messages")
        XCTAssertEqual(regramLocalizedString("KeywordMonitor.Title", languageCode: "zh-Hans"), "关键词监控")
        XCTAssertEqual(regramLocalizedString("KeywordMonitor.Title", languageCode: "zh-Hant"), "關鍵字監控")
        XCTAssertEqual(regramLocalizedString("KeywordMonitor.Title", languageCode: "en"), "Keyword Monitor")
        XCTAssertEqual(regramLocalizedString("multiWindow.openInNewWindow", languageCode: "zh-Hans"), "在新窗口中打开")
        XCTAssertEqual(regramLocalizedString("multiWindow.openInNewWindow", languageCode: "zh-Hant"), "在新視窗中開啟")
        XCTAssertEqual(regramLocalizedString("multiWindow.openInNewWindow", languageCode: "en"), "Open in New Window")
        XCTAssertEqual(regramLocalizedString("Feedback.SuccessTitle", languageCode: "zh-Hans"), "已打开反馈页面")
        XCTAssertEqual(regramLocalizedString("Feedback.SuccessTitle", languageCode: "zh-Hant"), "已開啟回報頁面")
        XCTAssertEqual(regramLocalizedString("Feedback.SuccessTitle", languageCode: "en"), "Feedback Page Opened")
    }
}
