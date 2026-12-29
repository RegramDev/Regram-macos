import Foundation
import Localization
import TelegramCore
import XCTest
@testable import TelegramUtils

final class LocalizedDateFormattingTests: XCTestCase {
    private let emptyLocalization = LocalizationSettings(
        primaryComponent: LocalizationComponent(
            languageCode: "en",
            localizedName: "English",
            localization: TelegramCore.Localization(version: 0, entries: []),
            customPluralizationCode: nil
        ),
        secondaryComponent: nil
    )

    override func tearDown() {
        applyUILocalization(emptyLocalization)
        super.tearDown()
    }

    private func apply(languageCode: String, entries: [String: String]) {
        let mapped = entries.map { LocalizationEntry.string(key: $0.key, value: $0.value) }
        let component = LocalizationComponent(
            languageCode: languageCode,
            localizedName: languageCode,
            localization: TelegramCore.Localization(version: 0, entries: mapped),
            customPluralizationCode: nil
        )
        applyUILocalization(LocalizationSettings(primaryComponent: component, secondaryComponent: nil))
    }

    private func localTimestamp(year: Int, month: Int, day: Int, hour: Int, minute: Int) throws -> Int32 {
        var components = DateComponents()
        components.calendar = Calendar(identifier: .gregorian)
        components.timeZone = TimeZone.current
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        components.second = 0
        let date = try XCTUnwrap(components.date)
        return Int32(date.timeIntervalSince1970)
    }

    func testBrokenNonPositionalSimplifiedChineseCloudTemplatesSwapYearAndDay() throws {
        var entries: [String: String] = [:]
        for month in 1...12 {
            entries["Time.PreciseDate_m\(month)"] = "%@年\(month)月%@日 %@"
        }
        apply(languageCode: "zh-hans", entries: entries)

        let cases: [(Int, Int, Int, Int, Int)] = [
            (2026, 12, 6, 7, 13),
            (2026, 12, 1, 15, 22),
            (2026, 11, 29, 17, 11),
            (2026, 11, 23, 17, 13),
            (2026, 11, 13, 15, 32),
            (2026, 10, 28, 15, 20),
            (2026, 9, 6, 22, 30),
            (2026, 6, 26, 15, 9),
            (2026, 1, 5, 9, 5),
        ]
        for (year, month, day, hour, minute) in cases {
            let timestamp = try localTimestamp(year: year, month: month, day: day, hour: hour, minute: minute)
            let expectedTime = stringForShortTimestamp(hours: Int32(hour), minutes: Int32(minute))
            XCTAssertEqual(stringForFullDate(timestamp: timestamp), "\(year)年\(month)月\(day)日 \(expectedTime)")
            XCTAssertEqual(stringForDate(timestamp: timestamp), "\(month)月\(day)日 \(expectedTime)")
        }
    }

    func testPositionalChineseTemplatesForSimplifiedAndTraditionalPreserveOrder() throws {
        var entries: [String: String] = [:]
        for month in 1...12 {
            entries["Time.PreciseDate_m\(month)"] = "%2$@年\(month)月%1$@日 %3$@"
        }
        for code in ["zh-Hans", "zh-Hant"] {
            apply(languageCode: code, entries: entries)
            for month in 1...12 {
                let timestamp = try localTimestamp(year: 2026, month: month, day: 6, hour: 7, minute: 13)
                let expectedTime = stringForShortTimestamp(hours: 7, minutes: 13)
                XCTAssertEqual(stringForFullDate(timestamp: timestamp), "2026年\(month)月6日 \(expectedTime)")
                XCTAssertEqual(stringForDate(timestamp: timestamp), "\(month)月6日 \(expectedTime)")
            }
        }
    }

    func testLegacyMonthDayYearChineseCloudTemplatesAreNotDoubleSwapped() throws {
        apply(languageCode: "zh-hant", entries: [
            "Time.PreciseDate_m12": "12月%@日,%@年 %@",
        ])
        let timestamp = try localTimestamp(year: 2026, month: 12, day: 6, hour: 7, minute: 13)
        let expectedTime = stringForShortTimestamp(hours: 7, minutes: 13)
        XCTAssertEqual(stringForFullDate(timestamp: timestamp), "12月6日,2026年 \(expectedTime)")

        apply(languageCode: "zhcncc", entries: [
            "Time.PreciseDate_m12": "12月%@日%@年 %@",
        ])
        XCTAssertEqual(stringForFullDate(timestamp: timestamp), "12月6日2026年 \(expectedTime)")
    }

    func testEnglishAndOtherLocalesFormatCorrectYearMonthDayOrder() throws {
        let timestamp = try localTimestamp(year: 2026, month: 12, day: 6, hour: 7, minute: 13)
        let expectedTime = stringForShortTimestamp(hours: 7, minutes: 13)

        apply(languageCode: "en", entries: ["Time.PreciseDate_m12": "Dec %@, %@ at %@"])
        XCTAssertEqual(stringForFullDate(timestamp: timestamp), "Dec 6, 2026 at \(expectedTime)")

        apply(languageCode: "en", entries: ["Time.PreciseDate_m12": "Dec %1$@, %2$@ at %3$@"])
        XCTAssertEqual(stringForFullDate(timestamp: timestamp), "Dec 6, 2026 at \(expectedTime)")

        apply(languageCode: "lt", entries: ["Time.PreciseDate_m12": "%@ m. gruod. %@ d., %@"])
        XCTAssertEqual(stringForFullDate(timestamp: timestamp), "2026 m. gruod. 6 d., \(expectedTime)")
        XCTAssertEqual(stringForDate(timestamp: timestamp), "gruod. 6 d., \(expectedTime)")

        apply(languageCode: "ko", entries: ["Time.PreciseDate_m12": "12월 %@일 (%@년) %@"])
        XCTAssertEqual(stringForFullDate(timestamp: timestamp), "12월 6일 (2026년) \(expectedTime)")

        apply(languageCode: "ko", entries: ["Time.PreciseDate_m12": "%@년 12월 %@일 %@"])
        XCTAssertEqual(stringForFullDate(timestamp: timestamp), "2026년 12월 6일 \(expectedTime)")
        XCTAssertEqual(stringForDate(timestamp: timestamp), "12월 6일 \(expectedTime)")

        apply(languageCode: "ja", entries: ["Time.PreciseDate_m12": "12月%@, %@ %@"])
        XCTAssertEqual(stringForFullDate(timestamp: timestamp), "12月6, 2026 \(expectedTime)")

        apply(languageCode: "de", entries: ["Time.PreciseDate_m12": "%@. Dez %@ um %@"])
        XCTAssertEqual(stringForFullDate(timestamp: timestamp), "6. Dez 2026 um \(expectedTime)")
    }

    func testUntranslatedFallbackMatchesGoldenKeyBehavior() throws {
        applyUILocalization(emptyLocalization)
        let timestamp = try localTimestamp(year: 2026, month: 12, day: 6, hour: 7, minute: 13)
        XCTAssertEqual(stringForFullDate(timestamp: timestamp), "Time.PreciseDate_m12")
        XCTAssertEqual(stringForDate(timestamp: timestamp), "Time.PreciseDate_m12")
    }
}
