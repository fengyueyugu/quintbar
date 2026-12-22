import SwiftUI

struct MonitorDetailView: View {
    let metric: MonitorMetric
    let controls: MonitorControls
    @ObservedObject var inspector: MonitorInspector
    @ObservedObject private var monitor = SystemMonitor.shared
    @Environment(\.colorScheme) private var scheme
    private var ink: MenuBarPalette { MenuBarPalette(scheme) }
    private var sample: SystemSample { monitor.sample }
    @State private var position: Double?
    private var timeline: MonitorTimeline {
        switch metric {
        case .network: return .init(times: sample.transfers.map(\.time))
        case .disk: return .init(times: sample.ioHistory.map(\.time))
        default: return .init(times: sample.history.map(\.time))
        }
    }
    private var diskRate: SystemSample.DiskRate? { index.map { sample.ioHistory[$0] } ?? sample.io }
    private var diskDuration: String {
        if timeline.span >= 117 { return "近 2 分钟" }
        if timeline.span > 0 { return "近 \(Int(timeline.span.rounded())) 秒" }
        return sample.storage.devices.isEmpty && sample.memory != nil ? "暂无读数" : "正在采样…"
    }
    private var diskHealth: String {
        switch sample.storage.smart {
        case "Verified": return "正常"
        case "Failing": return "异常"
        default: return "未提供"
        }
    }
    private var index: Int? {
        position.flatMap { timeline.nearest(to: $0) }
    }
    private var cpu: SystemSample.CPU? { index.map { sample.history[$0] } ?? sample.cpu }
    private var network: SystemSample.Traffic? { index.map { sample.transfers[$0] } ?? sample.network }
    private var age: String? {
        let times = timeline.times
        guard let index, let end = times.last else { return nil }
        let seconds = Int((end - times[index]).rounded())
        return seconds == 0 ? "现在" : "约 \(seconds) 秒前"
    }

    private var scrubbing: some View {
        GeometryReader { geometry in
            Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    let fraction = (point.x - 3) / max(1, geometry.size.width - 7)
                    position = Double(min(1, max(0, fraction)))
                case .ended: position = nil
                }
            }
        }
    }
    private var title: String {
        switch metric {
        case .cpu: return MonitorProbe.cpuName
        case .disk: return sample.storage.name
        case .network: return age.map { "网络流量 · " + $0 } ?? "网络流量"
        default: return "内存分配"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: metric.symbol).font(.system(size: 16)).foregroundStyle(ink.accent(metric))
                Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Spacer()
                if metric == .disk {
                    Button { controls.open(MonitorShortcut.disk.defaultURL) } label: {
                        Text("磁盘工具 ↗").font(.caption).foregroundStyle(ink.aqua).padding(5)
                    }
                }
                Button { inspector.close() } label: {
                    Image(systemName: "xmark").frame(width: 28, height: 28)
                }.help("关闭详情  Esc")
            }.padding(.leading, 18).padding(.trailing, 10).frame(height: 46)
            ScrollView {
                VStack(spacing: 12) {
                    summary.frame(height: 134)
                    highlights
                    MonitorRanking(metric: metric, controls: controls, inspector: inspector)
                }.padding(.horizontal, 17).padding(.bottom, 14)
            }
        }
        .monospacedDigit().font(.callout).foregroundStyle(ink.text)
        .buttonStyle(MonitorTapStyle())
        .background(MenuBarBackdrop())
        .overlay { RoundedRectangle(cornerRadius: 19, style: .continuous).strokeBorder(ink.text.opacity(0.20), lineWidth: 0.8).allowsHitTesting(false) }
        .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
    }

    @ViewBuilder private var summary: some View {
        switch metric {
        case .memory:
            let parts = sample.memorySegments(ink)
            HStack(spacing: 18) {
                MonitorRing(segments: parts, total: sample.memory?.total ?? 1,
                            free: sample.memory.map { MonitorFormat.bytes($0.free, memory: true, precision: 2) } ?? "—")
                VStack(spacing: 11) {
                    ForEach(parts, id: \.label) { part in
                        legend(part.label, part.color, MonitorFormat.bytes(part.value, memory: true, precision: 2))
                    }
                    Divider()
                    legend("总计", ink.muted, sample.memory.map { MonitorFormat.bytes($0.total, memory: true) } ?? "—")
                }
            }
        case .cpu:
            VStack(spacing: 7) {
                HStack {
                    Text(SystemSample.percent(cpu?.load)).font(.system(size: 24, weight: .semibold, design: .rounded))
                    Spacer()
                    Text(age ?? "\(ProcessInfo.processInfo.activeProcessorCount) 个逻辑核 · 近 \(Int(timeline.span.rounded())) 秒")
                        .font(.caption).foregroundStyle(ink.muted)
                }
                sample.cpuGraph(ink, cursor: index).overlay { scrubbing }
                HStack(spacing: 14) {
                    legend("用户", ink.blue, SystemSample.percent(cpu?.displayUser))
                    legend("系统", ink.pink, SystemSample.percent(cpu?.displaySystem))
                    legend("空闲", ink.muted, SystemSample.percent(cpu?.displayIdle))
                }
            }
        case .disk:
            VStack(spacing: 6) {
                HStack(spacing: 14) {
                    rate("读取", value: diskRate?.read, color: ink.aqua)
                    rate("写入", value: diskRate?.write, color: ink.purple)
                }
                sample.diskGraph(ink, cursor: index).overlay { scrubbing }
                HStack {
                    Text("启动盘 I/O")
                    Spacer()
                    Text(age ?? diskDuration)
                }.font(.caption).foregroundStyle(ink.muted)
            }
        case .network:
            VStack(spacing: 7) {
                HStack(spacing: 14) {
                    rate("↓ 下载", value: network?.down, color: ink.blue)
                    rate("↑ 上传", value: network?.up, color: ink.aqua)
                }
                sample.trafficGraph(ink, cursor: index).overlay { scrubbing }
            }
        default: EmptyView()
        }
    }

    private func legend(_ label: String, _ color: Color, _ value: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label).foregroundStyle(ink.muted)
            Spacer(minLength: 1)
            Text(value).fontWeight(.medium)
        }.font(.callout).lineLimit(1).minimumScaleFactor(0.75)
    }

    private func rate(_ label: String, value: Double?, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(ink.muted)
            Text(MonitorFormat.speed(value)).font(.system(size: 19, weight: .semibold, design: .rounded)).foregroundStyle(color)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var highlights: some View {
        HStack(spacing: 8) {
            switch metric {
            case .cpu:
                MonitorFact("已运行", MonitorFormat.uptime(MonitorProbe.uptime), "clock", ink.blue)
                MonitorFact("CPU 峰值", MonitorFormat.temperature(sample.cpuTemperature), "thermometer.medium", ink.amber)
            case .memory:
                MonitorFact("内存压力", sample.memoryBreakdown?.pressureLabel ?? "—", "waveform.path.ecg",
                            sample.memoryBreakdown?.pressure == 1 ? ink.aqua : ink.amber)
                MonitorFact("已用交换空间", sample.memoryBreakdown?.swap.map { MonitorFormat.bytes(Double($0), memory: true) } ?? "—",
                            "arrow.left.arrow.right", ink.purple)
            case .disk:
                MonitorFact("SMART", diskHealth, "heart", diskHealth == "异常" ? ink.pink : ink.aqua)
                MonitorFact("已用寿命", sample.storage.wear.map { "\($0)%" } ?? "—", "gauge.medium", ink.purple)
                MonitorFact("温度", MonitorFormat.temperature(sample.storage.temperature), "thermometer.medium", ink.amber)
            case .network:
                MonitorFact("本地接口", sample.address?.name ?? "—", "network", ink.blue)
                Button {
                    if let ip = sample.address?.address {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(ip, forType: .string)
                        controls.feedback("已复制局域网地址。")
                    }
                } label: {
                    MonitorFact("局域网 IP", sample.address?.address ?? "—", "doc.on.doc", ink.aqua)
                }.help("复制局域网 IP").disabled(sample.address == nil)
            default: EmptyView()
            }
        }
    }
}

private struct MonitorFact: View {
    let title, value, icon: String
    let color: Color
    init(_ title: String, _ value: String, _ icon: String, _ color: Color) {
        self.title = title
        self.value = value
        self.icon = icon
        self.color = color
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: icon).foregroundStyle(color)
                Text(title).opacity(0.82)
            }.font(.caption)
            Text(value).font(.system(size: 14, weight: .semibold, design: .rounded))
        }
        .lineLimit(1).minimumScaleFactor(0.74).padding(.horizontal, 11)
        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
        .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 11))
    }
}

private struct MonitorRanking: View {
    let metric: MonitorMetric
    let controls: MonitorControls
    @ObservedObject var inspector: MonitorInspector
    @Environment(\.colorScheme) private var scheme
    @State private var reading: MonitorProcessReader.Reading = .waiting
    @State private var frozen = false
    @AppStorage("monitor.diskTopN") private var diskTopN = 5
    @State private var apps: [pid_t: NSRunningApplication] = [:]
    @State private var helperIcons: [MonitorProcess.Identity: NSImage] = [:]
    private var ink: MenuBarPalette { MenuBarPalette(scheme) }

    private var limit: Int { metric == .disk && diskTopN == 10 ? 10 : 5 }
    private var paired: Bool { metric == .disk || metric == .network }
    private var emptyMessage: String {
        switch metric {
        case .network: return "采样期间没有外部流量"
        case .disk: return "采样期间没有进程读写"
        default: return "暂无活跃进程"
        }
    }
    private var footer: String {
        if frozen { return "排行已暂停" }
        switch metric {
        case .network: return "按上下行合计排序"
        case .disk: return "按读写速率合计排序"
        default: return "移入排行暂停更新"
        }
    }

    var body: some View {
        VStack(spacing: 4) {
            if metric == .disk {
                HStack {
                    Text("磁盘 I/O 排行").font(.headline)
                    Spacer()
                    Picker("排行数量", selection: $diskTopN) {
                        Text("前 5").tag(5)
                        Text("前 10").tag(10)
                    }.labelsHidden().pickerStyle(.segmented).controlSize(.small).frame(width: 107)
                }.frame(height: 26)
                HStack(spacing: 7) {
                    Text("进程 · 全部磁盘").foregroundStyle(ink.muted)
                    Spacer(minLength: 0)
                    Text("读取").foregroundStyle(ink.aqua).frame(width: 68, alignment: .trailing)
                    Text("写入").foregroundStyle(ink.purple).frame(width: 68, alignment: .trailing)
                    Color.clear.frame(width: 23, height: 1)
                }.font(.caption.weight(.medium)).padding(.horizontal, 5).frame(height: 18)
            } else {
                HStack {
                    Text("进程排行").font(.headline)
                    Spacer()
                    Text(metric == .network ? "↓ 下载  /  ↑ 上传" : metric == .memory ? "物理占用" : "单核为 100%")
                        .font(.caption).foregroundStyle(ink.muted)
                }.frame(height: 23)
            }
            Group {
                switch reading {
                case .waiting: notice("正在采集进程数据…", "waveform")
                case .unavailable: notice("系统未提供进程读数", "exclamationmark.circle")
                case .rows(let rows):
                    if rows.isEmpty {
                        notice(emptyMessage, "moon")
                    } else {
                        VStack(spacing: 0) {
                            ForEach(rows.prefix(limit)) { row in
                                process(row, maximum: rows.first?.amount ?? 1)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 165, alignment: .top)
            .contentShape(Rectangle()).background(MonitorHoverZone { frozen = $0 })
            HStack {
                Text(footer)
                    .foregroundStyle(ink.muted)
                Spacer()
                Button { controls.open(MonitorShortcut.activity.defaultURL) } label: {
                    Text("活动监视器 ↗").foregroundStyle(ink.blue).padding(4)
                }
            }.font(.caption)
        }
        .task(id: metric) {
            let sampler = MonitorProcessReader()
            var initial = true
            while !Task.isCancelled && inspector.metric == metric {
                if frozen, case .rows(let current) = reading, !current.isEmpty {
                    do { try await Task.sleep(for: .milliseconds(250)) } catch { break }
                    continue
                }
                let next = await sampler.read(metric)
                guard !Task.isCancelled, inspector.metric == metric else { break }
                let hasEntries: Bool
                if case .rows(let rows) = reading { hasEntries = !rows.isEmpty } else { hasEntries = false }
                if !frozen || !hasEntries {
                    if case .rows(let rows) = next {
                        apps = Dictionary(uniqueKeysWithValues: rows.compactMap { row in
                            NSRunningApplication(processIdentifier: row.id.pid).map { (row.id.pid, $0) }
                        })
                        let current = Set(rows.map(\.id))
                        helperIcons = helperIcons.filter { current.contains($0.key) }
                        for row in rows where apps[row.id.pid]?.icon == nil && helperIcons[row.id] == nil {
                            if let path = SleepBlockerScanner.processPath(for: row.id.pid),
                               let url = SleepBlockerScanner.enclosingAppURL(for: path) {
                                helperIcons[row.id] = NSWorkspace.shared.icon(forFile: url.path)
                            }
                        }
                    }
                    reading = next
                }
                let delay: Duration = initial && metric != .memory ? .milliseconds(850) : .seconds(MonitorSamplingPlan.foregroundSeconds)
                do { try await Task.sleep(for: delay) }
                catch { break }
                initial = false
            }
        }
    }

    private func notice(_ text: String, _ symbol: String) -> some View {
        Label(text, systemImage: symbol).foregroundStyle(ink.muted).frame(height: 160)
    }

    private func process(_ row: MonitorProcess, maximum: Double) -> some View {
        let app = apps[row.id.pid]
        let canQuit = row.id.started > 0 && app?.activationPolicy == .regular && app?.bundleIdentifier != "com.apple.finder" && row.id.pid != getpid()
        return HStack(spacing: 7) {
            if let icon = app?.icon ?? helperIcons[row.id] {
                Image(nsImage: icon).resizable().frame(width: 20, height: 20)
            } else {
                Image(systemName: "gearshape.2").frame(width: 20).foregroundStyle(ink.muted)
            }
            Text(app?.localizedName ?? row.name).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            if paired {
                Text(MonitorFormat.speed(row.inputRate)).foregroundStyle(metric == .disk ? ink.aqua : ink.blue)
                    .frame(width: 68, alignment: .trailing)
                Text(MonitorFormat.speed(row.outputRate)).foregroundStyle(metric == .disk ? ink.purple : ink.aqua)
                    .frame(width: 68, alignment: .trailing)
            } else {
                Text(metric == .cpu ? String(format: "%.1f%%", row.amount) : MonitorFormat.bytes(row.amount, memory: true, precision: 2))
                    .fontWeight(.medium).layoutPriority(1)
            }
            if canQuit {
                Button {
                    inspector.close()
                    controls.quit(row)
                } label: {
                    Image(systemName: "xmark.circle").foregroundStyle(ink.muted).frame(width: 23, height: 23)
                }.help("请求退出 \(row.name)…").accessibilityLabel("请求退出 \(row.name)")
            } else { Color.clear.frame(width: 23, height: 23) }
        }
        .font(.system(size: paired ? 11 : 12)).lineLimit(1).minimumScaleFactor(0.8)
        .padding(.horizontal, 5).frame(height: 33)
        .background(alignment: .leading) {
            GeometryReader { geo in
                RoundedRectangle(cornerRadius: 7).fill(ink.accent(metric).opacity(0.11))
                    .frame(width: geo.size.width * CGFloat(row.amount / max(1, maximum)))
            }.padding(.vertical, 2)
        }
        .help("\(app?.localizedName ?? row.name) · PID \(row.id.pid)")
    }
}
