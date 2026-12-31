import CryptoKit
import Foundation
import Testing
@testable import JiraCore

private final class Files: Transport, @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [URL: (Int, Data)] = [:]
    private var log: [URL] = []

    func on(_ url: URL, status: Int = 200, _ data: Data) { lock.withLock { answers[url] = (status, data) } }
    var asked: [URL] { lock.withLock { log } }
    func upload(_ request: URLRequest, _ body: Data, progress: @escaping @Sendable (Double) -> Void) async throws -> (Data, HTTPURLResponse) { throw URLError(.unsupportedURL) }
    func head(of request: URLRequest) async throws -> HTTPURLResponse { throw URLError(.unsupportedURL) }
    func image(_ request: URLRequest, limit: Int) async throws -> (Data, HTTPURLResponse) { try await send(request) }
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let answer = lock.withLock { log.append(request.url!); return answers[request.url!] }
        guard let answer else { throw URLError(.notConnectedToInternet) }
        return (answer.1, HTTPURLResponse(url: request.url!, statusCode: answer.0, httpVersion: nil, headerFields: nil)!)
    }
}

@MainActor @Suite final class UpdaterTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "updater-\(UUID().uuidString)")
    private let files = Files()

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func run(_ tool: String, _ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(filePath: tool); process.arguments = arguments; process.standardError = FileHandle.nullDevice
        try process.run(); process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }

    private func app(_ version: String, in place: String, id: String = "test.jibar", system: String = "15.0", spoiled: Bool = false, isRelease: Bool = true) throws -> URL {
        let app = folder.appending(path: "\(place)/Jibar.app"), contents = app.appending(path: "Contents")
        try FileManager.default.createDirectory(at: contents.appending(path: "MacOS"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: contents.appending(path: "MacOS/JiraApp").path)
        let info: [String: Any] = ["JibarRelease": isRelease, "CFBundleIdentifier": id, "CFBundleExecutable": "JiraApp", "CFBundlePackageType": "APPL", "CFBundleShortVersionString": version, "LSMinimumSystemVersion": system]
        let plist = contents.appending(path: "Info.plist")
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: plist)
        try run("/usr/bin/codesign", "--force", "--sign", "-", app.path)
        if spoiled { try PropertyListSerialization.data(fromPropertyList: info.merging(["Extra": "x"]) { $1 }, format: .xml, options: 0).write(to: plist) }
        return app
    }

    private static func json(_ version: String, size: Int, digest: String, tag: String? = nil, url: String? = nil, draft: Bool = false) -> Data {
        let url = url ?? "https://github.com/younghyundev/jibar/releases/download/v\(version)/Jibar-\(version).zip"
        return Data(#"{"body":"- 새 달력\n\n설치","tag_name":"\#(tag ?? "v" + version)","draft":\#(draft),"prerelease":false,"assets":[{"name":"Jibar-\#(version).zip","size":\#(size),"digest":"sha256:\#(digest)","browser_download_url":"\#(url)"}]}"#.utf8)
    }

    private func publish(_ version: String, app: URL, digest: String? = nil) throws {
        let zip = folder.appending(path: "\(UUID().uuidString).zip")
        try run("/usr/bin/ditto", "-c", "-k", "--norsrc", "--keepParent", app.path, zip.path)
        let data = try Data(contentsOf: zip), sum = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        files.on(Release.latest, Self.json(version, size: data.count, digest: digest ?? sum))
        files.on(URL(string: "https://github.com/younghyundev/jibar/releases/download/v\(version)/Jibar-\(version).zip")!, data)
    }

    private func updater(_ app: URL, version: String? = "0.1.2") -> Updater {
        Updater(version: version.flatMap(AppVersion.init), app: app, bundleID: "test.jibar", transport: files)
    }

    private func version(of app: URL) -> String? {
        (try? PropertyListSerialization.propertyList(from: Data(contentsOf: app.appending(path: "Contents/Info.plist")), format: nil) as? [String: Any])?["CFBundleShortVersionString"] as? String
    }

    @Test func versionsAreComparedAsNumbers() throws {
        #expect(try #require(AppVersion("0.10.0")) > #require(AppVersion("0.9.9")) && AppVersion("1.0.0") == AppVersion("1.0.0"))
        for text in ["", "1.0", "1.0.0.0", "1..0", "1.0.0-beta", "1.0.+1", "v1.0.0", "1.0.1234567", "1.0.１"] { #expect(AppVersion(text) == nil, "\(text)") }
    }

    @Test func onlyAReleaseOfThisAppIsAccepted() throws {
        let sum = String(repeating: "a", count: 64)
        #expect(try Release(json: Self.json("0.1.3", size: 9, digest: sum)).version == AppVersion("0.1.3"))
        for json in [Self.json("0.1.3", size: 9, digest: sum, tag: "0.1.3"), Self.json("0.1.3", size: 9, digest: sum, tag: "v0.1.4"), Self.json("0.1.3", size: 9, digest: "a"),
                     Self.json("0.1.3", size: 9, digest: sum, url: "https://github.com/other/jibar/releases/download/v0.1.3/Jibar-0.1.3.zip"),
                     Self.json("0.1.3", size: 900_000_000, digest: sum), Self.json("0.1.3", size: 9, digest: sum, draft: true), Data("{}".utf8)] {
            #expect(throws: UpdateError.unknownRelease) { try Release(json: json) }
        }
    }

    @Test func whatIsNewIsTheListAtTheTop() {
        func changes(_ body: String?, inEnglish: Bool = false) -> [String] {
            Release.changes(json: try! JSONSerialization.data(withJSONObject: ["body": body as Any? ?? NSNull()]), inEnglish: inEnglish)
        }
        let body = "- 하나\r\n- 둘 <b>\r\n\r\n처음 설치하려면\n- 아님\n\n## English\n\n- One\n- Two\n\nTo install"
        #expect(changes(body) == ["하나", "둘 <b>"] && changes(body, inEnglish: true) == ["One", "Two"])
        #expect(changes(nil).isEmpty && changes("고쳤어요.\n- 아님").isEmpty && changes("- 하나", inEnglish: true).isEmpty && Release.changes(json: Data("x".utf8), inEnglish: false).isEmpty)
        let long = changes((1...9).map { "- \($0)" + String(repeating: "가", count: 400) }.joined(separator: "\n"))
        #expect(long.count == 6 && long.allSatisfy { $0.count == 160 })
    }

    @Test func aNewVersionWaitsUntilItIsPutInPlace() async throws {
        let old = try app("0.1.2", in: "old"), updater = updater(old)
        try publish("0.1.3", app: app("0.1.3", in: "new"))
        await updater.check()
        #expect(updater.state == .ready("0.1.3") && version(of: old) == "0.1.2")
        // Looking again fetches nothing twice, and losing the network loses nothing.
        await updater.check()
        #expect(updater.state == .ready("0.1.3") && files.asked.count == 3)
        files.on(Release.latest, status: 500, Data())
        await updater.check()
        #expect(updater.state == .ready("0.1.3") && updater.changes == ["새 달력"])
        #expect(updater.install() && version(of: old) == "0.1.3" && !updater.install())
        try run("/usr/bin/codesign", "--verify", "--strict", old.path)
    }

    @Test func aNewerOneTakesThePlaceOfTheOneThatWaits() async throws {
        let old = try app("0.1.2", in: "old"), updater = updater(old)
        try publish("0.1.3", app: app("0.1.3", in: "new"))
        await updater.check()
        try publish("0.1.4", app: app("0.1.4", in: "newer"))
        await updater.check()
        #expect(updater.state == .ready("0.1.4") && updater.install() && version(of: old) == "0.1.4")
    }

    @Test func aReleaseThatWasWithdrawnIsNotInstalled() async throws {
        let old = try app("0.1.2", in: "old"), updater = updater(old)
        try publish("0.1.3", app: app("0.1.3", in: "new"))
        await updater.check()
        try publish("0.1.2", app: old)
        await updater.check()
        #expect(updater.state == .current && !updater.install() && version(of: old) == "0.1.2")
    }

    @Test func aReleaseThatLostItsFileIsNotInstalled() async throws {
        let old = try app("0.1.2", in: "old")
        try publish("0.1.3", app: app("0.1.3", in: "new"))
        let updaters = [updater(old), updater(old)]
        for updater in updaters { await updater.check() }
        files.on(Release.latest, Data(#"{"tag_name":"v0.1.3","draft":false,"prerelease":false,"assets":[]}"#.utf8))
        await updaters[0].check()
        files.on(Release.latest, status: 404, Data())
        await updaters[1].check()
        for updater in updaters { #expect(updater.state == .failed(UpdateError.unknownRelease.localizedDescription) && !updater.install()) }
        #expect(version(of: old) == "0.1.2")
    }

    @Test func whatChangedWhileItWaitedIsNotInstalled() async throws {
        let old = try app("0.1.2", in: "old"), updater = updater(old)
        try publish("0.1.3", app: app("0.1.3", in: "new"))
        await updater.check()
        let staged = try #require(updater.stagedApp)
        try Data("x".utf8).write(to: staged.appending(path: "Contents/MacOS/JiraApp"))
        #expect(!updater.install() && version(of: old) == "0.1.2")
    }

    @Test func whatWasPutThereMeanwhileIsLeftAlone() async throws {
        let old = try app("0.1.2", in: "old")
        try publish("0.1.3", app: app("0.1.3", in: "new"))
        for (version, id, isRelease) in [("0.1.4", "test.jibar", true), ("0.1.2", "other.app", true), ("0.1.2", "test.jibar", false)] {
            try FileManager.default.removeItem(at: old)
            _ = try app("0.1.2", in: "old")
            let updater = updater(old)
            await updater.check()
            #expect(updater.state == .ready("0.1.3"))
            try FileManager.default.removeItem(at: old)
            _ = try app(version, in: "old", id: id, isRelease: isRelease)
            #expect(!updater.install() && self.version(of: old) == version)
        }
    }

    @Test func nothingIsDoneWithoutANewerVersion() async throws {
        let old = try app("0.1.2", in: "old"), updater = updater(old)
        try publish("0.1.1", app: app("0.1.1", in: "new"))
        await updater.check()
        #expect(updater.state == .current && files.asked == [Release.latest] && !updater.install() && version(of: old) == "0.1.2")
        // A build that is no release isn't touched.
        let own = self.updater(old, version: nil)
        await own.check()
        #expect(own.state == .idle && files.asked.count == 1)
    }

    @Test func whatIsNotRightIsLeftOut() async throws {
        let old = try app("0.1.2", in: "old")
        func result(_ new: URL, digest: String? = nil) async throws -> Updater.State {
            try publish("0.1.3", app: new, digest: digest)
            let updater = self.updater(old)
            await updater.check()
            #expect(!updater.install() && version(of: old) == "0.1.2")
            return updater.state
        }
        let damaged = Updater.State.failed(UpdateError.damaged.localizedDescription)
        #expect(try await result(app("0.1.3", in: "a"), digest: String(repeating: "0", count: 64)) == damaged)
        #expect(try await result(app("0.1.3", in: "b", id: "other.app")) == damaged)
        #expect(try await result(app("0.1.2", in: "c")) == damaged)
        #expect(try await result(app("0.1.3", in: "f", isRelease: false)) == damaged)
        #expect(try await result(app("0.1.3", in: "d", spoiled: true)) == damaged)
        #expect(try await result(app("0.1.3", in: "e", system: "99.0")) == .failed(UpdateError.needsNewerSystem("99.0").localizedDescription))
        // One that this Mac can't run is fetched once.
        let updater = self.updater(old), before = files.asked.count
        await updater.check(); await updater.check()
        #expect(files.asked.count == before + 3 && updater.state == .failed(UpdateError.needsNewerSystem("99.0").localizedDescription))
        files.on(Release.latest, status: 403, Data())
        await updater.check()
        #expect(updater.state == .failed(UpdateError.unreachable.localizedDescription))
    }

    @Test func anAppThatCantBeWrittenIsOnlyToldOfIt() async throws {
        let old = try app("0.1.2", in: "old"), place = old.deletingLastPathComponent().path
        try publish("0.1.3", app: app("0.1.3", in: "new"))
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: place)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: place) }
        let updater = updater(old)
        await updater.check()
        #expect(updater.state == .available("0.1.3") && files.asked == [Release.latest])
    }
}
