import Foundation
import Combine

@MainActor
final class CloudDataSource: ProjectDataSource {
    let client: CloudClient
    let projectID: String
    let projectName: String

    init(client: CloudClient, projectID: String, projectName: String) {
        self.client = client
        self.projectID = projectID
        self.projectName = projectName
    }

    var displayName: String { projectName }
    var isRemote: Bool { true }
    var locationDescription: String { "Cloud · \(client.baseURL.host ?? client.baseURL.absoluteString)" }

    func loadTree() async throws -> FileNode {
        try await client.tree(projectID: projectID)
    }

    func read(_ path: String) async throws -> String {
        try await client.readFile(projectID: projectID, path: path)
    }

    func write(_ path: String, content: String) async throws {
        try await client.writeFile(projectID: projectID, path: path, content: content)
    }

    func createFile(_ path: String, content: String) async throws {
        try await client.writeFile(projectID: projectID, path: path, content: content)
    }

    func createDirectory(_ path: String) async throws {
        try await client.createDirectory(projectID: projectID, path: path)
    }

    func delete(_ path: String) async throws {
        try await client.deleteFile(projectID: projectID, path: path)
    }

    func move(_ from: String, to: String) async throws {
        try await client.move(projectID: projectID, from: from, to: to)
    }

    func search(_ query: String) async throws -> [SearchMatch] {
        try await client.search(projectID: projectID, query: query)
    }

    func fileExists(_ path: String) async -> Bool {
        do {
            _ = try await client.readFile(projectID: projectID, path: path)
            return true
        } catch {
            return false
        }
    }
}

@MainActor
final class CloudStore: ObservableObject {
    @Published private(set) var servers: [CloudServer] = []
    @Published private(set) var activeServer: CloudServer?
    @Published private(set) var health: CloudHealth?
    @Published var isConnecting = false
    @Published var lastError: String?
    private(set) var client: CloudClient?

    private let defaults: UserDefaults
    private let serversKey = "dev.mobileide.cloud-servers"
    private let activeKey = "dev.mobileide.cloud-active"
    private let settings: SettingsStore

    init(settings: SettingsStore, defaults: UserDefaults = .standard) {
        self.settings = settings
        self.defaults = defaults
        loadServers()
    }

    var isConnected: Bool { client != nil }

    func loadServers() {
        guard let data = defaults.data(forKey: serversKey),
              let decoded = try? JSONDecoder().decode([CloudServer].self, from: data) else { return }
        servers = decoded
        if let idString = defaults.string(forKey: activeKey), let id = UUID(uuidString: idString) {
            activeServer = servers.first { $0.id == id }
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(servers) {
            defaults.set(data, forKey: serversKey)
        }
        if let activeServer {
            defaults.set(activeServer.id.uuidString, forKey: activeKey)
        } else {
            defaults.removeObject(forKey: activeKey)
        }
    }

    func addServer(name: String, urlString: String, token: String) async throws -> CloudServer {
        var trimmed = urlString.trimmed
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            throw CloudAPIError.invalidURL
        }
        let server = CloudServer(id: UUID(), name: name.trimmed.isEmpty ? (url.host ?? "Workspace") : name.trimmed, url: trimmed)
        try Keychain.save(token, service: Keychain.cloudService, account: server.id.uuidString)
        servers.append(server)
        persist()
        activeServer = server
        do {
            try await connect(server: server)
            return server
        } catch {
            servers.removeAll { $0.id == server.id }
            persist()
            activeServer = nil
            Keychain.delete(service: Keychain.cloudService, account: server.id.uuidString)
            throw error
        }
    }

    func removeServer(_ server: CloudServer) {
        Keychain.delete(service: Keychain.cloudService, account: server.id.uuidString)
        servers.removeAll { $0.id == server.id }
        if activeServer?.id == server.id {
            activeServer = nil
            client = nil
            health = nil
        }
        persist()
    }

    func connect(serverURL: String) async throws {
        guard let server = servers.first(where: { $0.url.caseInsensitiveCompare(serverURL.trimmed) == .orderedSame }) ?? activeServer else {
            throw CloudAPIError.invalidURL
        }
        try await connect(server: server)
    }

    func connect(server: CloudServer) async throws {
        guard let token = Keychain.read(service: Keychain.cloudService, account: server.id.uuidString),
              !token.isEmpty, let url = URL(string: server.url) else {
            throw CloudAPIError.unauthorized
        }
        isConnecting = true
        defer { isConnecting = false }
        let client = CloudClient(baseURL: url, token: token)
        let health = try await client.health()
        self.client = client
        self.health = health
        self.activeServer = server
        self.lastError = nil
        persist()
    }

    func disconnect() {
        client = nil
        health = nil
    }

    func dataSource(for ref: CloudWorkspaceRef) throws -> CloudDataSource {
        guard let client else { throw ProjectDataSourceError.offline }
        return CloudDataSource(client: client, projectID: ref.projectID, projectName: ref.displayName)
    }

    func token(for server: CloudServer) -> String {
        Keychain.read(service: Keychain.cloudService, account: server.id.uuidString) ?? ""
    }
}
