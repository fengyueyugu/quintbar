import AppKit
import Combine

@main struct MonitorCheck {
    // Opt in to a real-time run so the default regression suite stays fast.
    @MainActor static func checkCadence() async {
        let suite = "monitor.cadence." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(MonitorMetric.memory.bit, forKey: "monitor.metrics")
        var streaming = false
        let monitor = SystemMonitor(defaults: defaults, setFanMonitoring: { streaming = $0 })
        defer { monitor.stop() }
        var statusTimes = [TimeInterval]()
        var dashboardTimes = [TimeInterval]()
        let observer = monitor.$sample.sink { sample in
            guard sample.memory != nil else { return }
            let now = ProcessInfo.processInfo.systemUptime
            if sample.memoryBreakdown == nil {
                precondition(!streaming && sample.storage.devices.isEmpty && sample.address == nil)
                precondition(sample.disk == nil && sample.history.isEmpty && sample.transfers.isEmpty)
                statusTimes.append(now)
            } else {
                precondition(streaming)
                dashboardTimes.append(now)
            }
        }
        defer { observer.cancel() }
        monitor.enabled = true
        try? await Task.sleep(for: .seconds(4))
        precondition(statusTimes.isEmpty && dashboardTimes.isEmpty)
        monitor.replaceIcon = true
        try? await Task.sleep(for: .seconds(64), tolerance: .milliseconds(200))
        precondition(statusTimes.count == 3 && dashboardTimes.isEmpty)
        let intervals = zip(statusTimes.dropFirst(), statusTimes).map { $0 - $1 }
        precondition(intervals.allSatisfy { (29...32).contains($0) })
        let opening = ProcessInfo.processInfo.systemUptime
        monitor.setVisible(.menu, true)
        try? await Task.sleep(for: .seconds(4))
        monitor.setVisible(.settings, true)
        monitor.setVisible(.menu, false)
        try? await Task.sleep(for: .seconds(5))
        precondition(streaming && dashboardTimes.count >= 3 && dashboardTimes[0] - opening < 2)
        let last = dashboardTimes.count - 1
        let foreground = dashboardTimes[last] - dashboardTimes[last - 1]
        precondition((2.7...3.6).contains(foreground))
        monitor.setVisible(.settings, false)
        let count = dashboardTimes.count
        try? await Task.sleep(for: .seconds(4))
        precondition(!streaming && dashboardTimes.count == count && statusTimes.count == 3)
        monitor.replaceIcon = false
        precondition(monitor.plan == .stopped)
        print("Real-time status intervals \(intervals), dashboard \(foreground), first sample \(dashboardTimes[0] - opening)s")
    }

    @MainActor static func checkSampling() async {
        let suite = "monitor.demand." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var fans = false
        let monitor = SystemMonitor(defaults: defaults, setFanMonitoring: { fans = $0 })
        monitor.enabled = true
        precondition(monitor.plan == .stopped && !fans)
        monitor.replaceIcon = true
        precondition(monitor.plan == .status(monitor.mask) && monitor.plan.interval == 30 && !fans)
        monitor.toggle(.memory)
        precondition(monitor.plan.includes(.memory) && !monitor.plan.includes(.disk))
        monitor.setVisible(.menu, true)
        precondition(monitor.plan == .dashboard && monitor.plan.interval == 3 && fans)
        monitor.setVisible(.settings, true)
        monitor.setVisible(.menu, false)
        precondition(monitor.plan == .dashboard && fans)
        monitor.setVisible(.settings, false)
        precondition(monitor.plan == .status(monitor.mask) && !fans)
        monitor.replaceIcon = false
        precondition(monitor.plan == .stopped && !fans)
        monitor.setVisible(.menu, true)
        monitor.enabled = false
        precondition(monitor.plan == .stopped && !fans)
        monitor.stop()
        monitor.setVisible(.menu, false)
        monitor.setVisible(.settings, true)
        precondition(monitor.plan == .stopped && !fans)

        let sampler = SystemSampler()
        let memory = await sampler.sample(.status(MonitorMetric.memory.bit))
        precondition(memory.memory != nil && memory.memoryBreakdown == nil)
        precondition(memory.disk == nil && memory.storage.devices.isEmpty && memory.address == nil)
        let disk = await sampler.sample(.status(MonitorMetric.disk.bit))
        precondition(disk.disk != nil && disk.io == nil && disk.storage.devices.isEmpty)
        precondition(disk.memory == nil && disk.network == nil && disk.address == nil)
        let inactive = await sampler.sample(.stopped)
        precondition(inactive.memory == nil && inactive.disk == nil && inactive.storage.devices.isEmpty)
        print("Dashboard 3s, selected status metrics 30s, no consumers stopped, independent surfaces verified")
    }

    @MainActor static func main() async {
        if CommandLine.arguments.contains("--cadence") {
            await checkCadence()
            return
        }
        await checkSampling()
        let suite = "monitor.test." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let monitor = SystemMonitor(defaults: defaults)
        precondition(!monitor.enabled && !monitor.replaceIcon)
        precondition(!monitor.first && !monitor.collapsed)
        var layouts = 0
        monitor.layoutChanged = { layouts += 1 }
        monitor.first = true
        monitor.collapsed = true
        let restored = SystemMonitor(defaults: defaults)
        precondition(restored.first && restored.collapsed && layouts == 2)
        monitor.inline.toggle()
        precondition(layouts == 2)
        for selection in 1...31 {
            defaults.set(selection, forKey: "monitor.metrics")
            let model = SystemMonitor(defaults: defaults)
            precondition(model.metrics.count == selection.nonzeroBitCount)
            if model.metrics.count == 1 {
                model.toggle(model.metrics[0])
                precondition(model.mask == selection)
            }
            for style in [false, true] {
                model.inline = style
                let icon = model.icon()
                precondition(icon.isTemplate && icon.size.width > 0 && icon.size.height <= 22)
            }
        }
        monitor.replaceIcon = true
        precondition(SystemMonitor(defaults: defaults).replaceIcon)
        var fixture = SystemSample()
        fixture.network = .init(down: 633_000, up: 20_000)
        fixture.memory = .init(used: 19.75, total: 24)
        fixture.disk = .init(used: 319, total: 494)
        fixture.cpu = .init(user: 0.22, system: 0.09)
        fixture.temperature = 61.5
        fixture.speeds = [1720, 2134]
        let net = MonitorStatus.Column(.network, sample: fixture)
        precondition(net.top == "20 KB/s" && net.bottom == "633 KB/s")
        precondition(MonitorStatus.Column(.thermal, sample: fixture).bottom == "2134 转")
        precondition(MonitorStatus.Column.speed(999_999) == "1.0 MB/s")
        precondition(MonitorStatus.Column.speed(1_200_000_000) == "1.2 GB/s")
        for style in [false, true] {
            var width: CGFloat = 0
            for count in 1...MonitorMetric.allCases.count {
                let columns = Array(MonitorMetric.allCases.prefix(count))
                let image = MonitorStatus(metrics: columns, sample: fixture, inline: style).image()
                precondition(image.size.width > width)
                width = image.size.width
                let reps = image.representations.compactMap { $0 as? NSBitmapImageRep }
                precondition(reps.map(\.pixelsHigh).sorted() == [22, 44])
                for rep in reps {
                    let h = rep.pixelsHigh, w = rep.pixelsWide
                    for y in [0, h - 1] {
                        precondition((0..<w).allSatisfy { rep.colorAt(x: $0, y: y)!.alphaComponent < 0.1 },
                                     "Status glyph hit the image edge, style \(style), count \(count), y \(y)")
                    }
                }
                var peak = fixture
                peak.cpu = .init(user: 0.88, system: 0.12)
                peak.network = .init(down: 99_900_000, up: 999_000_000)
                peak.temperature = 115
                peak.speeds = [10000]
                let other = MonitorStatus(metrics: columns, sample: peak, inline: style).image()
                precondition(other.size == image.size)
            }
        }
        monitor.toggle(.memory)
        let selection = monitor.mask
        monitor.replaceIcon = true
        monitor.replaceIcon = false
        let retained = SystemMonitor(defaults: defaults)
        precondition(retained.inline == monitor.inline && retained.mask == selection && !retained.replaceIcon)
        precondition(monitor.mask == selection)
        print("Menu-bar layout, 1x/2x glyph bounds, speed units and stable column widths passed")
        let old: SystemSampler.Counters = [1: (10, 10), 2: (20, 20)]
        let result = SystemSampler.traffic(old, [1: (30, 18), 2: (1, 1), 3: (500, 500)], seconds: 2)
        precondition(result?.down == 10 && result?.up == 4)
        precondition(SystemSampler.traffic(old, [:], seconds: 1) == nil)
        let sampler = SystemSampler()
        let first = await sampler.sample()
        precondition(first.network == nil && first.cpu == nil)
        // An immediate second host_statistics read can reuse the previous ticks.
        // Allow a full sample interval before requiring the first CPU delta.
        var next = first
        for _ in 0..<4 {
            try? await Task.sleep(for: .milliseconds(500))
            next = await sampler.sample()
            if next.cpu != nil { break }
        }
        precondition(next.memory != nil, "No memory counters")
        precondition(next.disk != nil, "No boot disk capacity")
        precondition(next.history.count == 1 && next.cpu != nil, "No CPU delta after two seconds")
        precondition((0...1).contains(next.cpu!.load))
        let profile = MonitorDisk.parse([
            "VolumeName": "Test", "SMARTStatus": "Verified",
            "APFSPhysicalStores": [["APFSPhysicalStore": "disk12s2"], ["APFSPhysicalStore": "disk12s3"]],
            "SMARTDeviceSpecificKeysMayVaryNotGuaranteed": ["TEMPERATURE": 324, "PERCENTAGE_USED": 4]
        ])
        precondition(profile.devices == ["disk12"] && profile.wear == 4)
        precondition(abs((profile.temperature ?? 0) - 50.85) < 0.01)
        precondition(MonitorDisk.parse([:]).temperature == nil)
        let csv = ",bytes_in,bytes_out,\nname.with.dots.11,20,40,\nprocess,with,comma.12,15,12,\nbad.0,35,35,\n"
        let counts = MonitorProcessReader.networkRows(Data(csv.utf8)) { .init(pid: $0, started: 33) }!
        let id = MonitorProcess.Identity(pid: 11, started: 33)
        let comma = MonitorProcess.Identity(pid: 12, started: 33)
        precondition(counts.count == 2 && counts[id]?.name == "name.with.dots" && counts[comma]?.name == "process,with,comma")
        let before: MonitorProcessReader.Snapshot = [
            id: .init(name: "name.with.dots", first: 10, second: 10),
            comma: .init(name: "process,with,comma", first: 35, second: 10)
        ]
        let rows = MonitorProcessReader.rank(counts, previous: before, metric: .network, elapsed: 2)
        precondition(rows.count == 1 && rows[0].inputRate == 5 && rows[0].outputRate == 15)
        let replacement: MonitorProcessReader.Snapshot = [.init(pid: 11, started: 34): .init(name: "name.with.dots", first: 0)]
        precondition(MonitorProcessReader.rank(counts, previous: replacement, metric: .cpu, elapsed: 2).isEmpty)
        let cpu = MonitorProcessReader.rank(counts, previous: before, metric: .cpu, elapsed: 5)
        precondition(cpu.count == 1 && cpu.first?.amount == 200)
        let diskRows = MonitorProcessReader.rank(counts, previous: before, metric: .disk, elapsed: 2)
        precondition(diskRows.count == 1 && diskRows[0].id == id && diskRows[0].amount == 20)
        precondition(diskRows[0].inputRate == 5 && diskRows[0].outputRate == 15)
        precondition(MonitorProcessReader.rank(counts, previous: counts, metric: .disk, elapsed: 2).isEmpty)
        precondition(MonitorProcessReader.rank(counts, previous: replacement, metric: .disk, elapsed: 1).isEmpty)
        precondition(MonitorProcessReader.rank(counts, previous: before, metric: .disk, elapsed: 0).isEmpty)
        let oneWay: MonitorProcessReader.Snapshot = [
            id: .init(name: "reader", first: 50, second: 10),
            comma: .init(name: "writer", first: 35, second: 90)
        ]
        let ioPair = MonitorProcessReader.rank(oneWay, previous: before, metric: .disk, elapsed: 2)
        precondition(ioPair.map(\.inputRate) == [0, 20] && ioPair.map(\.outputRate) == [40, 0])
        var oldIO = MonitorProcessReader.Snapshot(), newIO = MonitorProcessReader.Snapshot()
        for pid: pid_t in 1...12 {
            let identity = MonitorProcess.Identity(pid: pid, started: 100)
            oldIO[identity] = .init(name: "process", first: 100, second: 100)
            newIO[identity] = .init(name: "process", first: UInt64(120 - pid), second: UInt64(100 + pid * 3))
        }
        let ordered = MonitorProcessReader.rank(newIO, previous: oldIO, metric: .disk, elapsed: 2)
        precondition(ordered.map(\.id.pid) == Array((3...12).reversed()))
        precondition(ordered.prefix(5).map(\.amount) == [22, 21, 20, 19, 18])
        if let io = next.io {
            precondition(next.ioHistory.last?.read == io.read && next.ioHistory.last?.write == io.write)
        }
        print("Disk I/O rate, idle, reset, PID reuse, mixed read/write order, top 5 and top 10 passed")
        let liveDisk = MonitorProcessReader()
        if case .waiting = await liveDisk.read(.disk) {} else { preconditionFailure("Disk baseline failed") }
        let liveCPU = MonitorProcessReader(), liveNetwork = MonitorProcessReader()
        _ = await liveCPU.read(.cpu)
        _ = await liveNetwork.read(.network)
        try? await Task.sleep(for: .milliseconds(900))
        for (reader, metric) in [(liveCPU, MonitorMetric.cpu), (liveNetwork, .network), (MonitorProcessReader(), .memory), (liveDisk, .disk)] {
            switch await reader.read(metric) {
            case .rows(let result):
                precondition(result.count <= (metric == .disk ? 10 : 5))
                if metric == .cpu || metric == .memory { precondition(!result.isEmpty) }
                if metric == .disk {
                    precondition(result.allSatisfy { $0.amount > 0 && $0.amount == $0.inputRate + $0.outputRate })
                }
                precondition(result.map(\.amount) == result.map(\.amount).sorted(by: >))
                print("\(metric) live ranked processes: \(result.count)")
            case .waiting: preconditionFailure("Second probe still waiting")
            case .unavailable: print("\(metric) not available on this host")
            }
        }
        precondition(next.memoryBreakdown != nil)
        print("Startup disk I/O available: \(next.io != nil), SMART: \(next.storage.smart != nil), temperature: \(next.storage.temperature != nil)")
        print("System monitor preferences, 62 icon variants, counters and live sampling passed")
    }
}
