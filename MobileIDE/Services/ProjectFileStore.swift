import Foundation
import UIKit
import UniformTypeIdentifiers
import os

enum FileServiceError: LocalizedError {
    case accessDenied
    case outsideProject
    case notFound(String)
    case isDirectory(String)
    case isNotDirectory(String)
    case tooLarge(String)
    case binary(String)
    case invalidName(String)
    case underlying(String)

    var errorDescription: String? {
        switch self {
        case .accessDenied:
            return "MobileIDE no longer has access to this folder. Re-open it from the Projects screen."
        case .outsideProject:
            return "That path is outside the selected project folder."
        case .notFound(let path):
            return "\(path) does not exist."
        case .isDirectory(let path):
            return "\(path) is a folder."
        case .isNotDirectory(let path):
            return "\(path) is not a folder."
        case .tooLarge(let path):
            return "\(path) is too large to open in the editor (limit 4 MB)."
        case .binary(let path):
            return "\(path) is a binary file."
        case .invalidName(let name):
            return "“\(name)” is not a valid file name."
        case .underlying(let message):
            return message
        }
    }
}

struct SearchMatch: Identifiable, Hashable {
    let id = UUID()
    let path: String
    let line: Int
    let preview: String
}

/// Owns access to one project folder on disk. All paths handled here are
/// relative to the project root and validated before use.
@MainActor
final class ProjectFileStore {
    let project: IDEProject
    private(set) var rootURL: URL?
    private var isAccessing = false

    static let maxEditableSize = 4 * 1024 * 1024
    static let skippedDirectories: Set<String> = [
        ".git", "node_modules", "build", "DerivedData", ".build", "Pods",
        "vendor", "dist", ".next", ".cache", "__pycache__", ".venv", "venv",
    ]

    init(project: IDEProject) {
        self.project = project
    }

    // MARK: - Access

    @discardableResult
    func open() throws -> URL {
        guard rootURL == nil else { return rootURL! }

        // Folders inside the app container never need a bookmark. Their
        // absolute path changes on update/reinstall, so resolve by relative path.
        if let internalPath = project.internalPath {
            let url = AppPaths.url(forInternalPath: internalPath)
            // Recreate our own folders if the container was reset.
            if !FileManager.default.fileExists(atPath: url.path) {
                try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            }
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw FileServiceError.underlying("The folder “\(project.name)” is missing from the app container.")
            }
            rootURL = url.standardizedFileURL
            return rootURL!
        }

        guard let bookmark = project.bookmark else {
            throw FileServiceError.accessDenied
        }

        // Resolve the bookmark, then fall back to the last known path. Some
        // consoles invalidate bookmarks after app updates or re-signing while
        // the folder itself is still usable at the recorded path.
        var stale = false
        var resolved: URL?
        for options in [URL.BookmarkResolutionOptions.withoutUI, []] {
            if let url = try? URL(
                resolvingBookmarkData: bookmark,
                options: options,
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            ) {
                resolved = url
                break
            }
        }

        if let candidate = resolved {
            // The scope must be active before touching the folder.
            let accessed = candidate.startAccessingSecurityScopedResource()
            if Self.isDirectory(candidate) {
                isAccessing = accessed
                rootURL = candidate.standardizedFileURL
                return rootURL!
            }
            if accessed { candidate.stopAccessingSecurityScopedResource() }
        }

        if let hint = project.pathHint, hint.hasPrefix("/") {
            let fallback = URL(fileURLWithPath: hint, isDirectory: true)
            let accessed = fallback.startAccessingSecurityScopedResource()
            if Self.isDirectory(fallback) {
                isAccessing = accessed
                rootURL = fallback.standardizedFileURL
                Log.files.warning("Recovered project \(self.project.id.uuidString, privacy: .public) by path")
                return rootURL!
            }
            if accessed { fallback.stopAccessingSecurityScopedResource() }
        }

        Log.files.error("Could not open project \(self.project.id.uuidString, privacy: .public)")
        throw FileServiceError.accessDenied
    }

    private static func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        return exists && isDir.boolValue
    }

    func close() {
        if isAccessing { rootURL?.stopAccessingSecurityScopedResource() }
        isAccessing = false
        rootURL = nil
    }

    /// Re-creates the bookmark from the current URL (used after a folder move).
    /// Internal folders do not use bookmarks.
    func refreshedBookmark() throws -> Data {
        if project.internalPath != nil { throw FileServiceError.accessDenied }
        let url = try open()
        return try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    // MARK: - Paths

    func url(for relativePath: String) throws -> URL {
        let root = try open()
        let cleaned = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let candidate = (cleaned.isEmpty ? root : root.appendingPathComponent(cleaned)).standardizedFileURL
        let rootPath = root.path.hasSuffix("/") ? root.path : root.path + "/"
        guard candidate.path == root.path || candidate.path.hasPrefix(rootPath) else {
            throw FileServiceError.outsideProject
        }
        return candidate
    }

    func relativePath(of url: URL) throws -> String {
        let root = try open()
        let rootPath = root.path.hasSuffix("/") ? root.path : root.path + "/"
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(rootPath) else { throw FileServiceError.outsideProject }
        return String(path.dropFirst(rootPath.count))
    }

    // MARK: - Listing

    func listRoot(depth: Int = 4) throws -> FileNode {
        let root = try open()
        var budget = 6_000
        return node(for: root, relativePath: "", depth: depth, budget: &budget)
    }

    private func node(for url: URL, relativePath: String, depth: Int, budget: inout Int) -> FileNode {
        let name = relativePath.isEmpty ? project.name : url.lastPathComponent
        var isDirectory: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isSymbolicLinkKey])
        if isDirectory.boolValue {
            var children: [FileNode] = []
            if depth > 0, budget > 0, values?.isSymbolicLink != true {
                let entries = (try? FileManager.default.contentsOfDirectory(
                    at: url,
                    includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey, .fileSizeKey, .isSymbolicLinkKey],
                    options: []
                )) ?? []
                let visible = entries
                    .filter { entry in
                        let childName = entry.lastPathComponent
                        if childName == ".DS_Store" || childName == ".git" { return false }
                        return true
                    }
                    .sorted { lhs, rhs in
                        let lhsDir = (try? lhs.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                        let rhsDir = (try? rhs.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                        if lhsDir != rhsDir { return lhsDir }
                        return lhs.lastPathComponent.localizedStandardCompare(rhs.lastPathComponent) == .orderedAscending
                    }
                for entry in visible {
                    guard budget > 0 else { break }
                    budget -= 1
                    let childName = entry.lastPathComponent
                    if Self.skippedDirectories.contains(childName) {
                        children.append(FileNode(
                            id: String.pathJoin(relativePath, childName),
                            name: childName,
                            path: String.pathJoin(relativePath, childName),
                            isDirectory: true,
                            size: 0,
                            modifiedAt: nil,
                            children: []
                        ))
                        continue
                    }
                    let childRelative = String.pathJoin(relativePath, childName)
                    children.append(node(for: entry, relativePath: childRelative, depth: depth - 1, budget: &budget))
                }
            }
            return FileNode(
                id: relativePath.isEmpty ? "root" : relativePath,
                name: name,
                path: relativePath,
                isDirectory: true,
                size: 0,
                modifiedAt: values?.contentModificationDate,
                children: children
            )
        }
        return FileNode(
            id: relativePath,
            name: name,
            path: relativePath,
            isDirectory: false,
            size: values?.fileSize ?? 0,
            modifiedAt: values?.contentModificationDate,
            children: nil
        )
    }

    func listDirectory(_ relativePath: String) throws -> [FileNode] {
        let directory = try url(for: relativePath)
        let entries = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey, .fileSizeKey],
            options: []
        )
        return entries.compactMap { entry -> FileNode? in
            guard let childPath = try? self.relativePath(of: entry) else { return nil }
            let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey, .fileSizeKey])
            let isDirectory = values?.isDirectory ?? false
            return FileNode(
                id: childPath,
                name: entry.lastPathComponent,
                path: childPath,
                isDirectory: isDirectory,
                size: values?.fileSize ?? 0,
                modifiedAt: values?.contentModificationDate
            )
        }
        .sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    // MARK: - Reading and writing

    func read(_ relativePath: String) throws -> String {
        let fileURL = try url(for: relativePath)
        let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
        if values?.isDirectory == true { throw FileServiceError.isDirectory(relativePath) }
        let size = values?.fileSize ?? 0
        guard size <= Self.maxEditableSize else { throw FileServiceError.tooLarge(relativePath) }
        let data: Data
        do {
            data = try coordinatedRead(fileURL)
        } catch {
            throw FileServiceError.notFound(relativePath)
        }
        if data.contains(0) { throw FileServiceError.binary(relativePath) }
        guard let text = String(data: data, encoding: .utf8) else {
            throw FileServiceError.binary(relativePath)
        }
        return text
    }

    func readData(_ relativePath: String) throws -> Data {
        try coordinatedRead(try url(for: relativePath))
    }

    private func coordinatedRead(_ fileURL: URL) throws -> Data {
        var coordinatorError: NSError?
        var result: Result<Data, Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: fileURL, options: [], error: &coordinatorError) { url in
            result = Result { try Data(contentsOf: url) }
        }
        if let coordinatorError { throw coordinatorError }
        guard let result else { throw FileServiceError.notFound(fileURL.lastPathComponent) }
        return try result.get()
    }

    func write(_ relativePath: String, content: String) throws {
        let fileURL = try url(for: relativePath)
        try writeCoordinated(fileURL) { url in
            try Data(content.utf8).write(to: url, options: .atomic)
        }
    }

    func writeData(_ relativePath: String, data: Data) throws {
        let fileURL = try url(for: relativePath)
        try writeCoordinated(fileURL) { url in
            try data.write(to: url, options: .atomic)
        }
    }

    private func writeCoordinated(_ fileURL: URL, _ action: (URL) throws -> Void) throws {
        let directory = fileURL.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        var coordinatorError: NSError?
        var actionError: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: fileURL, options: .forReplacing, error: &coordinatorError) { url in
            do { try action(url) } catch { actionError = error }
        }
        if let coordinatorError { throw coordinatorError }
        if let actionError { throw actionError }
    }

    func createFile(_ relativePath: String, content: String = "") throws {
        let fileURL = try url(for: relativePath)
        guard !FileManager.default.fileExists(atPath: fileURL.path) else {
            throw FileServiceError.underlying("\(relativePath) already exists.")
        }
        try writeCoordinated(fileURL) { url in
            try Data(content.utf8).write(to: url, options: .atomic)
        }
    }

    func createDirectory(_ relativePath: String) throws {
        let directory = try url(for: relativePath)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func delete(_ relativePath: String) throws {
        guard !relativePath.isEmpty else { throw FileServiceError.invalidName("the project root") }
        let fileURL = try url(for: relativePath)
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw FileServiceError.notFound(relativePath)
        }
        try FileManager.default.removeItem(at: fileURL)
    }

    func move(from source: String, to destination: String) throws {
        let sourceURL = try url(for: source)
        let destinationURL = try url(for: destination)
        guard !FileManager.default.fileExists(atPath: destinationURL.path) else {
            throw FileServiceError.underlying("\(destination) already exists.")
        }
        try FileManager.default.createDirectory(
            at: destinationURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try FileManager.default.moveItem(at: sourceURL, to: destinationURL)
    }

    func rename(_ relativePath: String, to newName: String) throws -> String {
        let sanitized = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sanitized.isEmpty, !sanitized.contains("/"), sanitized != ".", sanitized != ".." else {
            throw FileServiceError.invalidName(newName)
        }
        let parent = (relativePath as NSString).deletingLastPathComponent
        let destination = parent.isEmpty ? sanitized : "\(parent)/\(sanitized)"
        try move(from: relativePath, to: destination)
        return destination
    }

    func exists(_ relativePath: String) -> Bool {
        guard let fileURL = try? url(for: relativePath) else { return false }
        return FileManager.default.fileExists(atPath: fileURL.path)
    }

    func fileSize(_ relativePath: String) -> Int {
        guard let fileURL = try? url(for: relativePath),
              let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey]) else { return 0 }
        return values.fileSize ?? 0
    }

    // MARK: - Search

    func search(_ query: String, maxResults: Int = 200) throws -> [SearchMatch] {
        let needle = query.lowercased()
        guard !needle.isEmpty else { return [] }
        let root = try open()
        var matches: [SearchMatch] = []
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .isSymbolicLinkKey]
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else { return [] }

        for case let fileURL as URL in enumerator {
            if matches.count >= maxResults { break }
            let values = try? fileURL.resourceValues(forKeys: Set(keys))
            if values?.isDirectory == true {
                if Self.skippedDirectories.contains(fileURL.lastPathComponent) {
                    enumerator.skipDescendants()
                }
                continue
            }
            if values?.isSymbolicLink == true { continue }
            let size = values?.fileSize ?? 0
            if size == 0 || size > 800_000 { continue }
            guard let relative = try? relativePath(of: fileURL) else { continue }
            guard let data = try? Data(contentsOf: fileURL, options: [.mappedIfSafe]), !data.contains(0),
                  let text = String(data: data, encoding: .utf8) else { continue }
            if !text.lowercased().contains(needle) { continue }
            for (index, line) in text.components(separatedBy: "\n").enumerated() {
                if line.lowercased().contains(needle) {
                    matches.append(SearchMatch(
                        path: relative,
                        line: index + 1,
                        preview: line.trimmingCharacters(in: .whitespaces).prefix(220).description
                    ))
                    if matches.count >= maxResults { break }
                }
            }
        }
        return matches
    }
}
