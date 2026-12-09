import SwiftUI
import Combine

enum AppTab: String, CaseIterable, Identifiable {
    case projects
    case editor
    case agent
    case terminal
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .projects: return "Projects"
        case .editor: return "Editor"
        case .agent: return "Agent"
        case .terminal: return "Terminal"
        case .settings: return "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .projects: return "square.stack.3d.up.fill"
        case .editor: return "curlybraces"
        case .agent: return "sparkles"
        case .terminal: return "terminal.fill"
        case .settings: return "slider.horizontal.3"
        }
    }
}

@MainActor
final class AppModel: ObservableObject {
    let settings: SettingsStore
    let toasts: ToastCenter
    let projects: ProjectStore
    let providers: ProviderStore
    let agent: AgentModel
    let cloud: CloudStore
    let terminal: TerminalModel
    let git: GitModel

    @Published var workspace: WorkspaceModel?
    @Published var openProjectID: UUID?
    @Published var selectedTab: AppTab = .projects
    @Published var startupError: String?
    @Published var showingNewProject = false
    @Published var showingImporter = false
    /// Set when a project's folder grant is broken; the UI offers to re-pick it.
    @Published var reconnectProject: IDEProject?

    private let database: Database
    private let projectRepository: ProjectRepository
    private let chatRepository: ChatRepository

    init() {
        let toasts = ToastCenter()
        let settings = SettingsStore()
        self.toasts = toasts
        self.settings = settings

        var database: Database
        var bootError: String?
        do {
            try AppPaths.prepare()
            database = try Database(path: AppPaths.database.path)
        } catch {
            bootError = Log.describe(error)
            database = Database.inMemory()
        }

        self.database = database
        let projectRepository = ProjectRepository(db: database)
        let providerRepository = ProviderRepository(db: database)
        let chatRepository = ChatRepository(db: database)
        self.projectRepository = projectRepository
        self.chatRepository = chatRepository

        let providers = ProviderStore(repository: providerRepository)
        self.providers = providers
        self.projects = ProjectStore(repository: projectRepository, toasts: toasts)

        let cloud = CloudStore(settings: settings)
        self.cloud = cloud
        self.agent = AgentModel(providers: providers, chatRepository: chatRepository, settings: settings, toasts: toasts)
        self.terminal = TerminalModel(settings: settings)
        self.git = GitModel()
        self.startupError = bootError
        self.agent.cloud = cloud
        self.terminal.cloud = cloud
        self.projects.seedOnMyiPhoneProjectIfNeeded()
        self.lastBackup = BackupService.latest()
        if projects.projects.isEmpty,
           let backup = lastBackup,
           UserDefaults.standard.string(forKey: Self.dismissedRestoreKey) != backup.url.lastPathComponent {
            // A database with nothing in it but a snapshot on disk usually means
            // an update or reinstall reset our data. Offer the snapshot back.
            pendingRestore = backup
        }
        createAutomaticBackup()
    }

    static let dismissedRestoreKey = "MobileIDE.dismissedRestoreBackup"

    // MARK: - Backups

    @Published var lastBackup: BackupService.Snapshot?
    @Published var backupInProgress = false
    @Published var backupMessage: String?
    /// Set when a restore is waiting for the user to confirm.
    @Published var pendingRestore: BackupService.Snapshot?
    @Published var showingRestorePicker = false

    /// Writes a snapshot. Called at launch and whenever the app backgrounds, so
    /// recent work survives a reinstall of the same app.
    func createAutomaticBackup() {
        guard !backupInProgress else { return }
        // Do not overwrite a healthy history with an empty database; the user is
        // probably about to be offered a restore instead.
        if projects.projects.isEmpty, lastBackup != nil { return }
        backupInProgress = true
        let data = settings.exportData()
        Task {
            let snapshot = try? BackupService.snapshot(database: database, settings: data)
            backupInProgress = false
            if let snapshot { lastBackup = snapshot }
        }
    }

    func backupNow() {
        backupInProgress = true
        let data = settings.exportData()
        Task {
            do {
                lastBackup = try BackupService.snapshot(database: database, settings: data)
                backupInProgress = false
                backupMessage = "Saved to Files → On My iPhone → MobileIDE → Backups."
            } catch {
                backupInProgress = false
                backupMessage = Log.describe(error)
            }
        }
    }

    /// Restores a snapshot in place and reloads everything that reads from the DB.
    func restore(_ snapshot: BackupService.Snapshot) {
        backupInProgress = true
        Task {
            do {
                let settingsData = try BackupService.restore(snapshot.url, into: database)
                if let settingsData { settings.applyBackup(settingsData) }
                reloadAfterRestore()
                backupInProgress = false
                backupMessage = "Restored the backup from \(Format.relative(snapshot.date))."
            } catch {
                backupInProgress = false
                backupMessage = Log.describe(error)
            }
        }
    }

    /// Restores a backup the user picked from Files (for a fresh install).
    func restoreFromFiles(_ url: URL) {
        backupInProgress = true
        Task {
            do {
                let settingsData = try BackupService.restore(url, into: database)
                if let settingsData { settings.applyBackup(settingsData) }
                reloadAfterRestore()
                backupInProgress = false
                toasts.show("Backup restored. Your projects are back.", symbol: "arrow.counterclockwise.circle.fill")
            } catch {
                backupInProgress = false
                toasts.show(Log.describe(error), symbol: "exclamationmark.triangle.fill")
            }
        }
    }

    /// Pulls fresh rows into the stores after the database was replaced.
    private func reloadAfterRestore() {
        closeWorkspace()
        projects.load()
        providers.load()
        projects.seedOnMyiPhoneProjectIfNeeded()
        if let project = projects.projects.first(where: { $0.pinned }) ?? projects.projects.first {
            open(project)
        }
    }

    // MARK: - Picking folders

    /// Opens the system folder picker. Presenting it from UIKit instead of a
    /// SwiftUI sheet keeps it working inside the New Project sheet.
    func presentFolderPicker(completion: ((URL) -> Void)? = nil) {
        DocumentPicker.pickFolder { [weak self] url in
            guard let self, let url else { return }
            if let completion {
                completion(url)
            } else {
                self.addLocalFolder(url)
            }
        }
    }

    func addLocalFolder(_ url: URL) {
        do {
            let project = try projects.importLocalFolder(url)
            open(project)
            toasts.show("Opened \(project.name)", symbol: "folder.fill")
        } catch {
            toasts.show(Log.describe(error), symbol: "exclamationmark.triangle.fill")
        }
    }

    /// Opens the app's own visible Projects folder (On My iPhone in Files).
    func openOnMyiPhoneFolder() {
        do {
            let project = try projects.ensureOnMyiPhoneProject()
            open(project)
            toasts.show("Opened \(project.name)", symbol: "folder.fill")
        } catch {
            toasts.show(Log.describe(error), symbol: "exclamationmark.triangle.fill")
        }
    }

    /// Re-picks the folder for a project whose grant went stale, then opens it.
    func reconnect(_ project: IDEProject) {
        DocumentPicker.pickFolder { [weak self] url in
            guard let self, let url else { return }
            do {
                try self.projects.relink(project.id, to: url)
                guard let updated = self.projects.project(id: project.id) else { return }
                self.open(updated)
            } catch {
                self.toasts.show(Log.describe(error), symbol: "exclamationmark.triangle.fill")
            }
        }
    }

    // MARK: - Project lifecycle

    func open(_ project: IDEProject) {
        guard project.kind != .cloud else {
            Task { await openCloud(project) }
            return
        }
        let store = ProjectFileStore(project: project)
        do {
            try store.open()
        } catch {
            Log.files.error("Open failed for \(project.name, privacy: .public): \(Log.describe(error), privacy: .public)")
            toasts.show("Can’t reach “\(project.name)”", symbol: "lock.slash.fill")
            reconnectProject = project
            return
        }
        let source = LocalDataSource(store: store)
        let workspace = WorkspaceModel(
            project: project,
            dataSource: source,
            toasts: toasts,
            settings: settings
        )
        self.workspace?.close()
        self.workspace = workspace
        openProjectID = project.id
        agent.attach(
            workspace: workspace,
            projectID: project.id,
            git: git,
            terminal: terminal
        )
        git.attach(store: store, workspace: workspace)
        terminal.attachLocal(store: store, workspace: workspace)
        try? projects.touch(project.id)
        selectedTab = .editor
        Task {
            await workspace.refreshTree()
            await agent.loadHistory()
        }
    }

    func openCloud(_ project: IDEProject) async {
        guard let ref = project.cloud else { return }
        do {
            try await cloud.connect(serverURL: ref.serverURL)
            guard let client = cloud.client else { throw CloudAPIError.unauthorized }
            let source = try cloud.dataSource(for: ref)
            let workspace = WorkspaceModel(
                project: project,
                dataSource: source,
                toasts: toasts,
                settings: settings
            )
            self.workspace?.close()
            self.workspace = workspace
            openProjectID = project.id
            agent.attach(workspace: workspace, projectID: project.id, git: git, terminal: terminal)
            git.attachRemote(client: client, projectID: ref.projectID)
            terminal.attachRemote(cloud: cloud, workspace: workspace, projectID: ref.projectID)
            try? projects.touch(project.id)
            selectedTab = .editor
            await workspace.refreshTree()
            await agent.loadHistory()
        } catch {
            toasts.show(Log.describe(error), symbol: "cloud.slash.fill")
        }
    }

    func closeWorkspace() {
        workspace?.close()
        workspace = nil
        openProjectID = nil
        agent.detach()
        git.detach()
        terminal.detach()
    }

    func forget(_ project: IDEProject) {
        if openProjectID == project.id { closeWorkspace() }
        projects.forget(project.id)
        toasts.show("Removed \(project.name) from MobileIDE", symbol: "folder.badge.minus")
    }

    func openImportedFolder(_ url: URL, displayName: String) {
        do {
            let project = try projects.registerInternalFolder(url, name: displayName)
            open(project)
        } catch {
            toasts.show(Log.describe(error), symbol: "exclamationmark.triangle.fill")
        }
    }

    /// Unpacks a picked archive into app storage, registers it, and opens it.
    func importArchive(_ url: URL) async throws -> IDEProject {
        let extracted = try await Task.detached(priority: .userInitiated) {
            try ZipService.extract(url)
        }.value
        let project = try projects.registerInternalFolder(extracted.folder, name: extracted.name)
        open(project)
        return project
    }

    func selectTab(_ tab: AppTab) {
        selectedTab = tab
        guard tab == .editor else { return }
        if workspace == nil {
            toasts.show("Open a project to start editing", symbol: "folder", tone: nil)
        }
    }

    // MARK: - Build info

    var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "Version \(version) (\(build))"
    }

    var buildCommit: String {
        let commit = Bundle.main.infoDictionary?["MobileIDEBuildCommit"] as? String ?? ""
        return commit.isEmpty ? "local build" : String(commit.prefix(10))
    }
}

extension Database {
    /// In-memory database used when the on-disk store cannot be opened. Keeps
    /// the app usable for the current session rather than crashing at launch.
    static func inMemory() -> Database {
        try! Database(path: ":memory:")
    }
}
