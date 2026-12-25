import CryptoKit
import Darwin
import Foundation

struct CrossScreenIdentityRecord: Codable, Equatable, Sendable {
    var version = 2
    var deviceID: String
}

struct CrossScreenIdentity: Equatable, Sendable {
    let deviceID: String

    init(deviceID: String = UUID().uuidString.lowercased()) {
        self.deviceID = deviceID
    }
}

protocol CrossScreenSecretBackend: AnyObject {
    func load(account: String) throws -> Data?
    func save(_ data: Data, account: String) throws
    func delete(account: String) throws
}

final class CrossScreenMemorySecretBackend: CrossScreenSecretBackend {
    private let lock = NSLock()
    private var values: [String: Data] = [:]
    var failWrites = false

    func load(account: String) throws -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return values[account]
    }

    func save(_ data: Data, account: String) throws {
        lock.lock()
        defer { lock.unlock() }
        if failWrites { throw CrossScreenError.storageFailed("测试写入失败") }
        values[account] = data
    }

    func delete(account: String) throws {
        lock.lock()
        defer { lock.unlock() }
        values.removeValue(forKey: account)
    }
}

/// Stores local device identity under `~/Library/Application Support/QuintBar/CrossScreen`
/// with `0700`/`0600` permissions (same model as `KeyboardFileStorage`), avoiding
/// legacy Keychain CDHash prompts on every local self-signed reinstall/upgrade.
final class CrossScreenFileSecretBackend: CrossScreenSecretBackend {
    private let directory: URL
    private let lock = NSLock()

    init(directory: URL = URL.applicationSupportDirectory.appending(path: "QuintBar/CrossScreen")) {
        self.directory = directory
    }

    private func sanitize(_ account: String) throws -> String {
        let allowed = account.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
        guard !account.isEmpty, account.count <= 64, allowed else {
            throw CrossScreenError.storageFailed("无效的存储键名")
        }
        return account + ".json"
    }

    private func openDirectory(create: Bool) throws -> Int32? {
        let parent = directory.deletingLastPathComponent()
        if create {
            do {
                try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
            } catch {
                throw CrossScreenError.storageFailed("无法创建本地配置目录")
            }
        }
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        let base = open(parent.path, flags)
        guard base >= 0 else {
            if errno == ENOENT && !create { return nil }
            throw CrossScreenError.storageFailed("无法打开父级目录")
        }
        defer { close(base) }
        let name = directory.lastPathComponent
        if create && mkdirat(base, name, 0o700) != 0 && errno != EEXIST {
            throw CrossScreenError.storageFailed("无法创建跨屏存储目录")
        }
        let fd = openat(base, name, flags)
        guard fd >= 0 else {
            if errno == ENOENT && !create { return nil }
            throw CrossScreenError.storageFailed("无法访问跨屏存储目录")
        }
        var info = stat()
        if fstat(fd, &info) == 0, info.st_uid == geteuid(), (info.st_mode & 0o077) != 0 {
            _ = fchmod(fd, 0o700)
            _ = fstat(fd, &info)
        }
        guard fstat(fd, &info) == 0, info.st_uid == geteuid(), (info.st_mode & 0o077) == 0 else {
            close(fd)
            throw CrossScreenError.storageFailed("跨屏存储目录权限异常")
        }
        return fd
    }

    func load(account: String) throws -> Data? {
        lock.lock()
        defer { lock.unlock() }
        let filename = try sanitize(account)
        guard let dirFD = try openDirectory(create: false) else { return nil }
        defer { close(dirFD) }
        let fd = openat(dirFD, filename, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else {
            if errno == ENOENT { return nil }
            throw CrossScreenError.storageFailed("读取本地跨屏标识失败")
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_uid == geteuid(),
              (info.st_mode & 0o077) == 0, info.st_size > 0, info.st_size <= 64 * 1024,
              let data = try? handle.read(upToCount: Int(info.st_size)), data.count == info.st_size else {
            throw CrossScreenError.storageFailed("本地跨屏标识文件损坏或权限异常")
        }
        return data
    }

    func save(_ data: Data, account: String) throws {
        lock.lock()
        defer { lock.unlock() }
        let filename = try sanitize(account)
        guard let dirFD = try openDirectory(create: true) else {
            throw CrossScreenError.storageFailed("无法初始化本地跨屏存储")
        }
        defer { close(dirFD) }
        let temp = "." + UUID().uuidString + ".tmp"
        let fd = openat(dirFD, temp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw CrossScreenError.storageFailed("无法写入临时标识文件") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer {
            try? handle.close()
            unlinkat(dirFD, temp, 0)
        }
        do {
            try handle.write(contentsOf: data)
            try handle.synchronize()
        } catch {
            throw CrossScreenError.storageFailed("保存本地跨屏标识失败")
        }
        guard renameatx_np(dirFD, temp, dirFD, filename, 0) == 0 else {
            throw CrossScreenError.storageFailed("原子替换本地跨屏标识失败")
        }
    }

    func delete(account: String) throws {
        lock.lock()
        defer { lock.unlock() }
        let filename = try sanitize(account)
        guard let dirFD = try openDirectory(create: false) else { return }
        defer { close(dirFD) }
        if unlinkat(dirFD, filename, 0) != 0 && errno != ENOENT {
            throw CrossScreenError.storageFailed("清理本地跨屏标识失败")
        }
    }
}

final class CrossScreenIdentityStore {
    private static let identityAccount = "device-identity"
    private let backend: CrossScreenSecretBackend
    private let lock = NSLock()

    init(backend: CrossScreenSecretBackend = CrossScreenFileSecretBackend()) {
        self.backend = backend
    }

    func loadOrCreate() throws -> CrossScreenIdentity {
        lock.lock()
        defer { lock.unlock() }
        if let data = try backend.load(account: Self.identityAccount),
           let record = try? JSONDecoder().decode(CrossScreenIdentityRecord.self, from: data),
           !record.deviceID.isEmpty {
            return CrossScreenIdentity(deviceID: record.deviceID)
        }
        let identity = CrossScreenIdentity()
        let data = try JSONEncoder().encode(CrossScreenIdentityRecord(deviceID: identity.deviceID))
        try backend.save(data, account: Self.identityAccount)
        return identity
    }
}
