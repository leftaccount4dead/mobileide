import SwiftUI

struct RootView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var toasts: ToastCenter
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var projects: ProjectStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var animateTab = false

    private var palette: Palette {
        Palette.resolved(settings.settings.themeMode, scheme: colorScheme)
    }

    var body: some View {
        ZStack {
            palette.background.ignoresSafeArea()

            VStack(spacing: 0) {
                ZStack {
                    switch app.selectedTab {
                    case .projects:
                        ProjectsView()
                            .transition(.opacity)
                    case .editor:
                        if let workspace = app.workspace {
                            EditorView(workspace: workspace)
                                .transition(.opacity)
                        } else {
                            NoWorkspaceView(tab: .editor)
                        }
                    case .agent:
                        if let workspace = app.workspace {
                            AgentView(workspace: workspace)
                                .transition(.opacity)
                        } else {
                            NoWorkspaceView(tab: .agent)
                        }
                    case .terminal:
                        TerminalView(terminal: app.terminal, workspace: app.workspace)
                            .transition(.opacity)
                    case .settings:
                        SettingsView()
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                tabBar
            }

            if let error = app.startupError {
                startupErrorBanner(error)
            }
        }
        .environment(\.palette, palette)
        .preferredColorScheme(settings.preferredScheme)
        .onChange(of: scenePhase) { phase in
            // Snapshot on the way out, when there is no UI cost.
            if phase == .background { app.createAutomaticBackup() }
        }
        .toastOverlay()
        .sheet(isPresented: $app.showingNewProject) {
            NewProjectSheet()
                .environmentObject(app)
                .environmentObject(toasts)
                .environment(\.palette, palette)
                .preferredColorScheme(settings.preferredScheme)
        }
        .alert(
            "Restore your saved data?",
            isPresented: Binding(
                get: { app.pendingRestore != nil },
                set: { if !$0 { app.pendingRestore = nil } }
            ),
            presenting: app.pendingRestore
        ) { snapshot in
            Button("Restore") {
                app.pendingRestore = nil
                app.restore(snapshot)
            }
            Button("Start fresh", role: .cancel) {
                UserDefaults.standard.set(snapshot.url.lastPathComponent, forKey: AppModel.dismissedRestoreKey)
                app.pendingRestore = nil
            }
        } message: { snapshot in
            Text("MobileIDE found a backup from \(Format.relative(snapshot.date)). Restoring brings back your projects, providers and chats. Your files on disk are not changed.")
        }
        .alert(
            "Folder access expired",
            isPresented: Binding(
                get: { app.reconnectProject != nil },
                set: { if !$0 { app.reconnectProject = nil } }
            ),
            presenting: app.reconnectProject
        ) { project in
            Button("Choose folder") {
                app.reconnectProject = nil
                app.reconnect(project)
            }
            Button("Not now", role: .cancel) { app.reconnectProject = nil }
        } message: { project in
            Text("“\(project.name)” can’t be opened because iOS revoked access, usually after the app was reinstalled or the folder moved. Pick the folder again to reconnect it. Your files are not touched.")
        }
        .sheet(isPresented: $app.showingImporter) {
            ImportSheet()
                .environmentObject(app)
                .environmentObject(toasts)
                .environment(\.palette, palette)
        }
    }

    // MARK: - Tab bar

    private var tabBar: some View {
        HStack(spacing: 2) {
            ForEach(AppTab.allCases) { tab in
                Button {
                    guard app.selectedTab != tab else { return }
                    Haptics.tap()
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
                        app.selectTab(tab)
                    }
                } label: {
                    VStack(spacing: 3) {
                        ZStack {
                            if app.selectedTab == tab {
                                Capsule()
                                    .fill(palette.accentSoft)
                                    .frame(width: 46, height: 28)
                                    .transition(.scale.combined(with: .opacity))
                            }
                            Image(systemName: tab.symbol)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(app.selectedTab == tab ? palette.accent : palette.textTertiary)
                                .overlay(alignment: .topTrailing) {
                                    if tab == .agent && app.agent.isRunning {
                                        ProgressView()
                                            .controlSize(.mini)
                                            .offset(x: 12, y: -6)
                                    }
                                }
                        }
                        .frame(height: 28)
                        Text(tab.title)
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(app.selectedTab == tab ? palette.accent : palette.textTertiary)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .padding(.bottom, 2)
        .background(
            palette.surface
                .overlay(alignment: .top) {
                    Rectangle().fill(palette.border).frame(height: 1)
                }
                .ignoresSafeArea(edges: .bottom)
        )
    }

    private func startupErrorBanner(_ message: String) -> some View {
        VStack {
            Spacer()
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.octagon.fill")
                    .foregroundStyle(palette.danger)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Local database unavailable")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                    Text(message)
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.textSecondary)
                    Text("MobileIDE is running with temporary storage. Projects and chats will not persist after quitting.")
                        .font(.system(size: 11))
                        .foregroundStyle(palette.textTertiary)
                }
            }
            .padding(12)
            .background(palette.surfaceRaised)
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(palette.danger.opacity(0.4)))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .padding(.horizontal, 16)
            .padding(.bottom, 84)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - New project

struct NewProjectSheet: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var toasts: ToastCenter
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var parentURL: URL? = AppPaths.projectsRoot
    @State private var isCreating = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.lg) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("New project")
                            .font(.system(size: 26, weight: .bold, design: .rounded))
                            .foregroundStyle(palette.textPrimary)
                        Text("MobileIDE creates a real folder in the location you choose — no hidden copies.")
                            .font(.system(size: 13.5))
                            .foregroundStyle(palette.textSecondary)
                    }

                    Panel {
                        VStack(alignment: .leading, spacing: Space.md) {
                            LabeledField(title: "Project name") {
                                IDETextField(placeholder: "my-app", text: $name, capitalization: .never)
                            }
                            LabeledField(
                                title: "Location",
                                hint: parentURL == nil
                                    ? "Choose a folder in Files (iCloud Drive, On My iPhone, or a provider)."
                                    : locationDescription
                            ) {
                                Button {
                                    app.presentFolderPicker { url in
                                        parentURL = url
                                    }
                                } label: {
                                    HStack {
                                        Image(systemName: "folder.badge.plus")
                                        Text(parentURL == nil ? "Choose parent folder" : "Change folder")
                                        Spacer()
                                        if parentURL != nil {
                                            Image(systemName: "checkmark")
                                                .foregroundStyle(palette.mint)
                                        }
                                    }
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(palette.textPrimary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 11)
                                    .background(palette.surfaceAlt)
                                    .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(palette.border))
                                    .clipShape(RoundedRectangle(cornerRadius: 11))
                                }
                                .buttonStyle(.plain)
                            }
                            if let error {
                                Text(error)
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(palette.danger)
                            }
                        }
                    }

                    Panel {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Starter files")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(palette.textSecondary)
                            Toggle("Create README.md", isOn: .constant(true))
                                .disabled(true)
                                .font(.system(size: 13.5))
                                .tint(palette.accent)
                            Text("A README is created so the folder is never empty. You can rename or delete it later.")
                                .font(.system(size: 11.5))
                                .foregroundStyle(palette.textTertiary)
                        }
                    }

                    Button {
                        create()
                    } label: {
                        HStack {
                            if isCreating { ProgressView().tint(palette.isDark ? .black : .white) }
                            Text(isCreating ? "Creating…" : "Create project")
                        }
                    }
                    .buttonStyle(IDEButtonStyle(kind: .primary, fullWidth: true))
                    .disabled(name.trimmed.isEmpty || parentURL == nil || isCreating)
                    .opacity(name.trimmed.isEmpty || parentURL == nil ? 0.5 : 1)
                }
                .padding(Space.md)
            }
            .background(palette.background.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(palette.textSecondary)
                }
            }
        }
    }

    private var locationDescription: String {
        guard let parentURL else { return "" }
        if parentURL.standardizedFileURL.path == AppPaths.projectsRoot.standardizedFileURL.path {
            return "On My iPhone → MobileIDE → Projects (visible in Files)"
        }
        return "Folder: \(parentURL.lastPathComponent)"
    }

    private func create() {
        guard let parentURL else { return }
        isCreating = true
        error = nil
        do {
            let project = try app.projects.createLocalProject(named: name, in: parentURL)
            do {
                if let store = try? ProjectFileStore(project: project) {
                    try store.open()
                    try store.createFile("README.md", content: "# \(project.name)\n\nCreated with MobileIDE.\n")
                }
            } catch {
                // The README is a convenience; the project is already usable.
                Log.files.warning("Could not write starter README: \(Log.describe(error), privacy: .public)")
            }
            app.open(project)
            toasts.show("Created \(project.name)", symbol: "sparkles")
            dismiss()
        } catch {
            self.error = Log.describe(error)
        }
        isCreating = false
    }
}

// MARK: - Import

struct ImportSheet: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var toasts: ToastCenter
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    @State private var isImporting = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Space.lg) {
                Text("Import a project")
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .foregroundStyle(palette.textPrimary)
                Text("Import a ZIP archive. MobileIDE extracts it into app storage, where you can edit it. The original archive is untouched.")
                    .font(.system(size: 13.5))
                    .foregroundStyle(palette.textSecondary)
                Panel {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("ZIP archives up to 100 MB", systemImage: "doc.zipper")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(palette.textPrimary)
                        Text("Folder references inside the archive are preserved. Hidden files and .git directories are included.")
                            .font(.system(size: 12))
                            .foregroundStyle(palette.textTertiary)
                    }
                }
                if let error {
                    Text(error)
                        .font(.system(size: 12.5))
                        .foregroundStyle(palette.danger)
                }
                Button {
                    DocumentPicker.pickArchive { url in
                        guard let url else { return }
                        importArchive(url)
                    }
                } label: {
                    HStack {
                        if isImporting { ProgressView().tint(palette.isDark ? .black : .white) }
                        Text(isImporting ? "Importing…" : "Choose ZIP archive")
                    }
                }
                .buttonStyle(IDEButtonStyle(kind: .primary, fullWidth: true))
                .disabled(isImporting)
                Spacer()
            }
            .padding(Space.md)
            .background(palette.background.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .foregroundStyle(palette.textSecondary)
                }
            }
        }
    }

    private func importArchive(_ url: URL) {
        isImporting = true
        error = nil
        Task {
            do {
                let project = try await app.importArchive(url)
                toasts.show("Imported \(project.name)", symbol: "doc.zipper")
                dismiss()
            } catch {
                self.error = Log.describe(error)
            }
            isImporting = false
        }
    }
}


private struct NoWorkspaceView: View {
    let tab: AppTab
    @EnvironmentObject private var app: AppModel
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: tab.symbol)
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(palette.textTertiary)
            Text("No project open")
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .foregroundStyle(palette.textPrimary)
            Text("Open a project to use the editor and agent.")
                .font(.system(size: 12.5))
                .foregroundStyle(palette.textSecondary)
            Button("Choose a project") {
                app.selectedTab = .projects
            }
            .buttonStyle(IDEButtonStyle(kind: .secondary))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.background)
    }
}
