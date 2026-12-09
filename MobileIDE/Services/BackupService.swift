import Foundation
import ZIPFoundation

/// Point-in-time copies of everything MobileIDE stores: the SQLite database
/// (projects, providers, chats) and user settings.
///
/// Snapshots live in `Documents/Backups` so they are visible in the Files app,
/// survive app updates and re-signing, and can be copied to iCloud Drive before
/// uninstalling. Restoring merges the snapshot back into the live database with
/// SQLite's backup API, so the app does not need a restart.
enum BackupService {
    struct Snapshot: Identifiable, Equatable {
        var id: String { url.lastPathComponent }
        let url: URL
        let date: Date
        let size: Int
        let commit: String
    }

    enum BackupError: LocalizedError {
        case notAFile
        case unreadable
        case noDatabase
        case unsafeArchive
        case tooLarge

        var errorDescription: String? {
            switch self {
            case .notAFile: return "That file is not a MobileIDE backup."
            case .unreadable: return "The backup could not be read. It may be damaged or incomplete."
            case .noDatabase: return "The backup does not contain a MobileIDE database."
            case .unsafeArchive: return "The archive contains unsafe paths and was refused."
            case .tooLarge: return "That backup is larger than the 100 MB limit."
            }
        }
    }

    static let maxRestoreSize = 100 * 1024 * 1024
    static let keepCount = 5

    static var directory: URL {
        AppPaths.documents.appendingPathComponent("Backups", isDirectory: true)
    }

    /// Copy shown at the top level of Files so it is easy to send to iCloud.
    static var latestArchiveURL: URL {
        AppPaths.documents.appendingPathComponent("MobileIDE-Backup.zip")
    }

    // MARK: - Listing

    static func snapshots() -> [Snapshot] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        return files
            .filter { $0.pathExtension.lowercased() == "zip" }
            .compactMap { url -> Snapshot? in
                let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                guard let date = values?.contentModificationDate else { return nil }
                let name = url.deletingPathExtension().lastPathComponent
                let commit = name.split(separator: "-").last.map(String.init) ?? ""
                return Snapshot(url: url, date: date, size: values?.fileSize ?? 0, commit: commit)
            }
            .sorted { $0.date > $1.date }
    }

    static func latest() -> Snapshot? {
        snapshots().first
    }

    // MARK: - Creating

    /// Writes a snapshot and prunes old ones. Throws if the app data cannot be
    /// read; callers treat backups as best-effort.
    @discardableResult
    static func snapshot(database: Database, settings: Data?) throws -> Snapshot {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let staging = directory.appendingPathComponent("staging-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }

        // Fold the write-ahead log into the main file so the copy is complete.
        try? database.checkpoint()

        let databaseCopy = staging.appendingPathComponent("mobileide.sqlite")
        try FileManager.default.copyItem(at: AppPaths.database, to: databaseCopy)
        // Archive a self-contained file: WAL mode would leave the copy pointing
        // at a `-wal` file that is not inside the zip.
        Database.makeJournalSafe(at: databaseCopy.path)

        if let settings {
            try settings.write(to: staging.appendingPathComponent("settings.json"), options: .atomic)
        }

        let meta: [String: Any] = [
            "format": 1,
            "createdAt": ISO8601DateFormatter().string(from: Date()),
            "build": (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "0",
            "commit": (Bundle.main.infoDictionary?["MobileIDEBuildCommit"] as? String) ?? "",
            "app": "MobileIDE",
        ]
        if let data = try? JSONSerialization.data(withJSONObject: meta, options: .prettyPrinted) {
            try? data.write(to: staging.appendingPathComponent("meta.json"), options: .atomic)
        }

        let stamp = timestampFormatter.string(from: Date())
        let commit = String(((Bundle.main.infoDictionary?["MobileIDEBuildCommit"] as? String) ?? "").prefix(7))
        let name = commit.isEmpty ? "MobileIDE-\(stamp)" : "MobileIDE-\(stamp)-\(commit)"
        let archive = directory.appendingPathComponent("\(name).zip")
        try? FileManager.default.removeItem(at: archive)
        try FileManager.default.zipItem(at: staging, to: archive, shouldKeepParent: false)

        // Keep a copy at the top level of Files, where it is easy to find.
        try? FileManager.default.removeItem(at: latestArchiveURL)
        try? FileManager.default.copyItem(at: archive, to: latestArchiveURL)

        prune()
        let size = (try? archive.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        return Snapshot(url: archive, date: Date(), size: size, commit: commit)
    }

    private static func prune() {
        let all = snapshots()
        for old in all.dropFirst(keepCount) {
            try? FileManager.default.removeItem(at: old.url)
        }
    }

    // MARK: - Restoring

    struct Contents {
        let databaseURL: URL
        let settings: Data?
    }

    /// Unpacks a backup archive into a temporary folder.
    static func unpack(_ archiveURL: URL) throws -> Contents {
        let accessed = archiveURL.startAccessingSecurityScopedResource()
        defer { if accessed { archiveURL.stopAccessingSecurityScopedResource() } }

        let size = (try? archiveURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size <= maxRestoreSize else { throw BackupError.tooLarge }
        guard archiveURL.pathExtension.lowercased() == "zip" else { throw BackupError.notAFile }

        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("restore-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)

        guard let archive = Archive(url: archiveURL, accessMode: .read) else {
            throw BackupError.unreadable
        }
        for entry in archive {
            let path = entry.path
            if path.hasPrefix("/") || path.hasPrefix("~") || path.split(separator: "/").contains(where: { $0 == ".." }) {
                throw BackupError.unsafeArchive
            }
        }
        do {
            try FileManager.default.unzipItem(at: archiveURL, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw BackupError.unreadable
        }

        let database = destination.appendingPathComponent("mobileide.sqlite")
        guard FileManager.default.fileExists(atPath: database.path) else {
            throw BackupError.noDatabase
        }
        let settings = try? Data(contentsOf: destination.appendingPathComponent("settings.json"))
        return Contents(databaseURL: database, settings: settings)
    }

    /// Replaces the live database contents with a snapshot.
    static func restore(_ archiveURL: URL, into database: Database) throws -> Data? {
        let contents = try unpack(archiveURL)
        do {
            try database.restore(from: contents.databaseURL.path)
        } catch {
            throw BackupError.unreadable
        }
        return contents.settings
    }

    static func sizeText(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    private static var timestampFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }
}
