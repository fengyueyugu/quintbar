import AppKit
import SwiftUI

// Shared settings primitives for every workbench page.
// Kept dependency-free (SwiftUI only) and beside the capture module so that the
// standalone capture fixtures, which compile `Screenshots/*.swift` without `App/`, keep building.

/// Soft tinted-surface icon tile carrying a single SF Symbol, avoiding loud neon blocks.
struct SymbolTile: View {
    let symbol: String
    var tint: Color = .accentColor
    var size: CGFloat = 34
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(tint.opacity(scheme == .dark ? 0.16 : 0.11))
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                    .strokeBorder(tint.opacity(scheme == .dark ? 0.30 : 0.22), lineWidth: 0.85)
            }
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.46, weight: .medium))
                    .foregroundStyle(tint)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// Keycap-style badge for showing a bound shortcut, or a quiet placeholder when unbound.
struct ShortcutBadge: View {
    let text: String?
    var placeholder = "未设置快捷键"

    var body: some View {
        if let text, !text.isEmpty {
            Text(text)
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.primary.opacity(0.90))
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(.primary.opacity(0.20), lineWidth: 0.75)
                }
                .accessibilityLabel("快捷键 " + text)
        } else if !placeholder.isEmpty {
            Text(placeholder).font(.caption).foregroundStyle(.tertiary)
        }
    }
}

/// Grouped card used by every settings page. Optional header, then rows separated by inset dividers.
struct SettingsCard<Content: View>: View {
    var title: String? = nil
    var caption: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if title != nil || caption != nil {
                VStack(alignment: .leading, spacing: 2) {
                    if let title {
                        Text(title).font(.system(size: 13, weight: .semibold))
                    }
                    if let caption {
                        Text(caption).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 16).padding(.top, 13).padding(.bottom, 6)
            }
            content
        }
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.78))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(.primary.opacity(0.08))
        }
    }
}

/// One label/control line inside a `SettingsCard`.
struct SettingsRow<Control: View>: View {
    let title: String
    var caption: String? = nil
    var symbol: String? = nil
    @ViewBuilder var control: Control

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 18)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13))
                if let caption {
                    Text(caption).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            control
        }
        .padding(.horizontal, 16).padding(.vertical, 9)
        .frame(minHeight: 40)
    }
}

struct SettingsDivider: View {
    var body: some View { Divider().padding(.leading, 16) }
}

/// Balanced horizontal hero card: identity left, actions right, wrapping gracefully on narrow widths.
struct SettingsHero<Actions: View, Footer: View>: View {
    let symbol: String
    let tint: Color
    let title: String
    let caption: String
    var shortcut: String? = nil
    @ViewBuilder var actions: Actions
    @ViewBuilder var footer: Footer

    private var hasFooter: Bool { Footer.self != EmptyView.self }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 14) {
                    identityBlock
                    Spacer(minLength: 16)
                    HStack(spacing: 8) { actions }
                        .fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: 12) {
                    identityBlock
                    HStack(spacing: 8) { actions }
                }
            }
            if hasFooter {
                footer
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.76))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(.primary.opacity(0.085))
        }
    }

    private var identityBlock: some View {
        HStack(alignment: .center, spacing: 13) {
            SymbolTile(symbol: symbol, tint: tint, size: 42)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(title).font(.system(size: 16.5, weight: .semibold))
                        .lineLimit(1)
                    ShortcutBadge(text: shortcut, placeholder: "")
                }
                Text(caption).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

extension SettingsHero where Footer == EmptyView {
    init(symbol: String, tint: Color, title: String, caption: String, shortcut: String? = nil,
         @ViewBuilder actions: () -> Actions) {
        self.init(symbol: symbol, tint: tint, title: title, caption: caption, shortcut: shortcut,
                  actions: actions, footer: { EmptyView() })
    }
}

/// Inline status / guidance line with legible dark & light contrast.
struct SettingsNotice: View {
    let text: String
    var tone: Color = .secondary
    var symbol = "info.circle"
    @Environment(\.colorScheme) private var scheme

    private var resolvedTone: Color {
        if tone == .orange || tone == .yellow {
            return scheme == .dark ? Color(red: 0.98, green: 0.82, blue: 0.46) : Color(red: 0.60, green: 0.34, blue: 0.04)
        }
        if tone == .green {
            return scheme == .dark ? Color(red: 0.50, green: 0.89, blue: 0.65) : Color(red: 0.08, green: 0.42, blue: 0.25)
        }
        return tone
    }

    var body: some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol)
        }
        .font(.callout)
        .foregroundStyle(resolvedTone)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(resolvedTone.opacity(scheme == .dark ? 0.12 : 0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(resolvedTone.opacity(scheme == .dark ? 0.22 : 0.14), lineWidth: 0.75)
        }
    }
}

/// Compact numbered step used for short "how it works" explanations.
struct SettingsStep: View {
    let index: Int
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(index)")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(.secondary)
                .frame(width: 20, height: 20)
                .background(.primary.opacity(0.07), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(detail).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }
}

enum FeatureTint {
    // Balanced, calm hues harmonized with both dark charcoal and light macOS surfaces.
    static let capture = Color(red: 0.90, green: 0.56, blue: 0.36)
    static let recording = Color(red: 0.90, green: 0.34, blue: 0.32)
    static let ocr = Color(red: 0.62, green: 0.56, blue: 0.90)
    static let window = Color(red: 0.30, green: 0.72, blue: 0.66)
    static let input = Color(red: 0.92, green: 0.66, blue: 0.32)
    static let file = Color(red: 0.48, green: 0.64, blue: 0.84)
    static let device = Color(red: 0.62, green: 0.66, blue: 0.72)
}

/// Self-contained color tokens for Settings primitives (keeps `Screenshots/` compilable without `Core/DesignSystem`).
enum SettingsPalette {
    static func accent(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 1.0, green: 0.72, blue: 0.54) : Color(red: 0.64, green: 0.22, blue: 0.11)
    }

    static func primaryFill(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.95, green: 0.65, blue: 0.46) : Color(red: 0.64, green: 0.22, blue: 0.11)
    }

    static func primaryInk(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.13, green: 0.08, blue: 0.06) : .white
    }

    static func attention(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.98, green: 0.82, blue: 0.46) : Color(red: 0.60, green: 0.34, blue: 0.04)
    }

    static func success(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.50, green: 0.89, blue: 0.65) : Color(red: 0.08, green: 0.42, blue: 0.25)
    }
}

struct SettingsPrimaryButtonStyle: ButtonStyle {
    var fillOverride: Color? = nil
    var inkOverride: Color? = nil
    @Environment(\.colorScheme) private var scheme
    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    private var metrics: (fontSize: CGFloat, hPad: CGFloat, vPad: CGFloat, radius: CGFloat) {
        switch controlSize {
        case .mini: return (11, 9, 3.5, 6)
        case .small: return (12, 11, 4.5, 7)
        case .large: return (13, 15, 7, 9)
        default: return (12.5, 13, 5.5, 8)
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        let m = metrics
        let shape = RoundedRectangle(cornerRadius: m.radius, style: .continuous)
        let fill = fillOverride ?? SettingsPalette.primaryFill(for: scheme)
        let ink = inkOverride ?? SettingsPalette.primaryInk(for: scheme)
        configuration.label
            .font(.system(size: m.fontSize, weight: .semibold))
            .foregroundStyle(isEnabled ? ink : Color.primary.opacity(0.42))
            .padding(.horizontal, m.hPad)
            .padding(.vertical, m.vPad)
            .background {
                shape.fill(isEnabled ? fill.opacity(configuration.isPressed ? 0.80 : (hovered ? 0.92 : 1.0)) : Color.primary.opacity(0.065))
            }
            .overlay {
                if !isEnabled {
                    shape.strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
                }
            }
            .contentShape(shape)
            .onHover { hovered = $0 }
            .scaleEffect(reduceMotion || !configuration.isPressed ? 1.0 : 0.985)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct SettingsSecondaryButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    private var metrics: (fontSize: CGFloat, hPad: CGFloat, vPad: CGFloat, radius: CGFloat) {
        switch controlSize {
        case .mini: return (11, 8, 3, 6)
        case .small: return (12, 10, 4, 7)
        case .large: return (13, 13, 7, 9)
        default: return (12.5, 12, 5.5, 8)
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        let m = metrics
        let shape = RoundedRectangle(cornerRadius: m.radius, style: .continuous)
        let baseOpacity: Double = scheme == .dark ? 0.09 : 0.055
        let hoverOpacity: Double = scheme == .dark ? 0.145 : 0.095
        let pressOpacity: Double = scheme == .dark ? 0.19 : 0.13
        configuration.label
            .font(.system(size: m.fontSize, weight: .medium))
            .foregroundStyle(Color.primary.opacity(isEnabled ? 0.92 : 0.38))
            .padding(.horizontal, m.hPad)
            .padding(.vertical, m.vPad)
            .background {
                shape.fill(Color.primary.opacity(
                    !isEnabled ? (baseOpacity * 0.5)
                        : (configuration.isPressed ? pressOpacity : (hovered ? hoverOpacity : baseOpacity))
                ))
            }
            .overlay {
                shape.strokeBorder(
                    Color.primary.opacity(scheme == .dark ? (hovered ? 0.24 : 0.16) : (hovered ? 0.18 : 0.12)),
                    lineWidth: 0.8
                )
            }
            .contentShape(shape)
            .onHover { hovered = $0 }
            .scaleEffect(reduceMotion || !configuration.isPressed ? 1.0 : 0.985)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
