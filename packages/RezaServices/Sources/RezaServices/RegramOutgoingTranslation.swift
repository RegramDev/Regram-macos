import Foundation
import RezaCore

public enum RegramOutgoingTranslationPolicy {
    public static func key(accountId: Int64, peerId: Int64) -> String {
        RegramPeerPreferenceKey.outgoingTranslation(accountId: accountId, peerId: peerId)
    }

    public static func language(settings: RegramAccountSettings, accountId: Int64, peerId: Int64) -> String? {
        guard case let .dictionary(values) = settings["outgoingLanguageTranslation"] else { return nil }
        let choice = values[key(accountId: accountId, peerId: peerId)]
        guard let choice, choice != "off", !choice.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return choice
    }

    public static func autoTranslateOnEnter(settings: RegramAccountSettings, accountId: Int64, peerId: Int64) -> Bool {
        guard case let .dictionary(values) = settings["outgoingAutoTranslateOnEnter"] else { return false }
        let value = values[key(accountId: accountId, peerId: peerId)]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return value == "on" || value == "true" || value == "1"
    }

    public static func setAutoTranslateOnEnter(_ enabled: Bool, settings: inout RegramAccountSettings, accountId: Int64, peerId: Int64) {
        var values: [String: String] = [:]
        if case let .dictionary(current) = settings["outgoingAutoTranslateOnEnter"] {
            values = current
        }
        let storageKey = key(accountId: accountId, peerId: peerId)
        if enabled {
            values[storageKey] = "on"
        } else {
            values.removeValue(forKey: storageKey)
        }
        settings["outgoingAutoTranslateOnEnter"] = .dictionary(values)
    }

    public static func effectiveAutoTranslateLanguage(settings: RegramAccountSettings, accountId: Int64, peerId: Int64) -> String? {
        guard autoTranslateOnEnter(settings: settings, accountId: accountId, peerId: peerId) else { return nil }
        return language(settings: settings, accountId: accountId, peerId: peerId)
    }

    public static func hasConfiguredLLM(settings: RegramAccountSettings) -> Bool {
        let model = settings["translationLLMModel"].string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { return false }
        let configuration = RGLLMTranslationConfiguration(
            format: RGLLMAPIFormat(rawValue: settings["translationLLMAPIFormat"].string) ?? .openai,
            baseURL: settings["translationLLMBaseURL"].string,
            endpoint: settings["translationLLMEndpoint"].string,
            apiKey: "",
            model: model,
            prompt: settings["translationLLMPrompt"].string,
            temperature: Double(settings["translationLLMTemperatureTenths"].integer) / 10.0
        )
        return configuration.translationURL != nil
    }
}
