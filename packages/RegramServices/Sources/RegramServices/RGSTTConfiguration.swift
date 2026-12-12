import Foundation

public enum RGSTTConfigurationError: LocalizedError {
    case invalidURL
    case missingModel
    case missingAPIKey
    case invalidLanguage

    public var localizationKey: String {
        switch self {
        case .invalidURL:
            return "RG.STT.Error.InvalidURL"
        case .missingModel:
            return "RG.STT.Error.MissingModel"
        case .missingAPIKey:
            return "RG.STT.Error.MissingAPIKey"
        case .invalidLanguage:
            return "RG.STT.Error.InvalidLanguage"
        }
    }

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Enter a valid HTTP or HTTPS API URL without embedded credentials. OpenAI requires HTTPS."
        case .missingModel:
            return "Enter a speech-to-text model name."
        case .missingAPIKey:
            return "An API key is required for api.openai.com."
        case .invalidLanguage:
            return "Use a two-letter language code such as zh or en, or leave it empty for automatic detection."
        }
    }
}

public struct RGSTTConfiguration: Equatable {
    public static let defaultBaseURL = "https://api.openai.com"
    public static let defaultEndpoint = "/v1/audio/transcriptions"

    public let baseURL: String
    public let endpoint: String
    public let model: String
    public let language: String
    public let prompt: String
    public let apiKey: String
    public let url: URL

    public init(baseURL: String, endpoint: String, model: String, language: String, prompt: String, apiKey: String) throws {
        self.baseURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        self.endpoint = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        self.model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        self.language = language.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.prompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)

        var components: URLComponents?
        if let endpointComponents = URLComponents(string: self.endpoint), endpointComponents.scheme != nil {
            components = endpointComponents
        } else {
            components = URLComponents(string: self.baseURL.isEmpty ? Self.defaultBaseURL : self.baseURL)
            if var value = components {
                var basePath = value.path
                while basePath.hasSuffix("/") {
                    basePath.removeLast()
                }
                let rawEndpoint = self.endpoint.isEmpty ? Self.defaultEndpoint : self.endpoint
                var endpointQueryItems: [URLQueryItem]?
                var endpointPath = rawEndpoint
                if let parsedEndpoint = URLComponents(string: rawEndpoint) {
                    endpointPath = parsedEndpoint.path
                    if let items = parsedEndpoint.queryItems, !items.isEmpty {
                        endpointQueryItems = items
                    }
                } else if let queryStart = rawEndpoint.firstIndex(of: "?") {
                    endpointPath = String(rawEndpoint[..<queryStart])
                }
                if !endpointPath.hasPrefix("/") {
                    endpointPath = "/\(endpointPath)"
                }
                let baseSegments = basePath.split(separator: "/")
                let endpointSegments = endpointPath.split(separator: "/")
                let overlap = (1...max(1, min(baseSegments.count, endpointSegments.count))).reversed().first { count in
                    count <= baseSegments.count && count <= endpointSegments.count && baseSegments.suffix(count).elementsEqual(endpointSegments.prefix(count))
                } ?? 0
                if overlap > 0 {
                    let remaining = endpointSegments.dropFirst(overlap)
                    endpointPath = remaining.isEmpty ? "" : "/" + remaining.joined(separator: "/")
                }
                value.path = basePath + endpointPath
                if let endpointQueryItems {
                    var existing = value.queryItems ?? []
                    existing.append(contentsOf: endpointQueryItems)
                    value.queryItems = existing
                }
                value.fragment = nil
                components = value
            }
        }
        guard let components, let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https", let host = components.host, !host.isEmpty, components.user == nil, components.password == nil, components.fragment == nil, let url = components.url else {
            throw RGSTTConfigurationError.invalidURL
        }
        if host.lowercased() == "api.openai.com", scheme != "https" {
            throw RGSTTConfigurationError.invalidURL
        }
        self.url = url
        guard !self.model.isEmpty else {
            throw RGSTTConfigurationError.missingModel
        }
        if host.lowercased() == "api.openai.com", self.apiKey.isEmpty {
            throw RGSTTConfigurationError.missingAPIKey
        }
        if !self.language.isEmpty, self.language.utf8.count != 2 || !self.language.utf8.allSatisfy({ $0 >= 97 && $0 <= 122 }) {
            throw RGSTTConfigurationError.invalidLanguage
        }
    }

}
