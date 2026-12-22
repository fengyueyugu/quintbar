import AppKit
import Combine

enum MonitorMetric: Int, CaseIterable {
    case network, cpu, memory, disk, thermal
    var title: String { ["网络", "CPU", "内存", "磁盘", "温度与风扇"][rawValue] }
    var symbol: String { ["network", "cpu", "memorychip", "internaldrive", "fanblades"][rawValue] }
    var bit: Int { 1 << rawValue }
}

enum MonitorSamplingPlan: Equatable, Sendable {
    case stopped
    case status(Int)
    case dashboard

    static let foregroundSeconds = 3
    static let backgroundSeconds = 30

    var interval: Int? {
        switch self {
        case .stopped: nil
        case .status: Self.backgroundSeconds
        case .dashboard: Self.foregroundSeconds
        }
    }

    func includes(_ metric: MonitorMetric) -> Bool {
        switch self {
        case .stopped: false
        case .status(let mask): mask & metric.bit != 0
        case .dashboard: true
        }
    }
}

@MainActor final class SystemMonitor: ObservableObject {
    enum Surface { case menu, settings }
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
    @Published var replaceIcon: Bool {
        didSet { defaults.set(replaceIcon, forKey: "monitor.replace"); render(); reschedule() }
    }
    @Published var inline: Bool { didSet { defaults.set(inline, forKey: "monitor.inline"); render() } }
    @Published private(set) var mask: Int {
        didSet { defaults.set(mask, forKey: "monitor.metrics"); render(); reschedule() }
    }
    private let defaults: UserDefaults
    private var surfaces = Set<Surface>()
    private var started = false
    private var sampler: SystemSampler?
    private(set) var plan = MonitorSamplingPlan.stopped
    private var task: Task<Void, Never>?
    private let setFanMonitoring: @MainActor (Bool) -> Void
    var updateIcon: ((NSImage?, Bool) -> Void)?
    var metrics: [MonitorMetric] { MonitorMetric.allCases.filter { mask & $0.bit != 0 } }

    init(defaults: UserDefaults = .standard, setFanMonitoring: @escaping @MainActor (Bool) -> Void = { active in
        if QuintBarCapabilities.isFansBuilt { FanController.shared.setMonitorActive(active) }
    }) {
        self.defaults = defaults
        self.setFanMonitoring = setFanMonitoring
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

    func setVisible(_ surface: Surface, _ visible: Bool) {
        if visible { surfaces.insert(surface) } else { surfaces.remove(surface) }
        reschedule()
    }

    func stop() {
        started = false
        task?.cancel()
        task = nil
        sampler = nil
        plan = .stopped
        setFanMonitoring(false)
    }

    func restart() {
        stop()
        sample = SystemSample()
        render()
        started = true
        reschedule()
    }

    private func reschedule() {
        let next: MonitorSamplingPlan
        if !started || !enabled { next = .stopped }
        else if !surfaces.isEmpty { next = .dashboard }
        else { next = replaceIcon ? .status(mask) : .stopped }
        guard next != plan else { return }

        let leavingDashboard = plan == .dashboard
        plan = next
        task?.cancel()
        task = nil
        setFanMonitoring(next == .dashboard)
        guard let seconds = next.interval else {
            sampler = nil
            sample = SystemSample()
            lastImage = nil
            lastStatus = nil
            return
        }
        let sampler = self.sampler ?? SystemSampler()
        self.sampler = sampler
        task = Task(priority: next == .dashboard ? .userInitiated : .utility) { [weak self] in
            let clock = ContinuousClock()
            let interval = Duration.seconds(seconds)
            let tolerance = Duration.milliseconds(next == .dashboard ? 75 : 400)
            // Schedule relative to the previous deadline, not the end of a read.
            // Closing already leaves a current reading in the status item.
            var deadline = leavingDashboard ? clock.now + interval : clock.now
            var first = true
            while !Task.isCancelled {
                if deadline > clock.now {
                    do { try await clock.sleep(until: deadline, tolerance: tolerance) } catch { return }
                }
                var value = await sampler.sample(next)
                guard !Task.isCancelled, let self else { return }
                if QuintBarCapabilities.isFansBuilt, next.includes(.thermal), FanController.shared.readError == nil,
                   let fan = FanController.shared.snapshot {
                    value.apply(fan)
                }
                self.sample = value
                self.render()
                // Rates need a pair of counters. Prime once on launch/open, not on every tick.
                let prime = first && !leavingDashboard && ((next.includes(.cpu) && value.cpu == nil) ||
                    (next.includes(.network) && value.network == nil) ||
                    (next == .dashboard && value.io == nil && !value.storage.devices.isEmpty))
                first = false
                deadline += prime ? .milliseconds(650) : interval
                // Never replay missed ticks in a burst after sleep or a stalled probe.
                if deadline <= clock.now { deadline = clock.now + interval }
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
