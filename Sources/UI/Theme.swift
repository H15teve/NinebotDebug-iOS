import SwiftUI

extension Color {
    static let nbBackground = Color(red: 0.016, green: 0.024, blue: 0.039)
    static let nbCard = Color(red: 0.047, green: 0.063, blue: 0.09)
    static let nbCardDeep = Color(red: 0.031, green: 0.043, blue: 0.063)
    static let nbStroke = Color(red: 0.11, green: 0.14, blue: 0.19)
    static let nbAccent = Color(red: 0.22, green: 0.95, blue: 0.63)
    static let nbWarn = Color(red: 1.0, green: 0.71, blue: 0.25)
    static let nbDanger = Color(red: 1.0, green: 0.35, blue: 0.37)
    static let nbTextDim = Color(red: 0.55, green: 0.61, blue: 0.68)
}

struct Card<Content: View>: View {
    let padding: CGFloat
    let content: Content

    init(padding: CGFloat = 16, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.nbCard)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.nbStroke, lineWidth: 1)
            )
    }
}

struct SectionTitle: View {
    let text: String
    var trailing: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(text)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .tracking(1.2)
                .foregroundStyle(Color.nbTextDim)
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Color.nbTextDim.opacity(0.8))
            }
        }
    }
}

struct ActionButton: View {
    enum Style { case primary, secondary, danger, ghost }

    let title: String
    var subtitle: String? = nil
    var icon: String? = nil
    var style: Style = .secondary
    var enabled: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 22)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(foreground.opacity(0.65))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .opacity(0.35)
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(background)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(border, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.4)
        .disabled(!enabled)
    }

    private var foreground: Color {
        switch style {
        case .primary: return .black
        case .danger: return .nbDanger
        default: return .white
        }
    }

    private var background: Color {
        switch style {
        case .primary: return .nbAccent
        case .danger: return Color.nbDanger.opacity(0.12)
        case .ghost: return .clear
        default: return Color.nbCardDeep
        }
    }

    private var border: Color {
        switch style {
        case .primary: return .clear
        case .danger: return Color.nbDanger.opacity(0.35)
        case .ghost: return .clear
        default: return Color.nbStroke
        }
    }
}

struct StatusPill: View {
    let text: String
    let color: Color

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(color.opacity(0.12)))
        .overlay(Capsule().stroke(color.opacity(0.3), lineWidth: 1))
    }
}
