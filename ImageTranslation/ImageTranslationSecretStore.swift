import CryptoKit
import Darwin
import Foundation

/// Stores optional custom OpenAI-compatible API key strictly inside a local `0700`/`0600` AES-GCM sealed file
/// under `~/Library/Application Support/QuintBar/ImageTranslation/`, with ZERO Keychain prompts and ZERO
/// plaintext `UserDefaults` or portable config exposure.
final class ImageTranslationSecretStore: @unchecked Sendable {
    private let lock = NSLock()
    private let directory: URL

    init(directory: URL? = nil) {
        if let directory {
            self.directory = directory
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            self.directory = base
                .appendingPathComponent("QuintBar", isDirectory: true)
                .appendingPathComponent("ImageTranslation", isDirectory: true)
        }
    }

    private var keyFileURL: URL { directory.appendingPathComponent("master.key") }
    private var secretFileURL: URL { directory.appendingPathComponent("endpoint_api_key.sealed") }

    func readAPIKey() -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard FileManager.default.fileExists(atPath: secretFileURL.path),
              let key = try? loadOrCreateSymmetricKeyLocked(),
              let raw = Self.readRegularProtectedFile(at: secretFileURL),
              let box = try? AES.GCM.SealedBox(combined: raw),
              let opened = try? AES.GCM.open(box, using: key) else {
            return nil
        }
        let text = String(decoding: opened, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    func saveAPIKey(_ apiKey: String?) throws {
        lock.lock()
        defer { lock.unlock() }
        let trimmed = (apiKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            _ = unlink(secretFileURL.path)
            return
        }
        try ensureDirectoryPermissionsLocked()
        let key = try loadOrCreateSymmetricKeyLocked()
        let sealed = try AES.GCM.seal(Data(trimmed.utf8), using: key)
        guard let combined = sealed.combined else { return }
        try writeProtectedFileLocked(combined, to: secretFileURL)
    }

    private func ensureDirectoryPermissionsLocked() throws {
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        _ = chmod(directory.path, 0o700)
    }

    private func loadOrCreateSymmetricKeyLocked() throws -> SymmetricKey {
        try ensureDirectoryPermissionsLocked()
        if let data = Self.readRegularProtectedFile(at: keyFileURL, maxBytes: 128), data.count == 32 {
            return SymmetricKey(data: data)
        }
        let generated = SymmetricKey(size: .bits256)
        let raw = generated.withUnsafeBytes { Data($0) }
        try writeProtectedFileLocked(raw, to: keyFileURL)
        return generated
    }

    private static func readRegularProtectedFile(at url: URL, maxBytes: Int = 65_536) -> Data? {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var st = stat()
        guard fstat(fd, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_size > 0,
              st.st_size <= maxBytes else {
            try? handle.close()
            return nil
        }
        let data = try? handle.readToEnd()
        try? handle.close()
        return data
    }

    private func writeProtectedFileLocked(_ data: Data, to url: URL) throws {
        let tmpURL = directory.appendingPathComponent(".\(UUID().uuidString).tmp")
        let fd = open(tmpURL.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else {
            throw ImageTranslationError.outputWriteFailed("无法创建加密凭证文件。")
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            _ = fchmod(fd, 0o600)
            try handle.write(contentsOf: data)
            try handle.synchronize()
            try handle.close()
            guard Darwin.rename(tmpURL.path, url.path) == 0 else {
                throw ImageTranslationError.outputWriteFailed("原子替换加密凭证文件失败。")
            }
        } catch {
            try? handle.close()
            _ = unlink(tmpURL.path)
            throw error
        }
    }
}
