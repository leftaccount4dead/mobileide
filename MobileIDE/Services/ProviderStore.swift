import Foundation
import SwiftUI

@MainActor
final class ProviderStore: ObservableObject {
    @Published private(set) var providers: [AIProvider] = []
    @Published var activeProviderID: UUID? {
        didSet { persistActiveID() }
    }
    @Published var lastError: String?

    private let repository: ProviderRepository
    private let defaults: UserDefaults
    private static let activeKey = "dev.mobileide.active-provider"

    init(repository: ProviderRepository, defaults: UserDefaults = .standard) {
        self.repository = repository
        self.defaults = defaults
        load()
        if let stored = defaults.string(forKey: Self.activeKey), let id = UUID(uuidString: stored),
           providers.contains(where: { $0.id == id }) {
            activeProviderID = id
        } else {
            activeProviderID = providers.first?.id
        }
    }

    var activeProvider: AIProvider? {
        guard let activeProviderID else { return providers.first }
        return providers.first { $0.id == activeProviderID }
    }

    var hasUsableProvider: Bool {
        guard let provider = activeProvider else { return false }
        return provider.isConfigured && ProviderSecrets.hasAPIKey(for: provider.id)
    }

    func load() {
        do {
            providers = try repository.all()
            if let activeProviderID, !providers.contains(where: { $0.id == activeProviderID }) {
                self.activeProviderID = providers.first?.id
            }
        } catch {
            lastError = Log.describe(error)
        }
    }

    func provider(id: UUID) -> AIProvider? {
        providers.first { $0.id == id }
    }

    func save(_ provider: AIProvider) {
        do {
            try repository.save(provider)
            if let index = providers.firstIndex(where: { $0.id == provider.id }) {
                providers[index] = provider
            } else {
                providers.append(provider)
            }
            if activeProviderID == nil { activeProviderID = provider.id }
        } catch {
            lastError = Log.describe(error)
        }
    }

    func delete(_ provider: AIProvider) {
        ProviderSecrets.removeAPIKey(for: provider.id)
        do {
            try repository.delete(id: provider.id)
            providers.removeAll { $0.id == provider.id }
            if activeProviderID == provider.id {
                activeProviderID = providers.first?.id
            }
        } catch {
            lastError = Log.describe(error)
        }
    }

    func duplicate(_ provider: AIProvider) {
        var copy = provider
        copy.id = UUID()
        copy.name = provider.name + " copy"
        copy.createdAt = Date()
        copy.lastCheckedAt = nil
        copy.lastStatus = nil
        save(copy)
    }

    func apiKey(for provider: AIProvider) -> String {
        ProviderSecrets.apiKey(for: provider.id) ?? ""
    }

    func setAPIKey(_ key: String, for provider: AIProvider) throws {
        let trimmed = key.trimmed
        if trimmed.isEmpty {
            ProviderSecrets.removeAPIKey(for: provider.id)
        } else {
            try ProviderSecrets.setAPIKey(trimmed, for: provider.id)
        }
        objectWillChange.send()
    }

    func hasAPIKey(for provider: AIProvider) -> Bool {
        ProviderSecrets.hasAPIKey(for: provider.id)
    }

    func recordStatus(_ status: String, for providerID: UUID) {
        guard let index = providers.firstIndex(where: { $0.id == providerID }) else { return }
        providers[index].lastCheckedAt = Date()
        providers[index].lastStatus = status
        try? repository.save(providers[index])
    }

    private func persistActiveID() {
        if let activeProviderID {
            defaults.set(activeProviderID.uuidString, forKey: Self.activeKey)
        } else {
            defaults.removeObject(forKey: Self.activeKey)
        }
    }
}
