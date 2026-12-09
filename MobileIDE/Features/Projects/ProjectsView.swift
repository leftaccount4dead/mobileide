import SwiftUI

struct ProjectsView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var projects: ProjectStore
    @EnvironmentObject private var toasts: ToastCenter
    @Environment(\.palette) private var palette

    @State private var query = ""
    @State private var renaming: IDEProject?
    @State private var renameText = ""
    @State private var forgetting: IDEProject?
    @State private var showingCloud = false

    private var filtered: [IDEProject] {
        guard !query.trimmed.isEmpty else { return projects.projects }
        return projects.projects.filter {
            $0.name.localizedCaseInsensitiveContains(query)
                || $0.subtitle.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.lg) {
                header
                quickActions
                if projects.projects.isEmpty {
                    emptyState
                } else {
                    projectList
                }
                footer
            }
            .padding(.horizontal, Space.md)
            .padding(.top, 12)
            .padding(.bottom, Space.xl)
        }
        .background(palette.background.ignoresSafeArea())
        .alert("Rename project", isPresented: Binding(
            get: { renaming != nil },
            set: { if !$0 { renaming = nil } }
        )) {
            TextField("Project name", text: $renameText)
            Button("Save") {
                if let renaming { app.projects.rename(renaming.id, to: renameText) }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        } message: {
            Text("This renames the project inside MobileIDE. Files on disk keep their original name.")
        }
        .confirmationDialog(
            "Remove \(forgetting?.name ?? "project") from MobileIDE?",
            isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }),
            titleVisibility: .visible
        ) {
            Button("Remove from app", role: .destructive) {
                if let forgetting {
                    app.forget(forgetting)
                    toasts.show("Removed from MobileIDE", symbol: "folder.badge.minus")
                }
                forgetting = nil
            }
            Button("Cancel", role: .cancel) { forgetting = nil }
        } message: {
            Text("Your files stay exactly where they are. Only the project entry and chat history are removed.")
        }
        .sheet(isPresented: $showingCloud) {
            CloudWorkspaceSheet()
                .environmentObject(app)
                .environmentObject(app.cloud)
                .environmentObject(toasts)
                .environment(\.palette, palette)
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                HStack(spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(palette.accentSoft)
                            .frame(width: 30, height: 30)
                        Image(systemName: "chevron.left.forwardslash.chevron.right")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(palette.accent)
                    }
                    Text("MOBILEIDE")
                        .font(.system(size: 11, weight: .heavy, design: .rounded))
                        .tracking(1.6)
                        .foregroundStyle(palette.textTertiary)
                }
                Spacer()
                if app.workspace != nil {
                    Button {
                        app.selectTab(.editor)
                    } label: {
                        HStack(spacing: 5) {
                            Circle().fill(palette.mint).frame(width: 6, height: 6)
                            Text(app.workspace?.project.name ?? "")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(palette.textSecondary)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(palette.surface)
                        .overlay(Capsule().strokeBorder(palette.border))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            Text("Your code,\nin your pocket.")
                .font(.system(size: 32, weight: .bold, design: .rounded))
                .foregroundStyle(palette.textPrimary)
                .lineSpacing(-2)

            Text("Edit real folders, run an agent on your own files, and keep your AI keys yours.")
                .font(.system(size: 13.5))
                .foregroundStyle(palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Actions

    private var quickActions: some View {
        VStack(spacing: 10) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                actionCard(symbol: "folder.badge.plus", title: "Open folder", subtitle: "From Files", accent: palette.accent) {
                    app.presentFolderPicker()
                }
                actionCard(symbol: "plus.square.fill", title: "New project", subtitle: "On My iPhone", accent: palette.mint) {
                    app.showingNewProject = true
                }
                actionCard(symbol: "doc.zipper", title: "Import ZIP", subtitle: "Extract a repo", accent: palette.warning) {
                    app.showingImporter = true
                }
                actionCard(symbol: "cloud.fill", title: "Cloud workspace", subtitle: "Your own server", accent: Color(hex: 0xB388FF)) {
                    showingCloud = true
                }
            }
            Button {
                Haptics.tap()
                app.openOnMyiPhoneFolder()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "iphone.gen3")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.accent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("On My iPhone")
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(palette.textPrimary)
                        Text("Files → On My iPhone → MobileIDE → Projects")
                            .font(.system(size: 10.5))
                            .foregroundStyle(palette.textTertiary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "arrow.up.forward.app.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(palette.textTertiary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(palette.surface)
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(palette.border))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    private func actionCard(symbol: String, title: String, subtitle: String, accent: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(accent.opacity(0.14))
                        .frame(width: 34, height: 34)
                    Image(systemName: symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(accent)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(palette.textPrimary)
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.textTertiary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(13)
            .background(palette.surface)
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(palette.border, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Projects

    private var projectList: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Recent projects")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(palette.textPrimary)
                Spacer()
                Text("\(projects.projects.count)")
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(palette.textTertiary)
            }
            if projects.projects.count > 3 {
                IDETextField(placeholder: "Filter projects", text: $query)
            }
            ForEach(filtered) { project in
                projectRow(project)
            }
            if filtered.isEmpty {
                Text("No projects match “\(query)”.")
                    .font(.system(size: 13))
                    .foregroundStyle(palette.textTertiary)
                    .padding(.vertical, 8)
            }
        }
    }

    private func projectRow(_ project: IDEProject) -> some View {
        Button {
            Haptics.tap()
            app.open(project)
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(monogramGradient(project.colorIndex))
                        .frame(width: 44, height: 44)
                    Text(project.name.prefix(1).uppercased())
                        .font(.system(size: 19, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(project.name)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)
                        if project.pinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(palette.warning)
                        }
                    }
                    HStack(spacing: 5) {
                        Image(systemName: project.kind.symbol)
                            .font(.system(size: 9))
                        Text(project.subtitle)
                            .font(.system(size: 11.5))
                            .lineLimit(1)
                    }
                    .foregroundStyle(palette.textTertiary)
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 4) {
                    Text(Format.relative(project.openedAt))
                        .font(.system(size: 10.5))
                        .foregroundStyle(palette.textTertiary)
                    if app.openProjectID == project.id {
                        Badge(text: "OPEN", tone: palette.mint)
                    }
                }
            }
            .padding(12)
            .background(palette.surface)
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(app.openProjectID == project.id ? palette.accent.opacity(0.5) : palette.border, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                if let store = try? ProjectFileStore(project: project) {
                    try? store.open()
                    app.open(project)
                }
            } label: {
                Label("Open", systemImage: "arrow.up.right.square")
            }
            Button {
                app.projects.togglePin(project.id)
            } label: {
                Label(project.pinned ? "Unpin" : "Pin", systemImage: project.pinned ? "pin.slash" : "pin")
            }
            Button {
                renameText = project.name
                renaming = project
            } label: {
                Label("Rename", systemImage: "pencil")
            }
            Divider()
            Button(role: .destructive) {
                forgetting = project
            } label: {
                Label("Remove from MobileIDE", systemImage: "trash")
            }
        }
    }

    private func monogramGradient(_ index: Int) -> LinearGradient {
        let palettes: [[Color]] = [
            [Color(hex: 0x6C8CFF), Color(hex: 0x9B6CFF)],
            [Color(hex: 0x3EE0B2), Color(hex: 0x2AA9FF)],
            [Color(hex: 0xFF8A5C), Color(hex: 0xFF5C8A)],
            [Color(hex: 0xFFC061), Color(hex: 0xFF8A5C)],
            [Color(hex: 0xB388FF), Color(hex: 0x6C8CFF)],
            [Color(hex: 0x4ED6FF), Color(hex: 0x3EE0B2)],
        ]
        let colors = palettes[abs(index) % palettes.count]
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private var emptyState: some View {
        VStack(spacing: Space.md) {
            Panel {
                VStack(spacing: 12) {
                    Image(systemName: "hand.point.up.left.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(palette.accent)
                    Text("No projects yet")
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .foregroundStyle(palette.textPrimary)
                    Text("Open a folder from the Files app to edit your real files in place, or create a new project. Nothing is copied behind your back.")
                        .font(.system(size: 13))
                        .foregroundStyle(palette.textSecondary)
                        .multilineTextAlignment(.center)
                    Button("Open a folder") { app.presentFolderPicker() }
                        .buttonStyle(IDEButtonStyle(kind: .primary))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            DividerLine()
            HStack(spacing: 6) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 10))
                Text("API keys stay in the iOS Keychain. Project files never leave your device unless you connect a cloud workspace.")
                    .font(.system(size: 10.5))
            }
            .foregroundStyle(palette.textTertiary)
        }
        .padding(.top, Space.sm)
    }
}
