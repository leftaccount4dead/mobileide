import Foundation

enum AppPaths {
    static var applicationSupport: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return url.appendingPathComponent("MobileIDE", isDirectory: true)
    }

    /// The app's Documents folder. With `UIFileSharingEnabled` and
    /// `LSSupportsOpeningDocumentsInPlace`, iOS shows this as
    /// **On My iPhone → MobileIDE** in the Files app.
    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// Default home for user projects, visible in Files so desktop-style
    /// workflows (create a folder, drop files in, open it here) work.
    static var projectsRoot: URL {
        documents.appendingPathComponent("Projects", isDirectory: true)
    }

    static var database: URL {
        applicationSupport.appendingPathComponent("mobileide.sqlite")
    }

    /// Scratch space for imported archives and cloud downloads.
    static var workspace: URL {
        applicationSupport.appendingPathComponent("Workspace", isDirectory: true)
    }

    static var cache: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MobileIDE", isDirectory: true)
    }

    /// The app container root. Paths inside it move when the app is updated or
    /// re-signed, so projects store them relative to this URL.
    static var home: URL {
        URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    }

    /// Converts a URL inside the container into a portable relative path.
    /// Returns nil for URLs outside the container.
    static func internalPath(for url: URL) -> String? {
        let root = home.standardizedFileURL.path
        let target = url.standardizedFileURL.path
        guard target == root || target.hasPrefix(root + "/") else { return nil }
        guard target != root else { return "" }
        return String(target.dropFirst(root.count + 1))
    }

    static func url(forInternalPath path: String) -> URL {
        path.isEmpty ? home : home.appendingPathComponent(path)
    }

    static func prepare() throws {
        for directory in [applicationSupport, workspace, cache, projectsRoot] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        seedProjectsFolderIfNeeded()
    }

    /// Adds a short note the first time the Projects folder is created so the
    /// folder is never empty in Files, and explains where it lives.
    private static func seedProjectsFolderIfNeeded() {
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: projectsRoot.path)) ?? []
        guard entries.isEmpty else { return }
        let note = projectsRoot.appendingPathComponent("Welcome.md")
        let text = """
        # MobileIDE Projects

        This folder lives in **Files → On My iPhone → MobileIDE → Projects**.

        - Create folders here in the Files app, then open them in MobileIDE.
        - “New project” creates its folder here by default.
        - Files are edited in place. MobileIDE never copies or uploads them.

        You can delete this note whenever you like.
        """
        try? text.write(to: note, atomically: true, encoding: .utf8)
    }
}

// MARK: - Projects

@MainActor
final class ProjectRepository {
    private let db: Database
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(db: Database) {
        self.db = db
    }

    func all() throws -> [IDEProject] {
        let rows = try db.rows("SELECT * FROM projects ORDER BY pinned DESC, opened_at DESC;")
        return rows.compactMap(decode)
    }

    func save(_ project: IDEProject) throws {
        let cloudJSON: String?
        if let cloud = project.cloud, let data = try? encoder.encode(cloud) {
            cloudJSON = String(data: data, encoding: .utf8)
        } else {
            cloudJSON = nil
        }
        try db.run("""
        INSERT INTO projects (id, name, kind, bookmark, path_hint, cloud_json, created_at, opened_at, pinned, color_index, internal_path)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            name = excluded.name,
            kind = excluded.kind,
            bookmark = excluded.bookmark,
            path_hint = excluded.path_hint,
            cloud_json = excluded.cloud_json,
            opened_at = excluded.opened_at,
            pinned = excluded.pinned,
            color_index = excluded.color_index,
            internal_path = excluded.internal_path;
        """, [
            .text(project.id.uuidString),
            .text(project.name),
            .text(project.kind.rawValue),
            project.bookmark.map { .data($0) } ?? .null,
            project.pathHint.map { .text($0) } ?? .null,
            cloudJSON.map { .text($0) } ?? .null,
            .double(project.createdAt.timeIntervalSince1970),
            .double(project.openedAt.timeIntervalSince1970),
            .int(project.pinned ? 1 : 0),
            .int(project.colorIndex),
            project.internalPath.map { .text($0) } ?? .null,
        ])
    }

    func delete(id: UUID) throws {
        try db.run("DELETE FROM projects WHERE id = ?;", [.text(id.uuidString)])
        try db.run("DELETE FROM conversations WHERE project_id = ?;", [.text(id.uuidString)])
    }

    private func decode(_ row: [String: SQLValue]) -> IDEProject? {
        guard let idString = row.string("id"), let id = UUID(uuidString: idString),
              let name = row.string("name"),
              let kindString = row.string("kind"), let kind = ProjectKind(rawValue: kindString) else {
            return nil
        }
        var cloud: CloudWorkspaceRef?
        if let json = row.string("cloud_json"), let data = json.data(using: .utf8) {
            cloud = try? decoder.decode(CloudWorkspaceRef.self, from: data)
        }
        return IDEProject(
            id: id,
            name: name,
            kind: kind,
            bookmark: row.data("bookmark"),
            pathHint: row.string("path_hint"),
            cloud: cloud,
            createdAt: Date(timeIntervalSince1970: row.double("created_at") ?? 0),
            openedAt: Date(timeIntervalSince1970: row.double("opened_at") ?? 0),
            pinned: (row.int("pinned") ?? 0) == 1,
            colorIndex: row.int("color_index") ?? 0,
            internalPath: row.string("internal_path")
        )
    }
}

// MARK: - Providers

@MainActor
final class ProviderRepository {
    private let db: Database

    init(db: Database) {
        self.db = db
    }

    func all() throws -> [AIProvider] {
        try db.rows("SELECT * FROM providers ORDER BY created_at ASC;").compactMap(decode)
    }

    func save(_ provider: AIProvider) throws {
        try db.run("""
        INSERT INTO providers (id, name, format, base_url, model, temperature, max_tokens, context_limit,
                               extra_headers, cost_input, cost_output, created_at, last_checked_at, last_status,
                               client_identity, user_agent)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            name = excluded.name,
            format = excluded.format,
            base_url = excluded.base_url,
            model = excluded.model,
            temperature = excluded.temperature,
            max_tokens = excluded.max_tokens,
            context_limit = excluded.context_limit,
            extra_headers = excluded.extra_headers,
            cost_input = excluded.cost_input,
            cost_output = excluded.cost_output,
            last_checked_at = excluded.last_checked_at,
            last_status = excluded.last_status,
            client_identity = excluded.client_identity,
            user_agent = excluded.user_agent;
        """, [
            .text(provider.id.uuidString),
            .text(provider.name),
            .text(provider.format.rawValue),
            .text(provider.baseURL),
            .text(provider.model),
            .double(provider.temperature),
            .int(provider.maxTokens),
            .int(provider.contextLimit),
            .text(provider.extraHeadersJSON),
            .double(provider.inputCostPerMillion),
            .double(provider.outputCostPerMillion),
            .double(provider.createdAt.timeIntervalSince1970),
            provider.lastCheckedAt.map { .double($0.timeIntervalSince1970) } ?? .null,
            provider.lastStatus.map { .text($0) } ?? .null,
            .text(provider.clientIdentity.rawValue),
            .text(provider.userAgent),
        ])
    }

    func delete(id: UUID) throws {
        try db.run("DELETE FROM providers WHERE id = ?;", [.text(id.uuidString)])
    }

    private func decode(_ row: [String: SQLValue]) -> AIProvider? {
        guard let idString = row.string("id"), let id = UUID(uuidString: idString),
              let name = row.string("name"),
              let formatString = row.string("format"), let format = ProviderFormat(rawValue: formatString) else {
            return nil
        }
        return AIProvider(
            id: id,
            name: name,
            format: format,
            baseURL: row.string("base_url") ?? "",
            model: row.string("model") ?? "",
            temperature: row.double("temperature") ?? 0.2,
            maxTokens: row.int("max_tokens") ?? 4096,
            contextLimit: row.int("context_limit") ?? 128_000,
            extraHeadersJSON: row.string("extra_headers") ?? "{}",
            inputCostPerMillion: row.double("cost_input") ?? 0,
            outputCostPerMillion: row.double("cost_output") ?? 0,
            createdAt: Date(timeIntervalSince1970: row.double("created_at") ?? 0),
            lastCheckedAt: row.double("last_checked_at").map { Date(timeIntervalSince1970: $0) },
            lastStatus: row.string("last_status"),
            clientIdentity: row.string("client_identity").flatMap(ClientIdentity.init(rawValue:)) ?? .mobileIDE,
            userAgent: row.string("user_agent") ?? ""
        )
    }
}

// MARK: - Conversations

struct Conversation: Identifiable, Equatable {
    var id: UUID
    var projectID: UUID?
    var title: String
    var createdAt: Date
    var updatedAt: Date
}

@MainActor
final class ChatRepository {
    private let db: Database
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(db: Database) {
        self.db = db
    }

    func conversation(for projectID: UUID?, createIfNeeded title: String = "New session") throws -> Conversation {
        if let existing = try latestConversation(projectID: projectID) {
            return existing
        }
        let conversation = Conversation(
            id: UUID(),
            projectID: projectID,
            title: title,
            createdAt: Date(),
            updatedAt: Date()
        )
        try db.run(
            "INSERT INTO conversations (id, project_id, title, created_at, updated_at) VALUES (?, ?, ?, ?, ?);",
            [
                .text(conversation.id.uuidString),
                projectID.map { .text($0.uuidString) } ?? .null,
                .text(conversation.title),
                .double(conversation.createdAt.timeIntervalSince1970),
                .double(conversation.updatedAt.timeIntervalSince1970),
            ]
        )
        return conversation
    }

    func newConversation(projectID: UUID?, title: String) throws -> Conversation {
        let conversation = Conversation(
            id: UUID(),
            projectID: projectID,
            title: title,
            createdAt: Date(),
            updatedAt: Date()
        )
        try db.run(
            "INSERT INTO conversations (id, project_id, title, created_at, updated_at) VALUES (?, ?, ?, ?, ?);",
            [
                .text(conversation.id.uuidString),
                projectID.map { .text($0.uuidString) } ?? .null,
                .text(conversation.title),
                .double(conversation.createdAt.timeIntervalSince1970),
                .double(conversation.updatedAt.timeIntervalSince1970),
            ]
        )
        return conversation
    }

    func latestConversation(projectID: UUID?) throws -> Conversation? {
        let rows: [[String: SQLValue]]
        if let projectID {
            rows = try db.rows(
                "SELECT * FROM conversations WHERE project_id = ? ORDER BY updated_at DESC LIMIT 1;",
                [.text(projectID.uuidString)]
            )
        } else {
            rows = try db.rows(
                "SELECT * FROM conversations WHERE project_id IS NULL ORDER BY updated_at DESC LIMIT 1;"
            )
        }
        return rows.first.flatMap(decodeConversation)
    }

    func conversations(projectID: UUID?) throws -> [Conversation] {
        let rows: [[String: SQLValue]]
        if let projectID {
            rows = try db.rows(
                "SELECT * FROM conversations WHERE project_id = ? ORDER BY updated_at DESC;",
                [.text(projectID.uuidString)]
            )
        } else {
            rows = try db.rows("SELECT * FROM conversations WHERE project_id IS NULL ORDER BY updated_at DESC;")
        }
        return rows.compactMap(decodeConversation)
    }

    func messages(conversationID: UUID) throws -> [ChatMessage] {
        try db.rows(
            "SELECT * FROM messages WHERE conversation_id = ? ORDER BY created_at ASC;",
            [.text(conversationID.uuidString)]
        ).compactMap(decodeMessage)
    }

    func save(_ message: ChatMessage, conversationID: UUID) throws {
        let toolCallsJSON = (try? encoder.encode(message.toolCalls)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        try db.run("""
        INSERT INTO messages (id, conversation_id, role, content, tool_calls, tool_call_id, created_at,
                              provider_name, model_name, input_tokens, output_tokens, is_error)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            content = excluded.content,
            tool_calls = excluded.tool_calls,
            input_tokens = excluded.input_tokens,
            output_tokens = excluded.output_tokens,
            is_error = excluded.is_error;
        """, [
            .text(message.id.uuidString),
            .text(conversationID.uuidString),
            .text(message.role.rawValue),
            .text(message.content),
            .text(toolCallsJSON),
            message.toolCallID.map { .text($0) } ?? .null,
            .double(message.createdAt.timeIntervalSince1970),
            message.providerName.map { .text($0) } ?? .null,
            message.modelName.map { .text($0) } ?? .null,
            message.inputTokens.map { .int($0) } ?? .null,
            message.outputTokens.map { .int($0) } ?? .null,
            .int(message.isError ? 1 : 0),
        ])
        try db.run(
            "UPDATE conversations SET updated_at = ? WHERE id = ?;",
            [.double(Date().timeIntervalSince1970), .text(conversationID.uuidString)]
        )
    }

    func deleteMessages(conversationID: UUID) throws {
        try db.run("DELETE FROM messages WHERE conversation_id = ?;", [.text(conversationID.uuidString)])
    }

    func delete(conversationID: UUID) throws {
        try db.run("DELETE FROM conversations WHERE id = ?;", [.text(conversationID.uuidString)])
    }

    func rename(conversationID: UUID, title: String) throws {
        try db.run(
            "UPDATE conversations SET title = ? WHERE id = ?;",
            [.text(title), .text(conversationID.uuidString)]
        )
    }

    private func decodeConversation(_ row: [String: SQLValue]) -> Conversation? {
        guard let idString = row.string("id"), let id = UUID(uuidString: idString) else { return nil }
        return Conversation(
            id: id,
            projectID: row.string("project_id").flatMap(UUID.init(uuidString:)),
            title: row.string("title") ?? "Session",
            createdAt: Date(timeIntervalSince1970: row.double("created_at") ?? 0),
            updatedAt: Date(timeIntervalSince1970: row.double("updated_at") ?? 0)
        )
    }

    private func decodeMessage(_ row: [String: SQLValue]) -> ChatMessage? {
        guard let idString = row.string("id"), let id = UUID(uuidString: idString),
              let roleString = row.string("role"), let role = ChatRole(rawValue: roleString) else {
            return nil
        }
        var calls: [ToolCall] = []
        if let json = row.string("tool_calls"), let data = json.data(using: .utf8) {
            calls = (try? decoder.decode([ToolCall].self, from: data)) ?? []
        }
        return ChatMessage(
            id: id,
            role: role,
            content: row.string("content") ?? "",
            toolCalls: calls,
            toolCallID: row.string("tool_call_id"),
            createdAt: Date(timeIntervalSince1970: row.double("created_at") ?? 0),
            providerName: row.string("provider_name"),
            modelName: row.string("model_name"),
            inputTokens: row.int("input_tokens"),
            outputTokens: row.int("output_tokens"),
            isError: (row.int("is_error") ?? 0) == 1
        )
    }
}
