import Foundation
import Security

/// One published version of the app, as GitHub's releases API describes it.
public struct AppRelease: Sendable, Equatable {
    public var version: String
    public var notes: String
    /// The release's page on GitHub.
    public var page: URL
    /// The disk image to download.
    public var diskImage: URL?

    /// Reads the answer of `GET /repos/<owner>/<repo>/releases/latest`.
    public static func parse(_ data: Data) throws -> AppRelease {
        struct Wire: Decodable {
            struct Asset: Decodable {
                var name: String
                var browser_download_url: URL
            }
            var tag_name: String
            var html_url: URL
            var body: String?
            var assets: [Asset]
        }
        let wire = try JSONDecoder().decode(Wire.self, from: data)
        return AppRelease(
            version: AppVersion.clean(wire.tag_name), notes: wire.body ?? "", page: wire.html_url,
            diskImage: wire.assets.first { $0.name.lowercased().hasSuffix(".dmg") }?.browser_download_url)
    }
}

public enum AppVersion {
    /// "v1.2.0" -> "1.2.0".
    public static func clean(_ tag: String) -> String {
        var tag = tag.trimmingCharacters(in: .whitespaces)
        if tag.hasPrefix("v") || tag.hasPrefix("V") { tag.removeFirst() }
        return tag
    }

    /// Whether `candidate` is a later version than `current`. Compared number
    /// by number, so 1.10 is later than 1.9 and 1.2 equals 1.2.0.
    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = numbers(candidate)
        let b = numbers(current)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    private static func numbers(_ version: String) -> [Int] {
        clean(version).split(separator: ".").map { part in Int(part.prefix { $0.isNumber }) ?? 0 }
    }
}

/// Where updates come from, and the check that a download is genuine.
public enum UpdateSource {
    public static let repository = "chadlipscomb/TalkSift"

    public static var latestReleaseAPI: URL { URL(string: "https://api.github.com/repos/\(repository)/releases/latest")! }
    public static var releasesPage: URL { URL(string: "https://github.com/\(repository)/releases")! }

    /// The developer team that signed the running app, or nil for a build
    /// that is not signed with a Developer ID (one made from source).
    public static func teamOfRunningApp() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        return team(of: staticCode)
    }

    static func team(of code: SecStaticCode) -> String? {
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
            let dictionary = info as? [String: Any]
        else { return nil }
        return dictionary[kSecCodeInfoTeamIdentifier as String] as? String
    }

    /// What a downloaded copy must satisfy: Apple-issued Developer ID, this
    /// app's identifier, and the same team as the copy that is running.
    static func requirement(bundleID: String, team: String) -> String {
        "anchor apple generic and identifier \"\(bundleID)\" and certificate leaf[subject.OU] = \"\(team)\""
    }

    /// Throws unless the app at `url` is intact and signed by `team`.
    public static func verify(appAt url: URL, bundleID: String, team: String) throws {
        var code: SecStaticCode?
        var requirement: SecRequirement?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
            SecRequirementCreateWithString(Self.requirement(bundleID: bundleID, team: team) as CFString, [], &requirement)
                == errSecSuccess, let requirement
        else { throw UpdateError.notGenuine }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        guard SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess else { throw UpdateError.notGenuine }
    }
}

public enum UpdateError: LocalizedError {
    case noReleases
    case noDiskImage
    case notGenuine
    case unsignedBuild
    case notInstalled
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .noReleases: return "No version has been published yet."
        case .noDiskImage: return "The new version has no disk image attached. Download it from the releases page."
        case .notGenuine: return "The download is not signed by the same developer as this copy, so it was not installed."
        case .unsignedBuild: return "This copy was built from source, so it cannot check a download against its developer. Get new versions from the releases page."
        case .notInstalled: return "Install TalkSift in the Applications folder first; it cannot update itself from a disk image."
        case .failed(let why): return why
        }
    }
}
