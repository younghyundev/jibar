import Foundation
import Observation

/// Gets a new version ready in the background. It takes this one's place when the app quits, never while it is in use.
@MainActor @Observable
public final class Updater {
    public enum State: Equatable, Sendable {
        case idle, checking, current, downloading(String), ready(String)
        /// Can't be put in place from here, only downloaded by hand.
        case available(String)
        case failed(String)
    }

    public static let page = Release.page
    public private(set) var state = State.idle
    /// What is new in the version `state` names.
    public private(set) var changes: [String] = []
    /// Nil for a build that isn't a release: it is left as it is.
    public let version: AppVersion?
    private let app: URL
    private let bundleID: String
    private let transport: Transport
    @ObservationIgnored private var staged: (release: Release, app: URL, folder: URL, seal: Data)?

    /// One this Mac is too old for isn't fetched over and over.
    @ObservationIgnored private var refused: (release: Release, error: UpdateError)?

    var stagedApp: URL? { staged?.app }

    public init(version: AppVersion?, app: URL, bundleID: String, transport: Transport) {
        self.version = version; self.app = app; self.bundleID = bundleID; self.transport = transport
    }

    public var isBusy: Bool { switch state { case .checking, .downloading: true; default: false } }

    public func check() async {
        guard let version, !isBusy else { return }
        state = .checking
        do {
            var request = URLRequest(url: Release.latest)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let answer = try await load(request), release = try Release(json: answer)
            changes = Release.changes(json: answer, inEnglish: AppLanguage.running == .english)
            if release == staged?.release { return state = .ready("\(release.version)") }
            // Another is the newest now: the one that waits was replaced or withdrawn.
            discard()
            guard release.version > version else { return state = .current }
            guard canReplace else { return state = .available("\(release.version)") }
            if let refused, refused.release == release { throw refused.error }
            state = .downloading("\(release.version)")
            let data = try await load(URLRequest(url: release.archive)), app = app, bundleID = bundleID
            let unpacking = Task.detached {
                // On the app's own disk, so that putting it in place is only a move.
                let folder = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
                do {
                    let new = try release.unpack(data, into: folder, bundleID: bundleID)
                    guard let seal = Release.seal(of: new) else { throw UpdateError.damaged }
                    return (folder, new, seal)
                } catch {
                    try? FileManager.default.removeItem(at: folder)
                    throw error
                }
            }
            let folder: URL, new: URL, seal: Data
            do { (folder, new, seal) = try await unpacking.value } catch let error as UpdateError {
                if case .needsNewerSystem = error { refused = (release, error) }
                throw error
            }
            staged = (release, new, folder, seal)
            state = .ready("\(release.version)")
        } catch {
            // One that is ready stays so, unless GitHub answered and no longer offers a whole release.
            if error as? UpdateError == .unknownRelease { discard() }
            state = staged.map { .ready("\($0.release.version)") } ?? .failed((error as? UpdateError ?? .damaged).localizedDescription)
        }
    }

    /// Puts the version that is ready in this one's place. For when the app is about to quit.
    @discardableResult public func install() -> Bool {
        guard let staged, let version else { return false }
        defer { discard() }
        // Something else may have been put there since this app was started, such as a newer version by Homebrew.
        // And what waited may have waited for hours.
        guard Release.identity(of: app) == .init(id: bundleID, version: "\(version)", isRelease: true), Release.seal(of: staged.app) == staged.seal else {
            state = .idle
            return false
        }
        do {
            _ = try FileManager.default.replaceItemAt(app, withItemAt: staged.app, options: .usingNewMetadataOnly)
            return true
        } catch {
            state = .available("\(staged.release.version)")
            return false
        }
    }

    /// Leaves this version in its place.
    public func discard() {
        if let staged { try? FileManager.default.removeItem(at: staged.folder) }
        staged = nil
    }

    /// macOS runs an app that was never moved out of its download from a place that can't be written.
    private var canReplace: Bool {
        let files = FileManager.default
        return files.isWritableFile(atPath: app.path) && files.isWritableFile(atPath: app.deletingLastPathComponent().path) && !app.path.contains("/AppTranslocation/")
    }

    private func load(_ request: URLRequest) async throws -> Data {
        guard let (data, response) = try? await transport.send(request) else { throw UpdateError.unreachable }
        guard response.statusCode == 200 else { throw response.statusCode == 404 ? UpdateError.unknownRelease : .unreachable }
        return data
    }
}
