import AppKit
import Combine

enum MonitorMetric: Int, CaseIterable {
    case network, cpu, memory, disk, thermal
    var title: String { ["网络", "CPU", "内存", "磁盘", "温度与风扇"][rawValue] }
    var symbol: String { ["network", "cpu", "memorychip", "internaldrive", "fanblades"][rawValue] }
    var bit: Int { 1 << rawValue }
}

@MainActor final class SystemMonitor: ObservableObject {
    static let shared = SystemMonitor()
    @Published private(set) var sample = SystemSample()
    var layoutChanged: (() -> Void)?
    @Published var enabled: Bool {
        didSet {
            defaults.set(enabled, forKey: "monitor.enabled")
            restart()
            layoutChanged?()
        }
    }
    @Published var first: Bool {
        didSet { defaults.set(first, forKey: "monitor.first"); layoutChanged?() }
    }
    @Published var collapsed: Bool {
        didSet { defaults.set(collapsed, forKey: "monitor.collapsed"); layoutChanged?() }
    }
    @Published var replaceIcon: Bool { didSet { defaults.set(replaceIcon, forKey: "monitor.replace"); render() } }
    @Published var inline: Bool { didSet { defaults.set(inline, forKey: "monitor.inline"); render() } }
    @Published private(set) var mask: Int { didSet { defaults.set(mask, forKey: "monitor.metrics"); render() } }
    private let defaults: UserDefaults
    private var task: Task<Void, Never>?
    var updateIcon: ((NSImage?, Bool) -> Void)?
    var metrics: [MonitorMetric] { MonitorMetric.allCases.filter { mask & $0.bit != 0 } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        first = defaults.bool(forKey: "monitor.first")
        collapsed = defaults.bool(forKey: "monitor.collapsed")
        enabled = defaults.bool(forKey: "monitor.enabled")
        replaceIcon = defaults.bool(forKey: "monitor.replace")
        inline = defaults.bool(forKey: "monitor.inline")
        let saved = defaults.integer(forKey: "monitor.metrics") & 31
        mask = saved == 0 ? MonitorMetric.network.bit | MonitorMetric.cpu.bit : saved
    }

    func toggle(_ metric: MonitorMetric) {
        let next = mask ^ metric.bit
        if next != 0 { mask = next }
    }

    func stop() {
        task?.cancel()
        task = nil
        if QuintBarCapabilities.isFansBuilt { FanController.shared.setMonitorActive(false) }
    }

    func restart() {
        stop()
        sample = SystemSample()
        render()
        guard enabled else { return }
        if QuintBarCapabilities.isFansBuilt { FanController.shared.setMonitorActive(true) }
        task = Task { [weak self] in
            let sampler = SystemSampler()
            while !Task.isCancelled {
                var value = await sampler.sample()
                guard !Task.isCancelled, let self else { return }
                if QuintBarCapabilities.isFansBuilt, FanController.shared.readError == nil,
                   let fan = FanController.shared.snapshot {
                    value.cpuTemperature = fan.cpuTemperature.flatMap { FanTemperatureReport.valid($0) ? $0 : nil }
                    value.temperature = fan.temperature.flatMap { FanTemperatureReport.valid($0) ? $0 : nil }
                    value.speeds = fan.fans.map(\.rpm).filter { $0 >= 0 }
                }
                self.sample = value
                self.render()
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
    }

    private var lastStatus: MonitorStatus?
    private var lastImage: NSImage?

    private func render() {
        updateIcon?(enabled && replaceIcon ? icon() : nil, enabled)
    }

    func icon() -> NSImage {
        let status = MonitorStatus(metrics: metrics, sample: sample, inline: inline)
        if lastStatus == status, let lastImage { return lastImage }
        let image = status.image()
        lastStatus = status
        lastImage = image
        return image
    }
}
