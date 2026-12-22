import Foundation
import Darwin

struct MonitorProcess: Identifiable, Equatable {
    struct Identity: Hashable {
        let pid: pid_t
        let started: UInt64
    }
    let id: Identity
    let name: String
    let amount: Double
    var inputRate = 0.0
    var outputRate = 0.0
}

/// Each open inspector owns a sampler. Absolute Mach ticks cancel in the CPU ratio,
/// so 100% corresponds to one logical core on both Intel and Apple silicon.
actor MonitorProcessReader {
    struct Counter {
        let name: String
        let first: UInt64
        var second: UInt64 = 0
    }
    typealias Snapshot = [MonitorProcess.Identity: Counter]
    private var last: (metric: MonitorMetric, time: UInt64, snapshot: Snapshot)?

    static func identity(_ pid: pid_t) -> MonitorProcess.Identity? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return .init(pid: pid, started: info.pbi_start_tvsec &* 1_000_000 &+ info.pbi_start_tvusec)
    }

    private static func processes(_ metric: MonitorMetric) -> Snapshot? {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return nil }
        var pids = [pid_t](repeating: 0, count: Int(count) + 128)
        let bytes = Int32(pids.count * MemoryLayout<pid_t>.stride)
        let size = proc_listallpids(&pids, bytes)
        guard size > 0 else { return nil }
        var result = Snapshot()
        for pid in pids.prefix(Int(size)) where pid > 0 {
            if Task.isCancelled { return nil }
            var bsd = proc_bsdinfo()
            let input: UInt64
            var output: UInt64 = 0
            if metric == .cpu {
                var info = proc_taskallinfo()
                let len = Int32(MemoryLayout.size(ofValue: info))
                guard proc_pidinfo(pid, PROC_PIDTASKALLINFO, 0, &info, len) == len else { continue }
                bsd = info.pbsd
                input = info.ptinfo.pti_total_user &+ info.ptinfo.pti_total_system
            } else {
                // Disk and memory need identity, not per-task CPU statistics.
                let len = Int32(MemoryLayout.size(ofValue: bsd))
                guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, len) == len else { continue }
                var usage = rusage_info_v2()
                let status = withUnsafeMutablePointer(to: &usage) {
                    $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
                }
                guard status == 0 else { continue }
                if metric == .disk {
                    // Cumulative bytes attributed to the process across all devices.
                    input = usage.ri_diskio_bytesread
                    output = usage.ri_diskio_byteswritten
                } else {
                    input = usage.ri_phys_footprint
                }
            }
            let id = MonitorProcess.Identity(pid: pid, started: bsd.pbi_start_tvsec &* 1_000_000 &+ bsd.pbi_start_tvusec)
            let name = withUnsafeBytes(of: bsd.pbi_name) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
            result[id] = .init(name: name.isEmpty ? "PID \(pid)" : name, first: input, second: output)
        }
        return result.isEmpty ? nil : result
    }

    /// -P excludes connection endpoints. Only per-process byte counters leave nettop.
    static func networkRows(_ data: Data, identify: (pid_t) -> MonitorProcess.Identity? = identity) -> Snapshot? {
        let lines = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
        guard let header = lines.first, header.contains("bytes_in,bytes_out") else { return nil }
        var result = Snapshot()
        for row in lines.dropFirst() {
            let fields = row.split(separator: ",", omittingEmptySubsequences: false)
            let end = fields.last == "" ? fields.count - 1 : fields.count
            guard end >= 3, let down = UInt64(fields[end - 2]), let up = UInt64(fields[end - 1]) else { continue }
            let label = fields.prefix(end - 2).joined(separator: ",")
            guard let dot = label.lastIndex(of: "."), let pid = pid_t(label[label.index(after: dot)...]), pid > 0 else { continue }
            let name = String(label[..<dot])
            let id = identify(pid) ?? .init(pid: pid, started: 0)
            result[id] = .init(name: name, first: down, second: up)
        }
        return result
    }

    static func rank(_ current: Snapshot, previous: Snapshot, metric: MonitorMetric,
                     elapsed: Double) -> [MonitorProcess] {
        guard elapsed.isFinite, elapsed > 0 else { return [] }
        var rows = [MonitorProcess]()
        for (id, counter) in current {
            if metric == .memory {
                rows.append(.init(id: id, name: counter.name, amount: Double(counter.first)))
                continue
            }
            guard let old = previous[id], counter.first >= old.first, counter.second >= old.second,
                  id.started > 0 || old.name == counter.name else { continue }
            let a = Double(counter.first - old.first) / elapsed
            let b = Double(counter.second - old.second) / elapsed
            if metric == .cpu, a >= 0.0005 {
                rows.append(.init(id: id, name: counter.name, amount: a * 100))
            } else if metric == .network || metric == .disk, a + b > 0 {
                rows.append(.init(id: id, name: counter.name, amount: a + b, inputRate: a, outputRate: b))
            }
        }
        rows.sort { $0.amount == $1.amount ? $0.id.pid < $1.id.pid : $0.amount > $1.amount }
        return Array(rows.prefix(metric == .disk ? 10 : 5))
    }

    enum Reading {
        case waiting, unavailable, rows([MonitorProcess])
    }

    func read(_ metric: MonitorMetric) -> Reading {
        let counters: Snapshot?
        switch metric {
        case .network:
            counters = MonitorProbe.read("/usr/bin/nettop", ["-n", "-P", "-t", "external", "-x", "-L", "1",
                                                            "-J", "bytes_in,bytes_out"]).flatMap { Self.networkRows($0) }
        case .cpu, .memory, .disk: counters = Self.processes(metric)
        default: return .unavailable
        }
        guard let counters else { last = nil; return .unavailable }
        let now = mach_absolute_time()
        if metric == .memory {
            last = nil
            return .rows(Self.rank(counters, previous: [:], metric: metric, elapsed: 1))
        }
        defer { last = (metric, now, counters) }
        guard let last, last.metric == metric, now > last.time else { return .waiting }
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        let ticks = Double(now - last.time)
        let seconds = ticks * Double(timebase.numer) / Double(timebase.denom) / 1e9
        guard seconds < 10 else { return .waiting }
        return .rows(Self.rank(counters, previous: last.snapshot, metric: metric, elapsed: metric == .cpu ? ticks : seconds))
    }
}
