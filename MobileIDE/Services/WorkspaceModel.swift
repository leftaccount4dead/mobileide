import Foundation
import SwiftUI

struct EditorTab: Identifiable, Equatable {
    var path: String
    var title: String
    var language: EditorLanguage
    var content: String
    var savedContent: String
    var cursorLine: Int = 1
    var cursorColumn: Int = 1
    var selectionLength: Int = 0
    var isReadOnly: Bool = false

    var id: String { path }
    var isDirty: Bool { content != savedContent }
}

/// Owns open tabs and file operations for the active project.
@MainActor
final class WorkspaceModel: ObservableObject {
    let project: IDEProject
    let dataSource: ProjectDataSource
    private let toasts: ToastCenter
    private let settings: SettingsStore

    @Published var tree: FileNode?
    @Published var tabs: [EditorTab] = []
    @Published var activeTabID: String?
    @Published var isLoadingTree = false
    @Published var treeError: String?
    @Published var searchQuery = ""
    @Published var searchResults: [SearchMatch] = []
    @Published var isSearching = false

    private var lastTreeRefresh = Date.distantPast

    init(project: IDEProject, dataSource: ProjectDataSource, toasts: ToastCenter, settings: SettingsStore) {
        self.project = project
        self.dataSource = dataSource
        self.toasts = toasts
        self.settings = settings
    }

    var activeTab: EditorTab? {
        guard let activeTabID else { return nil }
        return tabs.first { $0.id == activeTabID }
    }

    var isRemote: Bool { dataSource.isRemote }

    // MARK: - Tree

    func refreshTree(showSpinner: Bool = true) async {
        if showSpinner { isLoadingTree = true }
        defer { isLoadingTree = false }
        do {
            tree = try await dataSource.loadTree()
            treeError = nil
            lastTreeRefresh = Date()
        } catch {
            treeError = Log.describe(error)
        }
    }

    func refreshTreeIfStale() {
        guard Date().timeIntervalSince(lastTreeRefresh) > 5 else { return }
        Task { await refreshTree(showSpinner: false) }
    }

    // MARK: - Tabs

    func openFile(_ path: String, line: Int? = nil) {
        if let existing = tabs.firstIndex(where: { $0.path == path }) {
            activeTabID = tabs[existing].id
            return
        }
        Task {
            do {
                let text = try await dataSource.read(path)
                let tab = EditorTab(
                    path: path,
                    title: (path as NSString).lastPathComponent,
                    language: LanguageDetector.language(forPath: path),
                    content: text,
                    savedContent: text
                )
                tabs.append(tab)
                activeTabID = tab.id
            } catch {
                toasts.show(Log.describe(error), symbol: "exclamationmark.triangle.fill", tone: nil)
            }
        }
    }

    func closeTab(_ id: String) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let wasActive = activeTabID == id
        tabs.remove(at: index)
        if wasActive {
            if tabs.isEmpty {
                activeTabID = nil
            } else {
                activeTabID = tabs[min(index, tabs.count - 1)].id
            }
        }
    }

    func closeOtherTabs(keeping id: String) {
        tabs = tabs.filter { $0.id == id }
        activeTabID = id
    }

    func updateContent(tabID: String, content: String) {
        guard let index = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        tabs[index].content = content
        if tabs[index].isDirty {
            scheduleAutoSave(tabID: tabID)
        }
    }

    func updateCursor(tabID: String, line: Int, column: Int) {
        guard let index = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        tabs[index].cursorLine = line
        tabs[index].cursorColumn = column
    }

    private var autoSaveTasks: [String: Task<Void, Never>] = [:]

    private func scheduleAutoSave(tabID: String) {
        guard settings.settings.autoSave else { return }
        autoSaveTasks[tabID]?.cancel()
        autoSaveTasks[tabID] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled else { return }
            self?.save(tabID: tabID, silent: true)
        }
    }

    @discardableResult
    func save(tabID: String, silent: Bool = false) -> Bool {
        guard let index = tabs.firstIndex(where: { $0.id == tabID }) else { return false }
        guard !tabs[index].isReadOnly else { return false }
        let tab = tabs[index]
        guard tab.isDirty else { return true }
        do {
            try writeSynchronously(path: tab.path, content: tab.content)
            let latest = tabs.firstIndex(where: { $0.id == tabID })
            if let latest {
                tabs[latest].savedContent = tabs[latest].content
            }
            if !silent { toasts.show("Saved \(tab.title)") }
            return true
        } catch {
            toasts.show(Log.describe(error), symbol: "exclamationmark.triangle.fill")
            return false
        }
    }

    func saveActiveTab() {
        guard let activeTabID else { return }
        save(tabID: activeTabID)
    }

    /// Writes via the data source. Local writes are synchronous (fast, and keeps
    /// the editor's save gesture feeling instant); remote writes fall back to a
    /// task with an explicit success toast.
    private func writeSynchronously(path: String, content: String) throws {
        if let local = dataSource as? LocalDataSource {
            try local.store.write(path, content: content)
        } else {
            let source = dataSource
            Task {
                do {
                    try await source.write(path, content: content)
                    toasts.show("Uploaded \(path)", symbol: "arrow.up.circle.fill")
                } catch {
                    toasts.show(Log.describe(error), symbol: "exclamationmark.triangle.fill")
                }
            }
        }
    }

    // MARK: - File operations

    func createFile(in directory: String, name: String, content: String = "") async -> String? {
        let path = String.pathJoin(directory, name)
        do {
            try await dataSource.createFile(path, content: content)
            await refreshTree(showSpinner: false)
            openFile(path)
            return path
        } catch {
            toasts.show(Log.describe(error), symbol: "exclamationmark.triangle.fill")
            return nil
        }
    }

    func createDirectory(in directory: String, name: String) async {
        do {
            try await dataSource.createDirectory(String.pathJoin(directory, name))
            await refreshTree(showSpinner: false)
        } catch {
            toasts.show(Log.describe(error), symbol: "exclamationmark.triangle.fill")
        }
    }

    func rename(_ path: String, to newName: String) async -> String? {
        let parent = (path as NSString).deletingLastPathComponent
        let destination = parent.isEmpty ? newName : String.pathJoin(parent, newName)
        do {
            try await dataSource.move(path, to: destination)
            if let index = tabs.firstIndex(where: { $0.path == path }) {
                tabs[index].path = destination
                tabs[index].title = newName
                tabs[index].language = LanguageDetector.language(forPath: destination)
                if activeTabID == path { activeTabID = destination }
            }
            await refreshTree(showSpinner: false)
            return destination
        } catch {
            toasts.show(Log.describe(error), symbol: "exclamationmark.triangle.fill")
            return nil
        }
    }

    func delete(_ path: String) async {
        do {
            try await dataSource.delete(path)
            tabs.removeAll { $0.path == path || $0.path.hasPrefix(path + "/") }
            if let activeTabID, !tabs.contains(where: { $0.id == activeTabID }) {
                self.activeTabID = tabs.first?.id
            }
            await refreshTree(showSpinner: false)
            toasts.show("Deleted \(path)", symbol: "trash.fill")
        } catch {
            toasts.show(Log.describe(error), symbol: "exclamationmark.triangle.fill")
        }
    }

    // MARK: - Find in files

    func findInFiles(_ query: String) async {
        let trimmed = query.trimmed
        guard trimmed.count >= 2 else {
            searchResults = []
            return
        }
        isSearching = true
        defer { isSearching = false }
        do {
            searchResults = try await dataSource.search(trimmed)
        } catch {
            toasts.show(Log.describe(error), symbol: "exclamationmark.triangle.fill")
        }
    }

    // MARK: - Agent support

    /// Reads a file for the agent, tolerating binary files and size limits.
    func readForAgent(_ path: String) async throws -> String {
        try await dataSource.read(path)
    }

    func writeFromAgent(_ path: String, content: String) async throws {
        try await dataSource.write(path, content: content)
        if let index = tabs.firstIndex(where: { $0.path == path }) {
            tabs[index].savedContent = content
            if tabs[index].content == tabs[index].savedContent {
                tabs[index].content = content
            }
        }
        await refreshTree(showSpinner: false)
    }

    func deleteFromAgent(_ path: String) async throws {
        try await dataSource.delete(path)
        tabs.removeAll { $0.path == path || $0.path.hasPrefix(path + "/") }
        await refreshTree(showSpinner: false)
    }

    func close() {
        if let local = dataSource as? LocalDataSource {
            local.store.close()
        }
        tabs = []
        activeTabID = nil
        tree = nil
    }
}
