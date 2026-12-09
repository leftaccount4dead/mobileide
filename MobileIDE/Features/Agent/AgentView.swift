import SwiftUI

struct AgentView: View {
    @ObservedObject var workspace: WorkspaceModel
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var agent: AgentModel
    @EnvironmentObject private var providers: ProviderStore
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.palette) private var palette

    @State private var showProviders = false
    @State private var showGit = false
    @State private var expandedResults: Set<UUID> = []

    var body: some View {
        VStack(spacing: 0) {
            header
            DividerLine()
            if providers.providers.isEmpty {
                ScrollView {
                    EmptyState(
                        symbol: "key.horizontal",
                        title: "Bring your own provider",
                        message: "MobileIDE has no built-in AI subscription. Add an OpenAI- or Anthropic-compatible provider, and your key stays in the iOS Keychain.",
                        actionTitle: "Add a provider",
                        action: { showProviders = true }
                    )
                }
            } else {
                messages
            }
            composer
        }
        .background(palette.background.ignoresSafeArea())
        .sheet(isPresented: $showProviders) {
            ProviderListView()
                .environmentObject(providers)
                .environment(\.palette, palette)
        }
        .sheet(isPresented: $agent.showChanges) {
            ChangeReviewView()
                .environmentObject(agent)
                .environment(\.palette, palette)
        }
        .sheet(isPresented: $showGit) {
            GitPanel(workspace: workspace)
                .environmentObject(app.git)
                .environment(\.palette, palette)
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Agent")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundStyle(palette.textPrimary)
                HStack(spacing: 5) {
                    Circle()
                        .fill(agent.isRunning ? palette.mint : palette.textTertiary)
                        .frame(width: 5, height: 5)
                    Text(agent.activeProviderName)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                    if !agent.activeModelName.isEmpty {
                        Text("·")
                            .foregroundStyle(palette.textTertiary)
                        Text(agent.activeModelName)
                            .font(Typography.mono(10))
                            .foregroundStyle(palette.textTertiary)
                            .lineLimit(1)
                    }
                }
            }
            Spacer()
            if agent.isRunning {
                Button {
                    agent.stop()
                } label: {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(palette.danger)
                        .frame(width: 32, height: 32)
                        .background(palette.danger.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
            Menu {
                Button {
                    agent.newConversation()
                } label: { Label("New session", systemImage: "plus.bubble") }
                Button {
                    showGit = true
                } label: { Label("Git", systemImage: "arrow.triangle.branch") }
                Button {
                    showProviders = true
                } label: { Label("Manage providers", systemImage: "key.horizontal") }
                Divider()
                Text(workspace.project.name)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.textSecondary)
                    .frame(width: 32, height: 32)
                    .background(palette.surfaceAlt)
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(palette.border))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - Messages

    private var messages: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if agent.messages.isEmpty {
                        introCard
                    }
                    ForEach(agent.messages) { message in
                        messageView(message)
                            .id(message.id)
                    }
                    if agent.isRunning {
                        runningIndicator
                            .id("running")
                    }
                    if !agent.changes.isEmpty {
                        pendingCard
                            .id("pending")
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 14)
            }
            .onChange(of: agent.messages.count) { _ in
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: agent.isRunning) { _ in
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
    }

    private var introCard: some View {
        Panel {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(palette.accent)
                    Text("Work on \(workspace.project.name)")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                }
                Text("The agent can read, search and edit files in this project. Every change is staged and shown as a diff before anything is written.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 6) {
                    suggestion("Explain the project structure")
                    suggestion("Find and fix TODOs")
                    suggestion("Add tests for the main module")
                    suggestion("Refactor the largest file")
                }
            }
        }
    }

    private func suggestion(_ text: String) -> some View {
        Button {
            agent.draft = text
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.turn.down.right")
                    .font(.system(size: 9))
                    .foregroundStyle(palette.textTertiary)
                Text(text)
                    .font(.system(size: 12.5))
                    .foregroundStyle(palette.textSecondary)
                Spacer()
            }
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func messageView(_ message: ChatMessage) -> some View {
        switch message.role {
        case .user:
            HStack {
                Spacer(minLength: 40)
                Text(message.content)
                    .font(.system(size: 14))
                    .foregroundStyle(palette.isDark ? Color(hex: 0x0B0D12) : .white)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 10)
                    .background(palette.accent)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .textSelection(.enabled)
            }
        case .assistant:
            VStack(alignment: .leading, spacing: 8) {
                if !message.toolCalls.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(message.toolCalls) { call in
                            toolChip(call)
                        }
                    }
                }
                if !message.content.isEmpty {
                    if message.isError {
                        HStack(alignment: .top, spacing: 7) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(palette.danger)
                            Text(message.content)
                                .font(.system(size: 12.5))
                                .foregroundStyle(palette.danger)
                        }
                        .padding(10)
                        .background(palette.danger.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    } else {
                        AssistantMarkdown(text: message.content)
                    }
                }
                if let input = message.inputTokens, let output = message.outputTokens {
                    Text("\(Format.tokens(input)) in · \(Format.tokens(output)) out · \(message.modelName ?? "")")
                        .font(Typography.mono(8.5))
                        .foregroundStyle(palette.textTertiary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .tool:
            toolResult(message)
        case .system:
            EmptyView()
        }
    }

    private func toolName(for id: String?) -> String {
        guard let id else { return "tool" }
        for message in agent.messages {
            if let call = message.toolCalls.first(where: { $0.id == id }) {
                return call.name
            }
        }
        return "tool"
    }

    private func toolChip(_ call: ToolCall) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "hammer.fill")
                .font(.system(size: 8))
                .foregroundStyle(palette.warning)
            Text(call.name)
                .font(Typography.mono(10))
                .foregroundStyle(palette.textSecondary)
            if let summary = argumentSummary(call) {
                Text(summary)
                    .font(Typography.mono(9.5))
                    .foregroundStyle(palette.textTertiary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(palette.surfaceAlt)
        .overlay(Capsule().strokeBorder(palette.border))
        .clipShape(Capsule())
    }

    private func argumentSummary(_ call: ToolCall) -> String? {
        guard let data = call.argumentsJSON.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let path = object["path"] as? String { return path }
        if let query = object["query"] as? String { return "“\(query)”" }
        return nil
    }

    @ViewBuilder
    private func toolResult(_ message: ChatMessage) -> some View {
        let expanded = expandedResults.contains(message.id)
        VStack(alignment: .leading, spacing: 4) {
            Button {
                if expanded { expandedResults.remove(message.id) } else { expandedResults.insert(message.id) }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: message.isError ? "xmark.circle" : "checkmark.circle")
                        .font(.system(size: 9))
                        .foregroundStyle(message.isError ? palette.danger : palette.mint)
                    Text("\(toolName(for: message.toolCallID)) result")
                        .font(Typography.mono(9.5))
                        .foregroundStyle(palette.textTertiary)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(palette.textTertiary)
                }
            }
            .buttonStyle(.plain)
            if expanded {
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(message.content)
                        .font(Typography.mono(10))
                        .foregroundStyle(palette.textSecondary)
                        .textSelection(.enabled)
                        .padding(8)
                }
                .background(palette.codeBackground)
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(palette.border))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(.leading, 4)
    }

    private var runningIndicator: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(phaseText)
                .font(.system(size: 12))
                .foregroundStyle(palette.textSecondary)
            Spacer()
        }
        .padding(.vertical, 4)
    }

    private var phaseText: String {
        switch agent.phase {
        case .thinking: return "Thinking…"
        case .runningTool(let name): return "Running \(name)…"
        case .awaitingApproval: return "Waiting for your review"
        case .failed(let message): return message
        case .idle: return "Working…"
        }
    }

    private var pendingCard: some View {
        Button {
            agent.showChanges = true
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9).fill(palette.warning.opacity(0.16)).frame(width: 32, height: 32)
                    Image(systemName: "doc.on.doc.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(palette.warning)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(agent.changes.count) pending file change\(agent.changes.count == 1 ? "" : "s")")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                    Text("Review the diff before applying")
                        .font(.system(size: 11))
                        .foregroundStyle(palette.textTertiary)
                }
                Spacer()
                Text("Review")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.warning)
            }
            .padding(11)
            .background(palette.surface)
            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(palette.warning.opacity(0.35)))
            .clipShape(RoundedRectangle(cornerRadius: 13))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Composer

    private var composer: some View {
        VStack(spacing: 0) {
            if let error = agent.lastError, !agent.isRunning {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 10))
                    Text(error)
                        .font(.system(size: 11))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(palette.danger)
                .padding(.horizontal, 14)
                .padding(.top, 8)
            }
            if !agent.usage.summary.isEmpty {
                HStack {
                    Text(agent.usage.summary)
                        .font(Typography.mono(9))
                        .foregroundStyle(palette.textTertiary)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.top, 8)
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Ask the agent to change something…", text: $agent.draft, axis: .vertical)
                    .font(.system(size: 14))
                    .lineLimit(1...6)
                    .textInputAutocapitalization(.sentences)
                    .foregroundStyle(palette.textPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(palette.surfaceAlt)
                    .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(palette.border))
                    .clipShape(RoundedRectangle(cornerRadius: 13))
                    .disabled(!agent.isReady || agent.isRunning)
                Button {
                    Haptics.tap()
                    agent.send()
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(palette.isDark ? Color(hex: 0x0B0D12) : .white)
                        .frame(width: 38, height: 38)
                        .background(agent.draft.trimmed.isEmpty || !agent.isReady ? palette.borderStrong : palette.accent)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .disabled(agent.draft.trimmed.isEmpty || !agent.isReady || agent.isRunning)
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 10)
        }
        .background(
            palette.surface.overlay(alignment: .top) {
                Rectangle().fill(palette.border).frame(height: 1)
            }
        )
    }
}

// MARK: - Change review

struct ChangeReviewView: View {
    @EnvironmentObject private var agent: AgentModel
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var expanded: Set<UUID> = []
    @State private var isApplying = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    summary
                    ForEach(agent.changes) { change in
                        changeCard(change)
                    }
                    if agent.changes.isEmpty {
                        EmptyState(
                            symbol: "checkmark.seal",
                            title: "All caught up",
                            message: "No staged changes remain. Ask the agent for another change."
                        )
                    }
                }
                .padding(Space.md)
            }
            .background(palette.background.ignoresSafeArea())
            .navigationTitle("Review changes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply all") {
                        isApplying = true
                        Task {
                            await agent.acceptAll()
                            isApplying = false
                            if agent.changes.isEmpty { dismiss() }
                        }
                    }
                    .fontWeight(.semibold)
                    .disabled(agent.changes.isEmpty || isApplying)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if !agent.changes.isEmpty {
                    HStack(spacing: 10) {
                        Button("Reject all") { agent.rejectAll() }
                            .buttonStyle(IDEButtonStyle(kind: .danger))
                        Button {
                            isApplying = true
                            Task {
                                await agent.acceptAll()
                                isApplying = false
                                if agent.changes.isEmpty { dismiss() }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                if isApplying { ProgressView().controlSize(.mini) }
                                Text("Apply \(agent.changes.count)")
                            }
                        }
                        .buttonStyle(IDEButtonStyle(kind: .primary))
                        .disabled(isApplying)
                    }
                    .padding(.horizontal, Space.md)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial)
                }
            }
        }
    }

    private var summary: some View {
        Panel {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.shield.fill")
                    .foregroundStyle(palette.warning)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Nothing is written until you apply")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                    Text("Deletions are shown in red. Applied changes are written directly to your project folder.")
                        .font(.system(size: 11))
                        .foregroundStyle(palette.textTertiary)
                }
            }
        }
    }

    private func changeCard(_ change: FileChange) -> some View {
        let isExpanded = expanded.contains(change.id)
        return Panel(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        if isExpanded { expanded.remove(change.id) } else { expanded.insert(change.id) }
                    }
                } label: {
                    HStack(spacing: 9) {
                        kindBadge(change.kind)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(change.relativePath)
                                .font(Typography.mono(11.5))
                                .foregroundStyle(palette.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            HStack(spacing: 6) {
                                if change.addedLines > 0 {
                                    Text("+\(change.addedLines)")
                                        .foregroundStyle(palette.mint)
                                }
                                if change.removedLines > 0 {
                                    Text("−\(change.removedLines)")
                                        .foregroundStyle(palette.danger)
                                }
                            }
                            .font(Typography.mono(9.5))
                        }
                        Spacer()
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(palette.textTertiary)
                    }
                    .padding(12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if isExpanded {
                    VStack(spacing: 0) {
                        DividerLine()
                        DiffView(old: change.originalContent ?? "", new: change.proposedContent ?? "")
                            .frame(maxHeight: 320)
                        HStack(spacing: 8) {
                            Button("Apply") {
                                Task { await agent.accept([change.id]) }
                            }
                            .buttonStyle(IDEButtonStyle(kind: .primary))
                            Button("Reject") {
                                agent.reject([change.id])
                            }
                            .buttonStyle(IDEButtonStyle(kind: .ghost))
                            Spacer()
                        }
                        .padding(10)
                    }
                } else {
                    HStack(spacing: 8) {
                        Button("Apply") { Task { await agent.accept([change.id]) } }
                            .buttonStyle(IDEButtonStyle(kind: .secondary))
                        Button("Reject") { agent.reject([change.id]) }
                            .buttonStyle(IDEButtonStyle(kind: .ghost))
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
                }
            }
        }
    }

    private func kindBadge(_ kind: FileChange.Kind) -> some View {
        let (label, color): (String, Color) = {
            switch kind {
            case .create: return ("NEW", palette.mint)
            case .modify: return ("EDIT", palette.accent)
            case .delete: return ("DEL", palette.danger)
            }
        }()
        return Text(label)
            .font(.system(size: 8.5, weight: .heavy, design: .rounded))
            .tracking(0.6)
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(color.opacity(0.14))
            .clipShape(RoundedRectangle(cornerRadius: 5))
    }
}
