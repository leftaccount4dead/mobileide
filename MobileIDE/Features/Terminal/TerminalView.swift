import SwiftUI

struct TerminalView: View {
    @ObservedObject var terminal: TerminalModel
    let workspace: WorkspaceModel?
    @Environment(\.palette) private var palette
    @FocusState private var inputFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            DividerLine()
            if workspace == nil {
                ScrollView {
                    EmptyState(
                        symbol: "terminal",
                        title: "No session",
                        message: "Open a project first. Local projects get a sandboxed interpreter; cloud workspaces get a real persistent shell."
                    )
                }
            } else {
                output
                inputBar
            }
        }
        .background(palette.background.ignoresSafeArea())
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Terminal")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundStyle(palette.textPrimary)
                HStack(spacing: 5) {
                    Circle()
                        .fill(terminal.isConnected ? palette.mint : palette.danger.opacity(0.7))
                        .frame(width: 5, height: 5)
                    Text(terminal.sessionLabel)
                        .font(Typography.mono(10))
                        .foregroundStyle(palette.textTertiary)
                        .lineLimit(1)
                }
            }
            Spacer()
            if terminal.isRemote {
                Badge(text: "CLOUD PTY", tone: palette.mint)
            } else if workspace != nil {
                Badge(text: "SANDBOXED", tone: palette.warning)
            }
            Menu {
                Button {
                    terminal.clear()
                } label: { Label("Clear", systemImage: "eraser") }
                Button {
                    terminal.input = "help"
                    terminal.submit()
                } label: { Label("Show commands", systemImage: "questionmark.circle") }
                Button {
                    UIPasteboard.general.string = terminal.lines.map(\.text).joined(separator: "\n")
                } label: { Label("Copy session", systemImage: "doc.on.doc") }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.textSecondary)
                    .frame(width: 32, height: 32)
                    .background(palette.surfaceAlt)
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(palette.border))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var output: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(terminal.lines) { line in
                        Text(line.text.isEmpty ? " " : line.text)
                            .font(Typography.mono(11.5))
                            .foregroundStyle(color(for: line.kind))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }
            .onChange(of: terminal.lines.count) { _ in
                proxy.scrollTo("bottom", anchor: .bottom)
            }
            .onTapGesture { inputFocused = true }
        }
        .background(palette.codeBackground)
    }

    private func color(for kind: TerminalLine.Kind) -> Color {
        switch kind {
        case .input: return palette.accent
        case .output: return palette.textPrimary
        case .error: return palette.danger
        case .system: return palette.textTertiary
        }
    }

    private var inputBar: some View {
        VStack(spacing: 0) {
            if !terminal.isRemote {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 9))
                    Text("Local shell: project files only. No node, python, compilers or background processes on iOS.")
                        .font(.system(size: 9.5))
                        .lineLimit(2)
                }
                .foregroundStyle(palette.textTertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.top, 7)
            }
            HStack(spacing: 8) {
                Text("$")
                    .font(Typography.mono(13, .bold))
                    .foregroundStyle(palette.mint)
                TextField("Command", text: $terminal.input)
                    .font(Typography.mono(12.5))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($inputFocused)
                    .foregroundStyle(palette.textPrimary)
                    .onSubmit { terminal.submit() }
                    .submitLabel(.send)
                Button {
                    terminal.submit()
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(palette.isDark ? Color(hex: 0x0B0D12) : .white)
                        .frame(width: 30, height: 30)
                        .background(palette.accent)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                }
                .buttonStyle(.plain)
                .disabled(terminal.input.trimmed.isEmpty)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(palette.surface)
            .overlay(alignment: .top) {
                Rectangle().fill(palette.border).frame(height: 1)
            }
            HStack(spacing: 8) {
                key("Tab") {
                    if terminal.isRemote {
                        terminal.input += "\t"
                    } else {
                        terminal.input += "  "
                    }
                }
                key("↑") { terminal.recallPrevious() }
                key("↓") { terminal.recallNext() }
                key("Ctrl-C") {
                    if terminal.isRemote {
                        terminal.sendInterrupt()
                    } else {
                        terminal.clear()
                    }
                }
                Spacer()
                Text("\(terminal.lines.count) lines")
                    .font(Typography.mono(8.5))
                    .foregroundStyle(palette.textTertiary)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
            .background(palette.surface)
        }
    }

    private func key(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(Typography.mono(10, .semibold))
                .foregroundStyle(palette.textSecondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(palette.surfaceAlt)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(palette.border))
                .clipShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
    }
}
