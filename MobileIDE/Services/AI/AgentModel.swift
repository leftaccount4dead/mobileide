import Foundation
import SwiftUI

struct AgentUsage: Equatable {
    var inputTokens: Int = 0
    var outputTokens: Int = 0
    var estimatedCost: Double = 0

    var summary: String {
        guard inputTokens > 0 || outputTokens > 0 else { return "" }
        var text = "\(Format.tokens(inputTokens)) in · \(Format.tokens(outputTokens)) out"
        if estimatedCost > 0 {
            text += String(format: " · ~$%.4f", estimatedCost)
        }
        return text
    }
}

@MainActor
final class AgentModel: ObservableObject {
    @Published private(set) var messages: [ChatMessage] = []
    @Published private(set) var changes: [FileChange] = []
    @Published private(set) var phase: AgentPhase = .idle
    @Published private(set) var isRunning = false
    @Published private(set) var usage = AgentUsage()
    @Published var draft: String = ""
    @Published var showChanges = false
    @Published var lastError: String?
    @Published var expandedToolCalls: Set<UUID> = []

    var cloud: CloudStore?

    private let providers: ProviderStore
    private let chatRepository: ChatRepository?
    private let settings: SettingsStore
    private let toasts: ToastCenter
    private let stager = ChangeStager()
    private var toolbox: AgentToolbox?
    private weak var workspace: WorkspaceModel?
    private weak var git: GitModel?
    private var projectID: UUID?
    private var conversation: Conversation?
    private var runTask: Task<Void, Never>?
    private var startTime: Date?

    init(providers: ProviderStore, chatRepository: ChatRepository?, settings: SettingsStore, toasts: ToastCenter) {
        self.providers = providers
        self.chatRepository = chatRepository
        self.settings = settings
        self.toasts = toasts
    }

    // MARK: - Lifecycle

    func attach(workspace: WorkspaceModel, projectID: UUID, git: GitModel, terminal: TerminalModel) {
        self.workspace = workspace
        self.projectID = projectID
        self.git = git
        stager.dataSource = workspace.dataSource
        toolbox = AgentToolbox(stager: stager, workspace: workspace, git: git)
        conversation = nil
        messages = []
        changes = []
        stager.reset()
        phase = .idle
        usage = AgentUsage()
        _ = terminal
    }

    func detach() {
        runTask?.cancel()
        runTask = nil
        workspace = nil
        projectID = nil
        conversation = nil
        messages = []
        changes = []
        stager.reset()
        phase = .idle
        isRunning = false
    }

    func loadHistory() async {
        guard let chatRepository, let projectID else { return }
        do {
            let conversation = try chatRepository.conversation(for: projectID)
            self.conversation = conversation
            let stored = try chatRepository.messages(conversationID: conversation.id)
            messages = stored
            // Recompute usage from the stored transcript.
            var total = AgentUsage()
            for message in stored where message.role == .assistant {
                total.inputTokens += message.inputTokens ?? 0
                total.outputTokens += message.outputTokens ?? 0
            }
            if let provider = providers.activeProvider {
                total.estimatedCost = cost(usage: total, provider: provider)
            }
            usage = total
        } catch {
            lastError = Log.describe(error)
        }
    }

    func newConversation() {
        guard let chatRepository, let projectID else { return }
        do {
            conversation = try chatRepository.newConversation(projectID: projectID, title: "New session")
            messages = []
            usage = AgentUsage()
            stager.reset()
            changes = []
            phase = .idle
        } catch {
            lastError = Log.describe(error)
        }
    }

    var isReady: Bool {
        workspace != nil && providers.hasUsableProvider
    }

    var activeProviderName: String {
        providers.activeProvider?.name ?? "No provider"
    }

    var activeModelName: String {
        providers.activeProvider?.model ?? ""
    }

    // MARK: - Sending

    func send() {
        let text = draft.trimmed
        guard !text.isEmpty, !isRunning, workspace != nil else { return }
        guard providers.hasUsableProvider, let provider = providers.activeProvider else {
            phase = .failed("Add an AI provider in Settings first.")
            lastError = "No usable AI provider. Add one in Settings → AI Providers."
            return
        }
        guard changes.isEmpty else {
            showChanges = true
            lastError = "Review the pending changes before sending another message."
            return
        }
        draft = ""
        lastError = nil
        let message = ChatMessage(role: .user, content: text)
        append(message)
        startTime = Date()
        runTask?.cancel()
        runTask = Task { [weak self] in
            await self?.runTurn(provider: provider)
        }
    }

    func stop() {
        runTask?.cancel()
        runTask = nil
        isRunning = false
        phase = .idle
    }

    private func runTurn(provider: AIProvider) async {
        guard let workspace, let toolbox else { return }
        isRunning = true
        defer {
            isRunning = false
            if lastError == nil, changes.isEmpty { phase = .idle }
        }

        let apiKey = providers.apiKey(for: provider)
        let maxSteps = max(1, settings.settings.agentMaxSteps)
        var step = 0
        var didFail = false

        while step < maxSteps {
            if Task.isCancelled { break }
            phase = .thinking
            let request = AIRequest(
                system: systemPrompt(for: workspace),
                messages: trimmedHistory(),
                tools: AgentToolbox.definitions,
                maxTokens: provider.maxTokens,
                temperature: provider.temperature
            )
            do {
                let response = try await AIProviderClient.send(provider: provider, apiKey: apiKey, request: request)
                if Task.isCancelled { break }
                var assistant = ChatMessage(role: .assistant, content: response.text)
                assistant.toolCalls = response.toolCalls
                assistant.providerName = provider.name
                assistant.modelName = response.model
                assistant.inputTokens = response.inputTokens
                assistant.outputTokens = response.outputTokens
                append(assistant)

                var total = usage
                total.inputTokens += response.inputTokens ?? 0
                total.outputTokens += response.outputTokens ?? 0
                total.estimatedCost = cost(usage: total, provider: provider)
                usage = total

                guard !response.toolCalls.isEmpty else { break }

                for call in response.toolCalls {
                    if Task.isCancelled { break }
                    phase = .runningTool(call.name)
                    let result = await toolbox.execute(call)
                    let toolMessage = ChatMessage(
                        role: .tool,
                        content: result.output,
                        toolCallID: call.id,
                        isError: result.isError
                    )
                    append(toolMessage)
                }
                if Task.isCancelled { break }
                step += 1
            } catch let error as AIError {
                if case .cancelled = error {
                    phase = .idle
                } else {
                    let message = Log.describe(error)
                    lastError = message
                    append(ChatMessage(role: .assistant, content: message, isError: true))
                    phase = .failed(message)
                }
                didFail = true
                break
            } catch {
                let message = Log.describe(error)
                lastError = message
                append(ChatMessage(role: .assistant, content: message, isError: true))
                phase = .failed(message)
                didFail = true
                break
            }
        }

        if !didFail, step >= maxSteps {
            lastError = "Stopped after \(maxSteps) tool steps. Raise the step limit in Settings if the task needs more."
        }

        changes = stager.changes
        if changes.isEmpty {
            if lastError == nil { phase = .idle }
            return
        }

        if shouldAutoApprove() {
            await accept(changes.map(\.id))
        } else {
            phase = .awaitingApproval
            showChanges = true
        }
    }

    // MARK: - Approval

    private func shouldAutoApprove() -> Bool {
        guard !changes.isEmpty else { return true }
        let hasDeletes = changes.contains { $0.kind == .delete }
        if hasDeletes {
            return settings.settings.agentWritePermission == .automatic
                && settings.settings.agentDeletePermission == .automatic
        }
        return settings.settings.agentWritePermission == .automatic
    }

    func accept(_ ids: [UUID]) async {
        guard let workspace else { return }
        let selected = changes.filter { ids.contains($0.id) }
        var applied = 0
        for change in selected {
            do {
                switch change.kind {
                case .delete:
                    try await workspace.deleteFromAgent(change.relativePath)
                case .create, .modify:
                    guard let content = change.proposedContent else { continue }
                    try await workspace.writeFromAgent(change.relativePath, content: content)
                }
                stager.discard(paths: [change.relativePath])
                applied += 1
            } catch {
                toasts.show(Log.describe(error), symbol: "exclamationmark.triangle.fill")
            }
        }
        changes = stager.changes
        if changes.isEmpty {
            phase = .idle
            showChanges = false
            if applied > 0 {
                toasts.show("Applied \(applied) file change\(applied == 1 ? "" : "s")", symbol: "checkmark.seal.fill")
                Haptics.success()
            }
        } else {
            phase = .awaitingApproval
        }
    }

    func reject(_ ids: [UUID]) {
        let paths = Set(changes.filter { ids.contains($0.id) }.map(\.relativePath))
        stager.discard(paths: paths)
        changes = stager.changes
        if changes.isEmpty {
            phase = .idle
            showChanges = false
            toasts.show("Changes rejected", symbol: "xmark.circle")
        }
    }

    func rejectAll() {
        reject(changes.map(\.id))
    }

    func acceptAll() async {
        await accept(changes.map(\.id))
    }

    // MARK: - Persistence

    private func append(_ message: ChatMessage) {
        messages.append(message)
        guard let chatRepository, let conversationID = conversation?.id else { return }
        do {
            try chatRepository.save(message, conversationID: conversationID)
        } catch {
            Log.ai.error("Failed to persist message: \(Log.describe(error), privacy: .public)")
        }
    }

    // MARK: - Prompt building

    private func trimmedHistory() -> [ChatMessage] {
        let budget = settings.settings.agentMaxContextCharacters
        var selected: [ChatMessage] = []
        var characters = 0
        for message in messages.reversed() {
            let length = message.content.count + 40
            if characters + length > budget, !selected.isEmpty { break }
            selected.append(message)
            characters += length
        }
        selected.reverse()
        // Never start with a tool result: it would be orphaned.
        while let first = selected.first, first.role == .tool {
            selected.removeFirst()
        }
        return selected
    }

    private func systemPrompt(for workspace: WorkspaceModel) -> String {
        let project = workspace.project
        var prompt = """
        You are the coding agent inside MobileIDE, a native iPhone IDE. You work on the user's real project files.

        Project: \(project.name) (\(project.kind == .local ? "on-device folder" : "cloud workspace"))
        Root path: relative to the project folder. Never use absolute paths.

        Rules:
        - Inspect before you edit. Use read_file or search_code before write_file/replace_in_file.
        - Prefer replace_in_file for small edits; use write_file with the complete file content for new files or rewrites.
        - Keep edits minimal and idiomatic for the language. Do not reformat unrelated code.
        - File mutations are staged. They are NOT applied until the user approves them. Never claim a change is saved.
        - Destructive actions (delete_file) always require explicit approval.
        - Stay inside the project. Never touch .git, credentials, or paths outside the root.
        - If the user asks for something iOS cannot do (running arbitrary local shell commands, background daemons), say so plainly and suggest the cloud workspace.
        - When finished, reply with a short summary of what changed and how to test it. Do not include large code blocks of unchanged code.
        """
        if settings.settings.agentIncludeFileTree, let tree = workspace.tree {
            var lines: [String] = []
            AgentPath.render(AgentPath.trim(tree, toDepth: 2), into: &lines, prefix: "", depth: 2)
            if !lines.isEmpty {
                prompt += "\n\nProject tree (2 levels):\n" + lines.prefix(200).joined(separator: "\n")
            }
        }
        return prompt
    }

    private func cost(usage: AgentUsage, provider: AIProvider) -> Double {
        provider.inputCostPerMillion > 0 || provider.outputCostPerMillion > 0
            ? (Double(usage.inputTokens) / 1_000_000 * provider.inputCostPerMillion)
                + (Double(usage.outputTokens) / 1_000_000 * provider.outputCostPerMillion)
            : 0
    }
}
