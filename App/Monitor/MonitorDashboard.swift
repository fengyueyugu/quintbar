import SwiftUI

struct MonitorDashboard: View {
    let sample: SystemSample
    let controls: MonitorControls
    @ObservedObject var inspector: MonitorInspector
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var hovered: MonitorMetric?
    private var ink: MenuBarPalette { MenuBarPalette(scheme) }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                tile(.cpu, height: 218) { cpu }
                VStack(spacing: 10) {
                    tile(.disk, height: 104) { capacity(.disk, sample.disk) }
                    tile(.memory, height: 104) { capacity(.memory, sample.memory) }
                        .overlay(alignment: .bottomTrailing) {
                            Button("释放缓存", action: controls.releaseCache)
                                .font(.caption.weight(.medium)).foregroundStyle(ink.purple)
                                .buttonStyle(.plain).padding(.trailing, 13).padding(.bottom, 14)
                                .help("需要管理员授权，只清理文件缓存")
                        }
                }.frame(maxWidth: .infinity)
            }
            HStack(spacing: 10) {
                tile(.thermal, height: 100) { fans }
                tile(.network, height: 100) { network }
            }
        }
        .foregroundStyle(ink.text)
        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.73)
        .background(MonitorWindowAnchor(inspector: inspector))
        .onDisappear { inspector.close() }
    }

    private func tile<Content: View>(_ metric: MonitorMetric, height: CGFloat, @ViewBuilder _ content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let accent = ink.accent(metric)
        let active = inspector.metric == metric || hovered == metric
        return Button {
            if metric == .thermal {
                inspector.close()
                controls.fansOpen = true
                controls.settings()
            } else { inspector.click(metric, controls: controls) }
        } label: {
            content()
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 13)
                .frame(height: height)
                .background {
                    shape.fill(ink.glass)
                    shape.fill(LinearGradient(colors: [accent.opacity(active ? 0.17 : 0.08), .clear],
                                              startPoint: .topLeading, endPoint: .bottomTrailing))
                }
                .overlay { shape.strokeBorder(active ? accent.opacity(0.85) : ink.text.opacity(0.09), lineWidth: active ? 1.3 : 0.7) }
                .shadow(color: active ? accent.opacity(0.1) : .clear, radius: 7)
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(metric == .thermal && !QuintBarCapabilities.isFansBuilt)
        .accessibilityHint(metric == .thermal ? "打开风扇管理" : inspector.metric == metric ? "点按关闭详情" : "点按查看详情")
        .background {
            MonitorHoverZone { over in
                if over { hovered = metric } else if hovered == metric { hovered = nil }
            }
        }
        .animation(reduce ? nil : .easeOut(duration: 0.14), value: active)
    }

    private func heading(_ metric: MonitorMetric, _ title: String, _ value: String = "") -> some View {
        HStack(spacing: 6) {
            Image(systemName: metric.symbol).foregroundStyle(ink.accent(metric)).font(.system(size: 14, weight: .medium))
            Text(title).font(.system(size: 13, weight: .semibold))
            Spacer(minLength: 2)
            if !value.isEmpty { Text(value).font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(ink.accent(metric)) }
            Image(systemName: inspector.metric == metric ? "xmark" : "chevron.right")
                .font(.system(size: 9, weight: .bold)).foregroundStyle(ink.muted)
        }
    }

    private var cpu: some View {
        VStack(alignment: .leading, spacing: 7) {
            heading(.cpu, "CPU", MonitorFormat.temperature(sample.cpuTemperature))
            HStack(alignment: .lastTextBaseline, spacing: 6) {
                Text(SystemSample.percent(sample.cpu?.load)).font(.system(size: 29, weight: .semibold, design: .rounded))
                Spacer(minLength: 2)
                Text(MonitorProbe.cpuName).font(.callout.weight(.medium)).foregroundStyle(ink.muted)
            }
            ZStack {
                sample.cpuGraph(ink)
                if sample.history.isEmpty { Text("正在采样…").font(.caption).foregroundStyle(ink.muted) }
            }.frame(height: 82)
            HStack(spacing: 3) {
                stat("用户", sample.cpu?.displayUser, ink.blue)
                Spacer(minLength: 2)
                stat("系统", sample.cpu?.displaySystem, ink.pink)
                Spacer(minLength: 2)
                stat("空闲", sample.cpu?.displayIdle, ink.muted)
            }
        }
    }

    private func stat(_ label: String, _ fraction: Double?, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Circle().fill(color).frame(width: 6, height: 6)
                Text(label).font(.caption).foregroundStyle(ink.muted)
            }
            Text(SystemSample.percent(fraction)).font(.system(size: 14, weight: .semibold, design: .rounded))
        }
    }

    private func capacity(_ metric: MonitorMetric, _ value: SystemSample.Capacity?) -> some View {
        let ram = metric == .memory
        let segments = ram ? sample.memorySegments(ink) :
            [MonitorSegment(label: "已用", value: value?.used ?? 0, color: ink.aqua)]
        return VStack(alignment: .leading, spacing: 7) {
            heading(metric, ram ? "内存" : sample.storage.name, ram ? SystemSample.percent(value?.fraction) :
                        MonitorFormat.temperature(sample.storage.temperature))
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value.map { MonitorFormat.bytes($0.free, memory: ram) } ?? "—")
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                Text("可用").font(.caption).foregroundStyle(ink.muted)
                Spacer(minLength: 1)
                Text(value.map { "共 " + MonitorFormat.bytes($0.total, memory: ram) } ?? "—")
                    .font(.caption).foregroundStyle(ink.muted)
            }
            MonitorCapacityBar(segments: segments, total: value?.total ?? 1)
            if ram {
                Text("内存压力  " + (sample.memoryBreakdown?.pressureLabel ?? "—"))
                    .foregroundStyle(ink.muted).font(.caption)
            } else {
                HStack(spacing: 6) {
                    Text("读 " + MonitorFormat.speed(sample.io?.read))
                    Spacer(minLength: 2)
                    Text("写 " + MonitorFormat.speed(sample.io?.write))
                }.font(.caption).foregroundStyle(ink.muted)
            }
        }
    }

    private var fans: some View {
        VStack(spacing: 10) {
            heading(.thermal, "风扇与温度", QuintBarCapabilities.isFansBuilt ? "管理" : "组件不可用")
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("芯片温度").font(.caption).foregroundStyle(ink.muted)
                    Text(sample.temperature == nil ? "暂无读数" : MonitorFormat.temperature(sample.temperature))
                        .font(.system(size: 19, weight: .semibold, design: .rounded)).foregroundStyle(ink.amber)
                        .frame(height: 23)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .help("CPU / GPU 当前可读测点中的最高温度")
                Divider().frame(height: 35)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(sample.speeds.count > 1 ? "风扇转速 · RPM" : "风扇转速")
                        .font(.caption).foregroundStyle(ink.muted)
                    Text(fanSpeeds)
                        .font(.system(size: sample.speeds.count > 1 ? 16 : 19, weight: .semibold, design: .rounded))
                        .frame(height: 23)
                }.frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    private var fanSpeeds: String {
        switch sample.speeds.count {
        case 0: return "暂无转速"
        case 1: return "\(sample.speeds[0]) RPM"
        default: return sample.speeds.map(String.init).joined(separator: " / ")
        }
    }

    private var network: some View {
        VStack(spacing: 5) {
            heading(.network, "网络", sample.address?.address ?? "无局域网地址")
            HStack(spacing: 4) {
                Text("↓ " + MonitorFormat.speed(sample.network?.down)).foregroundStyle(ink.blue)
                Spacer(minLength: 1)
                Text("↑ " + MonitorFormat.speed(sample.network?.up)).foregroundStyle(ink.aqua)
            }.font(.system(size: 14, weight: .semibold, design: .rounded))
            sample.trafficGraph(ink, grid: false).frame(height: 29)
        }
    }
}
