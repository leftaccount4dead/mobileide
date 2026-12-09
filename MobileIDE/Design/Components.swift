import SwiftUI

// MARK: - Panels

struct Panel<Content: View>: View {
    @Environment(\.palette) private var palette
    var padding: CGFloat = Space.md
    var cornerRadius: CGFloat = 18
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(palette.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(palette.border, lineWidth: 1)
            )
    }
}

// MARK: - Buttons

enum IDEButtonKind {
    case primary
    case secondary
    case ghost
    case danger
}

struct IDEButtonStyle: ButtonStyle {
    @Environment(\.palette) private var palette
    var kind: IDEButtonKind = .primary
    var fullWidth: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold, design: .rounded))
            .foregroundStyle(foreground)
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .background(background(pressed: configuration.isPressed))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(kind == .secondary || kind == .ghost ? palette.border : Color.clear, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .opacity(configuration.isPressed ? 0.85 : 1)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }

    private var foreground: Color {
        switch kind {
        case .primary: return palette.isDark ? Color(hex: 0x0B0D12) : .white
        case .secondary: return palette.textPrimary
        case .ghost: return palette.textSecondary
        case .danger: return palette.danger
        }
    }

    private func background(pressed: Bool) -> Color {
        switch kind {
        case .primary: return pressed ? palette.accentPressed : palette.accent
        case .secondary: return pressed ? palette.surfaceRaised : palette.surfaceAlt
        case .ghost: return pressed ? palette.surfaceAlt : .clear
        case .danger: return palette.danger.opacity(pressed ? 0.22 : 0.12)
        }
    }
}

struct IconButton: View {
    @Environment(\.palette) private var palette
    let symbol: String
    var size: CGFloat = 38
    var tint: Color?
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint ?? palette.textSecondary)
                .frame(width: size, height: size)
                .background(palette.surfaceAlt)
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.32, style: .continuous)
                        .strokeBorder(palette.border, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: size * 0.32, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Text fields

struct LabeledField<Content: View>: View {
    @Environment(\.palette) private var palette
    let title: String
    var hint: String?
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title.uppercased())
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .tracking(0.9)
                .foregroundStyle(palette.textTertiary)
            content()
            if let hint {
                Text(hint)
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct IDETextField: View {
    @Environment(\.palette) private var palette
    var placeholder: String
    @Binding var text: String
    var mono: Bool = false
    var secure: Bool = false
    var keyboard: UIKeyboardType = .default
    var capitalization: TextInputAutocapitalization = .never
    var onSubmit: (() -> Void)?

    var body: some View {
        Group {
            if secure {
                SecureField(placeholder, text: $text)
            } else {
                TextField(placeholder, text: $text)
            }
        }
        .textInputAutocapitalization(capitalization)
        .autocorrectionDisabled(true)
        .keyboardType(keyboard)
        .font(mono ? Typography.mono(13) : .system(size: 15))
        .foregroundStyle(palette.textPrimary)
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .background(palette.surfaceAlt)
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(palette.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .submitLabel(.done)
        .onSubmit { onSubmit?() }
    }
}

// MARK: - Small pieces

struct Badge: View {
    @Environment(\.palette) private var palette
    let text: String
    var tone: Color?

    var body: some View {
        let color = tone ?? palette.textSecondary
        Text(text)
            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.12))
            .clipShape(Capsule())
    }
}

struct SectionHeader: View {
    @Environment(\.palette) private var palette
    let title: String
    var subtitle: String?
    var trailing: AnyView?

    init(title: String, subtitle: String? = nil) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = nil
    }

    init<Trailing: View>(title: String, subtitle: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = AnyView(trailing())
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(palette.textPrimary)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 12.5))
                        .foregroundStyle(palette.textTertiary)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
    }
}

struct EmptyState: View {
    @Environment(\.palette) private var palette
    let symbol: String
    let title: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: Space.sm) {
            ZStack {
                Circle()
                    .fill(palette.accentSoft)
                    .frame(width: 64, height: 64)
                Image(systemName: symbol)
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(palette.accent)
            }
            Text(title)
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .foregroundStyle(palette.textPrimary)
                .multilineTextAlignment(.center)
            Text(message)
                .font(.system(size: 13.5))
                .foregroundStyle(palette.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(IDEButtonStyle(kind: .primary))
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Space.xl)
        .padding(.horizontal, Space.md)
    }
}

struct DividerLine: View {
    @Environment(\.palette) private var palette
    var body: some View {
        Rectangle().fill(palette.border).frame(height: 1)
    }
}

/// A small status dot with label, used for connection state.
struct StatusDot: View {
    @Environment(\.palette) private var palette
    let color: Color
    let label: String

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(palette.textSecondary)
        }
    }
}

// MARK: - Toast

@MainActor
final class ToastCenter: ObservableObject {
    struct Toast: Identifiable {
        let id = UUID()
        let message: String
        let symbol: String
        let tone: Color?
    }

    @Published var current: Toast?
    private var task: Task<Void, Never>?

    func show(_ message: String, symbol: String = "checkmark.circle.fill", tone: Color? = nil) {
        task?.cancel()
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            current = Toast(message: message, symbol: symbol, tone: tone)
        }
        task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.easeOut(duration: 0.2)) { self?.current = nil }
            }
        }
    }
}

struct ToastOverlay: ViewModifier {
    @EnvironmentObject private var toasts: ToastCenter
    @Environment(\.palette) private var palette

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if let toast = toasts.current {
                HStack(spacing: 8) {
                    Image(systemName: toast.symbol)
                        .foregroundStyle(toast.tone ?? palette.mint)
                    Text(toast.message)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(palette.textPrimary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial)
                .background(palette.surface)
                .overlay(Capsule().strokeBorder(palette.border, lineWidth: 1))
                .clipShape(Capsule())
                .shadow(color: palette.shadow, radius: 14, y: 6)
                .padding(.top, 6)
                .transition(.move(edge: .top).combined(with: .opacity))
                .zIndex(10)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: toasts.current?.id)
    }
}

extension View {
    func toastOverlay() -> some View { modifier(ToastOverlay()) }
}
