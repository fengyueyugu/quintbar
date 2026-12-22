import Foundation
import Darwin

struct SystemSample {
    struct Capacity {
        let used, total: Double
        var fraction: Double { min(1, max(0, used / total)) }
        var free: Double { max(0, total - used) }
    }
    struct MemoryBreakdown {
        let app, wired, compressed: Double
        let swap: UInt64?
        let pressure: Int32?
        var pressureLabel: String {
            switch pressure {
            case 1: return "正常"
            case 2: return "偏高"
            case 4: return "过高"
            default: return "—"
            }
        }
    }
    struct DiskRate {
        let read, write: Double
    }
    struct CPU {
        let user, system: Double
        var load: Double { user + system }
        // Keep the three displayed components consistent with the rounded headline.
        var displayUser: Double { (user * 100).rounded() / 100 }
        var displaySystem: Double { max(0, ((load * 100).rounded() - (user * 100).rounded()) / 100) }
        var displayIdle: Double { (100 - (load * 100).rounded()) / 100 }
    }
    struct Traffic {
        let down, up: Double
    }
    var cpu: CPU?
    var memory, disk: Capacity?
    var memoryBreakdown: MemoryBreakdown?
    var storage = MonitorDisk()
    var io: DiskRate?
    var ioHistory: [DiskRate] = []
    var address: (name: String, address: String)?
    var transfers: [Traffic] = []
    var network: Traffic?
    var history: [CPU] = []
    var temperature: Double?
    var cpuTemperature: Double?
    var speeds: [Int] = []

    static func percent(_ value: Double?) -> String {
        value.map { "\(Int(($0 * 100).rounded()))%" } ?? "—"
    }
}

actor SystemSampler {
    typealias Counters = [UInt16: (received: UInt64, sent: UInt64)]
    private var previous: (time: Double, ticks: [UInt32]?, interfaces: Counters?)?
    private var history: [SystemSample.CPU] = []
    private var disk: SystemSample.Capacity?
    private var storage = MonitorDisk()
    private var smartTime = -Double.infinity
    private var ioHistory: [SystemSample.DiskRate] = []
    private var lastIO: (read: UInt64, write: UInt64)?
    private var transfers: [SystemSample.Traffic] = []
    private var diskTime = -Double.infinity

    func sample() -> SystemSample {
        if ProcessInfo.processInfo.systemUptime - smartTime >= 60 {
            let refreshed = MonitorDisk.current() ?? MonitorDisk()
            if refreshed.devices != storage.devices { lastIO = nil }
            storage = refreshed
            smartTime = ProcessInfo.processInfo.systemUptime
        }
        let io = storage.counters()
        let time = ProcessInfo.processInfo.systemUptime
        let ticks = Self.ticks(), interfaces = Self.interfaces()
        var result = SystemSample()
        result.storage = storage
        result.address = MonitorProbe.localAddress()
        if let last = previous, time > last.time, time - last.time < 10 {
            if let before = last.ticks, let ticks {
                let delta = zip(ticks, before).map { Double($0 &- $1) }
                let total = delta.reduce(0, +)
                if total > 0 {
                    let cpu = SystemSample.CPU(user: (delta[0] + delta[3]) / total, system: delta[1] / total)
                    history = Array(history.suffix(59)) + [cpu]
                    result.cpu = cpu
                }
            }
            if let old = lastIO, let io, io.read >= old.read, io.write >= old.write {
                result.io = .init(read: Double(io.read - old.read) / (time - last.time),
                                  write: Double(io.write - old.write) / (time - last.time))
            }
            if let old = last.interfaces, let interfaces {
                result.network = Self.traffic(old, interfaces, seconds: time - last.time)
            }
        } else { history.removeAll() }
        if let interval = result.network {
            transfers = Array(transfers.suffix(59)) + [interval]
        } else { transfers.removeAll() }
        result.transfers = transfers
        if let rate = result.io {
            ioHistory = Array(ioHistory.suffix(59)) + [rate]
        } else { ioHistory.removeAll() }
        result.ioHistory = ioHistory
        lastIO = io
        previous = (time, ticks, interfaces)
        result.history = history
        Self.memory(&result)
        if time - diskTime >= 15 {
            diskTime = time
            disk = nil
            if let info = try? URL(fileURLWithPath: "/System/Volumes/Data").resourceValues(
                forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey]),
               let total = info.volumeTotalCapacity, total > 0, let free = info.volumeAvailableCapacity {
                disk = .init(used: Double(total - free), total: Double(total))
            }
        }
        result.disk = disk
        return result
    }

    static func traffic(_ old: Counters, _ current: Counters, seconds: Double) -> SystemSample.Traffic? {
        var down = 0.0, up = 0.0, found = false
        for (index, now) in current {
            guard let last = old[index], now.received >= last.received, now.sent >= last.sent else { continue }
            found = true
            down += Double(now.received - last.received)
            up += Double(now.sent - last.sent)
        }
        return found && seconds > 0 ? .init(down: down / seconds, up: up / seconds) : nil
    }

    // Count physical Ethernet/Wi-Fi interfaces once, excluding loopback and VPN overlays.
    private static func interfaces() -> Counters? {
        var mib = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0].map { Int32($0) }
        var size = 0
        guard sysctl(&mib, 6, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        let data = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 8)
        defer { data.deallocate() }
        guard sysctl(&mib, 6, data, &size, nil, 0) == 0 else { return nil }
        var result: Counters = [:], offset = 0
        while offset + 4 <= size {
            let ptr = data.advanced(by: offset)
            let length = Int(ptr.loadUnaligned(as: UInt16.self))
            guard length >= 4, offset + length <= size else { return nil }
            defer { offset += length }
            guard ptr.load(fromByteOffset: 3, as: UInt8.self) == RTM_IFINFO2,
                  length >= MemoryLayout<if_msghdr2>.size else { continue }
            let msg = ptr.loadUnaligned(as: if_msghdr2.self)
            var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
            guard msg.ifm_flags & IFF_UP != 0, if_indextoname(UInt32(msg.ifm_index), &name) != nil,
                  String(cString: name).hasPrefix("en") else { continue }
            result[msg.ifm_index] = (msg.ifm_data.ifi_ibytes, msg.ifm_data.ifi_obytes)
        }
        return result
    }

    private static func ticks() -> [UInt32]? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / 4)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return nil }
        let t = info.cpu_ticks
        return [t.0, t.1, t.2, t.3]
    }

    private static func memory(_ sample: inout SystemSample) {
        var info = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / 4)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return }
        let size = Double(vm_page_size)
        let app = max(0, Double(info.internal_page_count) - Double(info.purgeable_count)) * size
        let wired = Double(info.wire_count) * size
        let compressed = Double(info.compressor_page_count) * size
        let swap = MonitorProbe.number("vm.swapusage", initial: xsw_usage())
        sample.memoryBreakdown = .init(app: app, wired: wired, compressed: compressed, swap: swap?.xsu_used,
            pressure: MonitorProbe.number("kern.memorystatus_vm_pressure_level", initial: Int32(0)))
        sample.memory = .init(used: app + wired + compressed, total: Double(ProcessInfo.processInfo.physicalMemory))
    }
}
