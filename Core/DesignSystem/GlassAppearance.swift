import AppKit
import SwiftUI

enum WorkbenchColors {
    static func accent(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 1.0, green: 0.72, blue: 0.54) : Color(red: 0.64, green: 0.22, blue: 0.11)
    }

    static func controlTint(for scheme: ColorScheme) -> Color {
        // Keep controlTint legible on dark surfaces (never use a dark fill color as a global text/icon tint).
        accent(for: scheme)
    }

    static func primaryFill(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.95, green: 0.65, blue: 0.46) : Color(red: 0.64, green: 0.22, blue: 0.11)
    }

    static func primaryInk(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.13, green: 0.08, blue: 0.06) : .white
    }

    static func action(for scheme: ColorScheme) -> Color {
        primaryFill(for: scheme)
    }

    static func success(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.50, green: 0.89, blue: 0.65) : Color(red: 0.08, green: 0.42, blue: 0.25)
    }

    static func attention(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.98, green: 0.82, blue: 0.46) : Color(red: 0.60, green: 0.34, blue: 0.04)
    }

    static func secondaryText(for scheme: ColorScheme, contrast: ColorSchemeContrast = .standard) -> Color {
        let opacity: Double
        if contrast == .increased {
            opacity = scheme == .dark ? 0.90 : 0.86
        } else {
            opacity = scheme == .dark ? 0.78 : 0.72
        }
        return Color(nsColor: .labelColor).opacity(opacity)
    }

    static func tertiaryText(for scheme: ColorScheme, contrast: ColorSchemeContrast = .standard) -> Color {
        let opacity: Double
        if contrast == .increased {
            opacity = scheme == .dark ? 0.72 : 0.68
        } else {
            opacity = scheme == .dark ? 0.56 : 0.50
        }
        return Color(nsColor: .labelColor).opacity(opacity)
    }
}

enum WorkbenchSurfaceProminence {
    case standard
    case floating
}

struct WorkbenchSurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    var radius: CGFloat = 16
    var tint: Color? = nil
    var prominence: WorkbenchSurfaceProminence = .standard

    private var scrimOpacity: Double {
        switch (prominence, scheme == .dark, contrast == .increased) {
        case (.standard, false, false): 0.44
        case (.standard, true, false): 0.36
        case (.standard, false, true): 0.62
        case (.standard, true, true): 0.54
        case (.floating, false, false): 0.58
        case (.floating, true, false): 0.50
        case (.floating, false, true): 0.74
        case (.floating, true, true): 0.68
        }
    }

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius)
        content
            .background {
                if opaque {
                    shape.fill(Color(nsColor: .controlBackgroundColor))
                } else {
                    surfaceFill(shape: shape)
                }
            }
            .overlay {
                shape.strokeBorder(.primary.opacity(contrast == .increased ? 0.28 : 0.13))
                    .allowsHitTesting(false)
            }
    }

    @ViewBuilder
    private func surfaceFill(shape: RoundedRectangle) -> some View {
        #if QUINTBAR_SDK_MACOS_26 || (!QUINTBAR_SDK_EXPLICIT && compiler(>=6.2))
        if #available(macOS 26.0, *) {
            ZStack {
                shape.fill(.clear).glassEffect(.regular.tint(tint), in: shape)
                shape.fill(Color(nsColor: .windowBackgroundColor).opacity(scrimOpacity))
            }
            .accessibilityHidden(true)
            .allowsHitTesting(false)
        } else {
            materialFill(shape: shape)
        }
        #else
        materialFill(shape: shape)
        #endif
    }

    private func materialFill(shape: RoundedRectangle) -> some View {
        ZStack {
            shape.fill(.regularMaterial)
            shape.fill(Color(nsColor: .windowBackgroundColor).opacity(scrimOpacity * 0.55))
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

struct WorkbenchPress: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background { RoundedRectangle(cornerRadius: 9).fill(.primary.opacity(hovered ? 0.055 : 0)) }
            .onHover { hovered = $0 }
            .opacity(configuration.isPressed ? 0.78 : 1)
            .scaleEffect(reduceMotion || !configuration.isPressed ? 1 : 0.985)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: configuration.isPressed)
    }
}

private struct GlassButtonTreatment: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    let prominent: Bool

    func body(content: Content) -> some View {
        if prominent {
            content.buttonStyle(WorkbenchPrimaryButtonStyle())
        } else {
            content.buttonStyle(WorkbenchNeutralButtonStyle())
        }
    }
}

struct WorkbenchPrimaryButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    private var metrics: (fontSize: CGFloat, hPad: CGFloat, vPad: CGFloat, radius: CGFloat) {
        switch controlSize {
        case .mini: return (11, 9, 3.5, 6)
        case .small: return (12, 11, 4.5, 7)
        case .large: return (13.5, 16, 7.5, 9)
        default: return (13, 13, 5.5, 8)
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        let m = metrics
        let shape = RoundedRectangle(cornerRadius: m.radius, style: .continuous)
        let fill = WorkbenchColors.primaryFill(for: scheme)
        let ink = WorkbenchColors.primaryInk(for: scheme)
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

private struct WorkbenchTextTone: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    let tertiary: Bool

    func body(content: Content) -> some View {
        content.foregroundStyle(
            tertiary
                ? WorkbenchColors.tertiaryText(for: scheme, contrast: contrast)
                : WorkbenchColors.secondaryText(for: scheme, contrast: contrast)
        )
    }
}

private struct WorkbenchActionTreatment: ViewModifier {
    let primary: Bool

    func body(content: Content) -> some View {
        if primary {
            content.buttonStyle(WorkbenchPrimaryButtonStyle())
        } else {
            content.buttonStyle(WorkbenchNeutralButtonStyle())
        }
    }
}

struct WorkbenchNeutralButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.appearsActive) private var appearsActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    private var metrics: (fontSize: CGFloat, hPad: CGFloat, vPad: CGFloat, radius: CGFloat) {
        switch controlSize {
        case .mini:
            return (11, 8, 3, 6)
        case .small:
            return (12, 10, 4, 7)
        case .large:
            return (13.5, 14, 7, 9)
        case .regular:
            return (13, 12, 5, 7.5)
        default:
            return (13, 12, 5, 7.5)
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        let m = metrics
        let shape = RoundedRectangle(cornerRadius: m.radius, style: .continuous)
        let baseOpacity: Double = scheme == .dark ? 0.09 : 0.055
        let hoverOpacity: Double = scheme == .dark ? 0.145 : 0.095
        let pressOpacity: Double = scheme == .dark ? 0.19 : 0.13
        let fgOpacity: Double = !isEnabled ? 0.36 : (appearsActive ? 0.90 : 0.60)

        configuration.label
            .font(.system(size: m.fontSize, weight: .medium))
            .foregroundStyle(Color.primary.opacity(fgOpacity))
            .padding(.horizontal, m.hPad)
            .padding(.vertical, m.vPad)
            .background {
                shape.fill(
                    Color.primary.opacity(
                        !isEnabled ? (baseOpacity * 0.5)
                            : (configuration.isPressed ? pressOpacity : (hovered ? hoverOpacity : baseOpacity))
                    )
                )
            }
            .overlay {
                shape.strokeBorder(
                    Color.primary.opacity(scheme == .dark ? (hovered ? 0.24 : 0.16) : (hovered ? 0.18 : 0.12)),
                    lineWidth: 0.85
                )
            }
            .contentShape(shape)
            .onHover { hovered = $0 }
            .scaleEffect(reduceMotion || !configuration.isPressed ? 1.0 : 0.985)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension View {
    func workbenchGlassButton(prominent: Bool = false) -> some View {
        modifier(GlassButtonTreatment(prominent: prominent))
    }

    func workbenchActionButton(primary: Bool = false) -> some View {
        modifier(WorkbenchActionTreatment(primary: primary))
    }

    func workbenchSecondaryButton() -> some View {
        buttonStyle(WorkbenchNeutralButtonStyle())
    }

    func workbenchSecondaryText() -> some View {
        modifier(WorkbenchTextTone(tertiary: false))
    }

    func workbenchTertiaryText() -> some View {
        modifier(WorkbenchTextTone(tertiary: true))
    }
}

struct WorkbenchBackdrop: View {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if opaque {
            Color(nsColor: .windowBackgroundColor)
        } else {
            ZStack {
                WindowVibrancy()
                Color(nsColor: .windowBackgroundColor).opacity(baseVeilOpacity)
                LinearGradient(colors: wash, startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
    }

    private var baseVeilOpacity: Double {
        if contrast == .increased {
            return scheme == .dark ? 0.50 : 0.56
        }
        return scheme == .dark ? 0.24 : 0.30
    }

    private var wash: [Color] {
        if scheme == .dark {
            return [Color(red: 0.18, green: 0.15, blue: 0.14).opacity(0.68),
                    Color(red: 0.10, green: 0.14, blue: 0.17).opacity(0.58),
                    Color(nsColor: .windowBackgroundColor).opacity(0.36)]
        }
        return [Color(red: 0.96, green: 0.87, blue: 0.80).opacity(0.54),
                Color(red: 0.88, green: 0.94, blue: 0.96).opacity(0.50),
                Color(nsColor: .windowBackgroundColor).opacity(0.40)]
    }
}

private struct WindowVibrancy: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

@MainActor func configureGlassWindow(_ window: NSWindow) {
    if window.styleMask.contains(.titled) {
        window.styleMask.insert(.fullSizeContentView)
    }
    window.titlebarAppearsTransparent = true
    window.titlebarSeparatorStyle = .none
    window.isOpaque = false
    window.backgroundColor = .clear
}

/// Shared layout tokens for spacing and corner radii across QuintBar surfaces.
enum WorkbenchMetrics {
    static let panelRadius: CGFloat = 18
    static let cardRadius: CGFloat = 14
    static let innerRadius: CGFloat = 10
    static let controlRadius: CGFloat = 8
    static let keycapRadius: CGFloat = 5
}

/// Reusable selectable pill chip replacing per-module `pillChoice`/`pillButton`/`sortPill` copies.
struct WorkbenchPillButton: View {
    let title: String
    var symbol: String? = nil
    let selected: Bool
    var tint: Color? = nil
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let activeColor = tint ?? WorkbenchColors.accent(for: scheme)
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 11, weight: .medium))
                }
                Text(title).font(.system(size: 12, weight: selected ? .semibold : .medium)).lineLimit(1)
            }
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .foregroundStyle(selected ? activeColor : Color.primary.opacity(0.82))
            .background {
                Capsule().fill(selected ? activeColor.opacity(scheme == .dark ? 0.22 : 0.13) : Color.primary.opacity(0.055))
            }
            .overlay {
                Capsule().strokeBorder(selected ? activeColor.opacity(0.45) : Color.primary.opacity(0.10), lineWidth: 0.8)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
