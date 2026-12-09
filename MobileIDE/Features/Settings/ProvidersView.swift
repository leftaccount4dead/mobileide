import SwiftUI

struct ProviderListView: View {
    @EnvironmentObject private var providers: ProviderStore
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    @State private var editing: AIProvider?
    @State private var adding = false
    @State private var deleting: AIProvider?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(providers.providers) { provider in
                        providerRow(provider)
                    }
                    if providers.providers.isEmpty {
                        EmptyState(
                            symbol: "sparkles",
                            title: "No providers yet",
                            message: "Add a provider to let the agent work on your files. Any OpenAI- or Anthropic-compatible endpoint works.",
                            actionTitle: "Add provider",
                            action: { adding = true }
                        )
                    }
                    Button {
                        adding = true
                    } label: {
                        HStack {
                            Image(systemName: "plus")
                            Text("Add provider")
                        }
                    }
                    .buttonStyle(IDEButtonStyle(kind: .secondary, fullWidth: true))
                    .padding(.top, 4)

                    Panel {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("How keys are stored")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(palette.textPrimary)
                            Text("API keys are stored in the iOS Keychain (after first unlock, this device only). They are never written to project files, chat history, logs or Git.")
                                .font(.system(size: 11.5))
                                .foregroundStyle(palette.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(Space.md)
            }
            .background(palette.background.ignoresSafeArea())
            .navigationTitle("AI Providers")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(item: $editing) { provider in
                ProviderEditView(provider: provider)
                    .environmentObject(providers)
                    .environment(\.palette, palette)
            }
            .sheet(isPresented: $adding) {
                ProviderEditView(provider: AIProvider(name: ""))
                    .environmentObject(providers)
                    .environment(\.palette, palette)
            }
            .confirmationDialog(
                "Delete \(deleting?.name ?? "provider")?",
                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                titleVisibility: .visible
            ) {
                Button("Delete provider", role: .destructive) {
                    if let deleting { providers.delete(deleting) }
                    deleting = nil
                }
                Button("Cancel", role: .cancel) { deleting = nil }
            } message: {
                Text("The API key is removed from the Keychain. Existing chats are kept.")
            }
        }
    }

    private func providerRow(_ provider: AIProvider) -> some View {
        Panel {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: providers.activeProviderID == provider.id ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(providers.activeProviderID == provider.id ? palette.mint : palette.textTertiary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(provider.name.isEmpty ? "Untitled provider" : provider.name)
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                        Text("\(provider.format.label) · \(provider.model)")
                            .font(Typography.mono(10.5))
                            .foregroundStyle(palette.textTertiary)
                            .lineLimit(1)
                    }
                    Spacer()
                    if providers.hasAPIKey(for: provider) {
                        Badge(text: "KEY", tone: palette.mint)
                    }
                }
                if let status = provider.lastStatus, !status.isEmpty {
                    Text(status)
                        .font(.system(size: 11))
                        .foregroundStyle(status.lowercased().contains("fail") || status.lowercased().contains("error")
                            ? palette.danger : palette.textTertiary)
                        .lineLimit(2)
                }
                HStack(spacing: 8) {
                    Button("Use") {
                        providers.activeProviderID = provider.id
                    }
                    .buttonStyle(IDEButtonStyle(kind: providers.activeProviderID == provider.id ? .ghost : .secondary))
                    .disabled(providers.activeProviderID == provider.id)
                    Button("Edit") { editing = provider }
                        .buttonStyle(IDEButtonStyle(kind: .ghost))
                    Spacer()
                    Button {
                        deleting = provider
                    } label: {
                        Image(systemName: "trash")
                            .foregroundStyle(palette.danger)
                            .padding(8)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

struct ProviderEditView: View {
    @EnvironmentObject private var providers: ProviderStore
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    @State private var draft: AIProvider
    @State private var apiKey = ""
    @State private var hasStoredKey = false
    @State private var isTesting = false
    @State private var testResult: String?
    @State private var testFailed = false
    @State private var models: [ModelOption] = []
    @State private var isFetchingModels = false
    @State private var error: String?

    init(provider: AIProvider) {
        _draft = State(initialValue: provider)
    }

    private var isExisting: Bool {
        providers.provider(id: draft.id) != nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledField(title: "Provider name") {
                        IDETextField(placeholder: "e.g. OpenRouter, Groq, my gateway", text: $draft.name)
                    }
                    LabeledField(title: "API format") {
                        Picker("", selection: $draft.format) {
                            ForEach(ProviderFormat.allCases) { format in
                                Text(format.label).tag(format)
                            }
                        }
                        .pickerStyle(.segmented)
                    }
                    Text(draft.format.detail)
                        .font(.system(size: 11))
                        .foregroundStyle(palette.textTertiary)
                } header: {
                    Text("Identity")
                }

                Section {
                    LabeledField(
                        title: "Base URL",
                        hint: "Include the version path, e.g. https://api.openai.com/v1. MobileIDE appends /chat/completions or /messages."
                    ) {
                        IDETextField(placeholder: "https://api.example.com/v1", text: $draft.baseURL, mono: true, keyboard: .URL)
                    }
                    LabeledField(
                        title: "API key",
                        hint: hasStoredKey
                            ? "A key is stored in the Keychain. Leave blank to keep it, or type a new key to replace it."
                            : "Sent only in the Authorization / x-api-key header. Never logged."
                    ) {
                        IDETextField(placeholder: hasStoredKey ? "•••••••• (saved)" : "sk-…", text: $apiKey, mono: true, secure: true)
                    }
                    if hasStoredKey {
                        Button("Remove stored key", role: .destructive) {
                            ProviderSecrets.removeAPIKey(for: draft.id)
                            hasStoredKey = false
                            apiKey = ""
                            testResult = nil
                        }
                        .font(.system(size: 12.5))
                    }
                } header: {
                    Text("Endpoint")
                }

                Section {
                    LabeledField(title: "Model ID", hint: "Type any model identifier your gateway accepts.") {
                        IDETextField(placeholder: "gpt-4o-mini", text: $draft.model, mono: true)
                    }
                    HStack {
                        Button {
                            fetchModels()
                        } label: {
                            HStack(spacing: 6) {
                                if isFetchingModels { ProgressView().controlSize(.mini) }
                                Text("Fetch models")
                            }
                        }
                        .buttonStyle(IDEButtonStyle(kind: .secondary))
                        .disabled(isFetchingModels || draft.baseURL.isEmpty)
                        Spacer()
                        Button {
                            test()
                        } label: {
                            HStack(spacing: 6) {
                                if isTesting { ProgressView().controlSize(.mini) }
                                Text("Test connection")
                            }
                        }
                        .buttonStyle(IDEButtonStyle(kind: .secondary))
                        .disabled(isTesting || draft.baseURL.isEmpty || draft.model.isEmpty)
                    }
                    if !models.isEmpty {
                        Picker("Available models", selection: $draft.model) {
                            ForEach(models) { model in
                                Text(model.id).tag(model.id)
                            }
                        }
                        .pickerStyle(.menu)
                    }
                    if let testResult {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: testFailed ? "xmark.octagon.fill" : "checkmark.seal.fill")
                                .foregroundStyle(testFailed ? palette.danger : palette.mint)
                            Text(testResult)
                                .font(.system(size: 12))
                                .foregroundStyle(testFailed ? palette.danger : palette.textSecondary)
                        }
                    }
                } header: {
                    Text("Model")
                }

                Section {
                    LabeledField(title: "Temperature", hint: String(format: "%.2f", draft.temperature)) {
                        Slider(value: $draft.temperature, in: 0...2, step: 0.05)
                            .tint(palette.accent)
                    }
                    HStack {
                        Text("Max output tokens")
                        Spacer()
                        TextField("4096", value: $draft.maxTokens, format: .number)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 90)
                    }
                    HStack {
                        Text("Context limit")
                        Spacer()
                        TextField("128000", value: $draft.contextLimit, format: .number)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 100)
                    }
                    HStack {
                        Text("Input $/1M")
                        Spacer()
                        TextField("0", value: $draft.inputCostPerMillion, format: .number)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 90)
                    }
                    HStack {
                        Text("Output $/1M")
                        Spacer()
                        TextField("0", value: $draft.outputCostPerMillion, format: .number)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 90)
                    }
                } header: {
                    Text("Parameters")
                } footer: {
                    Text("Costs are optional and used only to estimate spend in the agent's usage footer.")
                }

                Section {
                    Picker("Client identity", selection: $draft.clientIdentity) {
                        ForEach(ClientIdentity.allCases) { identity in
                            Text(identity.label).tag(identity)
                        }
                    }
                    if draft.clientIdentity == .custom {
                        LabeledField(title: "User-Agent", hint: "Sent verbatim with every request.") {
                            TextField("opencode/0.15.0", text: $draft.userAgent)
                                .font(Typography.mono(12))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }
                    } else {
                        Text(draft.clientIdentity.detail)
                            .font(.system(size: 11.5))
                            .foregroundStyle(palette.textTertiary)
                        Text("Sending: \(draft.resolvedUserAgent)")
                            .font(Typography.mono(10.5))
                            .foregroundStyle(palette.textTertiary)
                    }
                } header: {
                    Text("Client identity")
                } footer: {
                    Text("Some gateways only accept requests from specific coding clients and reply that your client is unsupported. Choose the identity that gateway expects, or set a custom User-Agent. Use only with providers that permit your client.")
                }

                Section {
                    LabeledField(title: "Extra headers (JSON)", hint: "Optional. Sent with every request, e.g. HTTP-Referer for gateways.") {
                        TextEditor(text: $draft.extraHeadersJSON)
                            .font(Typography.mono(12))
                            .frame(minHeight: 90)
                            .scrollContentBackground(.hidden)
                            .padding(8)
                            .background(palette.surfaceAlt)
                            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(palette.border))
                            .clipShape(RoundedRectangle(cornerRadius: 11))
                    }
                } header: {
                    Text("Advanced")
                }

                if let error {
                    Section {
                        Text(error)
                            .font(.system(size: 12.5))
                            .foregroundStyle(palette.danger)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(palette.background.ignoresSafeArea())
            .navigationTitle(isExisting ? "Edit provider" : "New provider")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .fontWeight(.semibold)
                        .disabled(draft.name.trimmed.isEmpty || draft.baseURL.trimmed.isEmpty)
                }
            }
            .onAppear {
                hasStoredKey = providers.hasAPIKey(for: draft)
            }
        }
    }

    private func currentKey() -> String {
        if !apiKey.trimmed.isEmpty { return apiKey.trimmed }
        return providers.apiKey(for: draft)
    }

    private func validateHeaders() -> Bool {
        guard !draft.extraHeadersJSON.trimmed.isEmpty else { return true }
        guard let data = draft.extraHeadersJSON.data(using: .utf8),
              (try? JSONSerialization.jsonObject(with: data)) != nil else {
            error = "Extra headers must be valid JSON, for example {\"HTTP-Referer\": \"https://example.com\"}."
            return false
        }
        return true
    }

    private func test() {
        guard validateHeaders() else { return }
        isTesting = true
        testResult = nil
        testFailed = false
        let provider = draft
        let key = currentKey()
        Task {
            do {
                let message = try await AIProviderClient.testConnection(provider: provider, apiKey: key)
                testResult = message
                testFailed = false
                providers.recordStatus(message, for: provider.id)
            } catch {
                let message = Log.describe(error)
                testResult = message
                testFailed = true
                providers.recordStatus("Test failed: \(message)", for: provider.id)
            }
            isTesting = false
        }
    }

    private func fetchModels() {
        guard validateHeaders() else { return }
        isFetchingModels = true
        error = nil
        let provider = draft
        let key = currentKey()
        Task {
            do {
                models = try await AIProviderClient.fetchModels(provider: provider, apiKey: key)
            } catch {
                self.error = Log.describe(error)
            }
            isFetchingModels = false
        }
    }

    private func save() {
        guard validateHeaders() else { return }
        var provider = draft
        guard provider.normalizedBaseURL != nil else {
            error = "The base URL must start with https:// (or http:// for a local server)."
            return
        }
        provider.name = provider.name.trimmed
        provider.model = provider.model.trimmed
        provider.baseURL = provider.baseURL.trimmed
        providers.save(provider)
        if !apiKey.trimmed.isEmpty {
            do {
                try providers.setAPIKey(apiKey, for: provider)
            } catch {
                self.error = Log.describe(error)
                return
            }
        }
        if providers.activeProviderID == nil {
            providers.activeProviderID = provider.id
        }
        dismiss()
    }
}
