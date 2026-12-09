import Foundation
import ZIPFoundation

enum ZipServiceError: LocalizedError {
    case tooLarge
    case unreadable
    case unsafeEntry(String)

    var errorDescription: String? {
        switch self {
        case .tooLarge:
            return "That archive is larger than the 100 MB import limit."
        case .unreadable:
            return "MobileIDE could not read that ZIP archive."
        case .unsafeEntry(let path):
            return "The archive contains an unsafe path: \(path)"
        }
    }
}

/// Extracts a user-picked ZIP into app storage. The archive itself is never
/// modified; the extracted copy becomes a normal MobileIDE project.
enum ZipService {
    static let maxArchiveSize = 100 * 1024 * 1024

    struct ExtractedProject {
        let folder: URL
        let name: String
    }

    static func extract(_ archiveURL: URL) throws -> ExtractedProject {
        let accessed = archiveURL.startAccessingSecurityScopedResource()
        defer { if accessed { archiveURL.stopAccessingSecurityScopedResource() } }

        try AppPaths.prepare()
        let values = try? archiveURL.resourceValues(forKeys: [.fileSizeKey])
        if let size = values?.fileSize, size > maxArchiveSize {
            throw ZipServiceError.tooLarge
        }

        guard let archive = Archive(url: archiveURL, accessMode: .read) else {
            throw ZipServiceError.unreadable
        }

        // Reject absolute paths and traversal before handing the archive to the
        // extractor, so a crafted ZIP cannot write outside the project folder.
        for entry in archive {
            let path = entry.path
            if path.hasPrefix("/") || path.hasPrefix("~") || path.split(separator: "/").contains(where: { $0 == ".." }) {
                throw ZipServiceError.unsafeEntry(path)
            }
        }

        let baseName = archiveName(for: archiveURL)
        let destination = AppPaths.workspace
            .appendingPathComponent("\(baseName)-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)

        do {
            try FileManager.default.unzipItem(at: archiveURL, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw ZipServiceError.unreadable
        }

        // If the archive wrapped everything in one folder, open that folder so
        // the file tree does not start with a redundant level.
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: destination,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        if contents.count == 1,
           let only = contents.first,
           (try? only.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            return ExtractedProject(folder: only, name: only.lastPathComponent)
        }
        return ExtractedProject(folder: destination, name: baseName)
    }

    private static func archiveName(for url: URL) -> String {
        let raw = url.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = raw.replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        if cleaned.isEmpty { return "Imported Project" }
        return String(cleaned.prefix(60))
    }
}
