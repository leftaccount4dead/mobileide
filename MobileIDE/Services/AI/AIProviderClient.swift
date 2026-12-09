import Foundation

enum AIError: LocalizedError {
    case notConfigured(String)
    case invalidURL
    case http(status: Int, message: String)
    case decoding(String)
    case network(String)
    case unsupported(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .notConfigured(let detail): return detail
        case .invalidURL: return "The provider base URL is not valid. Use an https:// endpoint."
        case .http(let status, let message):
            return "Provider returned HTTP \(status). \(message)"
        case .decoding(let message): return "Unexpected response from the provider. \(message)"
        case .network(let message): return "Could not reach the provider. \(message)"
        case .unsupported(let message): return message
        case .cancelled: return "Request cancelled."
        }
    }
}

struct AIToolDefinition {
    let name: String
    let description: String
    let parameters: [String: Any]
}

struct AIRequest {
    var system: String
    var messages: [ChatMessage]
    var tools: [AIToolDefinition]
    var maxTokens: Int
    var temperature: Double
}

struct AIResponse {
    var text: String
    var toolCalls: [ToolCall]
    var inputTokens: Int?
    var outputTokens: Int?
    var model: String
}

/// HTTP client for user-configured OpenAI- and Anthropic-compatible endpoints.
/// Credentials only ever travel in request headers; they are never logged.
enum AIProviderClient {
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 180
        configuration.timeoutIntervalForResource = 600
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    // MARK: - Request building

    static func endpoint(baseURL: String, suffix: String) throws -> URL {
        var trimmed = baseURL.trimmed
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard !trimmed.isEmpty else { throw AIError.invalidURL }
        if trimmed.hasSuffix("/chat/completions") || trimmed.hasSuffix("/messages") || trimmed.hasSuffix("/models") {
            guard let url = URL(string: trimmed) else { throw AIError.invalidURL }
            return url
        }
        guard let url = URL(string: trimmed + suffix) else { throw AIError.invalidURL }
        return url
    }

    static func headers(for provider: AIProvider, apiKey: String) -> [String: String] {
        var headers: [String: String] = [
            "Content-Type": "application/json",
            "Accept": "application/json",
            "User-Agent": provider.resolvedUserAgent,
        ]
        switch provider.format {
        case .openAI:
            if !apiKey.isEmpty { headers["Authorization"] = "Bearer \(apiKey)" }
        case .anthropic:
            if !apiKey.isEmpty { headers["x-api-key"] = apiKey }
            headers["anthropic-version"] = "2023-06-01"
        }
        // Extra headers can still override anything, including User-Agent.
        for (key, value) in provider.extraHeaders() {
            headers[key] = value
        }
        return headers
    }

    // MARK: - Send

    static func send(provider: AIProvider, apiKey: String, request: AIRequest) async throws -> AIResponse {
        guard provider.isConfigured else {
            throw AIError.notConfigured("Finish configuring the provider first (name, base URL and model).")
        }
        switch provider.format {
        case .openAI:
            return try await sendOpenAI(provider: provider, apiKey: apiKey, request: request)
        case .anthropic:
            return try await sendAnthropic(provider: provider, apiKey: apiKey, request: request)
        }
    }

    private static func sendOpenAI(provider: AIProvider, apiKey: String, request: AIRequest) async throws -> AIResponse {
        let url = try endpoint(baseURL: provider.baseURL, suffix: "/chat/completions")
        var body: [String: Any] = [
            "model": provider.model,
            "messages": openAIMessages(system: request.system, messages: request.messages),
            "temperature": request.temperature,
            "max_tokens": request.maxTokens,
        ]
        if !request.tools.isEmpty {
            body["tools"] = request.tools.map { tool -> [String: Any] in
                [
                    "type": "function",
                    "function": [
                        "name": tool.name,
                        "description": tool.description,
                        "parameters": tool.parameters,
                    ],
                ]
            }
            body["tool_choice"] = "auto"
        }

        let data = try await postJSON(url: url, headers: headers(for: provider, apiKey: apiKey), body: body)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AIError.decoding("The response was not JSON.")
        }
        if let error = root["error"] as? [String: Any], let message = error["message"] as? String {
            throw AIError.http(status: 200, message: message)
        }
        guard let choices = root["choices"] as? [[String: Any]], let choice = choices.first,
              let message = choice["message"] as? [String: Any] else {
            throw AIError.decoding("No completion choices were returned.")
        }
        let text = (message["content"] as? String) ?? ""
        var calls: [ToolCall] = []
        if let rawCalls = message["tool_calls"] as? [[String: Any]] {
            for raw in rawCalls {
                guard let function = raw["function"] as? [String: Any],
                      let name = function["name"] as? String else { continue }
                let arguments: String
                if let string = function["arguments"] as? String {
                    arguments = string
                } else if let object = function["arguments"],
                          let data = try? JSONSerialization.data(withJSONObject: object),
                          let string = String(data: data, encoding: .utf8) {
                    arguments = string
                } else {
                    arguments = "{}"
                }
                calls.append(ToolCall(
                    id: (raw["id"] as? String) ?? UUID().uuidString,
                    name: name,
                    argumentsJSON: arguments
                ))
            }
        }
        let usage = root["usage"] as? [String: Any]
        return AIResponse(
            text: text,
            toolCalls: calls,
            inputTokens: usage?["prompt_tokens"] as? Int,
            outputTokens: usage?["completion_tokens"] as? Int,
            model: (root["model"] as? String) ?? provider.model
        )
    }

    private static func sendAnthropic(provider: AIProvider, apiKey: String, request: AIRequest) async throws -> AIResponse {
        let url = try endpoint(baseURL: provider.baseURL, suffix: "/messages")
        let messages = anthropicMessages(request.messages)
        var body: [String: Any] = [
            "model": provider.model,
            "system": request.system,
            "messages": messages,
            "max_tokens": request.maxTokens,
            "temperature": request.temperature,
        ]
        if !request.tools.isEmpty {
            body["tools"] = request.tools.map { tool -> [String: Any] in
                [
                    "name": tool.name,
                    "description": tool.description,
                    "input_schema": tool.parameters,
                ]
            }
        }

        let data = try await postJSON(url: url, headers: headers(for: provider, apiKey: apiKey), body: body)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AIError.decoding("The response was not JSON.")
        }
        if let error = root["error"] as? [String: Any], let message = error["message"] as? String {
            throw AIError.http(status: 200, message: message)
        }
        guard let blocks = root["content"] as? [[String: Any]] else {
            throw AIError.decoding("No content blocks were returned.")
        }
        var text = ""
        var calls: [ToolCall] = []
        for block in blocks {
            switch block["type"] as? String {
            case "text":
                text += (block["text"] as? String) ?? ""
            case "tool_use":
                guard let name = block["name"] as? String else { continue }
                let input = block["input"] as? [String: Any] ?? [:]
                let arguments = (try? JSONSerialization.data(withJSONObject: input))
                    .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                calls.append(ToolCall(
                    id: (block["id"] as? String) ?? UUID().uuidString,
                    name: name,
                    argumentsJSON: arguments
                ))
            default:
                continue
            }
        }
        let usage = root["usage"] as? [String: Any]
        return AIResponse(
            text: text,
            toolCalls: calls,
            inputTokens: usage?["input_tokens"] as? Int,
            outputTokens: usage?["output_tokens"] as? Int,
            model: (root["model"] as? String) ?? provider.model
        )
    }

    // MARK: - Message shaping

    private static func openAIMessages(system: String, messages: [ChatMessage]) -> [[String: Any]] {
        var output: [[String: Any]] = [["role": "system", "content": system]]
        for message in messages {
            switch message.role {
            case .system:
                continue
            case .user:
                output.append(["role": "user", "content": message.content])
            case .assistant:
                var entry: [String: Any] = ["role": "assistant", "content": message.content]
                if !message.toolCalls.isEmpty {
                    entry["tool_calls"] = message.toolCalls.map { call -> [String: Any] in
                        [
                            "id": call.id,
                            "type": "function",
                            "function": ["name": call.name, "arguments": call.argumentsJSON],
                        ]
                    }
                }
                output.append(entry)
            case .tool:
                output.append([
                    "role": "tool",
                    "tool_call_id": message.toolCallID ?? "",
                    "content": message.content,
                ])
            }
        }
        return output
    }

    private static func anthropicMessages(_ messages: [ChatMessage]) -> [[String: Any]] {
        var output: [[String: Any]] = []
        var pendingToolResults: [[String: Any]] = []

        func flushToolResults() {
            guard !pendingToolResults.isEmpty else { return }
            if var last = output.last, (last["role"] as? String) == "user",
               var blocks = last["content"] as? [[String: Any]] {
                blocks.append(contentsOf: pendingToolResults)
                last["content"] = blocks
                output[output.count - 1] = last
            } else {
                output.append(["role": "user", "content": pendingToolResults])
            }
            pendingToolResults = []
        }

        for message in messages {
            switch message.role {
            case .system:
                continue
            case .tool:
                pendingToolResults.append([
                    "type": "tool_result",
                    "tool_use_id": message.toolCallID ?? "",
                    "content": message.content,
                    "is_error": message.isError,
                ])
            case .user:
                flushToolResults()
                output.append(["role": "user", "content": [["type": "text", "text": message.content]]])
            case .assistant:
                flushToolResults()
                var blocks: [[String: Any]] = []
                if !message.content.isEmpty {
                    blocks.append(["type": "text", "text": message.content])
                }
                for call in message.toolCalls {
                    let input = (call.argumentsJSON.data(using: .utf8))
                        .flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any] ?? [:]
                    blocks.append([
                        "type": "tool_use",
                        "id": call.id,
                        "name": call.name,
                        "input": input,
                    ])
                }
                if blocks.isEmpty { continue }
                output.append(["role": "assistant", "content": blocks])
            }
        }
        flushToolResults()
        return output
    }

    // MARK: - Connection helpers

    static func fetchModels(provider: AIProvider, apiKey: String) async throws -> [ModelOption] {
        let url = try endpoint(baseURL: provider.baseURL, suffix: "/models")
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        var headers = headers(for: provider, apiKey: apiKey)
        headers["Accept"] = "application/json"
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }

        let (data, response) = try await perform(request)
        guard let http = response as? HTTPURLResponse else { throw AIError.network("No HTTP response.") }
        if !(200..<300).contains(http.statusCode) {
            if http.statusCode == 404 || http.statusCode == 405 {
                throw AIError.unsupported("This endpoint does not list models. Enter the model ID manually.")
            }
            throw AIError.http(status: http.statusCode, message: sanitizedMessage(from: data))
        }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AIError.decoding("The model list was not JSON.")
        }
        var ids: [String] = []
        if let list = root["data"] as? [[String: Any]] {
            ids = list.compactMap { $0["id"] as? String }
        } else if let list = root["models"] as? [[String: Any]] {
            ids = list.compactMap { $0["id"] as? String ?? $0["name"] as? String }
        }
        if ids.isEmpty { throw AIError.unsupported("No models were listed by this endpoint.") }
        return ids.sorted().map { ModelOption(id: $0) }
    }

    static func testConnection(provider: AIProvider, apiKey: String) async throws -> String {
        do {
            let models = try await fetchModels(provider: provider, apiKey: apiKey)
            return "Connected · \(models.count) model\(models.count == 1 ? "" : "s") available"
        } catch let error as AIError {
            if case .unsupported = error {
                let response = try await send(provider: provider, apiKey: apiKey, request: AIRequest(
                    system: "You are a connectivity check. Reply with the single word: ok.",
                    messages: [.user("Reply with: ok")],
                    tools: [],
                    maxTokens: 8,
                    temperature: 0
                ))
                return "Connected · replied “\(response.text.trimmed.truncated(24))”"
            }
            throw error
        }
    }

    // MARK: - Transport

    private static func postJSON(url: URL, headers: [String: String], body: [String: Any]) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await perform(request)
        guard let http = response as? HTTPURLResponse else { throw AIError.network("No HTTP response.") }
        guard (200..<300).contains(http.statusCode) else {
            throw AIError.http(status: http.statusCode, message: sanitizedMessage(from: data))
        }
        return data
    }

    private static func perform(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw AIError.cancelled
        } catch let error as URLError {
            throw AIError.network(error.localizedDescription)
        } catch {
            throw AIError.network(Log.describe(error))
        }
    }

    /// Extracts a human readable provider error without echoing request data.
    private static func sanitizedMessage(from data: Data) -> String {
        if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let error = root["error"] as? [String: Any], let message = error["message"] as? String {
                return message.truncated(300)
            }
            if let message = root["error"] as? String { return message.truncated(300) }
            if let message = root["message"] as? String { return message.truncated(300) }
        }
        if let text = String(data: data, encoding: .utf8), !text.isEmpty {
            return text.truncated(300)
        }
        return "The provider rejected the request."
    }
}
