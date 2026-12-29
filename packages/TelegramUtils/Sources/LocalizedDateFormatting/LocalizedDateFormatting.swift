import Foundation
import Localization

public enum LocalizedDateFormatting {
    public static func stringForShortTimestamp(hours: Int32, minutes: Int32) -> String {
        var components = DateComponents()
        components.hour = Int(hours)
        components.minute = Int(minutes)
        components.timeZone = TimeZone.current
        guard let date = Calendar.current.date(from: components) else {
            return ""
        }
        return shortTimeFormatter().string(from: date)
    }

    public static func shortTimeFormatter() -> DateFormatter {
        return FormatterCache.dateFormatter("time.short", { formatter in
            formatter.dateStyle = .none
            formatter.timeStyle = .short
        })
    }

    public static func stringForFullDate(timestamp: Int32) -> String {
        var t: time_t = Int(timestamp)
        var timeinfo = tm()
        localtime_r(&t, &timeinfo)
        return stringForPreciseDate(timeinfo, year: "\(2000 + timeinfo.tm_year - 100)")
    }

    public static func stringForDate(timestamp: Int32) -> String {
        var t: time_t = Int(timestamp)
        var timeinfo = tm()
        localtime_r(&t, &timeinfo)
        return stringForPreciseDate(timeinfo, year: "")
    }

    private static let trimmingWhitespace = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{00A0}"))

    private static func preciseDateKey(for month: Int32) -> String {
        switch month {
        case 1: return "Time.PreciseDate_m1"
        case 2: return "Time.PreciseDate_m2"
        case 3: return "Time.PreciseDate_m3"
        case 4: return "Time.PreciseDate_m4"
        case 5: return "Time.PreciseDate_m5"
        case 6: return "Time.PreciseDate_m6"
        case 7: return "Time.PreciseDate_m7"
        case 8: return "Time.PreciseDate_m8"
        case 9: return "Time.PreciseDate_m9"
        case 10: return "Time.PreciseDate_m10"
        case 11: return "Time.PreciseDate_m11"
        default: return "Time.PreciseDate_m12"
        }
    }

    private static func preciseDateUsesSwappedNonPositionalYearAndDay(_ template: String) -> Bool {
        guard !template.contains("$"),
              let firstRange = template.range(of: "%@"),
              let secondRange = template.range(of: "%@", range: firstRange.upperBound..<template.endIndex) else {
            return false
        }
        let afterFirst = template[firstRange.upperBound..<secondRange.lowerBound].trimmingCharacters(in: trimmingWhitespace)
        let afterSecond = template[secondRange.upperBound...].trimmingCharacters(in: trimmingWhitespace)
        let hasYearMarker = afterFirst.hasPrefix("年") || afterFirst.hasPrefix("년") || afterFirst.hasPrefix("m.")
        let hasDayMarker = afterSecond.hasPrefix("日") || afterSecond.hasPrefix("일") || afterSecond.hasPrefix("d.")
        return hasYearMarker && hasDayMarker
    }

    private static func stripEmptyYearPrefix(_ formatted: String) -> String {
        let trimmed = formatted.trimmingCharacters(in: trimmingWhitespace)
        for marker in ["年", "년", "m."] where trimmed.hasPrefix(marker) {
            return String(trimmed.dropFirst(marker.count)).trimmingCharacters(in: trimmingWhitespace)
        }
        return formatted
    }

    private static func stringForPreciseDate(_ timeinfo: tm, year: String) -> String {
        let month = timeinfo.tm_mon + 1
        guard month >= 1 && month <= 12 else {
            return ""
        }
        let day = "\(timeinfo.tm_mday)"
        let time = stringForShortTimestamp(hours: Int32(timeinfo.tm_hour), minutes: Int32(timeinfo.tm_min))
        let template = _NSLocalizedString(preciseDateKey(for: month))
        let swapped = preciseDateUsesSwappedNonPositionalYearAndDay(template)
        let first = swapped ? year : day
        let second = swapped ? day : year
        let formatted: String
        switch month {
        case 1: formatted = L.time.preciseDateM1(first, second, time)
        case 2: formatted = L.time.preciseDateM2(first, second, time)
        case 3: formatted = L.time.preciseDateM3(first, second, time)
        case 4: formatted = L.time.preciseDateM4(first, second, time)
        case 5: formatted = L.time.preciseDateM5(first, second, time)
        case 6: formatted = L.time.preciseDateM6(first, second, time)
        case 7: formatted = L.time.preciseDateM7(first, second, time)
        case 8: formatted = L.time.preciseDateM8(first, second, time)
        case 9: formatted = L.time.preciseDateM9(first, second, time)
        case 10: formatted = L.time.preciseDateM10(first, second, time)
        case 11: formatted = L.time.preciseDateM11(first, second, time)
        default: formatted = L.time.preciseDateM12(first, second, time)
        }
        return year.isEmpty ? stripEmptyYearPrefix(formatted) : formatted
    }
}
