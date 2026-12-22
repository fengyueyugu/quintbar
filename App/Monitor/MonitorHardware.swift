import Foundation
import IOKit
import SystemConfiguration

/// Small, local, read-only probes. Call off the main actor. No shell or user-supplied paths.
enum MonitorProbe {
    static func read(_ path: String, _ arguments: [String], timeout: Double = 4) -> Data? {
        let task = Process(), output = Pipe()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = arguments
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return nil }
        let limit = DispatchWorkItem { [weak task] in
            if let task, task.isRunning { task.terminate() }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: limit)
        defer { limit.cancel() }
        let bytes = output.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return task.terminationStatus == 0 ? bytes : nil
    }

    static func number<T>(_ name: String, initial: T) -> T? {
        var result = initial
        var len = MemoryLayout<T>.size
        let status = withUnsafeMutableBytes(of: &result) { sysctlbyname(name, $0.baseAddress, &len, nil, 0) }
        return status == 0 && len == MemoryLayout<T>.size ? result : nil
    }

    static let cpuName: String = {
        var name = [CChar](repeating: 0, count: 256)
        var size = name.count
        guard sysctlbyname("machdep.cpu.brand_string", &name, &size, nil, 0) == 0 else { return "处理器" }
        return String(cString: name)
    }()

    static var uptime: TimeInterval {
        guard let boot = number("kern.boottime", initial: timeval()) else { return ProcessInfo.processInfo.systemUptime }
        return max(0, Date().timeIntervalSince1970 - Double(boot.tv_sec))
    }

    static func localAddress() -> (name: String, address: String)? {
        let state = SCDynamicStoreCopyValue(nil, "State:/Network/Global/IPv4" as CFString) as? [String: Any]
        let primary = state?["PrimaryInterface"] as? String
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        var fallback: (String, String)?
        var node = list
        while let current = node {
            let entry = current.pointee
            node = entry.ifa_next
            guard let addr = entry.ifa_addr, addr.pointee.sa_family == AF_INET,
                  entry.ifa_flags & UInt32(IFF_UP) != 0 else { continue }
            let name = String(cString: entry.ifa_name)
            guard name.hasPrefix("en") else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(cString: host)
            guard !ip.hasPrefix("169.254.") else { continue }
            if name == primary { return (name, ip) }
            if fallback == nil { fallback = (name, ip) }
        }
        return fallback
    }
}

struct MonitorDisk {
    var name = "启动磁盘"
    var devices: [String] = []
    var temperature: Double?
    var smart: String?
    var wear: Int?
    var powerHours: Int?

    static func current() -> Self? {
        guard let data = MonitorProbe.read("/usr/sbin/diskutil", ["info", "-plist", "/"]),
              let dictionary = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        return parse(dictionary)
    }

    static func parse(_ fields: [String: Any]) -> Self {
        var value = Self()
        value.name = fields["VolumeName"] as? String ?? value.name
        let stores = fields["APFSPhysicalStores"] as? [[String: Any]]
        let ids = stores?.compactMap { $0["APFSPhysicalStore"] as? String } ?? [fields["ParentWholeDisk"] as? String].compactMap { $0 }
        for id in ids where id.hasPrefix("disk") {
            let number = id.dropFirst(4).prefix(while: { $0.isNumber })
            let device = "disk" + number
            if !number.isEmpty && !value.devices.contains(device) { value.devices.append(device) }
        }
        value.smart = fields["SMARTStatus"] as? String
        if let nvme = fields["SMARTDeviceSpecificKeysMayVaryNotGuaranteed"] as? [String: Any] {
            if let kelvin = (nvme["TEMPERATURE"] as? NSNumber)?.doubleValue, (253...423).contains(kelvin) {
                value.temperature = kelvin - 273.15
            }
            value.wear = nvme["PERCENTAGE_USED"] as? Int
            value.powerHours = nvme["POWER_ON_HOURS_0"] as? Int
        }
        return value
    }

    /// Resolve only backing devices of the startup volume, excluding disk images and other drives.
    func counters() -> (read: UInt64, write: UInt64)? {
        guard !devices.isEmpty else { return nil }
        var read: UInt64 = 0, write: UInt64 = 0
        for name in devices {
            let media = IOServiceGetMatchingService(kIOMainPortDefault, IOBSDNameMatching(kIOMainPortDefault, 0, name))
            guard media != 0 else { return nil }
            defer { IOObjectRelease(media) }
            var driver: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(media, kIOServicePlane, &driver) == KERN_SUCCESS else { return nil }
            defer { IOObjectRelease(driver) }
            guard let stats = IORegistryEntryCreateCFProperty(driver, "Statistics" as CFString, nil, 0)?
                .takeRetainedValue() as? [String: NSNumber], let r = stats["Bytes (Read)"], let w = stats["Bytes (Write)"]
            else { return nil }
            read &+= r.uint64Value
            write &+= w.uint64Value
        }
        return (read, write)
    }
}
