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

        if let existing = projects.first(where: { $0.bookmark == bookmark && $0.kind == .local }) {
            try touch(existing.id)
            return existing
        }

        let project = IDEProject(
            name: url.lastPathComponent,
            kind: .local,
            bookmark: bookmark,
            pathHint: url.path,
            colorIndex: projects.count % 6
        )
        try repository.save(project)
        projects.insert(project, at: 0)
        return project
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

    /// Registers a folder inside the app's own sandbox (for imported archives).
    func registerInternalFolder(_ url: URL, name: String) throws -> IDEProject {
        let bookmark = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        let project = IDEProject(
            name: name,
            kind: .local,
            bookmark: bookmark,
            pathHint: "Imported · \(url.lastPathComponent)",
            colorIndex: projects.count % 6
        )
        try repository.save(project)
        projects.insert(project, at: 0)
        return project
    }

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
