import Foundation

// MARK: - Projects

enum ProjectKind: String, Codable, CaseIterable, Identifiable {
    case local
    case cloud

    var id: String { rawValue }

    var label: String {
        switch self {
        case .local: return "On this iPhone"
        case .cloud: return "Cloud workspace"
        }
    }

    var symbol: String {
        switch self {
        case .local: return "iphone"
        case .cloud: return "cloud.fill"
        }
    }
}

/// A project the user has opened. Local projects keep a security-scoped bookmark
/// so access survives relaunches; cloud projects store the workspace descriptor.
///
/// Folders that live inside the app's own container (the visible `Projects`
/// folder, extracted archives) use `internalPath` instead of a bookmark. The
/// container directory is renamed on reinstall/update, so an absolute bookmark
/// would break; a path relative to the container survives.
struct IDEProject: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var kind: ProjectKind
    var bookmark: Data?
    var pathHint: String?
    var cloud: CloudWorkspaceRef?
    var createdAt: Date
    var openedAt: Date
    var pinned: Bool
    var colorIndex: Int
    /// Path relative to the app container, e.g. `Documents/Projects`.
    var internalPath: String?

    init(
        id: UUID = UUID(),
        name: String,
        kind: ProjectKind,
        bookmark: Data? = nil,
        pathHint: String? = nil,
        cloud: CloudWorkspaceRef? = nil,
        createdAt: Date = Date(),
        openedAt: Date = Date(),
        pinned: Bool = false,
        colorIndex: Int = 0,
        internalPath: String? = nil
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.bookmark = bookmark
        self.pathHint = pathHint
        self.cloud = cloud
        self.createdAt = createdAt
        self.openedAt = openedAt
        self.pinned = pinned
        self.colorIndex = colorIndex
        self.internalPath = internalPath
    }

    var subtitle: String {
        switch kind {
        case .local:
            if let internalPath {
                if internalPath.hasPrefix("Documents/") {
                    let tail = String(internalPath.dropFirst("Documents/".count))
                    return tail.isEmpty ? "On My iPhone" : "On My iPhone · \(tail)"
                }
                return "App storage · \(internalPath.split(separator: "/").last ?? "")"
            }
            return pathHint ?? "Local folder"
        case .cloud:
            return cloud?.displayName ?? "Cloud workspace"
        }
    }
}

/// Points at a project living on the user's own companion server.
struct CloudWorkspaceRef: Codable, Equatable, Hashable {
    var serverURL: String
    var projectID: String
    var displayName: String
}

// MARK: - Files

struct FileNode: Identifiable, Hashable {
    let id: String
    let name: String
    let path: String
    let isDirectory: Bool
    let size: Int
    let modifiedAt: Date?
    var children: [FileNode]?

    var fileExtension: String { (name as NSString).pathExtension.lowercased() }

    var symbol: String {
        if isDirectory { return "folder.fill" }
        switch LanguageDetector.language(forExtension: fileExtension) {
        case .swift: return "swift"
        case .javascript, .typescript, .json: return "curlybraces"
        case .html: return "chevron.left.forwardslash.chevron.right"
        case .css, .scss: return "paintpalette"
        case .python: return "chevron.left.forwardslash.chevron.right"
        case .markdown: return "text.alignleft"
        case .shell: return "terminal"
        case .image: return "photo"
        default: return "doc.text"
        }
    }
}

enum EditorLanguage: String, CaseIterable, Codable, Identifiable {
    case plaintext
    case swift
    case javascript
    case typescript
    case html
    case css
    case scss
    case python
    case java
    case c
    case cpp
    case rust
    case json
    case markdown
    case yaml
    case php
    case go
    case shell
    case sql
    case xml
    case image

    var id: String { rawValue }

    var label: String {
        switch self {
        case .plaintext: return "Plain text"
        case .swift: return "Swift"
        case .javascript: return "JavaScript"
        case .typescript: return "TypeScript"
        case .html: return "HTML"
        case .css: return "CSS"
        case .scss: return "SCSS"
        case .python: return "Python"
        case .java: return "Java"
        case .c: return "C"
        case .cpp: return "C++"
        case .rust: return "Rust"
        case .json: return "JSON"
        case .markdown: return "Markdown"
        case .yaml: return "YAML"
        case .php: return "PHP"
        case .go: return "Go"
        case .shell: return "Shell"
        case .sql: return "SQL"
        case .xml: return "XML"
        case .image: return "Image"
        }
    }

    /// The CodeMirror language id understood by the bundled web editor.
    var codeMirrorID: String {
        switch self {
        case .plaintext: return "plaintext"
        case .swift: return "swift"
        case .javascript: return "javascript"
        case .typescript: return "typescript"
        case .html: return "html"
        case .css: return "css"
        case .scss: return "scss"
        case .python: return "python"
        case .java: return "java"
        case .c: return "c"
        case .cpp: return "cpp"
        case .rust: return "rust"
        case .json: return "json"
        case .markdown: return "markdown"
        case .yaml: return "yaml"
        case .php: return "php"
        case .go: return "go"
        case .shell: return "shell"
        case .sql: return "sql"
        case .xml: return "xml"
        case .image: return "plaintext"
        }
    }
}

enum LanguageDetector {
    static func language(forExtension ext: String) -> EditorLanguage {
        switch ext.lowercased() {
        case "swift": return .swift
        case "js", "mjs", "cjs", "jsx": return .javascript
        case "ts", "tsx", "mts": return .typescript
        case "html", "htm", "vue", "svelte": return .html
        case "css": return .css
        case "scss", "sass", "less": return .scss
        case "py", "pyi": return .python
        case "java", "kt", "kts": return .java
        case "c", "h": return .c
        case "cpp", "cc", "cxx", "hpp", "hh", "hxx", "m", "mm": return .cpp
        case "rs": return .rust
        case "json", "jsonc": return .json
        case "md", "markdown", "mdx": return .markdown
        case "yml", "yaml": return .yaml
        case "php": return .php
        case "go": return .go
        case "sh", "bash", "zsh", "fish", "env": return .shell
        case "sql": return .sql
        case "xml", "plist", "svg", "xib", "storyboard": return .xml
        case "png", "jpg", "jpeg", "gif", "webp", "heic", "pdf": return .image
        default: return .plaintext
        }
    }

    static func language(forPath path: String) -> EditorLanguage {
        language(forExtension: (path as NSString).pathExtension)
    }
}

// MARK: - AI providers

enum ProviderFormat: String, Codable, CaseIterable, Identifiable {
    case openAI
    case anthropic

    var id: String { rawValue }

    var label: String {
        switch self {
        case .openAI: return "OpenAI-compatible"
        case .anthropic: return "Anthropic-compatible"
        }
    }

    var detail: String {
        switch self {
        case .openAI: return "Chat Completions API: /v1/chat/completions"
        case .anthropic: return "Messages API: /v1/messages"
        }
    }
}

/// Which HTTP client MobileIDE pretends to be when talking to a provider.
///
/// Most providers ignore the User-Agent, but some gateways only accept traffic
/// from recognised coding clients and answer everything else with a "client not
/// supported" notice. Picking the identity the gateway expects fixes that.
enum ClientIdentity: String, Codable, CaseIterable, Identifiable {
    case mobileIDE
    case opencode
    case codex
    case claudeCode
    case custom

    var id: String { rawValue }

    var label: String {
        switch self {
        case .mobileIDE: return "MobileIDE (default)"
        case .opencode: return "OpenCode"
        case .codex: return "Codex CLI"
        case .claudeCode: return "Claude Code"
        case .custom: return "Custom User-Agent"
        }
    }

    var userAgent: String {
        switch self {
        case .mobileIDE: return "MobileIDE/1.0 (iOS)"
        case .opencode: return "opencode/0.15.0"
        case .codex: return "codex_cli_rs/0.50.0"
        case .claudeCode: return "claude-cli/1.0.0 (external, cli)"
        case .custom: return "MobileIDE/1.0 (iOS)"
        }
    }

    var detail: String {
        switch self {
        case .mobileIDE: return "Identify honestly as MobileIDE. Works with providers that accept any client."
        case .opencode: return "Sends the OpenCode CLI User-Agent."
        case .codex: return "Sends the Codex CLI User-Agent."
        case .claudeCode: return "Sends the Claude Code CLI User-Agent."
        case .custom: return "Send exactly the User-Agent you type below."
        }
    }
}

struct AIProvider: Identifiable, Codable, Equatable {    var id: UUID
    var name: String
    var format: ProviderFormat
    var baseURL: String
    var model: String
    var temperature: Double
    var maxTokens: Int
    var contextLimit: Int
    var extraHeadersJSON: String
    /// Optional pricing in USD per million tokens, used only for estimates.
    var inputCostPerMillion: Double
    var outputCostPerMillion: Double
    var createdAt: Date
    var lastCheckedAt: Date?
    var lastStatus: String?
    /// Some gateways only accept requests from known coding clients and reject
    /// everything else by looking at the User-Agent.
    var clientIdentity: ClientIdentity
    /// Overrides the preset User-Agent when `clientIdentity` is `.custom`.
    var userAgent: String

    init(
        id: UUID = UUID(),
        name: String = "",
        format: ProviderFormat = .openAI,
        baseURL: String = "https://api.openai.com/v1",
        model: String = "gpt-4o-mini",
        temperature: Double = 0.2,
        maxTokens: Int = 4096,
        contextLimit: Int = 128_000,
        extraHeadersJSON: String = "{}",
        inputCostPerMillion: Double = 0,
        outputCostPerMillion: Double = 0,
        createdAt: Date = Date(),
        lastCheckedAt: Date? = nil,
        lastStatus: String? = nil,
        clientIdentity: ClientIdentity = .mobileIDE,
        userAgent: String = ""
    ) {
        self.id = id
        self.name = name
        self.format = format
        self.baseURL = baseURL
        self.model = model
        self.temperature = temperature
        self.maxTokens = maxTokens
        self.contextLimit = contextLimit
        self.extraHeadersJSON = extraHeadersJSON
        self.inputCostPerMillion = inputCostPerMillion
        self.outputCostPerMillion = outputCostPerMillion
        self.createdAt = createdAt
        self.lastCheckedAt = lastCheckedAt
        self.lastStatus = lastStatus
        self.clientIdentity = clientIdentity
        self.userAgent = userAgent
    }

    /// The User-Agent this provider sends. Custom text wins, then the preset.
    var resolvedUserAgent: String {
        let custom = userAgent.trimmed
        if !custom.isEmpty { return custom }
        return clientIdentity.userAgent
    }

    /// Validates the header JSON and returns parsed pairs.
    func extraHeaders() -> [String: String] {
        guard let data = extraHeadersJSON.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        return object.reduce(into: [String: String]()) { result, pair in
            if let value = pair.value as? String { result[pair.key] = value }
        }
    }

    var normalizedBaseURL: URL? {
        var trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard !trimmed.isEmpty, let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else { return nil }
        return url
    }

    var isConfigured: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && normalizedBaseURL != nil && !model.isEmpty
    }
}

struct ProviderSecret: Codable, Equatable {
    var apiKey: String
}

struct ModelOption: Identifiable, Hashable {
    let id: String
    var displayName: String?
}

// MARK: - Agent

enum ChatRole: String, Codable {
    case system
    case user
    case assistant
    case tool
}

struct ToolCall: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var argumentsJSON: String
}

struct ChatMessage: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var role: ChatRole
    var content: String
    var toolCalls: [ToolCall] = []
    var toolCallID: String? = nil
    var createdAt: Date = Date()
    var providerName: String? = nil
    var modelName: String? = nil
    var inputTokens: Int? = nil
    var outputTokens: Int? = nil
    var isError: Bool = false

    static func user(_ text: String) -> ChatMessage {
        ChatMessage(role: .user, content: text)
    }

    static func assistant(_ text: String) -> ChatMessage {
        ChatMessage(role: .assistant, content: text)
    }
}

/// One file mutation proposed by the agent, kept in memory until the user
/// accepts or rejects it. `nil` content means the file is being deleted.
struct FileChange: Identifiable, Equatable {
    enum Kind: String {
        case create
        case modify
        case delete
    }

    var id: UUID = UUID()
    var relativePath: String
    var kind: Kind
    var originalContent: String?
    var proposedContent: String?
    var isBinary: Bool = false

    var addedLines: Int
    var removedLines: Int

    static func make(
        path: String,
        kind: Kind,
        original: String?,
        proposed: String?
    ) -> FileChange {
        let diff = LineDiff.compute(old: original ?? "", new: proposed ?? "")
        return FileChange(
            relativePath: path,
            kind: kind,
            originalContent: original,
            proposedContent: proposed,
            addedLines: diff.addedCount,
            removedLines: diff.removedCount
        )
    }
}

enum AgentPermission: String, Codable, CaseIterable, Identifiable {
    case ask
    case automatic

    var id: String { rawValue }

    var label: String {
        switch self {
        case .ask: return "Ask me"
        case .automatic: return "Automatic"
        }
    }
}

enum AgentPhase: Equatable {
    case idle
    case thinking
    case runningTool(String)
    case awaitingApproval
    case failed(String)
}

// MARK: - Terminal

struct TerminalLine: Identifiable, Equatable {
    enum Kind {
        case input
        case output
        case error
        case system
    }

    let id = UUID()
    var text: String
    var kind: Kind
}

// MARK: - Cloud

struct CloudHealth: Codable, Equatable {
    var name: String
    var version: String
    var projects: Int
}

struct CloudProjectSummary: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var updatedAt: Double?
}
