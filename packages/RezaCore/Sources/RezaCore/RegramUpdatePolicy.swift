import Foundation

public enum RegramUpdateArchitecture: String {
    case arm64
    case x86_64

    public static var current: RegramUpdateArchitecture {
        #if arch(arm64)
        return .arm64
        #else
        return .x86_64
        #endif
    }
}

public struct RegramUpdateRelease: Equatable {
    public let build: Int64
    public let version: String
    public let downloadURL: URL
    public let fallbackDownloadURL: URL?
    public let size: Int64
    public let sha256: String
    public let notes: String

    public init(
        build: Int64,
        version: String,
        downloadURL: URL,
        fallbackDownloadURL: URL? = nil,
        size: Int64,
        sha256: String,
        notes: String
    ) {
        self.build = build
        self.version = version
        self.downloadURL = downloadURL
        self.fallbackDownloadURL = fallbackDownloadURL
        self.size = size
        self.sha256 = sha256
        self.notes = notes
    }

    public var mirrorDownloadURL: URL? {
        if let fallbackDownloadURL { return fallbackDownloadURL }
        guard downloadURL.pathComponents.count == 7,
              downloadURL.pathComponents[1...4].elementsEqual(["RegramDev", "Regram-macos", "releases", "download"]) else {
            return nil
        }
        let tag = downloadURL.pathComponents[5]
        let file = downloadURL.lastPathComponent
        guard !tag.isEmpty, !file.isEmpty else { return nil }
        return URL(string: "https://\(RegramUpdatePolicy.fallbackOriginHost)/macos/download/\(tag)/\(file)")
    }

    public var appcastData: Data {
        func escaped(_ value: String) -> String {
            value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "'", with: "&apos;")
        }
        let description = "<pre>" + escaped(notes) + "</pre>"
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><title>Reza</title><item><title>Reza \(escaped(version))</title><description>\(escaped(description))</description><sparkle:minimumSystemVersion>12.0</sparkle:minimumSystemVersion><enclosure url="\(escaped(downloadURL.absoluteString))" length="\(size)" type="application/octet-stream" sparkle:version="\(build)" sparkle:shortVersionString="\(escaped(version))" /></item></channel></rss>
        """
        return Data(xml.utf8)
    }
}

public enum RegramUpdatePolicy {
    public static let primaryLatestURL = URL(string: "https://api.github.com/repos/RegramDev/Regram-macos/releases/latest")!
    public static let fallbackOriginHost = "reza.vki.im"
    public static let fallbackLatestURL = URL(string: "https://reza.vki.im/macos/update/latest.json")!
    public static let fallbackHomeURL = URL(string: "https://reza.vki.im")!

    public static func validHTTPS(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.isEmpty == false && url.user == nil && url.password == nil && url.fragment == nil
    }

    public static func allowedDownloadHost(_ host: String) -> Bool {
        let normalized = host.lowercased()
        return normalized == "github.com"
            || normalized == "api.github.com"
            || normalized.hasSuffix(".githubusercontent.com")
            || normalized == fallbackOriginHost
    }

    public enum ValidationError: Error, Equatable {
        case invalidRelease
        case noCompatibleAsset
        case invalidChecksum
    }

    private struct Release: Decodable {
        let tag_name: String
        let draft: Bool
        let prerelease: Bool
        let body: String?
        let assets: [Asset]
    }

    private struct Asset: Decodable {
        let name: String
        let browser_download_url: String
        let fallback_download_url: String?
        let size: Int64
        let state: String
        let digest: String?
    }

    public static func release(from data: Data, currentBuild: Int64, architecture: RegramUpdateArchitecture) throws -> RegramUpdateRelease? {
        let release: Release
        do { release = try JSONDecoder().decode(Release.self, from: data) }
        catch { throw ValidationError.invalidRelease }
        guard !release.draft, !release.prerelease else { return nil }
        let pattern = try NSRegularExpression(pattern: "^Reza-([0-9]+(?:\\.[0-9]+)*)-([0-9]+)-(arm64|x86_64|universal)\\.(dmg|zip)$", options: [.caseInsensitive])
        let assets = release.assets.compactMap { asset -> (Asset, String, Int64, String)? in
            let name = asset.name as NSString
            guard asset.state == "uploaded", let match = pattern.firstMatch(in: asset.name, range: NSRange(location: 0, length: name.length)), let build = Int64(name.substring(with: match.range(at: 2))) else { return nil }
            return (asset, name.substring(with: match.range(at: 1)), build, name.substring(with: match.range(at: 3)).lowercased())
        }
        guard let latestBuild = assets.map({ $0.2 }).max() else { throw ValidationError.noCompatibleAsset }
        guard latestBuild > currentBuild else { return nil }
        let latest = assets.filter { $0.2 == latestBuild }.sorted {
            if $0.0.name.lowercased().hasSuffix(".dmg") != $1.0.name.lowercased().hasSuffix(".dmg") {
                return $0.0.name.lowercased().hasSuffix(".dmg")
            }
            return $0.0.name < $1.0.name
        }
        guard let selected = latest.first(where: { $0.3 == architecture.rawValue }) ?? latest.first(where: { $0.3 == "universal" }) else { throw ValidationError.noCompatibleAsset }
        let asset = selected.0
        guard let url = URL(string: asset.browser_download_url), let components = URLComponents(url: url, resolvingAgainstBaseURL: false), components.scheme == "https", components.host == "github.com", components.user == nil, components.password == nil, components.port == nil, components.query == nil, components.fragment == nil, url.pathComponents.count == 7, url.pathComponents[1...4].elementsEqual(["RegramDev", "Regram-macos", "releases", "download"]), url.pathComponents[5] == release.tag_name, url.lastPathComponent == asset.name, asset.size > 0 else { throw ValidationError.invalidRelease }
        let fallbackURL: URL?
        if let rawFallback = asset.fallback_download_url {
            guard let parsed = URL(string: rawFallback), let fbComponents = URLComponents(url: parsed, resolvingAgainstBaseURL: false), fbComponents.scheme == "https", fbComponents.host?.lowercased() == fallbackOriginHost, fbComponents.user == nil, fbComponents.password == nil, fbComponents.port == nil, fbComponents.query == nil, fbComponents.fragment == nil, parsed.pathComponents.count == 5, parsed.pathComponents[1] == "macos", parsed.pathComponents[2] == "download", parsed.pathComponents[3] == release.tag_name, parsed.lastPathComponent == asset.name else {
                throw ValidationError.invalidRelease
            }
            fallbackURL = parsed
        } else {
            fallbackURL = nil
        }
        guard let digest = asset.digest, digest.hasPrefix("sha256:"), digest.count == 71 else { throw ValidationError.invalidChecksum }
        let hash = String(digest.dropFirst(7)).lowercased()
        guard hash.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { throw ValidationError.invalidChecksum }
        return RegramUpdateRelease(build: selected.2, version: selected.1, downloadURL: url, fallbackDownloadURL: fallbackURL, size: asset.size, sha256: hash, notes: release.body ?? "")
    }
}

public struct RegramUpdateSettings: Equatable {
    public var automaticCheck: Bool
    public var automaticDownload: Bool
    public var installOnQuit: Bool

    public init(defaults: UserDefaults = .standard) {
        automaticCheck = defaults.object(forKey: "Reza.Updates.AutomaticCheck") as? Bool ?? true
        automaticDownload = defaults.object(forKey: "Reza.Updates.AutomaticDownload") as? Bool ?? true
        installOnQuit = defaults.object(forKey: "Reza.Updates.InstallOnQuit") as? Bool ?? true
    }

    public func save(defaults: UserDefaults = .standard) {
        defaults.set(automaticCheck, forKey: "Reza.Updates.AutomaticCheck")
        defaults.set(automaticDownload, forKey: "Reza.Updates.AutomaticDownload")
        defaults.set(installOnQuit, forKey: "Reza.Updates.InstallOnQuit")
    }
}
