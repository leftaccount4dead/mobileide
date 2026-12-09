import Foundation
import SwiftUI

@MainActor
final class ProjectStore: ObservableObject {
    @Published private(set) var projects: [IDEProject] = []
    @Published var lastError: String?

    private let repository: ProjectRepository
    private let toasts: ToastCenter

    init(repository: ProjectRepository, toasts: ToastCenter) {
        self.repository = repository
        self.toasts = toasts
        load()
    }

    func load() {
        do {
            projects = try repository.all()
        } catch {
            lastError = Log.describe(error)
        }
    }

    func project(id: UUID) -> IDEProject? {
        projects.first { $0.id == id }
    }

    /// Opens a folder the user picked through the Files app and stores a
    /// security-scoped bookmark so the grant survives relaunches.
    func importLocalFolder(_ url: URL) throws -> IDEProject {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let bookmark: Data
        do {
            bookmark = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        } catch {
            throw FileServiceError.accessDenied
        }

        if let existing = projects.first(where: { $0.kind == .local && resolves($0, to: url) }) {
            try touch(existing.id)
            return existing
        }

        let project = IDEProject(
            name: url.lastPathComponent,
            kind: .local,
            bookmark: bookmark,
            pathHint: url.standardizedFileURL.path,
            colorIndex: projects.count % 6
        )
        try repository.save(project)
        projects.insert(project, at: 0)
        return project
    }

    /// Compares a stored project with a picked URL by resolved path, so the same
    /// folder is never registered twice (bookmark bytes can differ between picks).
    private func resolves(_ project: IDEProject, to url: URL) -> Bool {
        let target = url.standardizedFileURL.path
        if let hint = project.pathHint, hint == target { return true }
        guard let bookmark = project.bookmark else { return false }
        var stale = false
        guard let resolved = try? URL(
            resolvingBookmarkData: bookmark,
            options: [],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        ) else { return false }
        return resolved.standardizedFileURL.path == target
    }

    /// Creates a new folder inside a user-chosen parent directory.
    func createLocalProject(named rawName: String, in parent: URL) throws -> IDEProject {
        let name = try Self.sanitizedProjectName(rawName)
        let accessed = parent.startAccessingSecurityScopedResource()
        defer { if accessed { parent.stopAccessingSecurityScopedResource() } }

        let folder = parent.appendingPathComponent(name, isDirectory: true)
        if FileManager.default.fileExists(atPath: folder.path) {
            throw FileServiceError.underlying("A folder named “\(name)” already exists here.")
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        } catch {
            throw FileServiceError.underlying(Log.describe(error))
        }
        return try importLocalFolder(folder)
    }

    /// Registers a folder inside the app's own sandbox (for imported archives
    /// and for the visible "On My iPhone" projects folder).
    func registerInternalFolder(_ url: URL, name: String, hint: String? = nil) throws -> IDEProject {
        let bookmark = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        let project = IDEProject(
            name: name,
            kind: .local,
            bookmark: bookmark,
            pathHint: hint ?? "Imported · \(url.lastPathComponent)",
            colorIndex: projects.count % 6
        )
        try repository.save(project)
        projects.insert(project, at: 0)
        return project
    }

    /// Registers the sandbox `Projects` folder once per install so the app
    /// always has a workspace that is reachable from Files.
    @discardableResult
    func seedOnMyiPhoneProjectIfNeeded() -> IDEProject? {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Self.onMyPhoneSeededKey) else { return nil }

        let folder = AppPaths.projectsRoot
        guard FileManager.default.fileExists(atPath: folder.path) else { return nil }
        if let existing = projects.first(where: { $0.kind == .local && resolves($0, to: folder) }) {
            defaults.set(true, forKey: Self.onMyPhoneSeededKey)
            return existing
        }
        guard let project = try? registerInternalFolder(
            folder,
            name: "On My iPhone",
            hint: "On My iPhone · Projects"
        ) else { return nil }
        defaults.set(true, forKey: Self.onMyPhoneSeededKey)
        if let index = projects.firstIndex(where: { $0.id == project.id }) {
            projects[index].pinned = true
            try? repository.save(projects[index])
        }
        projects.sort { lhs, rhs in
            if lhs.pinned != rhs.pinned { return lhs.pinned }
            return lhs.openedAt > rhs.openedAt
        }
        return project
    }

    /// Opens (or registers) the visible sandbox Projects folder.
    func ensureOnMyiPhoneProject() throws -> IDEProject {
        let folder = AppPaths.projectsRoot
        if let existing = projects.first(where: { $0.kind == .local && resolves($0, to: folder) }) {
            try touch(existing.id)
            return existing
        }
        return try registerInternalFolder(folder, name: "On My iPhone", hint: "On My iPhone · Projects")
    }

    static let onMyPhoneSeededKey = "MobileIDE.onMyPhoneProjectSeeded"

    func addCloudProject(name: String, ref: CloudWorkspaceRef) throws -> IDEProject {
        let project = IDEProject(
            name: name,
            kind: .cloud,
            bookmark: nil,
            pathHint: nil,
            cloud: ref,
            colorIndex: projects.count % 6
        )
        try repository.save(project)
        projects.insert(project, at: 0)
        return project
    }

    func touch(_ id: UUID) throws {
        guard let index = projects.firstIndex(where: { $0.id == id }) else { return }
        projects[index].openedAt = Date()
        try repository.save(projects[index])
    }

    func togglePin(_ id: UUID) {
        guard let index = projects.firstIndex(where: { $0.id == id }) else { return }
        projects[index].pinned.toggle()
        try? repository.save(projects[index])
        projects.sort { lhs, rhs in
            if lhs.pinned != rhs.pinned { return lhs.pinned }
            return lhs.openedAt > rhs.openedAt
        }
    }

    /// Removes the project from MobileIDE. The user's files are never deleted.
    func forget(_ id: UUID) {
        do {
            try repository.delete(id: id)
            projects.removeAll { $0.id == id }
        } catch {
            lastError = Log.describe(error)
        }
    }

    func rename(_ id: UUID, to newName: String) {
        guard let index = projects.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = newName.trimmed
        guard !trimmed.isEmpty else { return }
        projects[index].name = trimmed
        try? repository.save(projects[index])
    }

    static func sanitizedProjectName(_ raw: String) throws -> String {
        let trimmed = raw.trimmed
        guard !trimmed.isEmpty, trimmed.count <= 80,
              !trimmed.contains("/"), !trimmed.contains(":"),
              trimmed != ".", trimmed != ".." else {
            throw FileServiceError.invalidName(raw)
        }
        return trimmed
    }
}
