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
            migrateContainerProjects()
        } catch {
            lastError = Log.describe(error)
        }
    }

    /// Earlier builds stored bookmarks even for folders inside the app container.
    /// Those break when the container is renamed on update, so rewrite them as
    /// relative paths. Anything already inside the current container is fixed.
    private func migrateContainerProjects() {
        for index in projects.indices where projects[index].kind == .local && projects[index].internalPath == nil {
            guard let path = containerRelativePath(for: projects[index]) else { continue }
            projects[index].internalPath = path
            projects[index].bookmark = nil
            if let absolute = AppPaths.internalPath(for: AppPaths.url(forInternalPath: path)) {
                projects[index].pathHint = absolute
            }
            try? repository.save(projects[index])
        }
    }

    /// Works out whether a project points at a folder inside the app container,
    /// both for the current container and for a previous one after an update.
    private func containerRelativePath(for project: IDEProject) -> String? {
        // The bundled "On My iPhone" project always points at our Projects folder.
        if project.pathHint == Self.onMyPhoneHint {
            return AppPaths.internalPath(for: AppPaths.projectsRoot)
        }
        if let hint = project.pathHint {
            if let relative = AppPaths.internalPath(for: URL(fileURLWithPath: hint, isDirectory: true)) {
                return relative
            }
            // Recover folders from a previous container by matching the tail of
            // the recorded absolute path, e.g. ".../Documents/Projects".
            for marker in ["Documents/", "Library/Application Support/MobileIDE/"] {
                guard let range = hint.range(of: marker, options: .backwards) else { continue }
                let tail = String(hint[range.lowerBound...])
                if FileManager.default.fileExists(atPath: AppPaths.url(forInternalPath: tail).path) {
                    return tail
                }
            }
        }
        guard let bookmark = project.bookmark else { return nil }
        var stale = false
        guard let resolved = try? URL(
            resolvingBookmarkData: bookmark,
            options: [.withoutUI],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        ) else { return nil }
        return AppPaths.internalPath(for: resolved)
    }

    func project(id: UUID) -> IDEProject? {
        projects.first { $0.id == id }
    }

    /// Opens a folder the user picked through the Files app. External folders get
    /// a security-scoped bookmark; folders inside the app container are stored as
    /// a relative path instead, because the container moves on update.
    func importLocalFolder(_ url: URL) throws -> IDEProject {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        if let existing = projects.first(where: { $0.kind == .local && resolves($0, to: url) }) {
            try touch(existing.id)
            return existing
        }

        if let internalPath = AppPaths.internalPath(for: url) {
            return try registerInternalFolder(url, name: url.lastPathComponent, internalPath: internalPath)
        }

        let bookmark: Data
        do {
            bookmark = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        } catch {
            throw FileServiceError.underlying(
                "iOS refused to grant access to “\(url.lastPathComponent)”. Try copying it into On My iPhone → MobileIDE first."
            )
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

    /// Re-links a project to a folder the user picked again, replacing a stale
    /// bookmark. Names are preserved so the project keeps its place.
    func relink(_ id: UUID, to url: URL) throws {
        guard let index = projects.firstIndex(where: { $0.id == id }) else { return }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        if let internalPath = AppPaths.internalPath(for: url) {
            projects[index].internalPath = internalPath
            projects[index].bookmark = nil
        } else {
            projects[index].bookmark = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            projects[index].internalPath = nil
        }
        projects[index].pathHint = url.standardizedFileURL.path
        projects[index].openedAt = Date()
        try repository.save(projects[index])
    }

    /// Compares a stored project with a picked URL by resolved path, so the same
    /// folder is never registered twice (bookmark bytes can differ between picks).
    private func resolves(_ project: IDEProject, to url: URL) -> Bool {
        let target = url.standardizedFileURL.path
        if let internalPath = project.internalPath {
            return AppPaths.url(forInternalPath: internalPath).standardizedFileURL.path == target
        }
        if let hint = project.pathHint, hint == target { return true }
        guard let bookmark = project.bookmark else { return false }
        var stale = false
        guard let resolved = try? URL(
            resolvingBookmarkData: bookmark,
            options: [.withoutUI],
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

    /// Registers a folder inside the app's own container (imported archives and
    /// the visible "On My iPhone" projects folder). Stored as a relative path so
    /// it keeps working after the container is renamed on update.
    @discardableResult
    func registerInternalFolder(
        _ url: URL,
        name: String,
        hint: String? = nil,
        internalPath: String? = nil
    ) throws -> IDEProject {
        guard let relative = internalPath ?? AppPaths.internalPath(for: url) else {
            throw FileServiceError.outsideProject
        }
        let project = IDEProject(
            name: name,
            kind: .local,
            bookmark: nil,
            pathHint: hint ?? "Imported · \(url.lastPathComponent)",
            colorIndex: projects.count % 6,
            internalPath: relative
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
        guard AppPaths.internalPath(for: folder) != nil else { return nil }
        if let existing = projects.first(where: { $0.kind == .local && resolves($0, to: folder) }) {
            defaults.set(true, forKey: Self.onMyPhoneSeededKey)
            return existing
        }
        guard let project = try? ensureOnMyiPhoneProject() else { return nil }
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
        return try registerInternalFolder(folder, name: "On My iPhone", hint: Self.onMyPhoneHint)
    }

    static let onMyPhoneHint = "On My iPhone · Projects"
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
