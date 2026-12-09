import Foundation
import SwiftUI
import Combine

/// User-visible editor and agent preferences. Persisted as JSON in UserDefaults.
struct AppSettings: Codable, Equatable {
    var themeMode: ThemeMode = .dark
    var editorFontSize: Double = 13
    var tabSize: Int = 4
    var insertSpaces: Bool = true
    var wordWrap: Bool = false
    var lineNumbers: Bool = true
    var showInvisibles: Bool = false
    var autoSave: Bool = true
    var highlightActiveLine: Bool = true
    var hapticsEnabled: Bool = true

    var agentReadPermission: AgentPermission = .automatic
    var agentWritePermission: AgentPermission = .ask
    var agentDeletePermission: AgentPermission = .ask
    var agentMaxSteps: Int = 12
    var agentIncludeFileTree: Bool = true
    var agentMaxContextCharacters: Int = 60_000

    var syncConflictPolicy: SyncConflictPolicy = .keepBoth
}

enum SyncConflictPolicy: String, Codable, CaseIterable, Identifiable {
    case keepBoth
    case preferLocal
    case preferRemote

    var id: String { rawValue }

    var label: String {
        switch self {
        case .keepBoth: return "Keep both copies"
        case .preferLocal: return "Prefer this iPhone"
        case .preferRemote: return "Prefer cloud"
        }
    }
}

@MainActor
final class SettingsStore: ObservableObject {
    @Published var settings: AppSettings {
        didSet {
            guard oldValue != settings else { return }
            scheduleSave()
        }
    }

    private let defaultsKey = "dev.mobileide.settings.v1"
    private var saveTask: Task<Void, Never>?
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: defaultsKey),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            settings = decoded
        } else {
            settings = AppSettings()
        }
    }

    var palette: Palette {
        Palette.resolved(settings.themeMode, scheme: .dark)
    }

    var preferredScheme: ColorScheme? {
        switch settings.themeMode {
        case .system: return nil
        case .dark: return .dark
        case .light: return .light
        }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    func saveNow() {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: defaultsKey)
    }

    /// Settings as JSON, for backups.
    func exportData() -> Data? {
        try? JSONEncoder().encode(settings)
    }

    /// Applies settings from a backup. Unknown or older shapes fall back safely.
    func applyBackup(_ data: Data) {
        guard let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) else { return }
        settings = decoded
        saveNow()
    }

    func reset() {
        settings = AppSettings()
    }
}
