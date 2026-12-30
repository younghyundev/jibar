import CryptoKit
import Foundation
import Security

/// Three numbers, such as 0.2.0.
public struct AppVersion: Comparable, Sendable, CustomStringConvertible {
    private let parts: [Int]

    public init?(_ text: String) {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ (1...6).contains($0.count) && $0.utf8.allSatisfy { (48...57).contains($0) } }) else { return nil }
        self.parts = parts.compactMap { Int($0) }
    }

    public var description: String { parts.map(String.init).joined(separator: ".") }
    public static func < (a: AppVersion, b: AppVersion) -> Bool { a.parts.lexicographicallyPrecedes(b.parts) }
}

public enum UpdateError: LocalizedError, Equatable {
    case unreachable, unknownRelease, damaged, needsNewerSystem(String)

    public var errorDescription: String? {
        switch self {
        case .unreachable: localized("새 버전을 확인하지 못했습니다. 인터넷 연결을 확인하세요.")
        case .unknownRelease: localized("새 버전의 정보를 읽지 못했습니다.")
        case .damaged: localized("받은 파일이 올바르지 않아 업데이트하지 않았습니다.")
        case .needsNewerSystem(let version): localized("새 버전에는 macOS \(version) 이상이 필요합니다.")
        }
    }
}

/// The newest version on GitHub, as package.sh made it.
struct Release: Equatable {
    static let repository = "younghyundev/jibar"
    static let latest = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    static let page = URL(string: "https://github.com/\(repository)/releases/latest")!
    private static let sizeLimit = 100_000_000

    let version: AppVersion
    let archive: URL
    let size: Int
    let sha256: String

    init(json: Data) throws {
        struct Answer: Decodable {
            struct Asset: Decodable { let name: String, size: Int, digest: String?, browser_download_url: String }
            let tag_name: String, draft: Bool, prerelease: Bool, assets: [Asset]
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: json), !answer.draft, !answer.prerelease, answer.tag_name.hasPrefix("v"),
              let version = AppVersion(String(answer.tag_name.dropFirst())), answer.tag_name == "v\(version)" else { throw UpdateError.unknownRelease }
        let name = "Jibar-\(version).zip", address = "https://github.com/\(Self.repository)/releases/download/v\(version)/\(name)"
        guard let asset = answer.assets.first(where: { $0.name == name }), asset.browser_download_url == address, let archive = URL(string: address),
              (1...Self.sizeLimit).contains(asset.size), let digest = asset.digest, digest.wholeMatch(of: /sha256:[0-9a-f]{64}/) != nil else { throw UpdateError.unknownRelease }
        self.version = version; self.archive = archive; size = asset.size; sha256 = String(digest.dropFirst("sha256:".count))
    }

    /// The list at the top of what GitHub says about the release, in the app's language. Shown as plain text.
    static func changes(json: Data, inEnglish: Bool) -> [String] {
        struct Answer: Decodable { let body: String? }
        let lines = ((try? JSONDecoder().decode(Answer.self, from: json))?.body ?? "").split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        let halves = lines.split(separator: "## English", maxSplits: 1, omittingEmptySubsequences: false)
        guard let half = inEnglish ? halves.dropFirst().first : halves.first else { return [] }
        return half.prefix { $0.hasPrefix("- ") }.prefix(6).map { String($0.dropFirst(2).prefix(160)) }
    }

    /// The app in the archive, once it is known to be whole, this app and fit for this Mac. Releases are signed ad hoc, so who made it rests on GitHub alone.
    func unpack(_ data: Data, into folder: URL, bundleID: String, system: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) throws -> URL {
        guard data.count == size, SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == sha256 else { throw UpdateError.damaged }
        let zip = folder.appending(path: "update.zip"), app = folder.appending(path: "Jibar.app")
        try data.write(to: zip)
        let ditto = Process()
        ditto.executableURL = URL(filePath: "/usr/bin/ditto"); ditto.arguments = ["-x", "-k", zip.path, folder.path]
        ditto.standardError = FileHandle.nullDevice
        try ditto.run(); ditto.waitUntilExit()
        try FileManager.default.removeItem(at: zip)
        guard ditto.terminationStatus == 0, let info = Self.info(of: app), let found = Self.identity(of: app), found == Identity(id: bundleID, version: "\(version)", isRelease: true), Self.seal(of: app) != nil else { throw UpdateError.damaged }
        let needed = (info["LSMinimumSystemVersion"] as? String ?? "").split(separator: ".").compactMap { Int($0) }
        if [system.majorVersion, system.minorVersion, system.patchVersion].lexicographicallyPrecedes(needed) {
            throw UpdateError.needsNewerSystem(needed.map(String.init).joined(separator: "."))
        }
        return app
    }

    /// Read anew each time, unlike a `Bundle`.
    private static func info(of app: URL) -> [String: Any]? {
        guard let plist = try? Data(contentsOf: app.appending(path: "Contents/Info.plist")) else { return nil }
        return try? PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any]
    }

    /// `isRelease` as build-app.sh writes it, so not for an app built here.
    struct Identity: Equatable { let id: String, version: String, isRelease: Bool }

    static func identity(of app: URL) -> Identity? {
        guard let info = info(of: app), let id = info["CFBundleIdentifier"] as? String, let version = info["CFBundleShortVersionString"] as? String else { return nil }
        return Identity(id: id, version: version, isRelease: info["JibarRelease"] as? Bool == true)
    }

    /// What its signature stands for, or nil once anything in it was changed since it was signed.
    static func seal(of app: URL) -> Data? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate), nil) == errSecSuccess else { return nil }
        var facts: CFDictionary?
        guard SecCodeCopySigningInformation(code, [], &facts) == errSecSuccess else { return nil }
        return (facts as? [String: Any])?[kSecCodeInfoUnique as String] as? Data
    }
}
