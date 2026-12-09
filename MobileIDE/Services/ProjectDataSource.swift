import Foundation

/// Anything the IDE can browse and edit: a folder on the iPhone, an imported
/// copy in app storage, or a workspace on the user's companion server.
@MainActor
protocol ProjectDataSource: AnyObject {
    var displayName: String { get }
    var isRemote: Bool { get }
    /// A short description shown in the editor status bar.
    var locationDescription: String { get }

    func loadTree() async throws -> FileNode
    func read(_ path: String) async throws -> String
    func write(_ path: String, content: String) async throws
    func createFile(_ path: String, content: String) async throws
    func createDirectory(_ path: String) async throws
    func delete(_ path: String) async throws
    func move(_ from: String, to: String) async throws
    func search(_ query: String) async throws -> [SearchMatch]
    func fileExists(_ path: String) async -> Bool
}

enum ProjectDataSourceError: LocalizedError {
    case offline
    case unauthorized
    case server(String)

    var errorDescription: String? {
        switch self {
        case .offline: return "The cloud workspace is unreachable. Check the server address and network."
        case .unauthorized: return "The cloud workspace rejected the access token."
        case .server(let message): return message
        }
    }
}

@MainActor
final class LocalDataSource: ProjectDataSource {
    let store: ProjectFileStore

    init(store: ProjectFileStore) {
        self.store = store
    }

    var displayName: String { store.project.name }
    var isRemote: Bool { false }
    var locationDescription: String {
        store.project.pathHint ?? "On this iPhone"
    }

    func loadTree() async throws -> FileNode {
        try store.listRoot()
    }

    func read(_ path: String) async throws -> String {
        try store.read(path)
    }

    func write(_ path: String, content: String) async throws {
        try store.write(path, content: content)
    }

    func createFile(_ path: String, content: String) async throws {
        try store.createFile(path, content: content)
    }

    func createDirectory(_ path: String) async throws {
        try store.createDirectory(path)
    }

    func delete(_ path: String) async throws {
        try store.delete(path)
    }

    func move(_ from: String, to: String) async throws {
        try store.move(from: from, to: to)
    }

    func search(_ query: String) async throws -> [SearchMatch] {
        try store.search(query)
    }

    func fileExists(_ path: String) async -> Bool {
        store.exists(path)
    }
}
