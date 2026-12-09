import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var providers: ProviderStore
    @Environment(\.palette) private var palette

    @State private var showingProviders = false
    @State private var showingAddProvider = false
    @State private var showingCloud = false
    @State private var showingReset = false
    @State private var showingRestoreOptions = false
    @State private var restoreChoices: [BackupService.Snapshot] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.lg) {
                header
                aiSection
                appearanceSection
                editorSection
                agentSection
                cloudSection
                dataSection
                aboutSection
            }
            .padding(.horizontal, Space.md)
            .padding(.top, 12)
            .padding(.bottom, Space.xl)
        }
        .background(palette.background.ignoresSafeArea())
        .sheet(isPresented: $showingProviders) {
            ProviderListView()
                .environmentObject(providers)
                .environment(\.palette, palette)
        }
        .sheet(isPresented: $showingAddProvider) {
            ProviderEditView(provider: AIProvider(name: "My provider"))
                .environmentObject(providers)
                .environment(\.palette, palette)
        }
        .sheet(isPresented: $showingCloud) {
            CloudWorkspaceSheet()
                .environmentObject(app)
                .environmentObject(app.cloud)
                .environmentObject(app.toasts)
                .environment(\.palette, palette)
        }
        .confirmationDialog("Reset all settings?", isPresented: $showingReset, titleVisibility: .visible) {
            Button("Reset settings", role: .destructive) {
                settings.reset()
                app.toasts.show("Settings reset", symbol: "arrow.counterclockwise")
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Restore a backup", isPresented: $showingRestoreOptions, titleVisibility: .visible) {
            ForEach(restoreChoices) { snapshot in
                Button("\(Format.relative(snapshot.date)) · \(BackupService.sizeText(snapshot.size))") {
                    app.restore(snapshot)
                }
            }
            Button("Choose a file…") {
                DocumentPicker.pickArchive { url in
                    guard let url else { return }
                    app.restoreFromFiles(url)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This replaces the current projects, providers and chats with the snapshot. Your project folders themselves are never modified.")
        }
        .onChange(of: app.showingRestorePicker) { wantsToRestore in
            guard wantsToRestore else { return }
            app.showingRestorePicker = false
            restoreChoices = BackupService.snapshots()
            if restoreChoices.isEmpty {
                DocumentPicker.pickArchive { url in
                    guard let url else { return }
                    app.restoreFromFiles(url)
                }
            } else {
                showingRestoreOptions = true
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Settings")
                .font(.system(size: 32, weight: .bold, design: .rounded))
                .foregroundStyle(palette.textPrimary)
            Text("Your providers, your keys, your rules.")
                .font(.system(size: 13.5))
                .foregroundStyle(palette.textSecondary)
        }
    }

    // MARK: - AI

    private var aiSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "AI providers", subtitle: "Bring your own OpenAI- or Anthropic-compatible endpoint.") {
                Button("Manage") { showingProviders = true }
                    .buttonStyle(IDEButtonStyle(kind: .ghost))
            }
            if let active = providers.activeProvider {
                Panel {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 11).fill(palette.accentSoft).frame(width: 38, height: 38)
                            Image(systemName: "sparkles")
                                .foregroundStyle(palette.accent)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(active.name)
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundStyle(palette.textPrimary)
                            Text("\(active.format.label) · \(active.model)")
                                .font(Typography.mono(11))
                                .foregroundStyle(palette.textTertiary)
                                .lineLimit(1)
                        }
                        Spacer()
                        if providers.hasAPIKey(for: active) {
                            Badge(text: "KEY SET", tone: palette.mint)
                        } else {
                            Badge(text: "NO KEY", tone: palette.warning)
                        }
                    }
                }
            } else {
                Panel {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("No provider configured")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                        Text("Add any OpenAI-compatible or Anthropic-compatible API. Keys live in the Keychain and are never written to project files.")
                            .font(.system(size: 12.5))
                            .foregroundStyle(palette.textSecondary)
                        Button("Add provider") { showingAddProvider = true }
                            .buttonStyle(IDEButtonStyle(kind: .primary))
                    }
                }
            }
        }
    }

    // MARK: - Appearance

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Appearance")
            Panel {
                VStack(spacing: 14) {
                    HStack(spacing: 8) {
                        ForEach(ThemeMode.allCases) { mode in
                            Button {
                                withAnimation(.easeOut(duration: 0.2)) {
                                    settings.settings.themeMode = mode
                                }
                            } label: {
                                VStack(spacing: 5) {
                                    Image(systemName: mode.symbol)
                                        .font(.system(size: 14, weight: .semibold))
                                    Text(mode.label)
                                        .font(.system(size: 10.5, weight: .medium))
                                }
                                .foregroundStyle(settings.settings.themeMode == mode ? palette.accent : palette.textSecondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(settings.settings.themeMode == mode ? palette.accentSoft : palette.surfaceAlt)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10)
                                        .strokeBorder(settings.settings.themeMode == mode ? palette.accent.opacity(0.4) : palette.border)
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Toggle(isOn: $settings.settings.hapticsEnabled) {
                        settingsRow("Haptics", detail: "Tap feedback in lists and tabs")
                    }
                    .tint(palette.accent)
                    .onChange(of: settings.settings.hapticsEnabled) { value in
                        UserDefaults.standard.set(value, forKey: "dev.mobileide.haptics")
                    }
                }
            }
        }
    }

    // MARK: - Editor

    private var editorSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Editor")
            Panel {
                VStack(spacing: 14) {
                    HStack {
                        settingsRow("Font size", detail: "\(Int(settings.settings.editorFontSize)) pt")
                        Stepper("", value: $settings.settings.editorFontSize, in: 11...22, step: 1)
                            .labelsHidden()
                            .fixedSize()
                    }
                    DividerLine()
                    HStack {
                        settingsRow("Tab size", detail: "\(settings.settings.tabSize) spaces")
                        Stepper("", value: $settings.settings.tabSize, in: 2...8, step: 1)
                            .labelsHidden()
                            .fixedSize()
                    }
                    DividerLine()
                    Toggle(isOn: $settings.settings.insertSpaces) {
                        settingsRow("Insert spaces", detail: "Use spaces instead of tab characters")
                    }
                    .tint(palette.accent)
                    Toggle(isOn: $settings.settings.wordWrap) {
                        settingsRow("Word wrap", detail: "Soft-wrap long lines")
                    }
                    .tint(palette.accent)
                    Toggle(isOn: $settings.settings.lineNumbers) {
                        settingsRow("Line numbers", detail: "Show the gutter")
                    }
                    .tint(palette.accent)
                    Toggle(isOn: $settings.settings.highlightActiveLine) {
                        settingsRow("Highlight active line", detail: "Subtle current-line tint")
                    }
                    .tint(palette.accent)
                    Toggle(isOn: $settings.settings.autoSave) {
                        settingsRow("Auto-save", detail: "Save dirty tabs after a pause")
                    }
                    .tint(palette.accent)
                }
            }
        }
    }

    // MARK: - Agent

    private var agentSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Agent permissions", subtitle: "Tools stage changes; nothing is written until applied.")
            Panel {
                VStack(spacing: 14) {
                    permissionRow(
                        title: "Read files",
                        detail: "List, read and search project files",
                        selection: $settings.settings.agentReadPermission
                    )
                    DividerLine()
                    permissionRow(
                        title: "Write files",
                        detail: "Create and modify files",
                        selection: $settings.settings.agentWritePermission
                    )
                    DividerLine()
                    permissionRow(
                        title: "Delete files",
                        detail: "Destructive, always previewed first",
                        selection: $settings.settings.agentDeletePermission
                    )
                    DividerLine()
                    HStack {
                        settingsRow("Max tool steps", detail: "Per message")
                        Stepper("", value: $settings.settings.agentMaxSteps, in: 4...40, step: 2)
                            .labelsHidden()
                            .fixedSize()
                    }
                    Toggle(isOn: $settings.settings.agentIncludeFileTree) {
                        settingsRow("Include file tree", detail: "Give the agent project structure")
                    }
                    .tint(palette.accent)
                }
            }
        }
    }

    private func permissionRow(title: String, detail: String, selection: Binding<AgentPermission>) -> some View {
        HStack {
            settingsRow(title, detail: detail)
            Spacer()
            Picker("", selection: selection) {
                ForEach(AgentPermission.allCases) { permission in
                    Text(permission.label).tag(permission)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 170)
            .disabled(title == "Read files")
        }
    }

    // MARK: - Cloud

    private var cloudSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Cloud workspaces", subtitle: "Optional. Run agents, Git and a real shell on your own server.")
            Panel {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 11)
                            .fill(Color(hex: 0xB388FF).opacity(0.16))
                            .frame(width: 38, height: 38)
                        Image(systemName: "cloud.fill")
                            .foregroundStyle(Color(hex: 0xB388FF))
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(app.cloud.activeServer?.name ?? "Not connected")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                        Text(app.cloud.activeServer?.url ?? "Add your VPS or home server")
                            .font(.system(size: 11.5))
                            .foregroundStyle(palette.textTertiary)
                            .lineLimit(1)
                    }
                    Spacer()
                    if app.cloud.isConnected {
                        Badge(text: "ONLINE", tone: palette.mint)
                    }
                    Button(app.cloud.isConnected ? "Manage" : "Connect") { showingCloud = true }
                        .buttonStyle(IDEButtonStyle(kind: .secondary))
                }
            }
        }
    }

    // MARK: - Data

    private var dataSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(
                title: "Data & backups",
                subtitle: "Projects, providers and chats live on this iPhone. Snapshots are written to Files → On My iPhone → MobileIDE → Backups."
            )
            Panel {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Last snapshot")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(palette.textPrimary)
                            if let backup = app.lastBackup {
                                Text("\(Format.relative(backup.date)) · \(BackupService.sizeText(backup.size))")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(palette.textTertiary)
                            } else {
                                Text("None yet")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(palette.textTertiary)
                            }
                        }
                        Spacer()
                        if app.backupInProgress {
                            ProgressView().controlSize(.small)
                        }
                    }
                    HStack(spacing: 8) {
                        Button("Back up now") { app.backupNow() }
                            .buttonStyle(IDEButtonStyle(kind: .secondary))
                            .disabled(app.backupInProgress)
                        Button("Restore…") { app.showingRestorePicker = true }
                            .buttonStyle(IDEButtonStyle(kind: .secondary))
                            .disabled(app.backupInProgress)
                    }
                    Text("Automatic snapshots are taken when the app launches and goes to the background, and the five newest are kept. Backups survive app updates. To keep them across uninstalling, copy MobileIDE-Backup.zip from Files to iCloud Drive.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let message = app.backupMessage {
                        Text(message)
                            .font(.system(size: 12))
                            .foregroundStyle(palette.mint)
                    }
                }
            }
        }
    }

    // MARK: - About

    private var aboutSection: some View {        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "About")
            Panel {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("MobileIDE")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                        Spacer()
                        Text(app.versionText)
                            .font(Typography.mono(11))
                            .foregroundStyle(palette.textTertiary)
                    }
                    HStack {
                        Text("Build commit")
                            .font(.system(size: 12.5))
                            .foregroundStyle(palette.textSecondary)
                        Spacer()
                        Text(app.buildCommit)
                            .font(Typography.mono(11))
                            .foregroundStyle(palette.textTertiary)
                    }
                    DividerLine()
                    Text("A native iPhone IDE with a real code editor, filesystem access and a bring-your-own-provider agent. Built with SwiftUI and CodeMirror 6.")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.textTertiary)
                    Button("Reset settings", role: .destructive) { showingReset = true }
                        .buttonStyle(IDEButtonStyle(kind: .danger))
                }
            }
        }
    }

    private func settingsRow(_ title: String, detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(palette.textPrimary)
            if let detail {
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.textTertiary)
            }
        }
    }
}
