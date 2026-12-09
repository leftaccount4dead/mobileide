import Foundation

struct AgentToolResult {
    var output: String
    var isError: Bool = false
    var changedFile: String?
}

/// Stages agent file mutations in memory until the user approves them.
/// Reads see the staged content so multi-step edits compose correctly.
@MainActor
final class ChangeStager {
    weak var dataSource: ProjectDataSource?
    private(set) var staged: [String: FileChange] = [:]

    var changes: [FileChange] {
        staged.values.sorted { $0.relativePath < $1.relativePath }
    }

    func reset() {
        staged.removeAll()
    }

    func stagedContent(for path: String) -> String? {
        guard let change = staged[path] else { return nil }
        return change.proposedContent
    }

    func read(_ path: String) async throws -> String {
        if let staged = stagedContent(for: path) {
            return staged
        }
        if staged[path]?.kind == .delete {
            throw FileServiceError.notFound(path)
        }
        guard let dataSource else { throw AIError.notConfigured("No project is open.") }
        return try await dataSource.read(path)
    }

    func stageWrite(path: String, content: String) async throws -> FileChange {
        guard let dataSource else { throw AIError.notConfigured("No project is open.") }
        let existed = await dataSource.fileExists(path)
        let original = existed ? try? await read(path) : nil
        let kind: FileChange.Kind = existed ? .modify : .create
        let change = FileChange.make(path: path, kind: kind, original: original, proposed: content)
        staged[path] = change
        return change
    }

    func stageDelete(path: String) async throws -> FileChange {
        let original = try? await read(path)
        let change = FileChange.make(path: path, kind: .delete, original: original, proposed: nil)
        staged[path] = change
        return change
    }

    func stageReplace(path: String, oldString: String, newString: String) async throws -> FileChange {
        guard !oldString.isEmpty else {
            throw AIError.unsupported("The old_string argument was empty. Use write_file for new files.")
        }
        let current = try await read(path)
        let occurrences = current.components(separatedBy: oldString).count - 1
        if occurrences == 0 {
            throw AIError.unsupported("old_string was not found in \(path). Re-read the file and try again.")
        }
        if occurrences > 1 {
            throw AIError.unsupported("old_string appears \(occurrences) times in \(path). Include more surrounding lines so the replacement is unique.")
        }
        guard let range = current.range(of: oldString) else {
            throw AIError.unsupported("old_string was not found in \(path).")
        }
        let updated = current.replacingCharacters(in: range, with: newString)
        return try await stageWrite(path: path, content: updated)
    }

    func discard(paths: Set<String>) {
        for path in paths { staged.removeValue(forKey: path) }
    }

    func discardAll() {
        staged.removeAll()
    }
}

/// Tool definitions handed to the model plus their local implementations.
@MainActor
final class AgentToolbox {
    static let definitions: [AIToolDefinition] = [
        AIToolDefinition(
            name: "list_files",
            description: "List files and folders in the project. Paths are relative to the project root. Use depth 1-3.",
            parameters: [
                "type": "object",
                "properties": [
                    "path": ["type": "string", "description": "Relative directory path; omit for the root."],
                    "depth": ["type": "integer", "description": "How many levels to show (1-4)."],
                ],
                "required": [],
            ]
        ),
        AIToolDefinition(
            name: "read_file",
            description: "Read a UTF-8 text file from the project. Returns the file content with a header showing the path.",
            parameters: [
                "type": "object",
                "properties": [
                    "path": ["type": "string", "description": "Relative file path."],
                    "start_line": ["type": "integer", "description": "Optional 1-based first line."],
                    "end_line": ["type": "integer", "description": "Optional 1-based last line."],
                ],
                "required": ["path"],
            ]
        ),
        AIToolDefinition(
            name: "search_code",
            description: "Case-insensitive text search across project files. Returns matching file, line number and preview.",
            parameters: [
                "type": "object",
                "properties": [
                    "query": ["type": "string", "description": "Text to search for."],
                ],
                "required": ["query"],
            ]
        ),
        AIToolDefinition(
            name: "write_file",
            description: "Create or fully replace a text file. Provide the complete new file content. Changes are staged for user review and are not written until approved.",
            parameters: [
                "type": "object",
                "properties": [
                    "path": ["type": "string", "description": "Relative file path."],
                    "content": ["type": "string", "description": "The complete new file content."],
                ],
                "required": ["path", "content"],
            ]
        ),
        AIToolDefinition(
            name: "replace_in_file",
            description: "Replace one unique occurrence of old_string with new_string in a file. Use exact text from read_file. Changes are staged for review.",
            parameters: [
                "type": "object",
                "properties": [
                    "path": ["type": "string", "description": "Relative file path."],
                    "old_string": ["type": "string", "description": "Exact existing text, unique in the file."],
                    "new_string": ["type": "string", "description": "Replacement text."],
                ],
                "required": ["path", "old_string", "new_string"],
            ]
        ),
        AIToolDefinition(
            name: "delete_file",
            description: "Stage a file deletion. Requires explicit user approval before anything is removed.",
            parameters: [
                "type": "object",
                "properties": [
                    "path": ["type": "string", "description": "Relative file path."],
                ],
                "required": ["path"],
            ]
        ),
        AIToolDefinition(
            name: "create_directory",
            description: "Create a directory inside the project. Safe and applied immediately.",
            parameters: [
                "type": "object",
                "properties": [
                    "path": ["type": "string", "description": "Relative directory path."],
                ],
                "required": ["path"],
            ]
        ),
        AIToolDefinition(
            name: "git_status",
            description: "Show the current Git branch and changed files for the project, when Git is available.",
            parameters: ["type": "object", "properties": [:], "required": []]
        ),
    ]

    private let stager: ChangeStager
    private let workspace: WorkspaceModel
    private weak var git: GitModel?

    init(stager: ChangeStager, workspace: WorkspaceModel, git: GitModel?) {
        self.stager = stager
        self.workspace = workspace
        self.git = git
    }

    func execute(_ call: ToolCall) async -> AgentToolResult {
        guard let arguments = Self.decodeArguments(call.argumentsJSON) else {
            return AgentToolResult(output: "Invalid JSON arguments for \(call.name).", isError: true)
        }
        do {
            switch call.name {
            case "list_files":
                return try await listFiles(arguments: arguments)
            case "read_file":
                return try await readFile(arguments: arguments)
            case "search_code":
                return try await searchCode(arguments: arguments)
            case "write_file":
                return try await writeFile(arguments: arguments)
            case "replace_in_file":
                return try await replaceInFile(arguments: arguments)
            case "delete_file":
                return try await deleteFile(arguments: arguments)
            case "create_directory":
                return try await createDirectory(arguments: arguments)
            case "git_status":
                return await gitStatus()
            default:
                return AgentToolResult(output: "Unknown tool “\(call.name)”.", isError: true)
            }
        } catch {
            return AgentToolResult(output: Log.describe(error), isError: true)
        }
    }

    // MARK: - Tools

    private func listFiles(arguments: [String: Any]) async throws -> AgentToolResult {
        let requested = (arguments["path"] as? String) ?? ""
        let depth = min(max((arguments["depth"] as? Int) ?? 2, 1), 4)
        let path = try AgentPath.normalize(requested)
        let tree = try await workspace.dataSource.loadTree()

        guard var node = AgentPath.find(path, in: tree) else {
            return AgentToolResult(output: "No such directory: \(path.isEmpty ? "/" : path)", isError: true)
        }
        if !node.isDirectory {
            return AgentToolResult(output: "\(path) is a file. Use read_file.")
        }
        node = AgentPath.trim(node, toDepth: depth)
        var lines: [String] = ["\(workspace.dataSource.displayName)/\(path)"]
        AgentPath.render(node, into: &lines, prefix: "", depth: depth)
        return AgentToolResult(output: lines.prefix(600).joined(separator: "\n"))
    }

    private func readFile(arguments: [String: Any]) async throws -> AgentToolResult {
        guard let rawPath = arguments["path"] as? String else {
            return AgentToolResult(output: "read_file requires a path.", isError: true)
        }
        let path = try AgentPath.normalize(rawPath)
        let content = try await stager.read(path)
        var lines = content.components(separatedBy: "\n")
        if let start = arguments["start_line"] as? Int, start > 0 {
            lines = Array(lines.dropFirst(min(start - 1, lines.count)))
        }
        if let end = arguments["end_line"] as? Int, end > 0 {
            lines = Array(lines.prefix(max(0, end - (arguments["start_line"] as? Int ?? 1) + 1)))
        }
        var output = lines.joined(separator: "\n")
        if output.count > 120_000 {
            output = String(output.prefix(120_000))
            output += "\n… [truncated; read a specific line range for the rest]"
        }
        let note = stager.staged[path] != nil ? " (staged, not yet applied)" : ""
        return AgentToolResult(output: "\(path)\(note)\n---\n\(output)")
    }

    private func searchCode(arguments: [String: Any]) async throws -> AgentToolResult {
        guard let query = arguments["query"] as? String, !query.trimmed.isEmpty else {
            return AgentToolResult(output: "search_code requires a non-empty query.", isError: true)
        }
        let matches = try await workspace.dataSource.search(query)
        if matches.isEmpty { return AgentToolResult(output: "No matches for “\(query)”.") }
        let lines = matches.prefix(80).map { "\($0.path):\($0.line): \($0.preview)" }
        return AgentToolResult(output: lines.joined(separator: "\n"))
    }

    private func writeFile(arguments: [String: Any]) async throws -> AgentToolResult {
        guard let rawPath = arguments["path"] as? String else {
            return AgentToolResult(output: "write_file requires a path.", isError: true)
        }
        guard let content = arguments["content"] as? String else {
            return AgentToolResult(output: "write_file requires content.", isError: true)
        }
        let path = try AgentPath.normalize(rawPath)
        guard !path.isEmpty else { return AgentToolResult(output: "Provide a file path.", isError: true) }
        guard !AgentPath.isBinaryPath(path) else {
            return AgentToolResult(output: "Refusing to write a binary file: \(path).", isError: true)
        }
        guard content.utf8.count <= 1_500_000 else {
            return AgentToolResult(output: "The content is too large (limit 1.5 MB).", isError: true)
        }
        let change = try await stager.stageWrite(path: path, content: content)
        return AgentToolResult(
            output: "Staged \(change.kind.rawValue) for \(path) (+\(change.addedLines) −\(change.removedLines)). The user must approve before it is written.",
            changedFile: path
        )
    }

    private func replaceInFile(arguments: [String: Any]) async throws -> AgentToolResult {
        guard let rawPath = arguments["path"] as? String,
              let oldString = arguments["old_string"] as? String,
              let newString = arguments["new_string"] as? String else {
            return AgentToolResult(output: "replace_in_file requires path, old_string and new_string.", isError: true)
        }
        let path = try AgentPath.normalize(rawPath)
        let change = try await stager.stageReplace(path: path, oldString: oldString, newString: newString)
        return AgentToolResult(
            output: "Staged update for \(path) (+\(change.addedLines) −\(change.removedLines)). Awaiting user approval.",
            changedFile: path
        )
    }

    private func deleteFile(arguments: [String: Any]) async throws -> AgentToolResult {
        guard let rawPath = arguments["path"] as? String else {
            return AgentToolResult(output: "delete_file requires a path.", isError: true)
        }
        let path = try AgentPath.normalize(rawPath)
        guard !path.isEmpty else { return AgentToolResult(output: "Refusing to delete the project root.", isError: true) }
        _ = try await stager.stageDelete(path: path)
        return AgentToolResult(
            output: "Staged deletion of \(path). The user must approve destructive changes.",
            changedFile: path
        )
    }

    private func createDirectory(arguments: [String: Any]) async throws -> AgentToolResult {
        guard let rawPath = arguments["path"] as? String else {
            return AgentToolResult(output: "create_directory requires a path.", isError: true)
        }
        let path = try AgentPath.normalize(rawPath)
        guard !path.isEmpty else { return AgentToolResult(output: "Provide a directory path.", isError: true) }
        try await workspace.dataSource.createDirectory(path)
        return AgentToolResult(output: "Created directory \(path).")
    }

    private func gitStatus() async -> AgentToolResult {
        guard let git, git.isAvailable else {
            return AgentToolResult(output: "Git is not initialized for this project. The user can initialize a repository from the IDE's Git panel.", isError: true)
        }
        do {
            let status = try await git.currentStatusSummary()
            return AgentToolResult(output: status)
        } catch {
            return AgentToolResult(output: Log.describe(error), isError: true)
        }
    }

    private static func decodeArguments(_ json: String) -> [String: Any]? {
        guard let data = json.data(using: .utf8) else { return nil }
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return object
        }
        return [:]
    }
}

enum AgentPath {
    static func normalize(_ path: String) throws -> String {
        let trimmed = path.trimmed
        if trimmed.isEmpty { return "" }
        if trimmed.hasPrefix("/") {
            throw AIError.unsupported("Use paths relative to the project root, without a leading slash.")
        }
        let components = trimmed.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        var cleaned: [String] = []
        for component in components {
            if component == ".." {
                throw AIError.unsupported("Path traversal is not allowed: \(path)")
            }
            if component == "." {
                continue
            }
            if component == ".git" {
                throw AIError.unsupported("The .git directory is off-limits to the agent.")
            }
            cleaned.append(component)
        }
        return cleaned.joined(separator: "/")
    }

    static func isBinaryPath(_ path: String) -> Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        let binaries: Set<String> = [
            "png", "jpg", "jpeg", "gif", "webp", "heic", "pdf", "zip", "gz", "tar",
            "mp4", "mov", "mp3", "wav", "woff", "woff2", "ttf", "otf", "dylib", "a",
            "framework", "xcframework", "car", "sqlite", "db",
        ]
        return binaries.contains(ext)
    }

    static func find(_ path: String, in node: FileNode) -> FileNode? {
        if path.isEmpty { return node }
        if node.path == path { return node }
        guard let children = node.children else { return nil }
        for child in children {
            if let found = find(path, in: child) { return found }
        }
        return nil
    }

    static func trim(_ node: FileNode, toDepth depth: Int) -> FileNode {
        guard depth > 0, let children = node.children else {
            return FileNode(
                id: node.id, name: node.name, path: node.path, isDirectory: node.isDirectory,
                size: node.size, modifiedAt: node.modifiedAt, children: node.isDirectory ? [] : nil
            )
        }
        let trimmed = children.map { trim($0, toDepth: depth - 1) }
        return FileNode(
            id: node.id, name: node.name, path: node.path, isDirectory: node.isDirectory,
            size: node.size, modifiedAt: node.modifiedAt, children: trimmed
        )
    }

    static func render(_ node: FileNode, into lines: inout [String], prefix: String, depth: Int) {
        guard depth > 0, let children = node.children else { return }
        let sorted = children.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            return lhs.name < rhs.name
        }
        for (index, child) in sorted.enumerated() {
            let isLast = index == sorted.count - 1
            lines.append(prefix + (isLast ? "└── " : "├── ") + child.name + (child.isDirectory ? "/" : ""))
            if child.isDirectory {
                render(child, into: &lines, prefix: prefix + (isLast ? "    " : "│   "), depth: depth - 1)
            }
        }
    }
}
