import Cocoa
import TGUIKit
import Localization
import TelegramUtils
import LoomCore
import LoomTelegram
import RegramCore

public var APP_VERSION_STRING: String {
    var vText = "\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] ?? "1").\(Bundle.main.infoDictionary?["CFBundleVersion"] ?? "0")"
    #if STABLE
    vText += " Stable"
    #elseif APP_STORE
    vText += " AppStore"
    #elseif ALPHA
    vText += " Alpha"
    #else
    vText += " Beta"
    #endif
    return vText
}

public enum AboutLoomLibrary {
    private static let yearFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy"
        return formatter
    }()

    public static func state() -> [String: Value] {
        let language = appCurrentLanguage.primaryLanguage.languageCode
        let year = yearFormatter.string(from: Date())
        let attribution = String(format: regramLocalizedString("About.Attribution", languageCode: language), year)
        return ["info": .record([
            "name": .string("Reza"),
            "version": .string(APP_VERSION_STRING),
            "year": .string(year),
            "description": .string(regramLocalizedString("About.Description", languageCode: language)),
            "attribution": .string(attribution),
        ])]
    }

    public static func make() -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.about])
        libraries.implementAction("about.copyVersion") { _, _ in
            copyToClipboard(APP_VERSION_STRING)
        }
        return libraries
    }
}
