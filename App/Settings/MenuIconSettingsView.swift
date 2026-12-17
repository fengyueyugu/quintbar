import AppKit
import SwiftUI

struct MenuIconSettingsCard: View {
    @State private var styles: [QuintBarMenuSurface: QuintBarMenuIconChoice] = Self.loadAll()

    private static var visibleSurfaces: [QuintBarMenuSurface] {
        QuintBarMenuSurface.allCases.filter { surface in
            surface != .finder || QuintBarCapabilities.isFinderBuilt
        }
    }

    private static func loadAll() -> [QuintBarMenuSurface: QuintBarMenuIconChoice] {
        var dict: [QuintBarMenuSurface: QuintBarMenuIconChoice] = [:]
        for surface in QuintBarMenuSurface.allCases {
            if surface == .finder && QuintBarCapabilities.isFinderBuilt {
                let finderStyle = FinderMenuPreferences.defaultIconStyle
                let mapped: QuintBarMenuIconChoice = finderStyle == .monochrome ? .monochrome : .brandColor
                dict[surface] = mapped
            } else {
                dict[surface] = QuintBarMenuIcons.style(for: surface)
            }
        }
        return dict
    }

    var body: some View {
        SettingsCard(
            title: "菜单图标样式",
            caption: "为 QuintBar 创建的各类菜单选择左侧小图标：可统一或按菜单分别设为「彩色品牌图标」或「语义无色图标」。"
        ) {
            HStack(spacing: 10) {
                Text("一键统一设置").font(.callout.weight(.medium))
                Spacer()
                Button {
                    setAll(.brandColor)
                } label: {
                    HStack(spacing: 5) {
                        Image(nsImage: QuintBarMenuIcons.brandLogoImage(size: 14))
                            .renderingMode(.original)
                        Text("全部彩色 Logo")
                    }
                }
                .controlSize(.small)

                Button {
                    setAll(.monochrome)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "sparkles")
                        Text("全部语义无色")
                    }
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            ForEach(Self.visibleSurfaces) { surface in
                SettingsDivider()
                surfaceRow(surface)
            }
        }
        .onAppear { styles = Self.loadAll() }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("QuintBarFinderIconStyleDidChange"))) { _ in
            styles = Self.loadAll()
        }
    }

    private func surfaceRow(_ surface: QuintBarMenuSurface) -> some View {
        let current = styles[surface] ?? .brandColor
        return HStack(spacing: 12) {
            Group {
                if current == .brandColor {
                    Image(nsImage: QuintBarMenuIcons.brandLogoImage(size: 16))
                        .renderingMode(.original)
                } else {
                    Image(systemName: surface.previewSymbol)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 22, height: 22)

            VStack(alignment: .leading, spacing: 2) {
                Text(surface.title).font(.callout.weight(.medium))
                Text(surface.caption).font(.caption).foregroundStyle(.secondary)
            }

            Spacer(minLength: 10)

            Picker(surface.title, selection: Binding(
                get: { styles[surface] ?? .brandColor },
                set: { next in update(surface, to: next) }
            )) {
                ForEach(QuintBarMenuIconChoice.allCases) { choice in
                    Text(choice.shortTitle).tag(choice)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .controlSize(.small)
            .frame(width: 156)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
    }

    private func update(_ surface: QuintBarMenuSurface, to choice: QuintBarMenuIconChoice) {
        styles[surface] = choice
        QuintBarMenuIcons.setStyle(choice, for: surface)
        if surface == .finder && QuintBarCapabilities.isFinderBuilt {
            let mapped: FinderMenuIconStyle = choice == .monochrome ? .monochrome : .brandColor
            _ = FinderMenuPreferences.saveDefaultIconStyle(mapped, clearOverrides: true)
            NotificationCenter.default.post(name: Notification.Name("QuintBarFinderIconStyleDidChange"), object: nil)
        }
    }

    private func setAll(_ choice: QuintBarMenuIconChoice) {
        for surface in Self.visibleSurfaces {
            update(surface, to: choice)
        }
    }
}
