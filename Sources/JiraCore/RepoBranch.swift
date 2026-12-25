import Foundation

/// What is checked out in one working copy, read from Git's own files.
public struct RepoBranch: Equatable, Sendable {
    /// The working copy's folder.
    public let folder: String
    public let name: String
    /// The last commit, checkout or the like.
    public let used: Date
    /// Git's record of what was done on the branch here.
    var log: URL?

    /// What is older is no longer being worked on.
    static let age: TimeInterval = 30 * 24 * 3600
    /// Bytes: some thousands of entries.
    private static let logLimit: UInt64 = 1 << 20

    /// Of the repositories in a folder, up to three levels below it, and all their worktrees; the last used first.
    public static func scan(_ root: URL) -> [RepoBranch] {
        var found: [String: RepoBranch] = [:]
        for folder in repositories(root, depth: 3) {
            guard let git = gitFolder(folder) else { continue }
            let shared = commonFolder(git)
            found[git.standardizedFileURL.path] = read(git, of: folder, shared: shared)
            for worktree in folders(git.appending(path: "worktrees")) {
                // Names the worktree's `.git` file. One that was deleted may still be listed.
                guard let file = line(worktree.appending(path: "gitdir")).map({ URL(filePath: $0, relativeTo: worktree) }), FileManager.default.fileExists(atPath: file.path) else { continue }
                found[worktree.standardizedFileURL.path] = read(worktree, of: file.deletingLastPathComponent(), shared: shared)
            }
        }
        return found.values.sorted { ($0.used, $0.folder) > ($1.used, $1.folder) }
    }

    private static func repositories(_ folder: URL, depth: Int) -> [URL] {
        if FileManager.default.fileExists(atPath: folder.appending(path: ".git").path) { return [folder] }
        return depth == 0 ? [] : folders(folder).flatMap { repositories($0, depth: depth - 1) }
    }

    private static func folders(_ folder: URL) -> [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey], options: .skipsHiddenFiles)) ?? []
        return all.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])).map { $0.isDirectory == true && $0.isPackage != true } ?? false }
    }

    /// `.git` is a folder, or in a worktree a file that names it.
    private static func gitFolder(_ folder: URL) -> URL? {
        let git = folder.appending(path: ".git")
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: git.path, isDirectory: &isFolder) else { return nil }
        if isFolder.boolValue { return git }
        guard let text = line(git), text.hasPrefix("gitdir: ") else { return nil }
        return URL(filePath: String(text.dropFirst(8)), relativeTo: folder)
    }

    /// Where a worktree's Git folder says the branches are; its own if it says nothing.
    private static func commonFolder(_ git: URL) -> URL {
        line(git.appending(path: "commondir")).map { ($0.hasPrefix("/") ? URL(filePath: $0) : git.appending(path: $0)).standardizedFileURL } ?? git
    }

    /// Nil when no branch is checked out.
    private static func read(_ git: URL, of folder: URL, shared: URL) -> RepoBranch? {
        let start = "ref: refs/heads/", head = git.appending(path: "HEAD")
        guard let text = line(head), text.hasPrefix(start) else { return nil }
        let dates = [head, git.appending(path: "logs/HEAD")].compactMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.modificationDate] as? Date }
        let name = String(text.dropFirst(start.count))
        return RepoBranch(folder: folder.standardizedFileURL.lastPathComponent, name: name, used: dates.max() ?? .distantPast, log: shared.appending(path: "logs/refs/heads/\(name)"))
    }

    private static func line(_ file: URL) -> String? {
        (try? String(contentsOf: file, encoding: .utf8))?.split(whereSeparator: \.isNewline).first.map(String.init)
    }

    /// The issue its name has, or else the last commit made here that names one.
    func key(projects: [String], areAll: Bool = true) -> String? {
        if let key = Self.key(in: name, projects: projects, areAll: areAll) { return key }
        let messages = messages()
        // "UTF-8" looks like one of a project that wasn't read, so those that were go first.
        return messages.lazy.compactMap { Self.key(in: $0, projects: projects, areAll: true) }.first
            ?? (areAll ? nil : messages.lazy.compactMap { Self.key(in: $0, projects: projects, areAll: false) }.first)
    }

    /// First lines of the commits made on the branch here lately, the last one first. Merges and what was pulled are others' work.
    private func messages() -> [String] {
        guard let log, let file = try? FileHandle(forReadingFrom: log) else { return [] }
        defer { try? file.close() }
        // The end will do: the file grows for as long as the branch is there.
        guard let size = try? file.seekToEnd(), (try? file.seek(toOffset: size > Self.logLimit ? size - Self.logLimit : 0)) != nil, let data = try? file.readToEnd() else { return [] }
        let oldest = Date.now.addingTimeInterval(-Self.age).timeIntervalSince1970
        return String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).reversed().compactMap { line in
            // "<old> <new> <who> <seconds> <zone>\t<what>: <message>"
            let parts = line.split(separator: "\t", maxSplits: 1)
            guard parts.count == 2, let time = parts[0].split(separator: " ").dropLast().last.flatMap({ Double($0) }), time > oldest,
                  let start = ["commit: ", "commit (amend): ", "commit (initial): "].first(where: parts[1].hasPrefix) else { return nil }
            return String(parts[1].dropFirst(start.count))
        }
    }

    /// The first issue a text has, of a project there is: "web-2026" in a date is none.
    /// Where there are more projects than were read, one in capitals will do.
    private static func key(in text: String, projects: [String], areAll: Bool) -> String? {
        let names = projects.map(NSRegularExpression.escapedPattern).joined(separator: "|")
        return (projects.isEmpty ? nil : first("(?<![A-Za-z0-9])(?:\(names))-[0-9]+", in: text, .caseInsensitive))?.uppercased()
            ?? (areAll ? nil : first("(?<![A-Za-z0-9])[A-Z][A-Z0-9_]+-[0-9]+", in: text))
    }

    private static func first(_ pattern: String, in text: String, _ options: NSRegularExpression.Options = []) -> String? {
        guard let match = try? NSRegularExpression(pattern: pattern, options: options).firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return Range(match.range, in: text).map { String(text[$0]) }
    }
}

/// An issue being worked on, going by a branch.
public struct BranchIssue: Equatable, Sendable {
    public let key: String
    public let branch: RepoBranch
    /// Nil until Jira has told it.
    public var summary: String?
    /// Its project exists. Otherwise it isn't shown before Jira has found it.
    var isLikely = true
}
