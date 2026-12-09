import Foundation
import SwiftUI
import WebKit

/// Hosts the bundled CodeMirror editor and translates between Swift and JS.
@MainActor
final class EditorBridge: NSObject, ObservableObject {
    @Published private(set) var isReady = false
    @Published var loadError: String?

    let webView: WKWebView
    var onContentChange: ((String, String) -> Void)?
    var onCursor: ((String, Int, Int, Int) -> Void)?
    var onSave: ((String) -> Void)?
    var onLog: ((String) -> Void)?

    private var pending: [[String: Any]] = []
    private var hasLoaded = false
    private var currentPath: String?
    private var currentLanguage: EditorLanguage = .plaintext

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        let controller = WKUserContentController()
        configuration.userContentController = controller
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        controller.add(self, name: "editor")

        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.bounces = false
        webView.allowsLinkPreview = false
        webView.navigationDelegate = self
    }

    // MARK: - Loading

    func load(settings: AppSettings, theme: ThemeMode) {
        guard !hasLoaded else { return }
        hasLoaded = true
        guard let url = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "editor") else {
            loadError = "Editor resources are missing from the app bundle."
            return
        }
        let directory = url.deletingLastPathComponent()
        webView.loadFileURL(url, allowingReadAccessTo: directory)
        applySettings(settings)
        applyTheme(theme)
    }

    // MARK: - Commands

    func open(path: String, content: String, language: EditorLanguage, readOnly: Bool = false) {
        currentPath = path
        currentLanguage = language
        send([
            "type": "open",
            "path": path,
            "content": content,
            "language": language.codeMirrorID,
            "readOnly": readOnly,
        ])
    }

    func applySettings(_ settings: AppSettings) {
        send([
            "type": "settings",
            "fontSize": settings.editorFontSize,
            "tabSize": settings.tabSize,
            "insertSpaces": settings.insertSpaces,
            "wordWrap": settings.wordWrap,
            "lineNumbers": settings.lineNumbers,
            "highlightActiveLine": settings.highlightActiveLine,
            "showInvisibles": settings.showInvisibles,
        ])
    }

    func applyTheme(_ mode: ThemeMode) {
        let resolved: String
        switch mode {
        case .light: resolved = "light"
        case .dark: resolved = "dark"
        case .system:
            resolved = webView.traitCollection.userInterfaceStyle == .light ? "light" : "dark"
        }
        send(["type": "theme", "mode": resolved])
    }

    func focus() {
        send(["type": "command", "name": "focus"])
    }

    func openSearch() {
        send(["type": "command", "name": "search"])
    }

    func undo() {
        send(["type": "command", "name": "undo"])
    }

    func redo() {
        send(["type": "command", "name": "redo"])
    }

    func goTo(line: Int) {
        send(["type": "goto", "line": line])
    }

    func replaceContent(_ content: String) {
        send(["type": "content", "content": content])
    }

    func requestSave() {
        guard isReady else { return }
        webView.evaluateJavaScript("window.MobileIDE && window.MobileIDE.save();", completionHandler: nil)
    }

    func flush() {
        guard isReady else { return }
        webView.evaluateJavaScript("window.MobileIDE && window.MobileIDE.flush();", completionHandler: nil)
    }

    func setDiagnostics(_ items: [[String: Any]]) {
        send(["type": "diagnostics", "items": items])
    }

    // MARK: - Transport

    private func send(_ message: [String: Any]) {
        guard isReady else {
            pending.append(message)
            return
        }
        dispatch(message)
    }

    private func dispatch(_ message: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: message),
              let json = String(data: data, encoding: .utf8),
              let literalData = try? JSONSerialization.data(withJSONObject: [json]),
              let literalArray = String(data: literalData, encoding: .utf8) else {
            return
        }
        // literalArray is ["escaped json"] — strip the brackets to get a JS string literal.
        let literal = String(literalArray.dropFirst().dropLast())
        let script = "window.MobileIDE && window.MobileIDE.receive(\(literal));"
        webView.evaluateJavaScript(script) { [weak self] _, error in
            if let error {
                self?.loadError = "Editor command failed: \(error.localizedDescription)"
            }
        }
    }

    private func flushPending() {
        let items = pending
        pending = []
        for item in items { dispatch(item) }
    }
}

extension EditorBridge: WKScriptMessageHandler {
    nonisolated func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "editor" else { return }
        let body = message.body
        Task { @MainActor in
            self.handle(body)
        }
    }

    private func handle(_ body: Any) {
        var payload: [String: Any]?
        if let dictionary = body as? [String: Any] {
            payload = dictionary
        } else if let string = body as? String,
                  let data = string.data(using: .utf8),
                  let dictionary = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            payload = dictionary
        }
        guard let payload, let type = payload["type"] as? String else { return }

        switch type {
        case "ready":
            isReady = true
            flushPending()
        case "change":
            let path = (payload["path"] as? String) ?? currentPath ?? ""
            let content = (payload["content"] as? String) ?? ""
            onContentChange?(path, content)
        case "cursor":
            let path = (payload["path"] as? String) ?? currentPath ?? ""
            onCursor?(
                path,
                payload["line"] as? Int ?? 1,
                payload["column"] as? Int ?? 1,
                payload["selection"] as? Int ?? 0
            )
        case "save":
            let path = (payload["path"] as? String) ?? currentPath ?? ""
            onSave?(path)
        case "log":
            onLog?((payload["message"] as? String) ?? "")
        case "opened":
            break
        default:
            break
        }
    }
}

extension EditorBridge: WKNavigationDelegate {
    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in
            self.loadError = "Could not load the editor: \(error.localizedDescription)"
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in
            self.loadError = "Could not load the editor: \(error.localizedDescription)"
        }
    }
}

struct CodeMirrorView: UIViewRepresentable {
    @ObservedObject var bridge: EditorBridge

    func makeUIView(context: Context) -> WKWebView {
        bridge.webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
