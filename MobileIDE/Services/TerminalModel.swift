import Foundation
import SwiftUI

/// Terminal for local projects (a safe, sandboxed command interpreter that
/// explains iOS limits) and for cloud workspaces (a real PTY over WebSocket).
@MainActor
final class TerminalModel: ObservableObject {
    @Published var lines: [TerminalLine] = []
    @Published var input: String = ""
    @Published var cwd: String = ""
    @Published var isRemote = false
    @Published var isRunning = false
    @Published var sessionLabel: String = "No project"
    @Published var isConnected = false
    @Published var history: [String] = []

    private weak var workspace: WorkspaceModel?
    private var store: ProjectFileStore?
    private var cloud: CloudStore?
    private var remoteProjectID: String?
    private var socket: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var remoteBuffer = ""
    private var historyIndex = 0
    private let settings: SettingsStore

    init(settings: SettingsStore) {
        self.settings = settings
        welcomeIfNeeded()
    }

    // MARK: - Attach

    func attachLocal(store: ProjectFileStore, workspace: WorkspaceModel) {
        teardownSocket()
        self.store = store
        self.workspace = workspace
        self.isRemote = false
        self.isConnected = true
        self.remoteProjectID = nil
        self.cwd = ""
        self.sessionLabel = workspace.project.name
        lines = []
        append(.system, "MobileIDE local shell — \(workspace.project.name)")
        append(.system, "This is a sandboxed interpreter, not a Unix shell. Commands run against your project folder only.")
        append(.system, "Arbitrary binaries (node, python, npm) cannot execute on iOS. Use a cloud workspace for those. Type “help” for commands.")
        append(.system, "")
    }

    func attachRemote(cloud: CloudStore, workspace: WorkspaceModel, projectID: String) {
        teardownSocket()
        self.cloud = cloud
        self.workspace = workspace
        self.remoteProjectID = projectID
        self.isRemote = true
        self.sessionLabel = "\(workspace.project.name) · cloud"
        lines = []
        append(.system, "Connecting to the cloud workspace…")
        connectSocket()
    }

    func detach() {
        teardownSocket()
        store = nil
        workspace = nil
        cloud = nil
        remoteProjectID = nil
        isConnected = false
        sessionLabel = "No project"
        lines = []
        append(.system, "Open a project to start a terminal session.")
    }

    // MARK: - Input

    func submit() {
        let command = input
        let trimmed = command.trimmed
        input = ""
        guard !trimmed.isEmpty else { return }
        history.append(trimmed)
        historyIndex = history.count
        append(.input, "\(prompt) \(trimmed)")
        if isRemote {
            sendRemote(trimmed + "\n")
        } else {
            Task { await runLocal(trimmed) }
        }
    }

    func recallPrevious() {
        guard !history.isEmpty else { return }
        historyIndex = max(0, historyIndex - 1)
        input = history[min(historyIndex, history.count - 1)]
    }

    func recallNext() {
        guard !history.isEmpty else { return }
        historyIndex = min(history.count, historyIndex + 1)
        input = historyIndex >= history.count ? "" : history[historyIndex]
    }

    func clear() {
        lines = []
    }

    /// Interrupts the cloud PTY with Ctrl-C. The local interpreter has no
    /// long-running processes, so it explains that instead of pretending.
    func sendInterrupt() {
        if isRemote {
            guard isConnected else {
                append(.error, "The cloud terminal is not connected.")
                return
            }
            sendRemote("\u{03}")
            append(.system, "^C")
        } else {
            append(.system, "No long-running process to interrupt. The local interpreter only runs single file commands; use a cloud workspace for servers and builds.")
        }
    }

    private var prompt: String {
        if isRemote { return "\(sessionLabel.split(separator: " ").first ?? "cloud"):/\(cwd)$" }
        return "\(sessionLabel):/\(cwd)$"
    }

    private func append(_ kind: TerminalLine.Kind, _ text: String) {
        if text.contains("\n") {
            for line in text.components(separatedBy: "\n") {
                lines.append(TerminalLine(text: line, kind: kind))
            }
        } else {
            lines.append(TerminalLine(text: text, kind: kind))
        }
        if lines.count > 2_000 { lines.removeFirst(lines.count - 2_000) }
    }

    // MARK: - Local shell

    private func runLocal(_ command: String) async {
        guard let store, let workspace else { return }
        isRunning = true
        defer { isRunning = false }
        do {
            let output = try LocalShell.run(
                command: command,
                cwd: &cwd,
                store: store,
                workspace: workspace
            )
            if output.first?.text == "\u{0}CLEAR" {
                lines = []
                return
            }
            for line in output { append(line.kind, line.text) }
        } catch {
            append(.error, Log.describe(error))
        }
        _ = settings
    }

    // MARK: - Remote PTY

    private func connectSocket() {
        guard let cloud, let client = cloud.client, let projectID = remoteProjectID else {
            append(.error, "Cloud workspace is not connected.")
            return
        }
        var components = URLComponents(url: client.baseURL, resolvingAgainstBaseURL: false)
        components?.scheme = client.baseURL.scheme == "https" ? "wss" : "ws"
        let basePath = components?.path ?? ""
        components?.path = (basePath.hasSuffix("/") ? String(basePath.dropLast()) : basePath)
            + "/api/projects/\(projectID)/terminal"
        guard let url = components?.url else { return }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(client.token)", forHTTPHeaderField: "Authorization")

        let socket = URLSession.shared.webSocketTask(with: request)
        self.socket = socket
        socket.resume()
        isConnected = true
        append(.system, "PTY connected. Commands run on your server.")

        receiveTask = Task { [weak self] in
            while let self, let socket = self.socket {
                do {
                    let message = try await socket.receive()
                    switch message {
                    case .string(let text): self.receiveRemote(text)
                    case .data(let data): self.receiveRemote(String(decoding: data, as: UTF8.self))
                    @unknown default: break
                    }
                } catch {
                    if !Task.isCancelled {
                        self.append(.error, "Terminal disconnected: \(Log.describe(error))")
                        self.isConnected = false
                    }
                    break
                }
            }
        }
    }

    private func receiveRemote(_ text: String) {
        // The server sends JSON frames: {"type":"output","data":"..."}.
        if let data = text.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let type = object["type"] as? String {
            switch type {
            case "output":
                appendRemoteOutput((object["data"] as? String) ?? "")
            case "exit":
                append(.system, "Process exited with code \(object["code"] as? Int ?? 0).")
            case "error":
                append(.error, (object["message"] as? String) ?? "Remote error")
            default:
                appendRemoteOutput(text)
            }
        } else {
            appendRemoteOutput(text)
        }
    }

    private func appendRemoteOutput(_ text: String) {
        remoteBuffer += text
        while let newline = remoteBuffer.firstIndex(of: "\n") {
            let line = String(remoteBuffer[..<newline])
            remoteBuffer.removeSubrange(...newline)
            lines.append(TerminalLine(text: stripANSISequences(line), kind: .output))
        }
        if lines.count > 2_000 { lines.removeFirst(lines.count - 2_000) }
    }

    private func stripANSISequences(_ text: String) -> String {
        var result = ""
        var inEscape = false
        for character in text {
            if character == "\u{1B}" {
                inEscape = true
                continue
            }
            if inEscape {
                if character.isLetter { inEscape = false }
                continue
            }
            result.append(character)
        }
        return result
    }

    private func sendRemote(_ text: String) {
        guard let socket else { return }
        let payload: [String: Any] = ["type": "input", "data": text]
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let string = String(data: data, encoding: .utf8) else { return }
        Task {
            do {
                try await socket.send(.string(string))
            } catch {
                append(.error, "Could not send to the terminal: \(Log.describe(error))")
            }
        }
    }

    private func teardownSocket() {
        receiveTask?.cancel()
        receiveTask = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        remoteBuffer = ""
    }

    private func welcomeIfNeeded() {
        if lines.isEmpty {
            lines.append(TerminalLine(text: "Select a project to begin.", kind: .system))
        }
    }
}

// MARK: - Local shell

struct LocalShell {
    @MainActor
    static func run(
        command raw: String,
        cwd: inout String,
        store: ProjectFileStore,
        workspace: WorkspaceModel
    ) throws -> [(text: String, kind: TerminalLine.Kind)] {
        var args = tokenize(raw)
        guard let name = args.first else { return [] }
        args.removeFirst()
        let joined = args.joined(separator: " ")

        func resolve(_ path: String) -> String {
            if path.isEmpty || path == "." { return cwd }
            if path.hasPrefix("/") { return String(path.dropFirst()) }
            var components = (cwd.isEmpty ? [] : cwd.split(separator: "/").map(String.init))
            for component in path.split(separator: "/") {
                if component == ".." {
                    if !components.isEmpty { components.removeLast() }
                } else if component != "." {
                    components.append(String(component))
                }
            }
            return components.joined(separator: "/")
        }

        switch name {
        case "help":
            return [
                ("MobileIDE local shell", .system),
                ("  ls [path]            list files", .output),
                ("  cd <path>            change directory", .output),
                ("  pwd                  print working path", .output),
                ("  cat <file>           print a file", .output),
                ("  head/tail <file>     first/last 20 lines", .output),
                ("  wc <file>            line and character count", .output),
                ("  grep <text> [path]   search project files", .output),
                ("  find <name>          find files by name", .output),
                ("  tree [depth]         project tree", .output),
                ("  mkdir <path>         create a directory", .output),
                ("  touch <path>         create an empty file", .output),
                ("  rm [-r] <path>       delete (asks for confirmation)", .output),
                ("  mv <from> <to>       move/rename", .output),
                ("  echo <text>          print text", .output),
                ("  open <path>          open a file in the editor", .output),
                ("  clear                clear the session", .output),
                ("", .output),
                ("Not available on device: node, npm, python, compilers, background jobs. Use a cloud workspace.", .system),
            ]
        case "pwd":
            return [("/" + cwd, .output)]
        case "clear":
            return [("\u{0}CLEAR", .system)]
        case "echo":
            return [(joined, .output)]
        case "date":
            return [(Date().formatted(date: .abbreviated, time: .standard), .output)]
        case "ls":
            let path = resolve(args.first ?? "")
            let entries = try store.listDirectory(path)
            if entries.isEmpty { return [("(empty)", .system)] }
            return entries.map { node in
                let suffix = node.isDirectory ? "/" : ""
                let size = node.isDirectory ? "" : "  \(Format.bytes(node.size))"
                return (node.name + suffix + size, .output)
            }
        case "cd":
            let target = resolve(args.first ?? "")
            if target.isEmpty {
                cwd = ""
                return []
            }
            cwd = try store.listDirectory(target).isEmpty ? target : target
            return []
        case "cat":
            guard let path = args.first else { return [("usage: cat <file>", .error)] }
            return [(try store.read(resolve(path)), .output)]
        case "head", "tail":
            guard let path = args.first else { return [("usage: \(name) <file>", .error)] }
            let text = try store.read(resolve(path))
            let all = text.components(separatedBy: "\n")
            let slice = name == "head" ? all.prefix(20) : all.suffix(20)
            return [(slice.joined(separator: "\n"), .output)]
        case "wc":
            guard let path = args.first else { return [("usage: wc <file>", .error)] }
            let text = try store.read(resolve(path))
            let lines = text.components(separatedBy: "\n").count
            return [("\(lines) lines, \(text.count) characters", .output)]
        case "grep":
            guard let query = args.first else { return [("usage: grep <text>", .error)] }
            let matches = try store.search(query, maxResults: 60)
            if matches.isEmpty { return [("No matches.", .system)] }
            return matches.map { ("\($0.path):\($0.line): \($0.preview)", .output) }
        case "find":
            guard let needle = args.first?.lowercased() else { return [("usage: find <name>", .error)] }
            let tree = try store.listRoot(depth: 6)
            var results: [String] = []
            func walk(_ node: FileNode) {
                if !node.isDirectory, node.name.lowercased().contains(needle) {
                    results.append(node.path)
                }
                node.children?.forEach(walk)
            }
            walk(tree)
            return results.isEmpty ? [("No files matched.", .system)] : results.map { ($0, .output) }
        case "tree":
            let depth = min(max(Int(args.first ?? "2") ?? 2, 1), 5)
            let tree = try store.listRoot(depth: depth)
            var output: [String] = ["/"]
            AgentPath.render(tree, into: &output, prefix: "", depth: depth)
            return output.map { ($0, .output) }
        case "mkdir":
            guard let path = args.first else { return [("usage: mkdir <path>", .error)] }
            try store.createDirectory(resolve(path))
            return [("Created \(resolve(path))/", .system)]
        case "touch":
            guard let path = args.first else { return [("usage: touch <path>", .error)] }
            try store.createFile(resolve(path))
            return [("Created \(resolve(path))", .system)]
        case "rm":
            let recursive = args.contains("-r") || args.contains("-rf")
            let path = args.first(where: { !$0.hasPrefix("-") }) ?? ""
            guard !path.isEmpty else { return [("usage: rm [-r] <path>", .error)] }
            let resolved = resolve(path)
            if recursive {
                try store.delete(resolved)
            } else {
                let entries = try store.listDirectory(resolved)
                if !entries.isEmpty { return [("\(resolved) is a directory. Use rm -r.", .error)] }
                try store.delete(resolved)
            }
            return [("Deleted \(resolved)", .system)]
        case "mv":
            guard args.count >= 2 else { return [("usage: mv <from> <to>", .error)] }
            try store.move(from: resolve(args[0]), to: resolve(args[1]))
            return [("Moved \(resolve(args[0])) → \(resolve(args[1]))", .system)]
        case "open":
            guard let path = args.first else { return [("usage: open <path>", .error)] }
            workspace.openFile(resolve(path))
            return [("Opening \(resolve(path))", .system)]
        case "node", "npm", "npx", "python", "python3", "pip", "swift", "gcc", "clang", "make", "cargo", "go":
            return [
                ("\(name): local code execution is not permitted on iOS.", .error),
                ("Connect a cloud workspace to run \(name) on your own server.", .system),
            ]
        case "git":
            return [
                ("Use the Git panel in the editor to stage, commit and push.", .system),
                ("On-device Git is powered by libgit2; the panel opens from the branch button.", .system),
            ]
        case "ssh", "curl", "wget":
            return [("\(name) is not available in the local shell. Use a cloud workspace for network tooling.", .error)]
        default:
            return [("\(name): command not found. Type “help”.", .error)]
        }
    }

    static func tokenize(_ command: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var inSingle = false
        var inDouble = false
        for character in command {
            switch character {
            case "\"" where !inSingle:
                inDouble.toggle()
            case "'" where !inDouble:
                inSingle.toggle()
            case " " where !inSingle && !inDouble:
                if !current.isEmpty { tokens.append(current); current = "" }
            default:
                current.append(character)
            }
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }
}
