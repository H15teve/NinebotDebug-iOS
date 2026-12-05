import SwiftUI
import UIKit

private func hexColor(_ hex: UInt32) -> UIColor {
    UIColor(
        red: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: 1
    )
}

private func dyn(_ light: UInt32, _ dark: UInt32) -> Color {
    Color(UIColor { trait in
        trait.userInterfaceStyle == .dark ? hexColor(dark) : hexColor(light)
    })
}

extension Color {
    static let nbBackground = dyn(0xF4F6F9, 0x05070A)
    static let nbBackgroundTop = dyn(0xFFFFFF, 0x0C1622)
    static let nbCard = dyn(0xFFFFFF, 0x0C1018)
    static let nbCardDeep = dyn(0xEEF2F7, 0x080B11)
    static let nbStroke = dyn(0xDCE3EC, 0x1C2532)
    static let nbAccent = dyn(0x0B8F52, 0x35F0A3)
    static let nbOnAccent = dyn(0xFFFFFF, 0x000000)
    static let nbText = dyn(0x10151C, 0xFFFFFF)
    static let nbTextDim = dyn(0x5F6B7A, 0x8B93A0)
    static let nbWarn = dyn(0xA65A00, 0xFFB340)
    static let nbDanger = dyn(0xC62828, 0xFF5A5F)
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
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color.nbCard)
                    .shadow(color: Color.black.opacity(0.06), radius: 14, x: 0, y: 6)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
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
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .tracking(1.4)
                .foregroundStyle(Color.nbTextDim)
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Color.nbTextDim.opacity(0.85))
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
                            .font(.system(size: 10))
                            .foregroundStyle(foreground.opacity(0.6))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .opacity(0.3)
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(background)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .stroke(border, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.38)
        .disabled(!enabled)
    }

    private var foreground: Color {
        switch style {
        case .primary: return .nbOnAccent
        case .danger: return .nbDanger
        case .ghost: return .nbTextDim
        default: return .nbText
        }
    }

    private var background: Color {
        switch style {
        case .primary: return .nbAccent
        case .danger: return Color.nbDanger.opacity(0.10)
        case .ghost: return .clear
        default: return Color.nbCardDeep
        }
    }

    private var border: Color {
        switch style {
        case .primary: return .clear
        case .danger: return Color.nbDanger.opacity(0.30)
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
        .overlay(Capsule().stroke(color.opacity(0.28), lineWidth: 1))
    }
}

struct GradientBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color.nbBackgroundTop, Color.nbBackground],
                startPoint: .top,
                endPoint: .bottom
            )
            RadialGradient(
                colors: [Color.nbAccent.opacity(0.08), .clear],
                center: .init(x: 0.5, y: 0.02),
                startRadius: 8,
                endRadius: 460
            )
        }
        .ignoresSafeArea()
    }
}

struct Chip: View {
    let title: String
    let subtitle: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 9))
                    .lineLimit(1)
            }
            .foregroundStyle(selected ? Color.nbOnAccent : Color.nbText.opacity(0.85))
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(
                Capsule().fill(selected ? Color.nbAccent : Color.nbCardDeep)
            )
            .overlay(
                Capsule().stroke(selected ? Color.clear : Color.nbStroke, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

struct StepRow: View {
    let index: Int
    let title: String
    let detail: String
    let state: State

    enum State { case done, current, idle }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                Circle()
                    .fill(background)
                    .frame(width: 22, height: 22)
                if state == .done {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color.nbOnAccent)
                } else {
                    Text("\(index)")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(foreground)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(state == .idle ? Color.nbTextDim : Color.nbText)
                Text(detail)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Color.nbTextDim)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
    }

    private var background: Color {
        switch state {
        case .done: return .nbAccent
        case .current: return .nbAccent.opacity(0.16)
        case .idle: return .nbCardDeep
        }
    }

    private var foreground: Color {
        state == .current ? .nbAccent : .nbTextDim
    }
}

struct InlineAction: View {
    let title: String
    var icon: String? = nil
    var destructive: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.system(size: 10, weight: .semibold)) }
                Text(title).font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(destructive ? Color.nbDanger : Color.nbTextDim)
            .padding(.vertical, 6)
        }
        .buttonStyle(.plain)
    }
}
