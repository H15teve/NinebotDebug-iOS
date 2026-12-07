import SwiftUI

struct ConsoleBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(
                stops: [
                    .init(color: Color(red: 0.13, green: 0.31, blue: 0.72), location: 0.0),
                    .init(color: Color(red: 0.21, green: 0.45, blue: 0.82), location: 0.42),
                    .init(color: Color(red: 0.33, green: 0.57, blue: 0.87), location: 0.78),
                    .init(color: Color(red: 0.47, green: 0.66, blue: 0.89), location: 1.0),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            RadialGradient(
                colors: [Color.white.opacity(0.22), .clear],
                center: .init(x: 0.2, y: 0.05),
                startRadius: 10,
                endRadius: 420
            )
        }
        .ignoresSafeArea()
    }
}

struct GlassCard<Content: View>: View {
    let padding: CGFloat
    let content: Content

    init(padding: CGFloat = 18, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(Color.white.opacity(0.13))
                    .background(
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .fill(.ultraThinMaterial)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .stroke(Color.white.opacity(0.28), lineWidth: 1)
            )
    }
}

struct ConsoleHeader: View {
    let title: String
    var subtitle: String? = nil
    var chip: String? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(Color.white.opacity(0.85))
                .frame(width: 4, height: 18)
            Text(title)
                .font(.system(size: 19, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            Spacer()
            if let chip {
                Text(chip)
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .tracking(1)
                    .foregroundStyle(.white.opacity(0.8))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.white.opacity(0.12)))
                    .overlay(Capsule().stroke(Color.white.opacity(0.25), lineWidth: 1))
            }
        }
    }
}

struct ConsoleButton: View {
    enum Style { case primary, secondary, disabled }

    let title: String
    var subtitle: String? = nil
    var style: Style = .secondary
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Text(title)
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .opacity(0.65)
                }
            }
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .background(background)
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(border, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(style == .disabled)
    }

    private var foreground: Color {
        style == .primary ? Color(red: 0.12, green: 0.28, blue: 0.52) : .white
    }

    @ViewBuilder
    private var background: some View {
        switch style {
        case .primary:
            LinearGradient(
                colors: [Color.white.opacity(0.95), Color(red: 0.78, green: 0.88, blue: 0.97)],
                startPoint: .top, endPoint: .bottom
            )
        case .secondary:
            Color.white.opacity(0.14)
        case .disabled:
            Color.white.opacity(0.06)
        }
    }

    private var border: Color {
        switch style {
        case .primary: return Color.white.opacity(0.7)
        case .secondary: return Color.white.opacity(0.26)
        case .disabled: return Color.white.opacity(0.1)
        }
    }
}

struct StatusChip: View {
    let text: String
    let color: Color

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.system(size: 12, weight: .medium))
        }
        .foregroundStyle(.white.opacity(0.9))
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Capsule().fill(Color.white.opacity(0.12)))
        .overlay(Capsule().stroke(Color.white.opacity(0.22), lineWidth: 1))
    }
}

struct ConsoleRow: View {
    let title: String
    var value: String? = nil
    var icon: String? = nil
    var chevron: Bool = false

    var body: some View {
        HStack(spacing: 10) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 20)
                    .foregroundStyle(.white.opacity(0.8))
            }
            Text(title).font(.system(size: 14))
            Spacer()
            if let value {
                Text(value)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
            }
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white.opacity(0.35))
            }
        }
        .foregroundStyle(.white)
        .padding(.vertical, 7)
    }
}

struct ConsoleDivider: View {
    var body: some View {
        Rectangle().fill(Color.white.opacity(0.16)).frame(height: 1)
    }
}

extension View {
    /// 二级页面里的玻璃行：无分割线、白 10% 底、圆角 16
    func glassRow() -> some View {
        self
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.white.opacity(0.10))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.white.opacity(0.14), lineWidth: 1)
            )
            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }

    func glassSectionHeader() -> some View {
        self
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .tracking(1.2)
            .foregroundStyle(.white.opacity(0.55))
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}
