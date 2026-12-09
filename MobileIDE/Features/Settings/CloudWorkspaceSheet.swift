import SwiftUI

struct CloudWorkspaceSheet: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var cloud: CloudStore
    @EnvironmentObject private var toasts: ToastCenter
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    @State private var serverURL = ""
    @State private var token = ""
    @State private var serverName = ""
    @State private var isConnecting = false
    @State private var error: String?
    @State private var projects: [CloudProjectSummary] = []
    @State private var newProjectName = ""
    @State private var isCreating = false
    @State private var showingSetup = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.lg) {
                    header

                    if let active = cloud.activeServer, cloud.isConnected {
                        connectedSection(active)
                    } else {
                        connectSection
                    }

                    setupSection
                }
                .padding(Space.md)
            }
            .background(palette.background.ignoresSafeArea())
            .navigationTitle("Cloud workspace")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .sheet(isPresented: $showingSetup) {
                ServerSetupView()
                    .environment(\.palette, palette)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Your server, always on.")
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .foregroundStyle(palette.textPrimary)
            Text("Connect a companion server you host to keep agents running, use a real shell, and preview sites while your phone is off. Local-only projects never leave the device.")
                .font(.system(size: 13))
                .foregroundStyle(palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var connectSection: some View {
        Panel {
            VStack(alignment: .leading, spacing: Space.md) {
                LabeledField(title: "Server URL", hint: "https://workspace.example.com — put TLS in front of the companion server.") {
                    IDETextField(placeholder: "https://…", text: $serverURL, mono: true, keyboard: .URL)
                }
                LabeledField(title: "Access token", hint: "Generated on the server (MOBILEIDE_TOKEN). Stored in the iOS Keychain.") {
                    IDETextField(placeholder: "Token", text: $token, mono: true, secure: true)
                }
                LabeledField(title: "Label (optional)") {
                    IDETextField(placeholder: "Home VPS", text: $serverName)
                }
                if let error {
                    Text(error)
                        .font(.system(size: 12.5))
                        .foregroundStyle(palette.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button {
                    connect()
                } label: {
                    HStack {
                        if isConnecting { ProgressView().tint(palette.isDark ? .black : .white) }
                        Text(isConnecting ? "Connecting…" : "Connect")
                    }
                }
                .buttonStyle(IDEButtonStyle(kind: .primary, fullWidth: true))
                .disabled(isConnecting || serverURL.trimmed.isEmpty || token.trimmed.isEmpty)
            }
        }
    }

    private func connectedSection(_ server: CloudServer) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Panel {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 11).fill(palette.mint.opacity(0.14)).frame(width: 38, height: 38)
                        Image(systemName: "checkmark.icloud.fill").foregroundStyle(palette.mint)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(server.name)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                        Text(server.url)
                            .font(Typography.mono(10.5))
                            .foregroundStyle(palette.textTertiary)
                            .lineLimit(1)
                    }
                    Spacer()
                    if let health = cloud.health {
                        Badge(text: "v\(health.version)", tone: palette.mint)
                    }
                }
            }

            SectionHeader(title: "Remote projects", subtitle: "Each project is a persistent directory on the server.")
            ForEach(projects) { project in
                Button {
                    openProject(project, server: server)
                } label: {
                    HStack {
                        Image(systemName: "folder.fill")
                            .foregroundStyle(palette.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(project.name)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(palette.textPrimary)
                            if let updated = project.updatedAt {
                                Text(Format.relative(Date(timeIntervalSince1970: updated)))
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(palette.textTertiary)
                            }
                        }
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(palette.textTertiary)
                    }
                    .padding(12)
                    .background(palette.surface)
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(palette.border))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                IDETextField(placeholder: "New project name", text: $newProjectName)
                Button {
                    createProject(server: server)
                } label: {
                    if isCreating {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "plus")
                    }
                }
                .buttonStyle(IDEButtonStyle(kind: .primary))
                .disabled(isCreating || newProjectName.trimmed.isEmpty)
            }
            HStack {
                Button("Refresh") { Task { await loadProjects() } }
                    .buttonStyle(IDEButtonStyle(kind: .ghost))
                Spacer()
                Button("Disconnect", role: .destructive) {
                    cloud.disconnect()
                    projects = []
                }
                .buttonStyle(IDEButtonStyle(kind: .danger))
            }
            .padding(.top, 4)
        }
        .task { await loadProjects() }
    }

    private var setupSection: some View {
        Panel {
            VStack(alignment: .leading, spacing: 8) {
                Text("Need a server?")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                Text("The companion server ships in this repository (server/) with a Dockerfile. It provides Git, a PTY terminal, persistent agent sessions and static previews.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Setup instructions") { showingSetup = true }
                    .buttonStyle(IDEButtonStyle(kind: .secondary))
            }
        }
    }

    private func connect() {
        error = nil
        isConnecting = true
        Task {
            do {
                _ = try await cloud.addServer(name: serverName, urlString: serverURL, token: token)
                toasts.show("Cloud workspace connected", symbol: "cloud.fill")
                await loadProjects()
            } catch {
                self.error = Log.describe(error)
            }
            isConnecting = false
        }
    }

    private func loadProjects() async {
        guard let client = cloud.client else { return }
        do {
            projects = try await client.listProjects()
        } catch {
            self.error = Log.describe(error)
        }
    }

    private func createProject(server: CloudServer) {
        let name = newProjectName.trimmed
        guard !name.isEmpty, let client = cloud.client else { return }
        isCreating = true
        Task {
            do {
                _ = try await client.createProject(name: name)
                newProjectName = ""
                await loadProjects()
            } catch {
                self.error = Log.describe(error)
            }
            isCreating = false
        }
    }

    private func openProject(_ project: CloudProjectSummary, server: CloudServer) {
        guard let ref = try? cloud.dataSource(for: CloudWorkspaceRef(
            serverURL: server.url,
            projectID: project.id,
            displayName: project.name
        )) else { return }
        _ = ref
        let cloudRef = CloudWorkspaceRef(serverURL: server.url, projectID: project.id, displayName: project.name)
        do {
            let registered = try app.projects.addCloudProject(name: project.name, ref: cloudRef)
            app.open(registered)
            dismiss()
        } catch {
            self.error = Log.describe(error)
        }
    }
}

struct ServerSetupView: View {
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    private let compose = """
    # On your server (Docker required)
    git clone https://github.com/YOUR_ACCOUNT/mobileide.git
    cd mobileide/server
    cp .env.example .env      # set MOBILEIDE_TOKEN
    docker compose up -d --build
    """

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.md) {
                    Text("Companion server")
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .foregroundStyle(palette.textPrimary)
                    Text("Any small VPS with Docker works. The phone talks to it over HTTPS only. Projects live in a Docker volume so they persist across restarts.")
                        .font(.system(size: 13))
                        .foregroundStyle(palette.textSecondary)
                    Panel {
                        Text(compose)
                            .font(Typography.mono(11))
                            .foregroundStyle(palette.textPrimary)
                            .textSelection(.enabled)
                    }
                    Panel {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Put TLS in front")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(palette.textPrimary)
                            Text("Use Caddy or nginx with a real certificate. The app rejects credentials over plain HTTP except for local-network development; iOS App Transport Security also blocks arbitrary HTTP.")
                                .font(.system(size: 11.5))
                                .foregroundStyle(palette.textTertiary)
                            Text("The server binds to 127.0.0.1 behind the proxy and requires the bearer token on every request.")
                                .font(.system(size: 11.5))
                                .foregroundStyle(palette.textTertiary)
                        }
                    }
                    Text("Full guide: docs/CLOUD.md in the repository.")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.textTertiary)
                }
                .padding(Space.md)
            }
            .background(palette.background.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }
}
