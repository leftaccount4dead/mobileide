import SwiftUI
import UIKit

struct EditorView: View {
    @ObservedObject var workspace: WorkspaceModel
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var git: GitModel
    @EnvironmentObject private var toasts: ToastCenter
    @Environment(\.palette) private var palette

    @StateObject private var bridge = EditorBridge()
    @State private var showTree = false
    @State private var treeFilter = ""
    @State private var expanded: Set<String> = []
    @State private var showFindInFiles = false
    @State private var prompt: EditorPrompt?
    @State private var deleting: FileNode?
    @State private var lastCursor = (line: 1, column: 1)

    private var activeTab: EditorTab? { workspace.activeTab }

    var body: some View {
        ZStack(alignment: .leading) {
            VStack(spacing: 0) {
                topBar
                if !workspace.tabs.isEmpty {
                    tabStrip
                }
                editorArea
                statusBar
            }

            if showTree {
                Color.black.opacity(0.35)
                    .ignoresSafeArea()
                    .onTapGesture { withAnimation(.easeOut(duration: 0.2)) { showTree = false } }
                filePanel
                    .frame(width: min(UIScreen.main.bounds.width * 0.86, 360))
                    .transition(.move(edge: .leading))
            }
        }
        .background(palette.background.ignoresSafeArea())
        .onAppear {
            bridge.load(settings: settings.settings, theme: settings.settings.themeMode)
            configureBridge()
            openActiveTab(force: true)
            Task { await git.refresh() }
        }
        .onChange(of: settings.settings) { newValue in
            bridge.applySettings(newValue)
            bridge.applyTheme(newValue.themeMode)
        }
        .onChange(of: workspace.activeTabID) { _ in
            openActiveTab(force: true)
        }
        .sheet(isPresented: $showFindInFiles) {
            FindInFilesView(workspace: workspace) { path, line in
                showFindInFiles = false
                workspace.openFile(path, line: line)
                Task {
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    bridge.goTo(line: line)
                }
            }
            .environment(\.palette, palette)
        }
        .sheet(item: $prompt) { prompt in
            TextPromptSheet(prompt: prompt)
                .environment(\.palette, palette)
        }
        .confirmationDialog(
            "Delete \(deleting?.name ?? "file")?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let node = deleting {
                    Task { await workspace.delete(node.path) }
                }
                deleting = nil
            }
            Button("Cancel", role: .cancel) { deleting = nil }
        } message: {
            Text("This removes the item from the project folder. It cannot be undone from MobileIDE.")
        }
    }

    // MARK: - Bridge

    private func configureBridge() {
        bridge.onContentChange = { path, content in
            guard workspace.tabs.contains(where: { $0.path == path }) else { return }
            workspace.updateContent(tabID: path, content: content)
        }
        bridge.onCursor = { path, line, column, _ in
            lastCursor = (line, column)
            workspace.updateCursor(tabID: path, line: line, column: column)
        }
        bridge.onSave = { path in
            guard workspace.tabs.contains(where: { $0.path == path }) else { return }
            workspace.save(tabID: path)
            Task { await git.refresh() }
        }
        bridge.onLog = { message in
            Log.editor.debug("\(message, privacy: .public)")
        }
    }

    private func openActiveTab(force: Bool) {
        guard let tab = activeTab else { return }
        bridge.open(
            path: tab.path,
            content: tab.content,
            language: tab.language,
            readOnly: tab.isReadOnly
        )
        if force {
            lastCursor = (tab.cursorLine, tab.cursorColumn)
        }
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack(spacing: 8) {
            IconButton(symbol: "sidebar.left") {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                    showTree.toggle()
                }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(workspace.project.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    if workspace.isRemote {
                        Image(systemName: "cloud.fill")
                            .font(.system(size: 8))
                            .foregroundStyle(palette.textTertiary)
                    }
                    Text(activeTab?.path ?? workspace.dataSource.locationDescription)
                        .font(Typography.mono(10))
                        .foregroundStyle(palette.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
            }
            Spacer(minLength: 4)
            IconButton(symbol: "arrow.uturn.backward", size: 34) { bridge.undo() }
            IconButton(symbol: "arrow.uturn.forward", size: 34) { bridge.redo() }
            Button {
                bridge.requestSave()
            } label: {
                Image(systemName: "square.and.arrow.down")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(activeTab?.isDirty == true ? palette.accent : palette.textSecondary)
                    .frame(width: 34, height: 34)
                    .background(activeTab?.isDirty == true ? palette.accentSoft : palette.surfaceAlt)
                    .overlay(
                        RoundedRectangle(cornerRadius: 11)
                            .strokeBorder(activeTab?.isDirty == true ? palette.accent.opacity(0.4) : palette.border)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 11))
            }
            .buttonStyle(.plain)
            .disabled(activeTab == nil)
            Menu {
                Button {
                    showTree = true
                } label: { Label("File browser", systemImage: "sidebar.left") }
                Button {
                    bridge.openSearch()
                } label: { Label("Find & replace", systemImage: "magnifyingglass") }
                Button {
                    showFindInFiles = true
                } label: { Label("Find in files", systemImage: "doc.text.magnifyingglass") }
                Divider()
                Button {
                    prompt = EditorPrompt.newFile(in: activeDirectory, workspace: workspace)
                } label: { Label("New file", systemImage: "doc.badge.plus") }
                Button {
                    prompt = EditorPrompt.newFolder(in: activeDirectory, workspace: workspace)
                } label: { Label("New folder", systemImage: "folder.badge.plus") }
                Divider()
                if let tab = activeTab {
                    Button {
                        bridge.flush()
                        workspace.save(tabID: tab.id)
                    } label: { Label("Save", systemImage: "square.and.arrow.down") }
                    Button {
                        prompt = EditorPrompt.rename(tab.path, workspace: workspace)
                    } label: { Label("Rename file", systemImage: "pencil") }
                }
                Button {
                    Task { await git.refresh() }
                } label: { Label("Refresh Git", systemImage: "arrow.clockwise") }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.textSecondary)
                    .frame(width: 34, height: 34)
                    .background(palette.surfaceAlt)
                    .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(palette.border))
                    .clipShape(RoundedRectangle(cornerRadius: 11))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(palette.surface)
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.border).frame(height: 1)
        }
    }

    private var activeDirectory: String {
        if let path = activeTab?.path {
            return (path as NSString).deletingLastPathComponent
        }
        return ""
    }

    // MARK: - Tabs

    private var tabStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(workspace.tabs) { tab in
                    tabButton(tab)
                }
            }
        }
        .background(palette.surfaceAlt)
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.border).frame(height: 1)
        }
    }

    private func tabButton(_ tab: EditorTab) -> some View {
        let active = workspace.activeTabID == tab.id
        return HStack(spacing: 6) {
            if tab.isDirty {
                Circle().fill(palette.accent).frame(width: 5, height: 5)
            }
            Text(tab.title)
                .font(Typography.mono(11.5))
                .foregroundStyle(active ? palette.textPrimary : palette.textTertiary)
                .lineLimit(1)
            Button {
                bridge.flush()
                if tab.isDirty { workspace.save(tabID: tab.id, silent: true) }
                workspace.closeTab(tab.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(palette.textTertiary)
                    .padding(3)
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 11)
        .padding(.trailing, 7)
        .padding(.vertical, 9)
        .background(active ? palette.surface : Color.clear)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(active ? palette.accent : Color.clear)
                .frame(height: 2)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard workspace.activeTabID != tab.id else { return }
            bridge.flush()
            workspace.activeTabID = tab.id
        }
    }

    // MARK: - Editor

    private var editorArea: some View {
        ZStack {
            palette.codeBackground
            if workspace.tabs.isEmpty {
                emptyEditor
            } else {
                CodeMirrorView(bridge: bridge)
                    .opacity(bridge.isReady ? 1 : 0)
                if !bridge.isReady {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text(bridge.loadError ?? "Loading editor…")
                            .font(.system(size: 12))
                            .foregroundStyle(bridge.loadError == nil ? palette.textTertiary : palette.danger)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 30)
                    }
                }
            }
        }
    }

    private var emptyEditor: some View {
        VStack(spacing: Space.sm) {
            Image(systemName: "curlybraces")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(palette.accent)
            Text("Open a file")
                .font(.system(size: 16, weight: .semibold, design: .rounded))
                .foregroundStyle(palette.textPrimary)
            Text("Browse the project from the sidebar, or search across every file.")
                .font(.system(size: 12.5))
                .foregroundStyle(palette.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
            HStack(spacing: 8) {
                Button("Browse files") { showTree = true }
                    .buttonStyle(IDEButtonStyle(kind: .primary))
                Button("Find in files") { showFindInFiles = true }
                    .buttonStyle(IDEButtonStyle(kind: .secondary))
            }
        }
    }

    // MARK: - File panel

    private var filePanel: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Files")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(palette.textPrimary)
                Spacer()
                IconButton(symbol: "doc.badge.plus", size: 30) {
                    prompt = EditorPrompt.newFile(in: "", workspace: workspace)
                }
                IconButton(symbol: "folder.badge.plus", size: 30) {
                    prompt = EditorPrompt.newFolder(in: "", workspace: workspace)
                }
                IconButton(symbol: "xmark", size: 30) {
                    withAnimation { showTree = false }
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 8)

            if let tree = workspace.tree {
                FileTreeView(
                    root: tree,
                    activePath: activeTab?.path,
                    expanded: $expanded,
                    filter: $treeFilter,
                    onSelect: { node in
                        guard !node.isDirectory else { return }
                        workspace.openFile(node.path)
                        withAnimation { showTree = false }
                    },
                    onAction: handleAction
                )
            } else if workspace.isLoadingTree {
                Spacer()
                ProgressView()
                Spacer()
            } else {
                EmptyState(
                    symbol: "folder",
                    title: "No files",
                    message: workspace.treeError ?? "This folder is empty or could not be read."
                )
                Spacer()
            }

            DividerLine()
            HStack {
                Text(workspace.dataSource.locationDescription)
                    .font(.system(size: 10))
                    .foregroundStyle(palette.textTertiary)
                    .lineLimit(1)
                Spacer()
                Button {
                    Task { await workspace.refreshTree() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.textSecondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
        }
        .background(palette.surface)
        .overlay(alignment: .trailing) {
            Rectangle().fill(palette.border).frame(width: 1).ignoresSafeArea()
        }
        .ignoresSafeArea(edges: .bottom)
    }

    private func handleAction(_ action: FileAction, _ node: FileNode) {
        switch action {
        case .open:
            guard !node.isDirectory else { return }
            workspace.openFile(node.path)
            withAnimation { showTree = false }
        case .newFile:
            prompt = EditorPrompt.newFile(
                in: node.isDirectory ? node.path : (node.path as NSString).deletingLastPathComponent,
                workspace: workspace
            )
        case .newFolder:
            prompt = EditorPrompt.newFolder(
                in: node.isDirectory ? node.path : (node.path as NSString).deletingLastPathComponent,
                workspace: workspace
            )
        case .rename:
            prompt = EditorPrompt.rename(node.path, workspace: workspace)
        case .delete:
            deleting = node
        }
    }

    // MARK: - Status bar

    private var statusBar: some View {
        HStack(spacing: 10) {
            if let tab = activeTab {
                Text("Ln \(lastCursor.line), Col \(lastCursor.column)")
                    .font(Typography.mono(9.5))
                    .foregroundStyle(palette.textTertiary)
                Text(tab.language.label)
                    .font(Typography.mono(9.5))
                    .foregroundStyle(palette.textTertiary)
                Text(settings.settings.insertSpaces ? "Spaces: \(settings.settings.tabSize)" : "Tabs")
                    .font(Typography.mono(9.5))
                    .foregroundStyle(palette.textTertiary)
            } else {
                Text("No file open")
                    .font(Typography.mono(9.5))
                    .foregroundStyle(palette.textTertiary)
            }
            Spacer()
            if let branch = git.branch, git.isAvailable {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 8))
                    Text(branch)
                        .font(Typography.mono(9.5))
                }
                .foregroundStyle(palette.mint)
            }
            if workspace.isRemote {
                Image(systemName: "cloud.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(palette.textTertiary)
            }
            if let tab = activeTab, tab.isDirty {
                Text("UNSAVED")
                    .font(.system(size: 8.5, weight: .bold, design: .rounded))
                    .foregroundStyle(palette.accent)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(palette.surfaceAlt)
        .overlay(alignment: .top) {
            Rectangle().fill(palette.border).frame(height: 1)
        }
    }
}

// MARK: - Prompts

struct EditorPrompt: Identifiable {
    let id = UUID()
    var title: String
    var message: String
    var initial: String
    var confirm: String
    var action: (String) -> Void

    static func newFile(in directory: String, workspace: WorkspaceModel) -> EditorPrompt {
        EditorPrompt(
            title: "New file",
            message: directory.isEmpty ? "Created at the project root." : "Created in \(directory)/",
            initial: "untitled.txt",
            confirm: "Create"
        ) { name in
            Task { _ = await workspace.createFile(in: directory, name: name) }
        }
    }

    static func newFolder(in directory: String, workspace: WorkspaceModel) -> EditorPrompt {
        EditorPrompt(
            title: "New folder",
            message: directory.isEmpty ? "Created at the project root." : "Created in \(directory)/",
            initial: "new-folder",
            confirm: "Create"
        ) { name in
            Task { await workspace.createDirectory(in: directory, name: name) }
        }
    }

    static func rename(_ path: String, workspace: WorkspaceModel) -> EditorPrompt {
        EditorPrompt(
            title: "Rename",
            message: "This renames the file on disk.",
            initial: (path as NSString).lastPathComponent,
            confirm: "Rename"
        ) { newName in
            Task { _ = await workspace.rename(path, to: newName) }
        }
    }
}

struct TextPromptSheet: View {
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    let prompt: EditorPrompt
    @State private var text: String

    init(prompt: EditorPrompt) {
        self.prompt = prompt
        _text = State(initialValue: prompt.initial)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Space.md) {
                Text(prompt.message)
                    .font(.system(size: 12.5))
                    .foregroundStyle(palette.textSecondary)
                IDETextField(
                    placeholder: prompt.initial,
                    text: $text,
                    mono: true,
                    capitalization: .never,
                    onSubmit: { submit() }
                )
                Button(prompt.confirm) { submit() }
                    .buttonStyle(IDEButtonStyle(kind: .primary, fullWidth: true))
                    .disabled(text.trimmed.isEmpty)
                Spacer()
            }
            .padding(Space.md)
            .background(palette.background.ignoresSafeArea())
            .navigationTitle(prompt.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.height(260)])
    }

    private func submit() {
        let trimmed = text.trimmed
        guard !trimmed.isEmpty else { return }
        prompt.action(trimmed)
        dismiss()
    }
}
