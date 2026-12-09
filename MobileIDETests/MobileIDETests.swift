import XCTest
@testable import MobileIDE

final class LineDiffTests: XCTestCase {
    func testIdenticalTextHasNoChanges() {
        let result = LineDiff.compute(old: "a\nb\n", new: "a\nb\n")
        XCTAssertTrue(result.isIdentical)
        XCTAssertEqual(result.addedCount, 0)
        XCTAssertEqual(result.removedCount, 0)
        XCTAssertEqual(result.lines.count, 2)
        XCTAssertTrue(result.lines.allSatisfy { $0.kind == .context })
    }

    func testInsertionIsCounted() {
        let result = LineDiff.compute(old: "a\nc\n", new: "a\nb\nc\n")
        XCTAssertEqual(result.addedCount, 1)
        XCTAssertEqual(result.removedCount, 0)
        XCTAssertEqual(result.lines.filter { $0.kind == .insertion }.map(\.text), ["b"])
        XCTAssertFalse(result.hunks.isEmpty)
    }

    func testRemovalIsCounted() {
        let result = LineDiff.compute(old: "a\nb\nc\n", new: "a\nc\n")
        XCTAssertEqual(result.addedCount, 0)
        XCTAssertEqual(result.removedCount, 1)
        XCTAssertEqual(result.lines.filter { $0.kind == .removal }.map(\.text), ["b"])
    }

    func testReplacementCountsBothSides() {
        let result = LineDiff.compute(old: "let x = 1\n", new: "let x = 2\n")
        XCTAssertEqual(result.removedCount, 1)
        XCTAssertEqual(result.addedCount, 1)
        XCTAssertTrue(LineDiff.unifiedText(old: "let x = 1", new: "let x = 2", path: "A.swift").contains("A.swift"))
    }

    func testSplitIgnoresTrailingNewline() {
        XCTAssertEqual(LineDiff.split("one\ntwo\n"), ["one", "two"])
        XCTAssertEqual(LineDiff.split(""), [])
    }
}

final class AgentPathTests: XCTestCase {
    func testNormalizesRelativePath() throws {
        XCTAssertEqual(try AgentPath.normalize("src/./main.swift"), "src/main.swift")
        XCTAssertEqual(try AgentPath.normalize("src//lib/tool.swift"), "src/lib/tool.swift")
        XCTAssertEqual(try AgentPath.normalize("  README.md  "), "README.md")
        XCTAssertEqual(try AgentPath.normalize(""), "")
    }

    func testRejectsTraversalAndAbsolutePaths() {
        XCTAssertThrowsError(try AgentPath.normalize("/etc/passwd"))
        XCTAssertThrowsError(try AgentPath.normalize("../secrets"))
        XCTAssertThrowsError(try AgentPath.normalize("src/../../escape"))
        XCTAssertThrowsError(try AgentPath.normalize(".git/config"))
    }

    func testBinaryDetection() {
        XCTAssertTrue(AgentPath.isBinaryPath("icon.PNG"))
        XCTAssertTrue(AgentPath.isBinaryPath("build/app.zip"))
        XCTAssertFalse(AgentPath.isBinaryPath("Sources/App.swift"))
    }
}

final class LocalShellTests: XCTestCase {
    func testTokenizeRespectsQuotes() {
        XCTAssertEqual(
            LocalShell.tokenize("echo \"hello world\" 'x y'"),
            ["echo", "hello world", "x y"]
        )
        XCTAssertEqual(LocalShell.tokenize("  ls   src  "), ["ls", "src"])
        XCTAssertEqual(LocalShell.tokenize(""), [])
    }

    func testTokenizeKeepsUnbalancedQuoteAsText() {
        XCTAssertEqual(LocalShell.tokenize("grep \"open"), ["grep", "open"])
    }
}

final class LanguageDetectorTests: XCTestCase {
    func testDetectsCommonExtensions() {
        XCTAssertEqual(LanguageDetector.language(forExtension: "swift"), .swift)
        XCTAssertEqual(LanguageDetector.language(forExtension: "TSX"), .typescript)
        XCTAssertEqual(LanguageDetector.language(forExtension: "mjs"), .javascript)
        XCTAssertEqual(LanguageDetector.language(forExtension: "kt"), .java)
        XCTAssertEqual(LanguageDetector.language(forExtension: "yml"), .yaml)
        XCTAssertEqual(LanguageDetector.language(forExtension: "png"), .image)
        XCTAssertEqual(LanguageDetector.language(forExtension: "unknown"), .plaintext)
    }
}

final class SettingsTests: XCTestCase {
    func testDefaultsAndRoundTrip() throws {
        let settings = AppSettings()
        XCTAssertEqual(settings.tabSize, 4)
        XCTAssertEqual(settings.agentWritePermission, .ask)
        XCTAssertEqual(settings.syncConflictPolicy, .keepBoth)

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
        XCTAssertEqual(settings, decoded)
    }
}

@MainActor
final class ProjectNamingTests: XCTestCase {
    func testAcceptsOrdinaryNames() throws {
        XCTAssertEqual(try ProjectStore.sanitizedProjectName("  my-app "), "my-app")
        XCTAssertEqual(try ProjectStore.sanitizedProjectName("notes.md"), "notes.md")
    }

    func testRejectsUnsafeNames() {
        for bad in ["", "   ", ".", "..", "a/b", "a:b"] {
            XCTAssertThrowsError(try ProjectStore.sanitizedProjectName(bad), "should reject \(bad)")
        }
    }

    func testProjectsRootLivesInDocuments() {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        XCTAssertEqual(
            AppPaths.projectsRoot.standardizedFileURL.path,
            documents.appendingPathComponent("Projects", isDirectory: true).standardizedFileURL.path
        )
        // Files app visibility relies on this being the Documents directory.
        XCTAssertTrue(AppPaths.projectsRoot.path.hasPrefix(documents.path))
    }

    func testContainerPathsArePortable() {        // Folders inside the container are stored relative to it, so they keep
        // working when iOS renames the container after an update.
        XCTAssertEqual(AppPaths.internalPath(for: AppPaths.projectsRoot), "Documents/Projects")
        XCTAssertEqual(AppPaths.url(forInternalPath: "Documents/Projects").standardizedFileURL.path,
                       AppPaths.projectsRoot.standardizedFileURL.path)
        XCTAssertNil(AppPaths.internalPath(for: URL(fileURLWithPath: "/tmp/elsewhere")))
        XCTAssertEqual(AppPaths.internalPath(for: AppPaths.home), "")
    }
}

final class ClientIdentityTests: XCTestCase {
    func testPresetsSendTheirUserAgent() {
        var provider = AIProvider(name: "gateway", format: .openAI, baseURL: "https://example.com/v1", model: "gpt-4o-mini")
        provider.clientIdentity = .opencode
        XCTAssertEqual(provider.resolvedUserAgent, "opencode/0.15.0")

        let headers = AIProviderClient.headers(for: provider, apiKey: "secret")
        XCTAssertEqual(headers["User-Agent"], "opencode/0.15.0")
        XCTAssertEqual(headers["Authorization"], "Bearer secret")
    }

    func testCustomUserAgentAndExtraHeadersWin() {
        var provider = AIProvider(name: "gateway", format: .openAI, baseURL: "https://example.com/v1", model: "m")
        provider.clientIdentity = .custom
        provider.userAgent = "my-client/2.0"
        provider.extraHeadersJSON = #"{"User-Agent": "override/1.0", "HTTP-Referer": "https://app.example"}"#
        let headers = AIProviderClient.headers(for: provider, apiKey: "")
        XCTAssertEqual(provider.resolvedUserAgent, "my-client/2.0")
        XCTAssertEqual(headers["User-Agent"], "override/1.0")
        XCTAssertEqual(headers["HTTP-Referer"], "https://app.example")
        XCTAssertNil(headers["Authorization"], "no key means no Authorization header")
    }
}

@MainActor
final class BackupTests: XCTestCase {
    private func temporaryDatabase() throws -> (Database, URL) {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("db-\(UUID().uuidString).sqlite")
        return (try Database(path: url.path), url)
    }

    func testRestoreReplacesDatabaseContents() throws {
        let (live, liveURL) = try temporaryDatabase()
        defer { try? FileManager.default.removeItem(at: liveURL) }
        let repository = ProjectRepository(db: live)
        let first = IDEProject(name: "keep-me", kind: .local)
        try repository.save(first)

        try live.checkpoint()
        let snapshot = FileManager.default.temporaryDirectory
            .appendingPathComponent("snapshot-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: snapshot) }
        try FileManager.default.copyItem(at: liveURL, to: snapshot)

        // Change the live database after the snapshot was taken.
        try repository.save(IDEProject(name: "later", kind: .local))
        XCTAssertEqual(try repository.all().count, 2)

        try live.restore(from: snapshot.path)
        let names = try repository.all().map(\.name)
        XCTAssertEqual(names, ["keep-me"])
    }

    func testRestoreSurvivesOlderSchema() throws {
        // Simulates a snapshot written by an older build, without newer columns.
        let (live, liveURL) = try temporaryDatabase()
        defer { try? FileManager.default.removeItem(at: liveURL) }
        let old = FileManager.default.temporaryDirectory
            .appendingPathComponent("old-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: old) }

        let legacy = try Database(path: old.path)
        // Replace the current schema with the shape an older build wrote.
        try legacy.execute("DROP TABLE projects;")
        try legacy.execute("CREATE TABLE projects (id TEXT PRIMARY KEY, name TEXT NOT NULL, kind TEXT NOT NULL, bookmark BLOB, path_hint TEXT, cloud_json TEXT, created_at REAL NOT NULL, opened_at REAL NOT NULL, pinned INTEGER NOT NULL DEFAULT 0, color_index INTEGER NOT NULL DEFAULT 0);")
        try legacy.run("INSERT INTO projects (id, name, kind, created_at, opened_at) VALUES (?, ?, ?, ?, ?);", [
            .text(UUID().uuidString), .text("old-project"), .text("local"), .double(0), .double(0),
        ])
        try legacy.checkpoint()

        try live.restore(from: old.path)
        let projects = try ProjectRepository(db: live).all()
        XCTAssertEqual(projects.map(\.name), ["old-project"])
        XCTAssertNil(projects.first?.internalPath)
    }
}
