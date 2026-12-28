import Darwin
import Foundation
import SystemConfiguration

struct CrossScreenBridgeAddress: Equatable, Sendable {
    let interfaceName: String
    let interfaceIndex: UInt32
    let address: String
    let family: Int32
    let scopeID: UInt32

    var displayName: String {
        if family == AF_INET6 { return "\(address)%\(interfaceName)" }
        return address
    }
}

struct CrossScreenSocketPolicy: Equatable, Sendable {
    let requireThunderbolt: Bool
    let allowLoopbackForTesting: Bool

    static let production = CrossScreenSocketPolicy(requireThunderbolt: true, allowLoopbackForTesting: false)
    static let loopbackTest = CrossScreenSocketPolicy(requireThunderbolt: false, allowLoopbackForTesting: true)
}

enum CrossScreenThunderboltInterfaces {
    static func bridgeInterfaceNames() -> Set<String> {
        var names = Set<String>()
        let interfaces = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? []
        for interface in interfaces {
            let bsd = SCNetworkInterfaceGetBSDName(interface) as String? ?? ""
            let display = (SCNetworkInterfaceGetLocalizedDisplayName(interface) as String? ?? "").lowercased()
            if !bsd.isEmpty && (display.contains("thunderbolt bridge") || display.contains("雷雳网桥")) {
                names.insert(bsd)
            }
        }
        if let prefs = SCPreferencesCreate(nil, "QuintBar CrossScreen" as CFString, nil),
           let services = SCNetworkServiceCopyAll(prefs) as? [SCNetworkService] {
            for service in services {
                guard let name = SCNetworkServiceGetName(service) as String?,
                      let networkInterface = SCNetworkServiceGetInterface(service),
                      let bsd = SCNetworkInterfaceGetBSDName(networkInterface) as String?,
                      !bsd.isEmpty else { continue }
                let normalized = name.lowercased()
                if normalized.contains("thunderbolt bridge") || normalized.contains("雷雳网桥") {
                    names.insert(bsd)
                }
            }
        }
        return names
    }

    static func addresses(requireThunderbolt: Bool = true) -> [CrossScreenBridgeAddress] {
        let names = bridgeInterfaceNames()
        var result: [CrossScreenBridgeAddress] = []
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else { return [] }
        defer { freeifaddrs(first) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let item = cursor {
            defer { cursor = item.pointee.ifa_next }
            let name = String(cString: item.pointee.ifa_name)
            if requireThunderbolt && !names.contains(name) { continue }
            guard item.pointee.ifa_flags & UInt32(IFF_UP) != 0,
                  item.pointee.ifa_flags & UInt32(IFF_RUNNING) != 0,
                  let address = item.pointee.ifa_addr else { continue }
            let family = Int32(address.pointee.sa_family)
            guard family == AF_INET || family == AF_INET6 else { continue }
            let index = if_nametoindex(item.pointee.ifa_name)
            if family == AF_INET {
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                var storage = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
                let len = socklen_t(MemoryLayout<sockaddr_in>.size)
                let error = withUnsafePointer(to: &storage) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        getnameinfo($0, len, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
                    }
                }
                guard error == 0 else { continue }
                let rawValue = String(cString: host)
                let value = rawValue.split(separator: "%", maxSplits: 1).first.map(String.init) ?? rawValue
                if requireThunderbolt && !value.hasPrefix("169.254.") { continue }
                result.append(CrossScreenBridgeAddress(interfaceName: name, interfaceIndex: index,
                                                       address: value, family: AF_INET, scopeID: 0))
            } else {
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                var storage = address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee }
                storage.sin6_scope_id = index
                let len = socklen_t(MemoryLayout<sockaddr_in6>.size)
                let error = withUnsafePointer(to: &storage) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        getnameinfo($0, len, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
                    }
                }
                guard error == 0 else { continue }
                let rawValue = String(cString: host)
                let value = rawValue.split(separator: "%", maxSplits: 1).first.map(String.init) ?? rawValue
                if requireThunderbolt && !value.lowercased().hasPrefix("fe80:") { continue }
                result.append(CrossScreenBridgeAddress(interfaceName: name, interfaceIndex: index,
                                                       address: value, family: AF_INET6, scopeID: index))
            }
        }
        return result.sorted {
            if $0.family != $1.family { return $0.family == AF_INET }
            return $0.address < $1.address
        }
    }
}

final class CrossScreenByteChannel {
    private let descriptor: Int32
    private let writeLock = NSLock()
    private var closed = false
    let peer: String

    init(descriptor: Int32, peer: String = "peer") {
        self.descriptor = descriptor
        self.peer = peer
        var one: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(descriptor, IPPROTO_TCP, TCP_NODELAY, &one, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(descriptor, SOL_SOCKET, SO_KEEPALIVE, &one, socklen_t(MemoryLayout<Int32>.size))
        var idle: Int32 = 5
        var interval: Int32 = 2
        var count: Int32 = 3
        setsockopt(descriptor, IPPROTO_TCP, TCP_KEEPALIVE, &idle, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(descriptor, IPPROTO_TCP, TCP_KEEPINTVL, &interval, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(descriptor, IPPROTO_TCP, TCP_KEEPCNT, &count, socklen_t(MemoryLayout<Int32>.size))
    }

    deinit {
        _ = Darwin.close(descriptor)
    }

    var isClosed: Bool {
        writeLock.lock()
        defer { writeLock.unlock() }
        return closed
    }

    func close() {
        writeLock.lock()
        defer { writeLock.unlock() }
        guard !closed else { return }
        closed = true
        _ = Darwin.shutdown(descriptor, SHUT_RDWR)
    }

    func writeFrame(_ data: Data, timeout: TimeInterval = 5) throws {
        guard data.count <= CrossScreenProtocolConstants.maxFrameBytes else {
            throw CrossScreenError.frameTooLarge
        }
        var length = UInt32(data.count).bigEndian
        let header = withUnsafeBytes(of: &length) { Data($0) }
        writeLock.lock()
        defer { writeLock.unlock() }
        guard !closed else { throw CrossScreenError.transportClosed }
        try writeAll(header, timeout: timeout)
        try writeAll(data, timeout: timeout)
    }

    func readFrame(maxBytes: Int = CrossScreenProtocolConstants.maxFrameBytes, deadline: Date? = nil) throws -> Data {
        let header = try readExact(4, deadline: deadline)
        let length = header.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.bigEndian
        guard length > 0 else { throw CrossScreenError.malformedHandshake }
        guard Int(length) <= min(maxBytes, CrossScreenProtocolConstants.maxFrameBytes) else {
            throw CrossScreenError.frameTooLarge
        }
        return try readExact(Int(length), deadline: deadline)
    }

    private func writeAll(_ data: Data, timeout: TimeInterval) throws {
        let end = Date().addingTimeInterval(timeout)
        try data.withUnsafeBytes { raw in
            guard var pointer = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            var remaining = raw.count
            while remaining > 0 {
                try wait(events: Int16(POLLOUT), deadline: end)
                let written = send(descriptor, pointer, remaining, 0)
                if written < 0 {
                    if errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK { continue }
                    throw closed ? CrossScreenError.transportClosed : CrossScreenError.socketFailure(errno)
                }
                if written == 0 { throw CrossScreenError.transportClosed }
                remaining -= written
                pointer = pointer.advanced(by: written)
            }
        }
    }

    private func readExact(_ count: Int, deadline: Date?) throws -> Data {
        var output = Data(count: count)
        var completed = 0
        try output.withUnsafeMutableBytes { raw in
            guard var pointer = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            while completed < count {
                if let deadline { try wait(events: Int16(POLLIN), deadline: deadline) }
                let received = recv(descriptor, pointer, count - completed, 0)
                if received < 0 {
                    if errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK { continue }
                    throw isClosed ? CrossScreenError.transportClosed : CrossScreenError.socketFailure(errno)
                }
                if received == 0 { throw CrossScreenError.transportClosed }
                completed += received
                pointer = pointer.advanced(by: received)
            }
        }
        return output
    }

    private func wait(events: Int16, deadline: Date) throws {
        while true {
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 { throw CrossScreenError.handshakeTimeout }
            var pollFD = pollfd(fd: descriptor, events: events, revents: 0)
            let result = poll(&pollFD, 1, Int32(max(1, min(250, Int(remaining * 1000)))))
            if result > 0 {
                if pollFD.revents & Int16(POLLERR | POLLHUP | POLLNVAL) != 0 { throw CrossScreenError.transportClosed }
                return
            }
            if result < 0 && errno != EINTR { throw CrossScreenError.socketFailure(errno) }
            if isClosed { throw CrossScreenError.transportClosed }
        }
    }

    static func makeSocket(family: Int32, type: Int32 = SOCK_STREAM) throws -> Int32 {
        let fd = socket(family, type, 0)
        guard fd >= 0 else { throw CrossScreenError.socketFailure(errno) }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        return fd
    }

    static func bindSocket(_ fd: Int32, address: String, port: UInt16, family: Int32,
                           interfaceIndex: UInt32?, scopeID: UInt32, anyAddress: Bool = false) throws {
        if let interfaceIndex, interfaceIndex > 0 {
            var index = interfaceIndex
            if family == AF_INET {
                if setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &index, socklen_t(MemoryLayout<UInt32>.size)) != 0 {
                    throw CrossScreenError.socketFailure(errno)
                }
            } else {
                if setsockopt(fd, IPPROTO_IPV6, IPV6_BOUND_IF, &index, socklen_t(MemoryLayout<UInt32>.size)) != 0 {
                    throw CrossScreenError.socketFailure(errno)
                }
            }
        }
        if family == AF_INET {
            var storage = sockaddr_in()
            storage.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            storage.sin_family = sa_family_t(AF_INET)
            storage.sin_port = port.bigEndian
            if anyAddress {
                storage.sin_addr.s_addr = INADDR_ANY
            } else {
                guard inet_pton(AF_INET, address, &storage.sin_addr) == 1 else {
                    throw CrossScreenError.invalidAddress
                }
            }
            let result = withUnsafePointer(to: &storage) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            guard result == 0 else { throw CrossScreenError.socketFailure(errno) }
        } else {
            var storage = sockaddr_in6()
            storage.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            storage.sin6_family = sa_family_t(AF_INET6)
            storage.sin6_port = port.bigEndian
            storage.sin6_scope_id = scopeID
            if anyAddress {
                storage.sin6_addr = in6addr_any
            } else {
                guard inet_pton(AF_INET6, address, &storage.sin6_addr) == 1 else {
                    throw CrossScreenError.invalidAddress
                }
            }
            let result = withUnsafePointer(to: &storage) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size))
                }
            }
            guard result == 0 else { throw CrossScreenError.socketFailure(errno) }
        }
    }

    static func localPort(_ fd: Int32, family: Int32) throws -> UInt16 {
        if family == AF_INET {
            var address = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let result = withUnsafeMutablePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    getsockname(fd, $0, &length)
                }
            }
            guard result == 0 else { throw CrossScreenError.socketFailure(errno) }
            return UInt16(bigEndian: address.sin_port)
        }
        var address = sockaddr_in6()
        var length = socklen_t(MemoryLayout<sockaddr_in6>.size)
        let result = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &length)
            }
        }
        guard result == 0 else { throw CrossScreenError.socketFailure(errno) }
        return UInt16(bigEndian: address.sin6_port)
    }

    static func numericAddress(_ address: UnsafePointer<sockaddr>, length: socklen_t) -> String {
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let status = getnameinfo(address, length, &host, socklen_t(host.count), nil, 0,
                                 NI_NUMERICHOST | NI_NUMERICSERV)
        return status == 0 ? String(cString: host) : "peer"
    }
}

final class CrossScreenTCPConnection: @unchecked Sendable {
    let channel: CrossScreenByteChannel

    init(channel: CrossScreenByteChannel) {
        self.channel = channel
    }

    func close() {
        channel.close()
    }

    static func connect(host rawHost: String, port: UInt16, policy: CrossScreenSocketPolicy,
                        timeout: TimeInterval = 4) throws -> CrossScreenTCPConnection {
        let trimmed = rawHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 128 else { throw CrossScreenError.invalidAddress }
        var host = trimmed
        var explicitScope: String?
        if let percent = host.firstIndex(of: "%") {
            explicitScope = String(host[host.index(after: percent)...])
            host = String(host[..<percent])
        }
        let bridgeAddresses = CrossScreenThunderboltInterfaces.addresses(requireThunderbolt: true)
        let isLoopback = host == "127.0.0.1" || host == "::1" || host == "localhost"
        if policy.requireThunderbolt && isLoopback && !policy.allowLoopbackForTesting {
            throw CrossScreenError.notOnThunderboltBridge("不允许通过回环地址连接")
        }
        let isIPv6 = host.contains(":")
        let family = isIPv6 ? AF_INET6 : AF_INET
        var selectedLocal: CrossScreenBridgeAddress?
        var scopeID: UInt32 = 0
        var interfaceIndex: UInt32?
        if policy.requireThunderbolt {
            if isIPv6 {
                guard host.lowercased().hasPrefix("fe80:") else {
                    throw CrossScreenError.notOnThunderboltBridge("只允许链路本地 IPv6")
                }
                if let explicitScope,
                   let scope = bridgeAddresses.first(where: { $0.interfaceName == explicitScope && $0.family == family }) {
                    selectedLocal = scope
                    scopeID = scope.scopeID
                    interfaceIndex = scope.interfaceIndex
                } else if explicitScope == nil, let first = bridgeAddresses.first(where: { $0.family == AF_INET6 }) {
                    selectedLocal = first
                    scopeID = first.scopeID
                    interfaceIndex = first.interfaceIndex
                } else {
                    throw CrossScreenError.notOnThunderboltBridge("IPv6 作用域必须是雷雳网桥")
                }
            } else {
                var inAddr = in_addr()
                guard inet_pton(AF_INET, host, &inAddr) == 1 else {
                    throw CrossScreenError.invalidAddress
                }
                let octets = withUnsafeBytes(of: inAddr) { Array($0) }
                guard octets.count == 4, octets[0] == 169, octets[1] == 254 else {
                    throw CrossScreenError.notOnThunderboltBridge("只允许雷雳网桥链路本地地址")
                }
                guard let local = bridgeAddresses.first(where: { $0.family == AF_INET }) else {
                    throw CrossScreenError.notOnThunderboltBridge("未找到可用的雷雳网桥")
                }
                selectedLocal = local
                interfaceIndex = local.interfaceIndex
            }
        } else {
            if !policy.allowLoopbackForTesting || !isLoopback {
                throw CrossScreenError.notOnThunderboltBridge("测试策略只允许回环地址")
            }
        }

        let fd = try CrossScreenByteChannel.makeSocket(family: family)
        do {
            if let selectedLocal {
                try CrossScreenByteChannel.bindSocket(fd, address: selectedLocal.address, port: 0,
                                                      family: family, interfaceIndex: interfaceIndex,
                                                      scopeID: scopeID)
            } else {
                try CrossScreenByteChannel.bindSocket(fd, address: host, port: 0,
                                                      family: family, interfaceIndex: interfaceIndex,
                                                      scopeID: scopeID)
            }
            let flags = fcntl(fd, F_GETFL)
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
            let connectResult: Int32
            if family == AF_INET {
                var address = sockaddr_in()
                address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                address.sin_family = sa_family_t(AF_INET)
                address.sin_port = port.bigEndian
                guard inet_pton(AF_INET, host, &address.sin_addr) == 1 else { throw CrossScreenError.invalidAddress }
                connectResult = withUnsafePointer(to: &address) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            } else {
                var address = sockaddr_in6()
                address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
                address.sin6_family = sa_family_t(AF_INET6)
                address.sin6_port = port.bigEndian
                address.sin6_scope_id = scopeID
                guard inet_pton(AF_INET6, host, &address.sin6_addr) == 1 else { throw CrossScreenError.invalidAddress }
                connectResult = withUnsafePointer(to: &address) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size))
                    }
                }
            }
            if connectResult != 0 {
                guard errno == EINPROGRESS else { throw CrossScreenError.socketFailure(errno) }
                let deadline = Date().addingTimeInterval(timeout)
                while true {
                    let remaining = deadline.timeIntervalSinceNow
                    if remaining <= 0 { throw CrossScreenError.handshakeTimeout }
                    var pollFD = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                    let pollResult = poll(&pollFD, 1, Int32(max(1, min(250, Int(remaining * 1000)))))
                    if pollResult > 0 { break }
                    if pollResult < 0 && errno != EINTR { throw CrossScreenError.socketFailure(errno) }
                }
                var socketError: Int32 = 0
                var errorLength = socklen_t(MemoryLayout<Int32>.size)
                guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &socketError, &errorLength) == 0 else {
                    throw CrossScreenError.socketFailure(errno)
                }
                guard socketError == 0 else { throw CrossScreenError.socketFailure(socketError) }
            }
            _ = fcntl(fd, F_SETFL, flags)
            return CrossScreenTCPConnection(channel: CrossScreenByteChannel(descriptor: fd, peer: trimmed))
        } catch {
            _ = Darwin.close(fd)
            throw error
        }
    }
}

final class CrossScreenTCPListener: @unchecked Sendable {
    private let lock = NSLock()
    private var descriptors: [Int32] = []
    private var running = false
    private let queue = DispatchQueue(label: "local.quintbar.crossscreen.listener", qos: .utility)
    private var onConnection: ((CrossScreenTCPConnection) -> Void)?
    var onListenerFailed: (() -> Void)?
    let port: UInt16
    let addresses: [String]

    init(port: UInt16, policy: CrossScreenSocketPolicy) throws {
        var addresses = policy.requireThunderbolt
            ? CrossScreenThunderboltInterfaces.addresses(requireThunderbolt: true)
            : [CrossScreenBridgeAddress(interfaceName: "lo0", interfaceIndex: 0, address: "127.0.0.1", family: AF_INET, scopeID: 0)]
        if !policy.requireThunderbolt && !policy.allowLoopbackForTesting {
            throw CrossScreenError.notOnThunderboltBridge("测试策略未允许回环监听")
        }
        if policy.requireThunderbolt && addresses.isEmpty {
            throw CrossScreenError.notOnThunderboltBridge("未检测到活跃的雷雳网桥（请检查雷雳线连接）")
        }
        if addresses.isEmpty, let loopback = CrossScreenThunderboltInterfaces.addresses(requireThunderbolt: false)
            .first(where: { $0.family == AF_INET }) {
            addresses = [loopback]
        }
        var boundDescriptors: [Int32] = []
        var selectedPort = port
        do {
            for address in addresses {
                let fd = try CrossScreenByteChannel.makeSocket(family: address.family)
                let bindPort = selectedPort
                do {
                    try CrossScreenByteChannel.bindSocket(fd, address: address.address, port: bindPort,
                                                          family: address.family,
                                                          interfaceIndex: policy.requireThunderbolt ? address.interfaceIndex : nil,
                                                          scopeID: address.scopeID)
                    if selectedPort == 0 {
                        selectedPort = try CrossScreenByteChannel.localPort(fd, family: address.family)
                    }
                    guard listen(fd, 4) == 0 else { throw CrossScreenError.socketFailure(errno) }
                    boundDescriptors.append(fd)
                } catch {
                    _ = Darwin.close(fd)
                    throw error
                }
            }
            self.descriptors = boundDescriptors
            self.port = selectedPort
            self.addresses = addresses.map(\.displayName)
        } catch {
            for fd in boundDescriptors { _ = Darwin.close(fd) }
            throw error
        }
    }

    deinit { stop() }

    func start(onConnection: @escaping (CrossScreenTCPConnection) -> Void) {
        lock.lock()
        guard !running else { lock.unlock(); return }
        running = true
        self.onConnection = onConnection
        let fds = descriptors
        lock.unlock()
        queue.async { [weak self] in self?.acceptLoop(fds) }
    }

    private func acceptLoop(_ fds: [Int32]) {
        defer {
            lock.lock()
            if descriptors == fds { descriptors.removeAll() }
            running = false
            lock.unlock()
            for fd in fds { _ = Darwin.close(fd) }
        }
        while true {
            lock.lock()
            let shouldRun = running
            lock.unlock()
            if !shouldRun { return }
            var pollFDs = fds.map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }
            let pollResult = poll(&pollFDs, nfds_t(pollFDs.count), 500)
            if pollResult < 0 {
                if errno == EINTR { continue }
                return
            }
            if pollResult == 0 { continue }
            var failed = false
            for index in pollFDs.indices {
                let revents = pollFDs[index].revents
                if revents & Int16(POLLERR | POLLHUP | POLLNVAL) != 0 {
                    failed = true
                    break
                }
                guard revents & Int16(POLLIN) != 0 else { continue }
                var peer = sockaddr_storage()
                var peerLength = socklen_t(MemoryLayout<sockaddr_storage>.size)
                let accepted = withUnsafeMutablePointer(to: &peer) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        accept(fds[index], $0, &peerLength)
                    }
                }
                guard accepted >= 0 else {
                    if errno == EBADF || errno == EINVAL || errno == ENETDOWN || errno == ENETUNREACH {
                        failed = true
                        break
                    }
                    continue
                }
                let peerName = withUnsafePointer(to: &peer) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        CrossScreenByteChannel.numericAddress($0, length: peerLength)
                    }
                }
                let connection = CrossScreenTCPConnection(channel: CrossScreenByteChannel(descriptor: accepted, peer: peerName))
                lock.lock()
                let callback = running ? onConnection : nil
                lock.unlock()
                if let callback {
                    callback(connection)
                } else {
                    connection.close()
                }
            }
            if failed {
                lock.lock()
                let callback = running ? onListenerFailed : nil
                running = false
                lock.unlock()
                callback?()
                return
            }
        }
    }

    func stop() {
        lock.lock()
        let wasRunning = running
        running = false
        let fds = descriptors
        if !wasRunning { descriptors.removeAll() }
        onConnection = nil
        onListenerFailed = nil
        lock.unlock()
        // Signal the accept loop to wake up; the loop closes its own fds on exit
        // (unless start() was never called) to avoid fd-reuse races.
        for fd in fds {
            _ = shutdown(fd, SHUT_RDWR)
            if !wasRunning { _ = Darwin.close(fd) }
        }
    }
}

/// Zero-configuration peer discovery bound exclusively to Thunderbolt Bridge (`bridge0`)
/// link-local IPv4/IPv6 (or loopback in tests).
final class CrossScreenThunderboltDiscovery: @unchecked Sendable {
    private let lock = NSLock()
    private let sendLock = NSLock()
    private var running = false
    private var descriptors: [Int32] = []
    private var timer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "local.quintbar.crossscreen.discovery", qos: .utility)
    private let policy: CrossScreenSocketPolicy
    let discoveryPort: UInt16

    init(discoveryPort: UInt16 = CrossScreenProtocolConstants.discoveryPort,
         policy: CrossScreenSocketPolicy = .production) {
        self.discoveryPort = discoveryPort
        self.policy = policy
    }

    deinit { stop() }

    /// Runs on the controlled Mac: answers UDP probes immediately and broadcasts
    /// periodic beacons on `bridge0`.
    @discardableResult
    func startResponder(localInfo: @escaping () -> CrossScreenLocalInfo,
                        tcpPort: UInt16) throws -> UInt16 {
        stop()
        var one: Int32 = 1
        var fds: [Int32] = []
        var actualPort = discoveryPort
        do {
            let fd4 = try CrossScreenByteChannel.makeSocket(family: AF_INET, type: SOCK_DGRAM)
            setsockopt(fd4, SOL_SOCKET, SO_REUSEPORT, &one, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(fd4, SOL_SOCKET, SO_BROADCAST, &one, socklen_t(MemoryLayout<Int32>.size))
            try CrossScreenByteChannel.bindSocket(
                fd4, address: policy.requireThunderbolt ? "0.0.0.0" : "127.0.0.1",
                port: actualPort, family: AF_INET, interfaceIndex: nil, scopeID: 0,
                anyAddress: policy.requireThunderbolt)
            if actualPort == 0 {
                actualPort = try CrossScreenByteChannel.localPort(fd4, family: AF_INET)
            }
            fds.append(fd4)

            if policy.requireThunderbolt {
                if let fd6 = try? CrossScreenByteChannel.makeSocket(family: AF_INET6, type: SOCK_DGRAM) {
                    setsockopt(fd6, SOL_SOCKET, SO_REUSEPORT, &one, socklen_t(MemoryLayout<Int32>.size))
                    var ipv6Only: Int32 = 1
                    setsockopt(fd6, IPPROTO_IPV6, IPV6_V6ONLY, &ipv6Only, socklen_t(MemoryLayout<Int32>.size))
                    if (try? CrossScreenByteChannel.bindSocket(
                        fd6, address: "::", port: actualPort, family: AF_INET6,
                        interfaceIndex: nil, scopeID: 0, anyAddress: true)) != nil {
                        for addr in CrossScreenThunderboltInterfaces.addresses(requireThunderbolt: true) where addr.family == AF_INET6 {
                            var mreq = ipv6_mreq()
                            _ = inet_pton(AF_INET6, "ff02::1", &mreq.ipv6mr_multiaddr)
                            mreq.ipv6mr_interface = addr.interfaceIndex
                            setsockopt(fd6, IPPROTO_IPV6, IPV6_JOIN_GROUP, &mreq, socklen_t(MemoryLayout<ipv6_mreq>.size))
                        }
                        fds.append(fd6)
                    } else {
                        _ = Darwin.close(fd6)
                    }
                }
            }
        } catch {
            for fd in fds { _ = Darwin.close(fd) }
            throw error
        }

        let boundPort = actualPort
        lock.lock()
        descriptors = fds
        running = true
        lock.unlock()

        queue.async { [weak self] in
            self?.responderLoop(fds: fds, localInfo: localInfo, tcpPort: tcpPort)
        }
        let pulse = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        pulse.schedule(deadline: .now() + 0.1, repeating: 2.5, leeway: .milliseconds(250))
        pulse.setEventHandler { [weak self] in
            guard let self else { return }
            self.broadcastPacket(magic: CrossScreenProtocolConstants.discoveryBeaconMagic,
                                 info: localInfo(), port: tcpPort, targetPort: boundPort)
        }
        lock.lock()
        timer = pulse
        lock.unlock()
        pulse.resume()
        return boundPort
    }

    /// Runs on the host Mac: listens for beacons/replies and probes `bridge0` immediately.
    func startSeeker(localInfo: @escaping () -> CrossScreenLocalInfo,
                     targetDiscoveryPort: UInt16? = nil,
                     onDiscovered: @escaping (CrossScreenDiscoveredPeer) -> Void) throws {
        stop()
        let remotePort = targetDiscoveryPort ?? discoveryPort
        var one: Int32 = 1
        var fds: [Int32] = []
        do {
            // Ephemeral socket receives direct unicast replies to our active probes.
            let probeFD4 = try CrossScreenByteChannel.makeSocket(family: AF_INET, type: SOCK_DGRAM)
            setsockopt(probeFD4, SOL_SOCKET, SO_BROADCAST, &one, socklen_t(MemoryLayout<Int32>.size))
            try CrossScreenByteChannel.bindSocket(
                probeFD4, address: policy.requireThunderbolt ? "0.0.0.0" : "127.0.0.1",
                port: 0, family: AF_INET, interfaceIndex: nil, scopeID: 0,
                anyAddress: policy.requireThunderbolt)
            fds.append(probeFD4)

            // Passive beacon socket listens on `remotePort` if available.
            if remotePort > 0, let beaconFD4 = try? CrossScreenByteChannel.makeSocket(family: AF_INET, type: SOCK_DGRAM) {
                setsockopt(beaconFD4, SOL_SOCKET, SO_REUSEPORT, &one, socklen_t(MemoryLayout<Int32>.size))
                if (try? CrossScreenByteChannel.bindSocket(
                    beaconFD4, address: policy.requireThunderbolt ? "0.0.0.0" : "127.0.0.1",
                    port: remotePort, family: AF_INET, interfaceIndex: nil, scopeID: 0,
                    anyAddress: policy.requireThunderbolt)) != nil {
                    fds.append(beaconFD4)
                } else {
                    _ = Darwin.close(beaconFD4)
                }
            }

            if policy.requireThunderbolt,
               let probeFD6 = try? CrossScreenByteChannel.makeSocket(family: AF_INET6, type: SOCK_DGRAM) {
                var ipv6Only: Int32 = 1
                setsockopt(probeFD6, IPPROTO_IPV6, IPV6_V6ONLY, &ipv6Only, socklen_t(MemoryLayout<Int32>.size))
                if (try? CrossScreenByteChannel.bindSocket(
                    probeFD6, address: "::", port: 0, family: AF_INET6,
                    interfaceIndex: nil, scopeID: 0, anyAddress: true)) != nil {
                    fds.append(probeFD6)
                } else {
                    _ = Darwin.close(probeFD6)
                }
            }
        } catch {
            for fd in fds { _ = Darwin.close(fd) }
            throw error
        }

        lock.lock()
        descriptors = fds
        running = true
        lock.unlock()

        queue.async { [weak self] in
            self?.seekerLoop(fds: fds, localInfo: localInfo, onDiscovered: onDiscovered)
        }
        let probeTimer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        probeTimer.schedule(deadline: .now(), repeating: 2.0, leeway: .milliseconds(200))
        probeTimer.setEventHandler { [weak self] in
            guard let self else { return }
            self.sendActiveProbes(using: fds, info: localInfo(), targetPort: remotePort)
        }
        lock.lock()
        timer = probeTimer
        lock.unlock()
        probeTimer.resume()
    }

    func probeNow(localInfo: CrossScreenLocalInfo, targetDiscoveryPort: UInt16? = nil) {
        lock.lock()
        let fds = descriptors
        let isRunning = running
        lock.unlock()
        guard isRunning, !fds.isEmpty else { return }
        sendActiveProbes(using: fds, info: localInfo, targetPort: targetDiscoveryPort ?? discoveryPort)
    }

    func stop() {
        lock.lock()
        let oldTimer = timer
        timer = nil
        let wasRunning = running
        running = false
        let fds = descriptors
        if !wasRunning { descriptors.removeAll() }
        lock.unlock()
        oldTimer?.cancel()
        for fd in fds {
            _ = shutdown(fd, SHUT_RDWR)
            if !wasRunning { _ = Darwin.close(fd) }
        }
    }

    private func closeLoopDescriptors(_ fds: [Int32]) {
        sendLock.lock()
        lock.lock()
        if descriptors == fds { descriptors.removeAll() }
        lock.unlock()
        for fd in fds { _ = Darwin.close(fd) }
        sendLock.unlock()
    }

    private func responderLoop(fds: [Int32], localInfo: () -> CrossScreenLocalInfo, tcpPort: UInt16) {
        defer { closeLoopDescriptors(fds) }
        var buffer = [UInt8](repeating: 0, count: 2048)
        while isRunning() {
            var pollFDs = fds.map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }
            let rc = poll(&pollFDs, nfds_t(pollFDs.count), 500)
            if rc <= 0 { continue }
            for i in pollFDs.indices where pollFDs[i].revents & Int16(POLLIN) != 0 {
                var sender = sockaddr_storage()
                var senderLen = socklen_t(MemoryLayout<sockaddr_storage>.size)
                let count = buffer.withUnsafeMutableBytes { raw -> Int in
                    withUnsafeMutablePointer(to: &sender) { ptr in
                        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                            recvfrom(fds[i], raw.baseAddress, raw.count, 0, sa, &senderLen)
                        }
                    }
                }
                guard count > 0, count <= 1024 else { continue }
                guard isAllowedSender(&sender, length: senderLen) != nil else { continue }
                let data = Data(buffer.prefix(count))
                guard let probe = try? JSONDecoder().decode(CrossScreenDiscoveryPacket.self, from: data),
                      probe.magic == CrossScreenProtocolConstants.discoveryProbeMagic,
                      probe.version == CrossScreenProtocolConstants.version else { continue }
                let info = localInfo()
                guard probe.deviceID != info.deviceID else { continue }
                let reply = CrossScreenDiscoveryPacket(
                    magic: CrossScreenProtocolConstants.discoveryBeaconMagic,
                    deviceID: info.deviceID, name: info.name, model: info.model,
                    role: .controlled, port: tcpPort)
                guard let encoded = try? JSONEncoder().encode(reply) else { continue }
                encoded.withUnsafeBytes { raw in
                    _ = withUnsafePointer(to: &sender) { ptr in
                        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                            sendto(fds[i], raw.baseAddress, raw.count, 0, sa, senderLen)
                        }
                    }
                }
            }
        }
    }

    private func seekerLoop(fds: [Int32], localInfo: () -> CrossScreenLocalInfo,
                            onDiscovered: (CrossScreenDiscoveredPeer) -> Void) {
        defer { closeLoopDescriptors(fds) }
        var buffer = [UInt8](repeating: 0, count: 2048)
        while isRunning() {
            var pollFDs = fds.map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }
            let rc = poll(&pollFDs, nfds_t(pollFDs.count), 500)
            if rc <= 0 { continue }
            for i in pollFDs.indices where pollFDs[i].revents & Int16(POLLIN) != 0 {
                var sender = sockaddr_storage()
                var senderLen = socklen_t(MemoryLayout<sockaddr_storage>.size)
                let count = buffer.withUnsafeMutableBytes { raw -> Int in
                    withUnsafeMutablePointer(to: &sender) { ptr in
                        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                            recvfrom(fds[i], raw.baseAddress, raw.count, 0, sa, &senderLen)
                        }
                    }
                }
                guard count > 0, count <= 1024 else { continue }
                guard let peerHost = isAllowedSender(&sender, length: senderLen) else { continue }
                let data = Data(buffer.prefix(count))
                guard let packet = try? JSONDecoder().decode(CrossScreenDiscoveryPacket.self, from: data),
                      packet.magic == CrossScreenProtocolConstants.discoveryBeaconMagic,
                      packet.version == CrossScreenProtocolConstants.version,
                      packet.role == .controlled, packet.port > 0 else { continue }
                let info = localInfo()
                guard packet.deviceID != info.deviceID else { continue }
                onDiscovered(CrossScreenDiscoveredPeer(
                    deviceID: packet.deviceID, name: packet.name, model: packet.model,
                    address: peerHost, port: packet.port, lastSeenAt: Date()))
            }
        }
    }

    private func sendActiveProbes(using fds: [Int32], info: CrossScreenLocalInfo, targetPort: UInt16) {
        guard targetPort > 0 else { return }
        sendLock.lock()
        defer { sendLock.unlock() }
        lock.lock()
        let active = running && descriptors == fds
        lock.unlock()
        guard active else { return }
        let packet = CrossScreenDiscoveryPacket(
            magic: CrossScreenProtocolConstants.discoveryProbeMagic,
            deviceID: info.deviceID, name: info.name, model: info.model,
            role: info.role, port: 0)
        guard let encoded = try? JSONEncoder().encode(packet) else { return }
        if !policy.requireThunderbolt && policy.allowLoopbackForTesting, let fd4 = fds.first {
            var dest = sockaddr_in()
            dest.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            dest.sin_family = sa_family_t(AF_INET)
            dest.sin_port = targetPort.bigEndian
            _ = inet_pton(AF_INET, "127.0.0.1", &dest.sin_addr)
            encoded.withUnsafeBytes { raw in
                _ = withUnsafePointer(to: &dest) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                        sendto(fd4, raw.baseAddress, raw.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
            return
        }
        let bridges = CrossScreenThunderboltInterfaces.addresses(requireThunderbolt: true)
        for addr in bridges {
            if addr.family == AF_INET, let fd4 = fds.first {
                var idx = addr.interfaceIndex
                setsockopt(fd4, IPPROTO_IP, IP_BOUND_IF, &idx, socklen_t(MemoryLayout<UInt32>.size))
                var dest = sockaddr_in()
                dest.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                dest.sin_family = sa_family_t(AF_INET)
                dest.sin_port = targetPort.bigEndian
                _ = inet_pton(AF_INET, "169.254.255.255", &dest.sin_addr)
                encoded.withUnsafeBytes { raw in
                    _ = withUnsafePointer(to: &dest) { ptr in
                        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                            sendto(fd4, raw.baseAddress, raw.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                        }
                    }
                }
                var zero: UInt32 = 0
                setsockopt(fd4, IPPROTO_IP, IP_BOUND_IF, &zero, socklen_t(MemoryLayout<UInt32>.size))
            } else if addr.family == AF_INET6, fds.count > 1 {
                let fd6 = fds[fds.count - 1]
                var idx = addr.interfaceIndex
                setsockopt(fd6, IPPROTO_IPV6, IPV6_MULTICAST_IF, &idx, socklen_t(MemoryLayout<UInt32>.size))
                var dest = sockaddr_in6()
                dest.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
                dest.sin6_family = sa_family_t(AF_INET6)
                dest.sin6_port = targetPort.bigEndian
                dest.sin6_scope_id = addr.scopeID
                _ = inet_pton(AF_INET6, "ff02::1", &dest.sin6_addr)
                encoded.withUnsafeBytes { raw in
                    _ = withUnsafePointer(to: &dest) { ptr in
                        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                            sendto(fd6, raw.baseAddress, raw.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in6>.size))
                        }
                    }
                }
            }
        }
    }

    private func broadcastPacket(magic: String, info: CrossScreenLocalInfo, port: UInt16, targetPort: UInt16) {
        guard targetPort > 0 else { return }
        let packet = CrossScreenDiscoveryPacket(
            magic: magic, deviceID: info.deviceID, name: info.name, model: info.model,
            role: .controlled, port: port)
        guard let encoded = try? JSONEncoder().encode(packet) else { return }
        if !policy.requireThunderbolt && policy.allowLoopbackForTesting {
            let fd = socket(AF_INET, SOCK_DGRAM, 0)
            guard fd >= 0 else { return }
            defer { _ = Darwin.close(fd) }
            var dest = sockaddr_in()
            dest.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            dest.sin_family = sa_family_t(AF_INET)
            dest.sin_port = targetPort.bigEndian
            _ = inet_pton(AF_INET, "127.0.0.1", &dest.sin_addr)
            encoded.withUnsafeBytes { raw in
                _ = withUnsafePointer(to: &dest) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                        sendto(fd, raw.baseAddress, raw.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
            return
        }
        let bridges = CrossScreenThunderboltInterfaces.addresses(requireThunderbolt: true)
        for addr in bridges where addr.family == AF_INET {
            let fd = socket(AF_INET, SOCK_DGRAM, 0)
            guard fd >= 0 else { continue }
            defer { _ = Darwin.close(fd) }
            var one: Int32 = 1
            var idx = addr.interfaceIndex
            setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &one, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &idx, socklen_t(MemoryLayout<UInt32>.size))
            var dest = sockaddr_in()
            dest.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            dest.sin_family = sa_family_t(AF_INET)
            dest.sin_port = targetPort.bigEndian
            _ = inet_pton(AF_INET, "169.254.255.255", &dest.sin_addr)
            encoded.withUnsafeBytes { raw in
                _ = withUnsafePointer(to: &dest) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                        sendto(fd, raw.baseAddress, raw.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
        }
    }

    private func isAllowedSender(_ sender: inout sockaddr_storage, length: socklen_t) -> String? {
        let family = Int32(sender.ss_family)
        if !policy.requireThunderbolt && policy.allowLoopbackForTesting {
            if family == AF_INET { return "127.0.0.1" }
            return nil
        }
        let bridges = CrossScreenThunderboltInterfaces.addresses(requireThunderbolt: true)
        guard !bridges.isEmpty else { return nil }
        if family == AF_INET {
            let sin = withUnsafePointer(to: &sender) {
                $0.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
            }
            var addrCopy = sin.sin_addr
            let octets = withUnsafeBytes(of: &addrCopy) { Array($0) }
            guard octets.count == 4, octets[0] == 169, octets[1] == 254 else { return nil }
            var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &addrCopy, &buf, socklen_t(buf.count)) != nil else { return nil }
            let ip = String(cString: buf)
            // Ignore our own interface address
            if bridges.contains(where: { $0.address == ip }) { return nil }
            return ip
        } else if family == AF_INET6 {
            let sin6 = withUnsafePointer(to: &sender) {
                $0.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee }
            }
            var addrCopy = sin6.sin6_addr
            var buf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
            guard inet_ntop(AF_INET6, &addrCopy, &buf, socklen_t(buf.count)) != nil else { return nil }
            let ip = String(cString: buf)
            guard ip.lowercased().hasPrefix("fe80:") else { return nil }
            guard let bridge = bridges.first(where: { $0.family == AF_INET6 && ($0.scopeID == sin6.sin6_scope_id || sin6.sin6_scope_id == 0) }) else {
                return nil
            }
            if bridges.contains(where: { $0.address.lowercased() == ip.lowercased() }) { return nil }
            return "\(ip)%\(bridge.interfaceName)"
        }
        return nil
    }

    private func isRunning() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return running
    }
}
