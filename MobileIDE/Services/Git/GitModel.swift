import Foundation
import Combine
import GitKit

/// Git support for local projects runs against libgit2 so it works without a
/// shell. Cloud projects forward whitelisted commands to the companion server.
@MainActor
final class GitModel: ObservableObject {
    struct Entry: Identifiable, Equatable {
        var id: String { "\(staged ? "s" : "w"):\(path)" }
        let path: String
        let code: String
        let staged: Bool

        var label: String {
            switch code {
            case "A": return "Added"
            case "M": return "Modified"
            case "D": return "Deleted"
            case "R": return "Renamed"
            case "?": return "Untracked"
            default: return "Changed"
            }
        }
    }

    struct CommitSummary: Identifiable, Equatable {
        var id: String { hash }
        let hash: String
        let subject: String
    }

    @Published private(set) var isAvailable = false
    @Published private(set) var branch: String?
    @Published private(set) var entries: [Entry] = []
    @Published private(set) var commits: [CommitSummary] = []
    @Published private(set) var isBusy = false
    @Published private(set) var lastError: String?
    @Published private(set) var isRemote = false
    @Published private(set) var ahead = 0
    @Published private(set) var behind = 0

    private var store: ProjectFileStore?
    private var client: CloudClient?
    private var remoteProjectID: String?
    private var repository: OpaquePointer?

    private var rootPath: String? {
        store?.rootURL?.path
    }

    deinit {
        if let repository {
            git_repository_free(repository)
        }
    }

    // MARK: - Attaching

    func attach(store: ProjectFileStore, workspace: WorkspaceModel) {
        detach()
        self.store = store
        self.isRemote = false
        guard let path = store.rootURL?.path else { return }
        var repo: OpaquePointer?
        let result = git_repository_open(&repo, path)
        if result == 0 {
            repository = repo
            isAvailable = true
        } else {
            isAvailable = FileManager.default.fileExists(atPath: path + "/.git")
            lastError = nil
        }
        if isAvailable { Task { await refresh() } }
    }

    func attachRemote(client: CloudClient, projectID: String) {
        detach()
        self.client = client
        self.remoteProjectID = projectID
        self.isRemote = true
        self.isAvailable = true
        Task { await refresh() }
    }

    func detach() {
        if let repository {
            git_repository_free(repository)
        }
        repository = nil
        store = nil
        client = nil
        remoteProjectID = nil
        branch = nil
        entries = []
        commits = []
        lastError = nil
        isAvailable = false
        isRemote = false
        ahead = 0
        behind = 0
    }

    // MARK: - Refresh

    func refresh() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        lastError = nil
        if isRemote {
            await refreshRemote()
        } else {
            refreshLocal()
        }
    }

    private func refreshLocal() {
        guard let repository else {
            branch = nil
            entries = []
            commits = []
            return
        }
        do {
            branch = try currentBranch(repository)
            entries = try statusEntries(repository)
            commits = try recentCommits(repository, limit: 8)
            ahead = 0
            behind = 0
        } catch {
            lastError = Log.describe(error)
        }
    }

    private func refreshRemote() async {
        guard let client, let remoteProjectID else { return }
        do {
            let status = try await client.execGit(projectID: remoteProjectID, arguments: ["status", "--porcelain=v1", "-b"])
            guard status.code == 0 else {
                lastError = status.stderr.isEmpty ? "git status failed" : status.stderr
                return
            }
            var parsedEntries: [Entry] = []
            var parsedBranch: String?
            var parsedAhead = 0
            var parsedBehind = 0
            for line in status.stdout.components(separatedBy: "\n") where !line.isEmpty {
                if line.hasPrefix("## ") {
                    let header = String(line.dropFirst(3))
                    parsedBranch = header.components(separatedBy: "...").first?
                        .components(separatedBy: " ").last
                    if let range = header.range(of: "[") {
                        let tracking = header[range.upperBound...].components(separatedBy: "]").first ?? ""
                        for token in tracking.components(separatedBy: ",") {
                            let trimmed = token.trimmingCharacters(in: .whitespaces)
                            if trimmed.hasPrefix("ahead ") { parsedAhead = Int(trimmed.dropFirst(6)) ?? 0 }
                            if trimmed.hasPrefix("behind ") { parsedBehind = Int(trimmed.dropFirst(7)) ?? 0 }
                        }
                    }
                    continue
                }
                guard line.count > 2 else { continue }
                let index = line.index(line.startIndex, offsetBy: 0)
                let workIndex = line.index(line.startIndex, offsetBy: 1)
                let stagedCode = String(line[index])
                let workCode = String(line[workIndex])
                let path = String(line.dropFirst(3))
                if stagedCode != " " && stagedCode != "?" {
                    parsedEntries.append(Entry(path: path, code: stagedCode, staged: true))
                }
                if workCode != " " {
                    let code = workCode == "?" ? "?" : workCode
                    if !parsedEntries.contains(where: { $0.path == path && !$0.staged }) {
                        parsedEntries.append(Entry(path: path, code: code, staged: false))
                    }
                }
            }
            branch = parsedBranch ?? branch
            entries = parsedEntries
            ahead = parsedAhead
            behind = parsedBehind
            let log = try await client.execGit(projectID: remoteProjectID, arguments: ["log", "-8", "--pretty=%h%x09%s"])
            if log.code == 0 {
                commits = log.stdout.components(separatedBy: "\n").compactMap { line in
                    let parts = line.components(separatedBy: "\t")
                    guard parts.count >= 2, !parts[0].isEmpty else { return nil }
                    return CommitSummary(hash: parts[0], subject: parts[1])
                }
            }
        } catch {
            lastError = Log.describe(error)
        }
    }

    // MARK: - Actions

    func initializeRepository() async {
        guard !isRemote, let path = rootPath else { return }
        isBusy = true
        defer { isBusy = false }
        var repo: OpaquePointer?
        let result = git_repository_init(&repo, path, 0)
        guard result == 0 else {
            lastError = gitMessage(fallback: "Could not create the repository.")
            return
        }
        repository = repo
        isAvailable = true
        lastError = nil
        refreshLocal()
    }

    func stageAll() async {
        if isRemote {
            await runRemote(["add", "-A"])
            return
        }
        guard let repository else { return }
        isBusy = true
        defer { isBusy = false }
        var index: OpaquePointer?
        guard git_repository_index(&index, repository) == 0, let index else {
            lastError = gitMessage(fallback: "Could not open the index.")
            return
        }
        defer { git_index_free(index) }
        let result = git_index_add_all(index, nil, UInt32(GIT_INDEX_ADD_DEFAULT), nil, nil)
        guard result == 0 else {
            lastError = gitMessage(fallback: "Could not stage changes.")
            return
        }
        guard git_index_write(index) == 0 else {
            lastError = gitMessage(fallback: "Could not save the index.")
            return
        }
        refreshLocal()
    }

    func stage(path: String) async {
        if isRemote {
            await runRemote(["add", "--", path])
            return
        }
        guard let repository else { return }
        isBusy = true
        defer { isBusy = false }
        var index: OpaquePointer?
        guard git_repository_index(&index, repository) == 0, let index else {
            lastError = gitMessage(fallback: "Could not open the index.")
            return
        }
        defer { git_index_free(index) }
        let result = git_index_add_bypath(index, path)
        guard result == 0 else {
            lastError = gitMessage(fallback: "Could not stage \(path).")
            return
        }
        git_index_write(index)
        refreshLocal()
    }

    func commit(message rawMessage: String) async {
        let message = rawMessage.trimmed
        guard !message.isEmpty else {
            lastError = "Write a commit message first."
            return
        }
        if isRemote {
            await runRemote(["commit", "-m", message])
            return
        }
        guard let repository else { return }
        isBusy = true
        defer { isBusy = false }
        var index: OpaquePointer?
        guard git_repository_index(&index, repository) == 0, let index else {
            lastError = gitMessage(fallback: "Could not open the index.")
            return
        }
        defer { git_index_free(index) }
        var treeOID = git_oid()
        guard git_index_write_tree(&treeOID, index) == 0 else {
            lastError = gitMessage(fallback: "Could not write the tree.")
            return
        }
        var tree: OpaquePointer?
        guard git_tree_lookup(&tree, repository, &treeOID) == 0, let tree else {
            lastError = gitMessage(fallback: "Could not read the tree.")
            return
        }
        defer { git_tree_free(tree) }

        var signature: UnsafeMutablePointer<git_signature>?
        guard git_signature_now(&signature, "MobileIDE User", "user@mobileide.local") == 0, let signature else {
            lastError = gitMessage(fallback: "Could not create a signature.")
            return
        }
        defer { git_signature_free(signature) }

        var parent: OpaquePointer?
        var head: OpaquePointer?
        if git_repository_head(&head, repository) == 0, let head {
            git_reference_peel(&parent, head, GIT_OBJECT_COMMIT)
            git_reference_free(head)
        }
        var parents: [OpaquePointer?] = parent.map { [$0] } ?? []
        var commitOID = git_oid()
        let created = parents.withUnsafeMutableBufferPointer { buffer in
            git_commit_create(
                &commitOID, repository, "HEAD", signature, signature, nil, message,
                tree, buffer.count, buffer.baseAddress
            )
        }
        if let parent { git_commit_free(parent) }
        guard created == 0 else {
            lastError = gitMessage(fallback: "Commit failed. Stage changes and try again.")
            return
        }
        lastError = nil
        refreshLocal()
    }

    // MARK: - Remote sync

    func pull() async {
        await runRemote(["pull", "--ff-only"])
    }

    func push() async {
        await runRemote(["push"])
    }

    private func runRemote(_ arguments: [String]) async {
        guard let client, let remoteProjectID else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let result = try await client.execGit(projectID: remoteProjectID, arguments: arguments)
            if result.code != 0 {
                lastError = result.stderr.isEmpty ? "git \(arguments.joined(separator: " ")) failed." : result.stderr
                return
            }
            lastError = nil
            await refreshRemote()
        } catch {
            lastError = Log.describe(error)
        }
    }

    // MARK: - Agent summary

    func currentStatusSummary() async throws -> String {
        await refresh()
        if let lastError { throw GitError.message(lastError) }
        var lines: [String] = []
        if let branch { lines.append("On branch \(branch)") }
        if entries.isEmpty {
            lines.append("Working tree clean.")
        } else {
            lines.append(contentsOf: entries.map { entry in
                "\(entry.staged ? "staged" : "unstaged") \(entry.code) \(entry.path)"
            })
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - libgit2 helpers

    private func currentBranch(_ repository: OpaquePointer) throws -> String? {
        var reference: OpaquePointer?
        if git_repository_head(&reference, repository) == 0, let reference {
            defer { git_reference_free(reference) }
            if let name = git_reference_shorthand(reference) {
                return String(cString: name)
            }
        }
        if let rootPath,
           let head = try? String(contentsOfFile: rootPath + "/.git/HEAD", encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines),
           head.hasPrefix("ref: refs/heads/") {
            return String(head.dropFirst("ref: refs/heads/".count))
        }
        return nil
    }

    private func statusEntries(_ repository: OpaquePointer) throws -> [Entry] {
        var options = git_status_options()
        guard git_status_options_init(&options, UInt32(GIT_STATUS_OPTIONS_VERSION)) == 0 else {
            throw GitError.message("Could not read git status.")
        }
        options.flags = UInt32((1 << 0) | (1 << 4))
        var list: OpaquePointer?
        guard git_status_list_new(&list, repository, &options) == 0, let list else {
            throw GitError.message(gitMessage(fallback: "Could not read git status."))
        }
        defer { git_status_list_free(list) }
        var result: [Entry] = []
        for index in 0..<git_status_list_entrycount(list) {
            guard let entry = git_status_byindex(list, index) else { continue }
            let status = entry.pointee.status
            let delta = entry.pointee.index_to_workdir ?? entry.pointee.head_to_index
            guard let pathPointer = delta?.pointee.new_file.path ?? delta?.pointee.old_file.path else { continue }
            let path = String(cString: pathPointer)
            let flags = status.rawValue
            let indexBits = flags & 0b11111
            let workBits = flags & (0b11111 << 7)
            if indexBits != 0 {
                result.append(Entry(path: path, code: code(for: Int(indexBits)), staged: true))
            }
            if workBits != 0 {
                result.append(Entry(path: path, code: code(for: Int(workBits >> 7)), staged: false))
            }
        }
        return result
    }

    private func code(for bits: Int) -> String {
        if bits & 1 != 0 { return "A" }
        if bits & (1 << 1) != 0 { return "M" }
        if bits & (1 << 2) != 0 { return "D" }
        if bits & (1 << 3) != 0 { return "R" }
        return "M"
    }

    private func recentCommits(_ repository: OpaquePointer, limit: Int) throws -> [CommitSummary] {
        var walker: OpaquePointer?
        guard git_revwalk_new(&walker, repository) == 0, let walker else { return [] }
        defer { git_revwalk_free(walker) }
        guard git_revwalk_push_head(walker) == 0 else { return [] }
        git_revwalk_sorting(walker, UInt32(GIT_SORT_TOPOLOGICAL.rawValue | GIT_SORT_TIME.rawValue))
        var result: [CommitSummary] = []
        var oid = git_oid()
        while result.count < limit, git_revwalk_next(&oid, walker) == 0 {
            var commit: OpaquePointer?
            guard git_commit_lookup(&commit, repository, &oid) == 0, let commit else { continue }
            defer { git_commit_free(commit) }
            let hash = String(cString: git_oid_tostr_s(&oid))
            let message = git_commit_summary(commit).map { String(cString: $0) } ?? ""
            result.append(CommitSummary(hash: String(hash.prefix(8)), subject: message))
        }
        return result
    }

    private func gitMessage(fallback: String) -> String {
        guard let error = git_error_last(), let message = error.pointee.message else { return fallback }
        return String(cString: message)
    }
}

enum GitError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let message): return message
        }
    }
}
