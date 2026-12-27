import SwiftUI

struct MonitorSettingsView: View {
    @ObservedObject var controls: MonitorControls
    @ObservedObject var menuBar: MenuBarPreferences
    @StateObject private var inspector = MonitorInspector()
    @ObservedObject private var monitor = SystemMonitor.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            SettingsCard {
                VStack(alignment: .leading, spacing: 13) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("启用系统监控").font(.headline)
                            Text("查看时每 3 秒刷新。收起后只更新顶部指标，每 30 秒一次。")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("启用系统监控", isOn: $monitor.enabled).labelsHidden().toggleStyle(.switch)
                    }
                    if monitor.enabled {
                        Divider()
                        MonitorStatusPreferences(monitor: monitor, chevrons: menuBar.showChevrons)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(15)
            }
            if monitor.enabled {
                SettingsCard {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("下拉面板").font(.headline)
                            Spacer()
                            Picker("下拉面板顺序", selection: $monitor.first) {
                                Text("应用在上").tag(false)
                                Text("监控在上").tag(true)
                            }.labelsHidden().pickerStyle(.segmented).frame(width: 190)
                        }
                        Toggle("折叠监控卡片，只保留一行摘要", isOn: $monitor.collapsed)
                        Divider()
                        HStack {
                            Text("快捷入口").font(.headline)
                            Spacer()
                            Text("点按替换应用或文件夹，右键恢复默认").font(.caption).foregroundStyle(.secondary)
                        }
                        MonitorLaunchers(controls: controls, editing: true)
                    }.padding(15)
                }
                HStack {
                    Text("实时概览").font(.headline)
                    Spacer()
                    Text("点按卡片查看详情，再点或按 Esc 关闭").font(.caption).foregroundStyle(.secondary)
                }
                MonitorDashboard(sample: monitor.sample, controls: controls, inspector: inspector)
            }
            if QuintBarCapabilities.isFansBuilt {
                Divider()
                DisclosureGroup("风扇管理", isExpanded: $controls.fansOpen) {
                    FanControlView().padding(.top, 12)
                }.font(.headline)
            } else {
                Text("此构建未包含温度和风扇组件。").foregroundStyle(.secondary)
            }
        }
    }
}

struct MonitorStatusPreferences: View {
    @ObservedObject var monitor: SystemMonitor
    let chevrons: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("顶部菜单栏").font(.headline)
                Spacer()
                Picker("顶部菜单栏显示", selection: $monitor.replaceIcon) {
                    Text("QuintBar 图标").tag(false)
                    Text("实时指标").tag(true)
                }
                .labelsHidden().pickerStyle(.segmented).frame(width: 222)
            }
            if monitor.replaceIcon {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 17) { choices }.fixedSize()
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 106), alignment: .leading)], spacing: 10) { choices }
                }.toggleStyle(.checkbox)
                HStack {
                    Text("指标排版").font(.callout)
                    Spacer()
                    Picker("指标排版", selection: $monitor.inline) {
                        Text("紧凑双行").tag(false)
                        Text("图标单行").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 190)
                }
            }
            preview
            if monitor.replaceIcon {
                Text("可多选，至少保留一项。↑ 上传，↓ 下载。指标越多，占用的菜单栏空间越宽。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("保留原图标，点按即可查看全部监控数据。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var choices: some View {
        ForEach(MonitorMetric.allCases, id: \.self) { metric in
            let selected = monitor.metrics.contains(metric)
            Toggle(metric == .network ? "实时网速" : metric.title, isOn: Binding(
                get: { monitor.metrics.contains(metric) },
                set: { on in if on != monitor.metrics.contains(metric) { monitor.toggle(metric) } }
            ))
            .disabled(selected && monitor.metrics.count == 1)
            .help(selected && monitor.metrics.count == 1 ? "先勾选其他指标，或切换为 QuintBar 图标" : metric.title)
        }
    }

    private var preview: some View {
        let icon = monitor.replaceIcon ? monitor.icon() : QuintBarStatusItem.icon(chevrons: chevrons)
        let artwork = Image(nsImage: icon).renderingMode(.template).resizable().scaledToFit()
            .frame(maxWidth: icon.size.width, maxHeight: icon.size.height).foregroundStyle(.white)
            .accessibilityLabel(icon.accessibilityDescription ?? "QuintBar")
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                Text("预览").font(.caption.weight(.medium)).foregroundStyle(.white.opacity(0.8))
                Spacer(minLength: 0)
                artwork.frame(width: icon.size.width)
                Spacer(minLength: 0)
                Text("\(Int(icon.size.width)) pt").font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.8))
                    .help("图标内容宽度，不含系统边距")
            }
            artwork.frame(maxWidth: .infinity)
        }
        .lineLimit(1)
        .frame(height: 43)
        .padding(.horizontal, 12)
        .background(LinearGradient(colors: [Color(red: 0.12, green: 0.21, blue: 0.33), Color(red: 0.085, green: 0.11, blue: 0.18)],
                                   startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 11))
    }
}

struct MonitorSectionHeader: View {
    @ObservedObject private var monitor = SystemMonitor.shared
    let collapsed: Bool
    let inspector: MonitorInspector
    @Environment(\.colorScheme) private var scheme
    private var ink: MenuBarPalette { MenuBarPalette(scheme) }

    var body: some View {
        Button {
            inspector.close()
            monitor.collapsed.toggle()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                    .font(.caption.bold()).frame(width: 12).foregroundStyle(ink.blue)
                Text("系统监控").font(.headline).fixedSize()
                if collapsed {
                    let sample = monitor.sample
                    let speed = MonitorStatus.Column(.network, sample: sample)
                    let thermal = MonitorStatus.Column(.thermal, sample: sample)
                    Text(["CPU " + SystemSample.percent(sample.cpu?.load),
                          "内存 " + SystemSample.percent(sample.memory?.fraction),
                          "磁盘 " + SystemSample.percent(sample.disk?.fraction),
                          speed.summary, thermal.top].joined(separator: "  "))
                        .font(.caption).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
                        .foregroundStyle(ink.muted)
                }
                Spacer(minLength: 0)
                if !collapsed {
                    Circle().fill(ink.aqua).frame(width: 6, height: 6)
                    Text("运行 " + MonitorFormat.uptime(MonitorProbe.uptime))
                        .font(.caption).monospacedDigit().lineLimit(1).foregroundStyle(ink.muted)
                }
            }.frame(height: 42).contentShape(Rectangle())
        }.buttonStyle(.plain).help(collapsed ? "展开系统监控" : "折叠系统监控")
    }
}

struct MonitorSectionView: View {
    @ObservedObject private var monitor = SystemMonitor.shared
    let controls: MonitorControls
    let inspector: MonitorInspector
    var extraFooter: AnyView? = nil

    var body: some View {
        VStack(spacing: 0) {
            MonitorDashboard(sample: monitor.sample, controls: controls, inspector: inspector)
            MonitorToolsView(controls: controls, power: controls.power, lid: controls.power.clamshell)
                .frame(height: 110).padding(.top, 6).padding(.bottom, extraFooter == nil ? 10 : 6)
            if let extraFooter {
                extraFooter
                    .padding(.bottom, 10)
            }
        }.padding(.horizontal, 14)
    }
}
