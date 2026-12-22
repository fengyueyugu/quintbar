import SwiftUI

struct MonitorLaunchers: View {
    @ObservedObject var controls: MonitorControls
    var editing = false

    var body: some View {
        HStack(spacing: 3) {
            ForEach(MonitorShortcut.allCases) { item in
                Button {
                    if editing { controls.choose(item) } else { controls.open(controls.url(item)) }
                } label: {
                    HStack(spacing: 4) {
                        Image(nsImage: controls.icon(item)).resizable().frame(width: 25, height: 25)
                        Text(controls.title(item)).font(.caption.weight(.medium))
                            .lineLimit(1).truncationMode(.middle).minimumScaleFactor(0.78)
                    }.frame(maxWidth: .infinity).frame(height: 38)
                }
                .buttonStyle(MonitorTapStyle())
                .contextMenu {
                    Button("替换为应用或文件夹…") { controls.choose(item) }
                    Button("恢复为「\(item.rawValue)」") { controls.assign(item, url: nil) }
                        .disabled(controls.custom[item.rawValue] == nil)
                }
                .help((editing ? "替换 " : "打开 ") + controls.title(item) + " · 右键可更换或恢复")
            }
        }
    }
}

struct MonitorToolsView: View {
    @ObservedObject var controls: MonitorControls
    @ObservedObject var power: PowerSleepController
    @ObservedObject var lid: ClamshellLeaseController
    @Environment(\.colorScheme) private var scheme
    private var ink: MenuBarPalette { MenuBarPalette(scheme) }

    private func active(_ item: MonitorAction) -> Bool {
        switch item {
        case .economy: return controls.lowPower
        case .lid: return lid.isActive
        case .awake: return power.keepingDisplayOn
        case .dock: return controls.hiddenDock
        case .saver, .lock: return false
        }
    }

    var body: some View {
        VStack(spacing: 5) {
            MonitorLaunchers(controls: controls)
            Divider().padding(.horizontal, 4)
            HStack(spacing: 3) {
                ForEach(MonitorAction.allCases, id: \.self) { item in
                    let on = active(item)
                    let name = item == .dock && on ? "显示程序坞" : item.rawValue
                    Button { controls.execute(item) } label: {
                        VStack(spacing: 5) {
                            Image(systemName: item.symbol).font(.system(size: 15, weight: .medium))
                                .foregroundStyle(on ? ink.base : ink.text)
                                .frame(width: 38, height: 31)
                                .background(on ? ink.aqua : ink.text.opacity(0.085), in: RoundedRectangle(cornerRadius: 11))
                            Text(name).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.78)
                                .foregroundStyle(on ? ink.aqua : ink.text)
                        }.frame(maxWidth: .infinity).frame(height: 60)
                    }
                    .buttonStyle(MonitorTapStyle()).disabled(controls.busy != nil || (item == .lid && lid.isBusy))
                    .help(item == .lid && !power.powerSnapshot.hasBattery ? "仅支持带电池的 Mac 笔记本" : name)
                    .accessibilityValue(on ? "已开启" : "")
                }
            }
        }.foregroundStyle(ink.text).onAppear { controls.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in controls.refresh() }
    }
}
