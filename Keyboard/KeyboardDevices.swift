import CryptoKit
import Foundation
import IOKit

struct KeyboardDevice: Identifiable, Equatable {
    let id: String
    let name: String
    let detail: String
    let isBuiltIn: Bool
    let isVirtual: Bool
    let senders: Set<UInt64>

    var scope: KeyboardScope { KeyboardScope(deviceID: id) }
    var displayName: String { isVirtual ? "虚拟键盘 · " + name : name }

    init?(properties: [String: Any], senders: Set<UInt64>) {
        // Some composite devices only advertise a keyboard in DeviceUsagePairs.
        let keyboard = (properties["PrimaryUsagePage"] as? Int == 1 && properties["PrimaryUsage"] as? Int == 6)
            || (properties["DeviceUsagePairs"] as? [[String: Int]] ?? []).contains {
                $0["DeviceUsagePage"] == 1 && $0["DeviceUsage"] == 6
            }
        guard keyboard, !senders.isEmpty else { return nil }
        let vendor = properties["VendorID"] as? Int ?? 0
        let product = properties["ProductID"] as? Int ?? 0
        let builtIn = properties["Built-In"] as? Bool == true
        isBuiltIn = builtIn
        let transport = properties["Transport"] as? String ?? ""
        let label = (properties["Product"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let location = (properties["LocationID"] as? NSNumber)?.uint32Value ?? 0
        let serial = (properties["SerialNumber"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        isVirtual = properties["VirtualHIDevice"] as? Bool == true || transport.lowercased() == "virtual"
            || label.localizedCaseInsensitiveContains("virtualhid") || label.localizedCaseInsensitiveContains("virtual keyboard")
        let kind = builtIn ? "内建" : (isVirtual ? "虚拟" : (transport.isEmpty ? "外接" : transport))
        name = label.isEmpty ? "\(kind) 键盘" : String(label.prefix(80))
        let model = "VID \(vendor) · PID \(product)"
        detail = label.isEmpty ? model : "\(kind) · \(model)"
        // No raw serials in the UI, preferences, or diagnostic messages. With
        // no serial a USB port distinguishes otherwise identical keyboards.
        let identifier = serial.isEmpty || serial == "0" ? "port-\(location)" : "serial-\(serial)"
        let fingerprint = "\(kind)|\(vendor)|\(product)|\(identifier)"
        id = Data(SHA256.hash(data: Data(fingerprint.utf8))).base64EncodedString()
        self.senders = senders
    }

    private init(device: KeyboardDevice, name: String, senders: Set<UInt64>) {
        self.id = device.id
        self.name = name
        detail = device.detail
        isBuiltIn = device.isBuiltIn
        isVirtual = device.isVirtual
        self.senders = senders
    }

    static func grouped(_ devices: [Self]) -> [Self] {
        let groups = Dictionary(grouping: devices, by: \.id)
        let unique = groups.values.compactMap { items -> Self? in
            guard let first = items.first else { return nil }
            return Self(device: first, name: first.name, senders: Set(items.flatMap(\.senders)))
        }.sorted {
            if $0.isVirtual != $1.isVirtual { return !$0.isVirtual }
            return ($0.name, $0.id) < ($1.name, $1.id)
        }
        var counts: [String: Int] = [:]
        return unique.map { item in
            guard unique.contains(where: { $0.name == item.name && $0.id != item.id }) else { return item }
            counts[item.name, default: 0] += 1
            return Self(device: item, name: "\(item.name) (\(counts[item.name]!))", senders: item.senders)
        }
    }
}

/// Observe services only. No IOHIDDeviceOpen, input callbacks, or exclusive
/// access, even when another keyboard utility is running.
@MainActor final class KeyboardDevices {
    private var port: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []
    var onChange: (([KeyboardDevice]) -> Void)?

    static func connected() -> [KeyboardDevice] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOHIDEventService"), &iterator)
                == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var devices: [KeyboardDevice] = []
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            var result: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(entry, &result, nil, 0) == KERN_SUCCESS,
                  let properties = result?.takeRetainedValue() as? [String: Any],
                  let device = KeyboardDevice(properties: properties, senders: senderIDs(entry)) else { continue }
            devices.append(device)
        }
        return KeyboardDevice.grouped(devices)
    }

    // Depending on the driver the event sender is the service, its HID
    // interface or the backing IOHIDDevice. Never include the parent USB hub.
    private static func senderIDs(_ entry: io_registry_entry_t) -> Set<UInt64> {
        var ids: Set<UInt64> = []
        var current = entry
        while current != 0 {
            var id: UInt64 = 0
            if IORegistryEntryGetRegistryEntryID(current, &id) == KERN_SUCCESS { ids.insert(id) }
            var parent: io_registry_entry_t = 0
            if current == entry || IOObjectConformsTo(current, "IOHIDInterface") != 0 {
                IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent)
                if parent != 0 && IOObjectConformsTo(parent, "IOHIDInterface") == 0 &&
                    IOObjectConformsTo(parent, "IOHIDDevice") == 0 {
                    IOObjectRelease(parent)
                    parent = 0
                }
            }
            if current != entry { IOObjectRelease(current) }
            current = parent
        }
        return ids
    }

    func start() {
        guard port == nil else { return }
        defer { onChange?(Self.connected()) }
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        self.port = port
        IONotificationPortSetDispatchQueue(port, .main)
        let callback: IOServiceMatchingCallback = { raw, iterator in
            while case let entry = IOIteratorNext(iterator), entry != 0 { IOObjectRelease(entry) }
            guard let raw else { return }
            MainActor.assumeIsolated {
                let devices = Unmanaged<KeyboardDevices>.fromOpaque(raw).takeUnretainedValue()
                devices.onChange?(KeyboardDevices.connected())
            }
        }
        for type in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var iterator: io_iterator_t = 0
            guard IOServiceAddMatchingNotification(port, type, IOServiceMatching("IOHIDEventService"),
                    callback, Unmanaged.passUnretained(self).toOpaque(), &iterator) == KERN_SUCCESS else { continue }
            iterators.append(iterator)
            while case let entry = IOIteratorNext(iterator), entry != 0 { IOObjectRelease(entry) }
        }
    }

    func stop() {
        if let port { IONotificationPortDestroy(port) }
        port = nil
        for iterator in iterators { IOObjectRelease(iterator) }
        iterators.removeAll()
    }
}
