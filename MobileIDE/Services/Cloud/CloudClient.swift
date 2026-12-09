import Foundation

struct CloudServer: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var url: String
}

enum CloudAPIError: LocalizedError {
    case invalidURL
    case unauthorized
    case server(Int, String)
    case decoding(String)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "Enter a valid https:// server address."
        case .unauthorized: return "The server rejected the access token."
        case .server(let status, let message): return "Server error \(status): \(message)"
        case .decoding(let message): return "Unexpected server response. \(message)"
        case .network(let message): return "Could not reach the cloud workspace. \(message)"
        }
    }
}

/// HTTP client for the self-hosted MobileIDE companion server.
/// The token is supplied by `CloudStore` from the Keychain and never stored here.
@MainActor
final class CloudClient {
    let baseURL: URL
    let token: String
    private let session: URLSession

    init(baseURL: URL, token: String) {
        self.baseURL = baseURL
        self.token = token
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 300
        self.session = URLSession(configuration: configuration)
    }

    // MARK: - Transport

    private func request(_ path: String, method: String = "GET", query: [URLQueryItem] = [], body: Data? = nil) throws -> URLRequest {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        let basePath = components?.path ?? ""
        components?.path = basePath.hasSuffix("/") ? String(basePath.dropLast()) + path : basePath + path
        if !query.isEmpty { components?.queryItems = query }
        guard let url = components?.url else { throw CloudAPIError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    private func perform(_ request: URLRequest) async throws -> Data {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw CloudAPIError.network("No HTTP response.")
            }
            if http.statusCode == 401 || http.statusCode == 403 { throw CloudAPIError.unauthorized }
            guard (200..<300).contains(http.statusCode) else {
                let message = String(data: data, encoding: .utf8)?.truncated(300) ?? ""
                throw CloudAPIError.server(http.statusCode, message)
            }
            return data
        } catch let error as CloudAPIError {
            throw error
        } catch {
            throw CloudAPIError.network(Log.describe(error))
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw CloudAPIError.decoding(String(describing: error).truncated(200))
        }
    }

    // MARK: - Health

    func health() async throws -> CloudHealth {
        let data = try await perform(try request("/api/health"))
        return try decode(CloudHealth.self, from: data)
    }

    // MARK: - Projects

    private struct ProjectsResponse: Decodable { let projects: [CloudProjectSummary] }
    private struct ProjectResponse: Decodable { let project: CloudProjectSummary }

    func listProjects() async throws -> [CloudProjectSummary] {
        let data = try await perform(try request("/api/projects"))
        return try decode(ProjectsResponse.self, from: data).projects
    }

    func createProject(name: String) async throws -> CloudProjectSummary {
        let body = try JSONSerialization.data(withJSONObject: ["name": name])
        let data = try await perform(try request("/api/projects", method: "POST", body: body))
        return try decode(ProjectResponse.self, from: data).project
    }

    func deleteProject(id: String) async throws {
        _ = try await perform(try request("/api/projects/\(id)", method: "DELETE"))
    }

    // MARK: - Files

    struct TreeEntry: Decodable {
        let name: String
        let path: String
        let isDirectory: Bool
        let size: Int?
        let children: [TreeEntry]?
    }

    private struct TreeResponse: Decodable { let tree: TreeEntry }

    func tree(projectID: String, depth: Int = 4) async throws -> FileNode {
        let data = try await perform(try request(
            "/api/projects/\(projectID)/tree",
            query: [URLQueryItem(name: "depth", value: String(depth))]
        ))
        let response = try decode(TreeResponse.self, from: data)
        return Self.convert(response.tree)
    }

    private static func convert(_ entry: TreeEntry) -> FileNode {
        FileNode(
            id: entry.path,
            name: entry.name,
            path: entry.path,
            isDirectory: entry.isDirectory,
            size: entry.size ?? 0,
            modifiedAt: nil,
            children: entry.isDirectory ? (entry.children ?? []).map(convert) : nil
        )
    }

    func readFile(projectID: String, path: String) async throws -> String {
        var request = try request("/api/projects/\(projectID)/file", query: [URLQueryItem(name: "path", value: path)])
        request.setValue("text/plain", forHTTPHeaderField: "Accept")
        let data = try await perform(request)
        guard let text = String(data: data, encoding: .utf8) else {
            throw CloudAPIError.decoding("The file is not UTF-8 text.")
        }
        return text
    }

    func writeFile(projectID: String, path: String, content: String) async throws {
        var request = try request(
            "/api/projects/\(projectID)/file",
            method: "PUT",
            query: [URLQueryItem(name: "path", value: path)]
        )
        request.setValue("text/plain; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(content.utf8)
        _ = try await perform(request)
    }

    func deleteFile(projectID: String, path: String) async throws {
        _ = try await perform(try request(
            "/api/projects/\(projectID)/file",
            method: "DELETE",
            query: [URLQueryItem(name: "path", value: path)]
        ))
    }

    func createDirectory(projectID: String, path: String) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["path": path])
        _ = try await perform(try request("/api/projects/\(projectID)/directory", method: "POST", body: body))
    }

    func move(projectID: String, from: String, to: String) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["from": from, "to": to])
        _ = try await perform(try request("/api/projects/\(projectID)/move", method: "POST", body: body))
    }

    struct SearchHit: Decodable {
        let path: String
        let line: Int
        let preview: String
    }
    private struct SearchResponse: Decodable { let matches: [SearchHit] }

    func search(projectID: String, query: String) async throws -> [SearchMatch] {
        let data = try await perform(try request(
            "/api/projects/\(projectID)/search",
            query: [URLQueryItem(name: "q", value: query)]
        ))
        return try decode(SearchResponse.self, from: data).matches.map {
            SearchMatch(path: $0.path, line: $0.line, preview: $0.preview)
        }
    }

    // MARK: - Git

    struct ExecResult: Decodable {
        let stdout: String
        let stderr: String
        let code: Int
    }

    /// Runs a whitelisted git command in the project directory on the server.
    func execGit(projectID: String, arguments: [String]) async throws -> ExecResult {
        let body = try JSONSerialization.data(withJSONObject: ["arguments": arguments])
        let data = try await perform(try request("/api/projects/\(projectID)/git", method: "POST", body: body))
        return try decode(ExecResult.self, from: data)
    }

    /// Free-form command execution in the project directory. Only available when
    /// the server allows it; used by the terminal's command palette.
    func exec(projectID: String, command: String) async throws -> ExecResult {
        let body = try JSONSerialization.data(withJSONObject: ["command": command])
        let data = try await perform(try request("/api/projects/\(projectID)/exec", method: "POST", body: body))
        return try decode(ExecResult.self, from: data)
    }
}
