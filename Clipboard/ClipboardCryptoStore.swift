import CryptoKit
import Darwin
import Foundation

/// Local-only AES-GCM encrypted store for Clipboard History under
/// `~/Library/Application Support/QuintBar/ClipboardHistory`.
/// Enforces `0700` directory and `0600` regular-file permissions with `O_NOFOLLOW`
/// and atomic `renameatx_np`, never touching macOS Keychain (`SecItem*`).
final class ClipboardCryptoStore: @unchecked Sendable {
    private static let masterKeyFile = "master.key"
    private static let indexFile = "index.sealed"
    private static let indexAAD = Data("quintbar.clipboard.index.v1".utf8)
    private static let maxIndexFileBytes = 8 * 1024 * 1024
    private static let maxThumbFileBytes = 2 * 1024 * 1024

    let directory: URL
    private let lock = NSLock()

    init(directory: URL = URL.applicationSupportDirectory.appending(path: "QuintBar/ClipboardHistory")) {
        self.directory = directory
    }

    // MARK: - Public API

    func loadSummaries() throws -> [ClipboardItemSummary] {
        try lock.withLock {
            guard let fd = try openFolder(create: false) else { return [] }
            defer { close(fd) }
            guard let key = try loadMasterKey(in: fd, create: false) else { return [] }
            let items = try readIndexLocked(in: fd, key: key)
            cleanupOrphanFilesLocked(in: fd, keeping: Set(items.map(\.id)))
            return items
        }
    }

    @discardableResult
    func record(_ candidate: ClipboardCapturedCandidate, limits: ClipboardLimits) throws -> [ClipboardItemSummary] {
        guard candidate.byteCount <= limits.maxSingleItemBytes else {
            throw ClipboardError.itemTooLarge(actualBytes: candidate.byteCount, limitBytes: limits.maxSingleItemBytes)
        }
        return try lock.withLock {
            guard let fd = try openFolder(create: true) else {
                throw ClipboardError.storageUnavailable("无法打开剪贴板存储目录。")
            }
            defer { close(fd) }
            guard let key = try loadMasterKey(in: fd, create: true) else {
                throw ClipboardError.storageUnavailable("无法初始化剪贴板加密密钥。")
            }
            var items = try readIndexLocked(in: fd, key: key)

            let targetID: UUID
            let preservedPinned: Bool
            if let existingIndex = items.firstIndex(where: { $0.contentHash == candidate.contentHash && $0.kind == candidate.kind }) {
                let existing = items.remove(at: existingIndex)
                targetID = existing.id
                preservedPinned = existing.isPinned
            } else {
                targetID = UUID()
                preservedPinned = false
            }

            let payloadBytes = try encodeAndSeal(
                candidate.payload,
                using: key,
                aad: Data("payload:\(targetID.uuidString)".utf8)
            )
            let maxEnvelopeBytes = limits.maxSingleItemBytes + 4 * 1024 * 1024
            guard payloadBytes.count <= maxEnvelopeBytes else {
                throw ClipboardError.itemTooLarge(actualBytes: payloadBytes.count, limitBytes: limits.maxSingleItemBytes)
            }
            try storeFile(payloadBytes, named: Self.payloadFileName(for: targetID), in: fd, replace: true)

            if let thumb = candidate.thumbnailPNG, !thumb.isEmpty {
                let sealedThumb = try sealRaw(
                    thumb,
                    using: key,
                    aad: Data("thumb:\(targetID.uuidString)".utf8)
                )
                if sealedThumb.count <= Self.maxThumbFileBytes {
                    try storeFile(sealedThumb, named: Self.thumbFileName(for: targetID), in: fd, replace: true)
                }
            } else {
                removeEntryFilesIfPresent(id: targetID, payload: false, thumb: true, in: fd)
            }

            let accountedBytes = candidate.byteCount + (candidate.thumbnailPNG?.count ?? 0)
            let summary = ClipboardItemSummary(
                id: targetID,
                createdAt: candidate.capturedAt,
                kind: candidate.kind,
                previewText: candidate.previewText,
                characterCount: candidate.characterCount,
                byteCount: accountedBytes,
                imagePixelWidth: candidate.imagePixelWidth,
                imagePixelHeight: candidate.imagePixelHeight,
                filePaths: candidate.filePaths,
                sourceBundleID: candidate.sourceBundleID,
                sourceAppName: candidate.sourceAppName,
                isPinned: preservedPinned,
                contentHash: candidate.contentHash
            )
            items.insert(summary, at: 0)

            let evicted = Self.evictToFit(&items, limits: limits)
            for id in evicted {
                removeEntryFilesIfPresent(id: id, payload: true, thumb: true, in: fd)
            }

            try writeIndexLocked(items, in: fd, key: key)
            return items
        }
    }

    func applyLimits(_ limits: ClipboardLimits) throws -> [ClipboardItemSummary] {
        try lock.withLock {
            guard let fd = try openFolder(create: false) else { return [] }
            defer { close(fd) }
            guard let key = try loadMasterKey(in: fd, create: false) else { return [] }
            var items = try readIndexLocked(in: fd, key: key)
            let evicted = Self.evictToFit(&items, limits: limits)
            if !evicted.isEmpty {
                for id in evicted {
                    removeEntryFilesIfPresent(id: id, payload: true, thumb: true, in: fd)
                }
                try writeIndexLocked(items, in: fd, key: key)
            }
            return items
        }
    }

    func readPayload(id: UUID, maxSingleItemBytes: Int = 64 * 1024 * 1024) throws -> ClipboardPayload {
        try lock.withLock {
            guard let fd = try openFolder(create: false) else {
                throw ClipboardError.itemNotFound
            }
            defer { close(fd) }
            guard let key = try loadMasterKey(in: fd, create: false) else {
                throw ClipboardError.itemNotFound
            }
            let maxBytes = max(maxSingleItemBytes + 4 * 1024 * 1024, 8 * 1024 * 1024)
            guard let sealed = try readFile(Self.payloadFileName(for: id), in: fd, maxBytes: maxBytes) else {
                throw ClipboardError.itemNotFound
            }
            return try openAndDecode(
                ClipboardPayload.self,
                from: sealed,
                using: key,
                aad: Data("payload:\(id.uuidString)".utf8)
            )
        }
    }

    func readThumbnailData(id: UUID) -> Data? {
        lock.withLock {
            guard let fd = try? openFolder(create: false) else { return nil }
            defer { close(fd) }
            guard let key = try? loadMasterKey(in: fd, create: false),
                  let sealed = try? readFile(Self.thumbFileName(for: id), in: fd, maxBytes: Self.maxThumbFileBytes) else {
                return nil
            }
            return try? openRaw(sealed, using: key, aad: Data("thumb:\(id.uuidString)".utf8))
        }
    }

    @discardableResult
    func setPinned(_ pinned: Bool, id: UUID) throws -> [ClipboardItemSummary] {
        try lock.withLock {
            guard let fd = try openFolder(create: false) else { throw ClipboardError.itemNotFound }
            defer { close(fd) }
            guard let key = try loadMasterKey(in: fd, create: false) else { throw ClipboardError.itemNotFound }
            var items = try readIndexLocked(in: fd, key: key)
            guard let idx = items.firstIndex(where: { $0.id == id }) else {
                throw ClipboardError.itemNotFound
            }
            items[idx].isPinned = pinned
            try writeIndexLocked(items, in: fd, key: key)
            return items
        }
    }

    @discardableResult
    func touch(id: UUID, at date: Date = Date()) throws -> [ClipboardItemSummary] {
        try lock.withLock {
            guard let fd = try openFolder(create: false) else { throw ClipboardError.itemNotFound }
            defer { close(fd) }
            guard let key = try loadMasterKey(in: fd, create: false) else { throw ClipboardError.itemNotFound }
            var items = try readIndexLocked(in: fd, key: key)
            guard let idx = items.firstIndex(where: { $0.id == id }) else {
                throw ClipboardError.itemNotFound
            }
            var item = items.remove(at: idx)
            item.createdAt = date
            items.insert(item, at: 0)
            try writeIndexLocked(items, in: fd, key: key)
            return items
        }
    }

    @discardableResult
    func delete(id: UUID) throws -> [ClipboardItemSummary] {
        try lock.withLock {
            guard let fd = try openFolder(create: false) else { return [] }
            defer { close(fd) }
            guard let key = try loadMasterKey(in: fd, create: false) else { return [] }
            var items = try readIndexLocked(in: fd, key: key)
            items.removeAll { $0.id == id }
            removeEntryFilesIfPresent(id: id, payload: true, thumb: true, in: fd)
            try writeIndexLocked(items, in: fd, key: key)
            return items
        }
    }

    func purgeAll() throws {
        try lock.withLock {
            guard let fd = try openFolder(create: false) else { return }
            defer { close(fd) }
            let names = listRegularFilesLocked(in: fd)
            for name in names where name.hasSuffix(".sealed") || name == Self.masterKeyFile || name.hasSuffix(".tmp") {
                _ = unlinkat(fd, name, 0)
            }
        }
    }

    // MARK: - FIFO Eviction

    private static func evictToFit(_ items: inout [ClipboardItemSummary], limits: ClipboardLimits) -> [UUID] {
        var evicted: [UUID] = []
        var totalBytes = items.reduce(0) { $0 + max(0, $1.byteCount) }

        while items.count > limits.maxItems || totalBytes > limits.maxTotalBytes {
            if let unpinnedIndex = items.lastIndex(where: { !$0.isPinned }) {
                let removed = items.remove(at: unpinnedIndex)
                totalBytes -= max(0, removed.byteCount)
                evicted.append(removed.id)
            } else if let oldestPinned = items.indices.last {
                let removed = items.remove(at: oldestPinned)
                totalBytes -= max(0, removed.byteCount)
                evicted.append(removed.id)
            } else {
                break
            }
        }
        return evicted
    }

    // MARK: - Encryption Helpers

    private func loadMasterKey(in fd: Int32, create: Bool) throws -> SymmetricKey? {
        if let existing = try readFile(Self.masterKeyFile, in: fd, maxBytes: 64) {
            guard existing.count == 32 else {
                throw ClipboardError.corruptedRecord
            }
            return SymmetricKey(data: existing)
        }
        guard create else { return nil }
        let generated = SymmetricKey(size: .bits256)
        let raw = generated.withUnsafeBytes { Data($0) }
        try storeFile(raw, named: Self.masterKeyFile, in: fd, replace: false)
        return generated
    }

    private func readIndexLocked(in fd: Int32, key: SymmetricKey) throws -> [ClipboardItemSummary] {
        guard let sealed = try readFile(Self.indexFile, in: fd, maxBytes: Self.maxIndexFileBytes) else {
            return []
        }
        return try openAndDecode([ClipboardItemSummary].self, from: sealed, using: key, aad: Self.indexAAD)
    }

    private func writeIndexLocked(_ items: [ClipboardItemSummary], in fd: Int32, key: SymmetricKey) throws {
        let sealed = try encodeAndSeal(items, using: key, aad: Self.indexAAD)
        guard sealed.count <= Self.maxIndexFileBytes else {
            throw ClipboardError.storageUnavailable("剪贴板索引体积超出限制。")
        }
        try storeFile(sealed, named: Self.indexFile, in: fd, replace: true)
    }

    private func encodeAndSeal<T: Encodable>(_ value: T, using key: SymmetricKey, aad: Data) throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data: Data
        do {
            data = try encoder.encode(value)
        } catch {
            throw ClipboardError.storageUnavailable("无法编码剪贴板数据。")
        }
        return try sealRaw(data, using: key, aad: aad)
    }

    private func openAndDecode<T: Decodable>(_ type: T.Type, from sealed: Data, using key: SymmetricKey, aad: Data) throws -> T {
        let plaintext = try openRaw(sealed, using: key, aad: aad)
        do {
            return try PropertyListDecoder().decode(T.self, from: plaintext)
        } catch {
            throw ClipboardError.corruptedRecord
        }
    }

    private func sealRaw(_ plaintext: Data, using key: SymmetricKey, aad: Data) throws -> Data {
        do {
            guard let combined = try AES.GCM.seal(plaintext, using: key, authenticating: aad).combined else {
                throw ClipboardError.storageUnavailable("AES-GCM 封装失败。")
            }
            return combined
        } catch let error as ClipboardError {
            throw error
        } catch {
            throw ClipboardError.storageUnavailable("剪贴板加密失败。")
        }
    }

    private func openRaw(_ sealed: Data, using key: SymmetricKey, aad: Data) throws -> Data {
        do {
            let box = try AES.GCM.SealedBox(combined: sealed)
            return try AES.GCM.open(box, using: key, authenticating: aad)
        } catch {
            throw ClipboardError.corruptedRecord
        }
    }

    // MARK: - Harden POSIX File I/O (`0700` / `0600` / `O_NOFOLLOW`)

    private static func payloadFileName(for id: UUID) -> String {
        id.uuidString.lowercased() + ".payload.sealed"
    }

    private static func thumbFileName(for id: UUID) -> String {
        id.uuidString.lowercased() + ".thumb.sealed"
    }

    private func openFolder(create: Bool) throws -> Int32? {
        let parent = directory.deletingLastPathComponent()
        if create {
            do {
                try FileManager.default.createDirectory(
                    at: parent,
                    withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700]
                )
            } catch {
                throw ClipboardError.storageUnavailable("无法创建本地配置目录。")
            }
        }
        let dirFlags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        let base = open(parent.path, dirFlags)
        guard base >= 0 else {
            if errno == ENOENT && !create { return nil }
            throw ClipboardError.storageUnavailable("父目录不可访问或为符号链接。")
        }
        defer { close(base) }

        let leaf = directory.lastPathComponent
        if create && mkdirat(base, leaf, 0o700) != 0 && errno != EEXIST {
            throw ClipboardError.storageUnavailable("无法创建剪贴板目录。")
        }
        let fd = openat(base, leaf, dirFlags)
        guard fd >= 0 else {
            if errno == ENOENT && !create { return nil }
            throw ClipboardError.storageUnavailable("剪贴板目录不可访问。")
        }
        var info = stat()
        guard fstat(fd, &info) == 0,
              info.st_uid == geteuid(),
              (info.st_mode & 0o077) == 0 else {
            close(fd)
            throw ClipboardError.storageUnavailable("剪贴板目录所有权或 0700 权限校验未通过。")
        }
        return fd
    }

    private func readFile(_ name: String, in folder: Int32, maxBytes: Int) throws -> Data? {
        let fd = openat(folder, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else {
            if errno == ENOENT { return nil }
            throw ClipboardError.storageUnavailable("读取文件失败。")
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFREG,
              info.st_uid == geteuid(),
              info.st_nlink == 1,
              (info.st_mode & 0o077) == 0,
              info.st_size > 0,
              info.st_size <= maxBytes,
              let data = try? handle.read(upToCount: Int(info.st_size)),
              data.count == Int(info.st_size) else {
            throw ClipboardError.corruptedRecord
        }
        return data
    }

    private func storeFile(_ data: Data, named name: String, in folder: Int32, replace: Bool) throws {
        let temp = "." + UUID().uuidString.lowercased() + ".tmp"
        let fd = openat(folder, temp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else {
            throw ClipboardError.storageUnavailable("无法创建临时密文文件。")
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer {
            try? handle.close()
            _ = unlinkat(folder, temp, 0)
        }
        do {
            try handle.write(contentsOf: data)
            try handle.synchronize()
        } catch {
            throw ClipboardError.storageUnavailable("写入密文文件失败。")
        }
        let flags: UInt32 = replace ? 0 : UInt32(RENAME_EXCL)
        guard renameatx_np(folder, temp, folder, name, flags) == 0 else {
            throw ClipboardError.storageUnavailable("原子替换密文文件失败。")
        }
    }

    private func removeEntryFilesIfPresent(id: UUID, payload: Bool, thumb: Bool, in folder: Int32) {
        if payload {
            _ = unlinkat(folder, Self.payloadFileName(for: id), 0)
        }
        if thumb {
            _ = unlinkat(folder, Self.thumbFileName(for: id), 0)
        }
    }

    private func cleanupOrphanFilesLocked(in folder: Int32, keeping validIDs: Set<UUID>) {
        let keepNames = Set(validIDs.flatMap { [Self.payloadFileName(for: $0), Self.thumbFileName(for: $0)] })
            .union([Self.masterKeyFile, Self.indexFile])
        for file in listRegularFilesLocked(in: folder) where !keepNames.contains(file) {
            if file.hasSuffix(".payload.sealed") || file.hasSuffix(".thumb.sealed") || file.hasSuffix(".tmp") {
                _ = unlinkat(folder, file, 0)
            }
        }
    }

    private func listRegularFilesLocked(in folder: Int32) -> [String] {
        let dupFD = dup(folder)
        guard dupFD >= 0, let dir = fdopendir(dupFD) else {
            if dupFD >= 0 { close(dupFD) }
            return []
        }
        defer { closedir(dir) }
        var names: [String] = []
        while let entry = readdir(dir) {
            let name = withUnsafePointer(to: entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) {
                    String(cString: $0)
                }
            }
            if name != "." && name != ".." {
                names.append(name)
            }
        }
        return names
    }
}
