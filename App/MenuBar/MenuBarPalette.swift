import SwiftUI

struct MenuBarPalette {
    let dark: Bool
    init(_ scheme: ColorScheme) { dark = scheme == .dark }
    private func color(_ rgb: Int) -> Color {
        Color(red: Double(rgb >> 16) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)
    }
    var text: Color { color(dark ? 0xF3F7FF : 0x132238) }
    var muted: Color { color(dark ? 0xB0C1D7 : 0x485E75) }
    var base: Color { color(dark ? 0x101A2C : 0xEAF1FA) }
    var blue: Color { color(dark ? 0x72BEFF : 0x155FBD) }
    var purple: Color { color(dark ? 0xB7A1FF : 0x6044BC) }
    var aqua: Color { color(dark ? 0x57DFCA : 0x007063) }
    var pink: Color { color(dark ? 0xFF8398 : 0xB12F52) }
    var amber: Color { color(dark ? 0xFFBE77 : 0x984A0E) }
    var glass: Color { color(dark ? 0x16263B : 0xFFFFFF).opacity(dark ? 0.91 : 0.90) }
}

struct MenuBarBackdrop: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let ink = MenuBarPalette(scheme)
        ZStack {
            ink.base
            RadialGradient(colors: [ink.blue.opacity(ink.dark ? 0.24 : 0.10), .clear],
                           center: .topLeading, startRadius: 0, endRadius: 370)
            RadialGradient(colors: [ink.purple.opacity(ink.dark ? 0.20 : 0.08), .clear],
                           center: .bottomTrailing, startRadius: 0, endRadius: 320)
        }.allowsHitTesting(false)
    }
}
