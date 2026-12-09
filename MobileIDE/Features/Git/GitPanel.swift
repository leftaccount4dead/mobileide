import SwiftUI

/// Git sheet reachable from the agent and editor. Local repositories are read
/// through libgit2; cloud workspaces use the companion server's git binary.
struct GitPanel: View {
    let workspace: WorkspaceModel
    @EnvironmentObject private var git: GitModel
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @FocusState private var messageFocused: Bool
    @State private var message = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.md) {
                    header
                    if let error = git.lastError {
                        Text(error)
                            .font(.system(size: 12))
                            .foregroundStyle(palette.danger)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if !git.isAvailable {
                        initializePanel
                    } else {
                        commitPanel
                        changesPanel
                        historyPanel
                    }
                }
                .padding(Space.md)
            }
            .background(palette.background.ignoresSafeArea())
            .navigationTitle("Source Control")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(palette.textSecondary)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task { await git.refresh() }
                    } label: {
                        if git.isBusy {
                            ProgressView().tint(palette.accent)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(git.isBusy)
                }
            }
        }
        .task { await git.refresh() }
    }

    private var header: some View {
        Panel {
            HStack(spacing: 12) {
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(palette.mint)
                    .frame(width: 38, height: 38)
                    .background(palette.surfaceAlt)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(git.branch ?? (git.isAvailable ? "No branch" : "Not a repository"))
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(palette.textPrimary)
                    Text(git.isRemote ? "Cloud workspace · git is run on your server" : "On this iPhone · libgit2")
                        .font(.system(size: 11))
                        .foregroundStyle(palette.textTertiary)
                }
                Spacer()
                if git.ahead > 0 || git.behind > 0 {
                    HStack(spacing: 5) {
                        if git.ahead > 0 { Badge(text: "↑\(git.ahead)", tone: palette.mint) }
                        if git.behind > 0 { Badge(text: "↓\(git.behind)", tone: palette.warning) }
                    }
                }
            }
        }
    }

    private var initializePanel: some View {
        Panel {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Initialize a repository", subtitle: "Creates .git in this project folder.")
                Text("A new repository starts on branch main. Nothing is uploaded anywhere; commits stay on this iPhone until you add a remote.")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.textSecondary)
                Button {
                    Task { await git.initializeRepository() }
                } label: {
                    Label("Initialize repository", systemImage: "plus.circle")
                }
                .buttonStyle(IDEButtonStyle(kind: .primary, fullWidth: true))
                .disabled(git.isBusy)
            }
        }
    }

    private var commitPanel: some View {
        Panel {
            VStack(alignment: .leading, spacing: 10) {
                TextField("Commit message", text: $message, axis: .vertical)
                    .lineLimit(2...4)
                    .font(.system(size: 13))
                    .focused($messageFocused)
                    .padding(10)
                    .background(palette.surfaceAlt)
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(palette.border))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                HStack(spacing: 8) {
                    Button {
                        Task { await git.stageAll() }
                    } label: {
                        Label("Stage all", systemImage: "plus.square.on.square")
                    }
                    .buttonStyle(IDEButtonStyle(kind: .secondary))
                    .disabled(git.isBusy || git.entries.isEmpty)

                    Button {
                        Task {
                            await git.commit(message: message)
                            if git.lastError == nil { message = "" }
                        }
                    } label: {
                        Label("Commit", systemImage: "checkmark.circle")
                    }
                    .buttonStyle(IDEButtonStyle(kind: .primary))
                    .disabled(git.isBusy || message.trimmed.isEmpty)
                    Spacer()
                }
                if git.isRemote {
                    HStack(spacing: 8) {
                        Button {
                            Task { await git.pull() }
                        } label: {
                            Label("Pull", systemImage: "arrow.down.circle")
                        }
                        .buttonStyle(IDEButtonStyle(kind: .secondary))
                        Button {
                            Task { await git.push() }
                        } label: {
                            Label("Push", systemImage: "arrow.up.circle")
                        }
                        .buttonStyle(IDEButtonStyle(kind: .secondary))
                    }
                    .disabled(git.isBusy)
                }
            }
        }
    }

    private var changesPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Changes", subtitle: git.entries.isEmpty ? "Working tree clean" : "\(git.entries.count) changed file\(git.entries.count == 1 ? "" : "s")")
            if git.entries.isEmpty {
                Text("Edit a file and refresh to see changes here.")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.textTertiary)
                    .padding(.horizontal, 4)
            } else {
                Panel(padding: 0, cornerRadius: 14) {
                    VStack(spacing: 0) {
                        ForEach(Array(git.entries.enumerated()), id: \.element.id) { pair in
                            changeRow(pair.element)
                            if pair.offset < git.entries.count - 1 {
                                DividerLine()
                            }
                        }
                    }
                }
            }
        }
    }

    private func changeRow(_ entry: GitModel.Entry) -> some View {
        Button {
            guard !entry.staged else { return }
            Task { await git.stage(path: entry.path) }
        } label: {
            HStack(spacing: 10) {
                Text(entry.code)
                    .font(Typography.mono(10).weight(.bold))
                    .foregroundStyle(entry.staged ? palette.mint : palette.warning)
                    .frame(width: 20, height: 20)
                    .background((entry.staged ? palette.mint : palette.warning).opacity(0.14))
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                Text(entry.path)
                    .font(Typography.mono(11.5))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                Text(entry.staged ? "Staged" : "Unstaged")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(palette.textTertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var historyPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Recent commits", subtitle: nil)
            if git.commits.isEmpty {
                Text("No commits yet. Stage files and write a message to create the first one.")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.textTertiary)
                    .padding(.horizontal, 4)
            } else {
                Panel(padding: 0, cornerRadius: 14) {
                    VStack(spacing: 0) {
                        ForEach(Array(git.commits.enumerated()), id: \.element.id) { pair in
                            HStack(spacing: 10) {
                                Text(pair.element.hash)
                                    .font(Typography.mono(10))
                                    .foregroundStyle(palette.accent)
                                Text(pair.element.subject)
                                    .font(.system(size: 12))
                                    .foregroundStyle(palette.textSecondary)
                                    .lineLimit(2)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            if pair.offset < git.commits.count - 1 { DividerLine() }
                        }
                    }
                }
            }
        }
    }
}
