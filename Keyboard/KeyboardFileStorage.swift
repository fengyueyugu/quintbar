import CryptoKit
import Darwin
import Foundation

/// Per-rule files in the current user's Application Support directory. Neither
/// key nor ciphertext belongs in preferences, a portable configuration or logs.
/// This protects the record alone, not against a reader with access to both files.
struct KeyboardFileStorage: KeyboardSecretStorage {
    let directory: URL

    init(directory: URL = URL.applicationSupportDirectory.appending(path: "QuintBar/KeyboardText")) {
        self.directory = directory
    }

    private var unavailable: KeyboardIssue {
        KeyboardIssue("无法访问本机键盘文字文件，请检查目录权限或重新录入。")
    }

    private func folder(create: Bool) throws -> Int32? {
        let parent = directory.deletingLastPathComponent()
        if create {
            do {
                try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700])
            } catch { throw unavailable }
        }
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        let base = open(parent.path, flags)
        guard base >= 0 else {
            if errno == ENOENT && !create { return nil }
            throw unavailable
        }
        defer { close(base) }
        let name = directory.lastPathComponent
        if create && mkdirat(base, name, 0o700) != 0 && errno != EEXIST { throw unavailable }
        let fd = openat(base, name, flags)
        guard fd >= 0 else {
            if errno == ENOENT && !create { return nil }
            throw unavailable
        }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == geteuid(), info.st_mode & 0o077 == 0 else {
            close(fd)
            throw unavailable
        }
        return fd
    }

    private func contents(_ name: String, in folder: Int32) throws -> Data? {
        let fd = openat(folder, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else {
            if errno == ENOENT { return nil }
            throw unavailable
        }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == geteuid(),
              info.st_nlink == 1, info.st_mode & 0o077 == 0, info.st_size > 0, info.st_size <= 256 * 1024,
              let data = try? file.read(upToCount: Int(info.st_size)), data.count == info.st_size else {
            throw unavailable
        }
        return data
    }

    private func store(_ data: Data, named name: String, in folder: Int32, replace: Bool) throws {
        let temp = "." + UUID().uuidString + ".tmp"
        let fd = openat(folder, temp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw unavailable }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close(); unlinkat(folder, temp, 0) }
        do {
            try file.write(contentsOf: data)
            try file.synchronize()
        } catch { throw unavailable }
        let flags: UInt32 = replace ? 0 : UInt32(RENAME_EXCL)
        guard renameatx_np(folder, temp, folder, name, flags) == 0 else { throw unavailable }
    }

    func contains(_ id: UUID) -> Bool {
        let name = id.uuidString
        return [".key", ".sealed"].allSatisfy {
            FileManager.default.fileExists(atPath: directory.appendingPathComponent(name + $0).path)
        }
    }

    func read(_ id: UUID) throws -> Data {
        guard let fd = try folder(create: false) else { throw KeyboardIssue.missingText }
        defer { close(fd) }
        let name = id.uuidString
        guard let record = try contents(name + ".sealed", in: fd),
              let key = try contents(name + ".key", in: fd), key.count == 32 else {
            throw KeyboardIssue.missingText
        }
        do {
            return try AES.GCM.open(AES.GCM.SealedBox(combined: record),
                using: SymmetricKey(data: key), authenticating: Data(name.utf8))
        } catch { throw KeyboardIssue.missingText }
    }

    func write(_ data: Data, for id: UUID) throws {
        guard let fd = try folder(create: true) else { throw unavailable }
        defer { close(fd) }
        let name = id.uuidString
        let existing = try contents(name + ".key", in: fd)
        let key: SymmetricKey
        if let existing {
            guard existing.count == 32 else { throw unavailable }
            key = SymmetricKey(data: existing)
        } else {
            key = SymmetricKey(size: .bits256)
        }
        guard let sealed = try? AES.GCM.seal(data, using: key, authenticating: Data(name.utf8)).combined,
              sealed.count <= 256 * 1024 else { throw unavailable }
        if existing == nil {
            try store(key.withUnsafeBytes { Data($0) }, named: name + ".key", in: fd, replace: false)
        }
        try store(sealed, named: name + ".sealed", in: fd, replace: true)
    }

    func remove(_ id: UUID) throws {
        guard let fd = try folder(create: false) else { return }
        defer { close(fd) }
        for suffix in [".sealed", ".key"] {
            if unlinkat(fd, id.uuidString + suffix, 0) != 0 && errno != ENOENT { throw unavailable }
        }
    }
}
