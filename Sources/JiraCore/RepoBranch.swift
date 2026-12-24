import Foundation

/// What is checked out in one working copy, read from Git's own files.
public struct RepoBranch: Equatable, Sendable {
    /// The working copy's folder.
    public let folder: String
    public let name: String
    /// The last commit, checkout or the like.
    public let used: Date

    /// Of the repositories in a folder, up to two levels below it, and all their worktrees; the last used first.
    public static func scan(_ root: URL) -> [RepoBranch] {
        var found: [String: RepoBranch] = [:]
        for folder in repositories(root, depth: 2) {
            guard let git = gitFolder(folder) else { continue }
            found[git.standardizedFileURL.path] = read(git, of: folder)
            for worktree in folders(git.appending(path: "worktrees")) {
                // Names the worktree's `.git` file. One that was deleted may still be listed.
                guard let file = line(worktree.appending(path: "gitdir")).map({ URL(filePath: $0, relativeTo: worktree) }), FileManager.default.fileExists(atPath: file.path) else { continue }
                found[worktree.standardizedFileURL.path] = read(worktree, of: file.deletingLastPathComponent())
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

    /// Nil when no branch is checked out.
    private static func read(_ git: URL, of folder: URL) -> RepoBranch? {
        let start = "ref: refs/heads/", head = git.appending(path: "HEAD")
        guard let text = line(head), text.hasPrefix(start) else { return nil }
        let dates = [head, git.appending(path: "logs/HEAD")].compactMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.modificationDate] as? Date }
        return RepoBranch(folder: folder.standardizedFileURL.lastPathComponent, name: String(text.dropFirst(start.count)), used: dates.max() ?? .distantPast)
    }

    private static func line(_ file: URL) -> String? {
        (try? String(contentsOf: file, encoding: .utf8))?.split(whereSeparator: \.isNewline).first.map(String.init)
    }

    /// The first issue its name has, of a project there is: "web-2026" in a date is none.
    /// Where there are more projects than were read, one in capitals will do.
    func key(projects: [String], areAll: Bool = true) -> String? {
        let names = projects.map(NSRegularExpression.escapedPattern).joined(separator: "|")
        return (projects.isEmpty ? nil : first("(?<![A-Za-z0-9])(?:\(names))-[0-9]+", .caseInsensitive))?.uppercased()
            ?? (areAll ? nil : first("(?<![A-Za-z0-9])[A-Z][A-Z0-9_]+-[0-9]+"))
    }

    private func first(_ pattern: String, _ options: NSRegularExpression.Options = []) -> String? {
        guard let match = try? NSRegularExpression(pattern: pattern, options: options).firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) else { return nil }
        return Range(match.range, in: name).map { String(name[$0]) }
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
