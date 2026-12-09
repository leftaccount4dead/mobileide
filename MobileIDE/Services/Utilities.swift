import SwiftUI
import UIKit

enum Haptics {
    static func tap() {
        let enabled = (UserDefaults.standard.object(forKey: "dev.mobileide.haptics") as? Bool) ?? true
        guard enabled else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    static func warning() {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
    }
}

enum Format {
    static func bytes(_ count: Int) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        return formatter.string(fromByteCount: Int64(count))
    }

    static func relative(_ date: Date?) -> String {
        guard let date else { return "" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    static func shortDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "d MMM, HH:mm"
        return formatter.string(from: date)
    }

    static func tokens(_ count: Int?) -> String {
        guard let count else { return "—" }
        if count >= 1_000 { return String(format: "%.1fk", Double(count) / 1000) }
        return "\(count)"
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    var isBlank: Bool { trimmed.isEmpty }

    func truncated(_ limit: Int) -> String {
        if count <= limit { return self }
        return String(prefix(limit)) + "…"
    }

}

extension String {
    /// Joins a relative path onto a directory, normalising duplicate slashes.
    static func pathJoin(_ base: String, _ component: String) -> String {
        if base.isEmpty { return component }
        if component.isEmpty { return base }
        let cleanBase = base.hasSuffix("/") ? String(base.dropLast()) : base
        let cleanComponent = component.hasPrefix("/") ? String(component.dropFirst()) : component
        return cleanBase + "/" + cleanComponent
    }
}

extension Array where Element == FileNode {
    func flattenedFiles() -> [FileNode] {
        flatMap { node -> [FileNode] in
            if node.isDirectory { return node.children?.flattenedFiles() ?? [] }
            return [node]
        }
    }
}

