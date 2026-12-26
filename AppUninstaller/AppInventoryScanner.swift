import CoreServices
import Darwin
import Foundation

struct AppInventoryScanner: Sendable {
    let searchRoots: [URL]
    let selfBundleURL: URL
    let selfBundleID: String?
    let maxSubdirectoryDepth: Int

    init(
        searchRoots: [URL] = AppInventoryScanner.defaultSearchRoots(),
        selfBundleURL: URL = Bundle.main.bundleURL,
        selfBundleID: String? = Bundle.main.bundleIdentifier,
        maxSubdirectoryDepth: Int = 3
    ) {
        self.searchRoots = searchRoots
        self.selfBundleURL = selfBundleURL.standardizedFileURL
        self.selfBundleID = selfBundleID
        self.maxSubdirectoryDepth = max(1, maxSubdirectoryDepth)
    }

    static func defaultSearchRoots() -> [URL] {
        [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true)
        ]
    }

    /// Discovers installed `.app` bundles without blocking on deep bundle size walks.
    func discoverApplications(
        lastUsedDateProvider: (URL) -> Date? = AppInventoryScanner.spotlightLastUsedDate
    ) -> [InstalledAppRecord] {
        let fm = FileManager.default
        var seenPaths = Set<String>()
        var discovered: [InstalledAppRecord] = []

        for root in searchRoots {
            if Task.isCancelled { break }
            let stdRoot = root.standardizedFileURL
            var rootStat = stat()
            guard lstat(stdRoot.path, &rootStat) == 0,
                  (rootStat.st_mode & S_IFMT) == S_IFDIR else {
                continue
            }

            collectBundles(
                in: stdRoot,
                currentDepth: 0,
                fm: fm,
                seenPaths: &seenPaths,
                lastUsedDateProvider: lastUsedDateProvider,
                into: &discovered
            )
        }

        return discovered.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    private func collectBundles(
        in directory: URL,
        currentDepth: Int,
        fm: FileManager,
        seenPaths: inout Set<String>,
        lastUsedDateProvider: (URL) -> Date?,
        into output: inout [InstalledAppRecord]
    ) {
        guard !Task.isCancelled else { return }
        guard let entries = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        for entry in entries {
            if Task.isCancelled { return }
            if entry.path.contains("/.Trash/") { continue }
            var info = stat()
            guard lstat(entry.path, &info) == 0 else { continue }
            // Never follow symlinks when enumerating uninstallable applications.
            guard (info.st_mode & S_IFMT) == S_IFDIR else { continue }

            let stdURL = entry.standardizedFileURL
            if stdURL.pathExtension.lowercased() == "app" {
                guard seenPaths.insert(stdURL.path).inserted else { continue }
                if let record = parseAppBundle(at: stdURL, statInfo: info, fm: fm, lastUsedDateProvider: lastUsedDateProvider) {
                    output.append(record)
                }
            } else if currentDepth + 1 < maxSubdirectoryDepth {
                collectBundles(
                    in: stdURL,
                    currentDepth: currentDepth + 1,
                    fm: fm,
                    seenPaths: &seenPaths,
                    lastUsedDateProvider: lastUsedDateProvider,
                    into: &output
                )
            }
        }
    }

    private func parseAppBundle(
        at appURL: URL,
        statInfo: stat,
        fm: FileManager,
        lastUsedDateProvider: (URL) -> Date?
    ) -> InstalledAppRecord? {
        let infoPlistURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let plistData = try? Data(contentsOf: infoPlistURL),
              let plist = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any],
              let rawBundleID = plist["CFBundleIdentifier"] as? String else {
            return nil
        }
        let bundleID = rawBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bundleID.isEmpty else { return nil }

        let displayName: String = {
            let localized = fm.displayName(atPath: appURL.path)
            if !localized.isEmpty {
                return localized.hasSuffix(".app") ? String(localized.dropLast(4)) : localized
            }
            if let name = plist["CFBundleDisplayName"] as? String, !name.isEmpty { return name }
            if let name = plist["CFBundleName"] as? String, !name.isEmpty { return name }
            return appURL.deletingPathExtension().lastPathComponent
        }()

        let version: String = {
            let short = (plist["CFBundleShortVersionString"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let build = (plist["CFBundleVersion"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let short, !short.isEmpty { return short }
            if let build, !build.isEmpty { return build }
            return "—"
        }()

        let protection = evaluateProtection(appURL: appURL, bundleID: bundleID, statInfo: statInfo)
        let lastUsed = lastUsedDateProvider(appURL)

        return InstalledAppRecord(
            url: appURL,
            name: displayName,
            bundleID: bundleID,
            version: version,
            deviceID: statInfo.st_dev,
            inode: statInfo.st_ino,
            allocatedBytes: nil,
            lastUsedAt: lastUsed,
            protection: protection
        )
    }

    func evaluateProtection(appURL: URL, bundleID: String, statInfo: stat) -> AppProtectionReason? {
        let path = appURL.standardizedFileURL.path
        if path == selfBundleURL.path || (selfBundleID != nil && bundleID == selfBundleID) {
            return .selfApplication
        }
        if path.hasPrefix("/System/")
            || path.hasPrefix("/Library/Apple/")
            || bundleID == "com.apple.finder"
            || (statInfo.st_flags & UInt32(SF_RESTRICTED)) != 0 {
            return .systemProtected("macOS 系统内置或受 SIP 保护的应用不可卸载。")
        }
        let parentPath = appURL.deletingLastPathComponent().path
        if access(parentPath, W_OK) != 0 {
            return .readOnlyOrManaged("应用所在目录对当前账户只读，QuintBar 不会静默提权，请按需在 Finder 中处理。")
        }
        return nil
    }

    /// Reads Spotlight `kMDItemLastUsedDate` if indexed; returns `nil` without fabricating dates when absent.
    static func spotlightLastUsedDate(for url: URL) -> Date? {
        guard let item = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL) else {
            return nil
        }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }

    /// Cancellable disk-allocated byte size walk that never follows symlinks outside `rootURL`.
    static func computeAllocatedBytes(at rootURL: URL) -> Int64? {
        if Task.isCancelled { return nil }
        var rootInfo = stat()
        guard lstat(rootURL.path, &rootInfo) == 0 else { return nil }
        let mode = rootInfo.st_mode & S_IFMT
        if mode == S_IFLNK {
            return 0
        }
        if mode == S_IFREG {
            let blocksBytes = Int64(rootInfo.st_blocks) * 512
            return blocksBytes > 0 ? blocksBytes : Int64(rootInfo.st_size)
        }
        guard mode == S_IFDIR else { return 0 }

        let keys: [URLResourceKey] = [
            .isRegularFileKey,
            .isSymbolicLinkKey,
            .totalFileAllocatedSizeKey,
            .fileAllocatedSizeKey,
            .fileSizeKey
        ]
        guard let enumerator = FileManager.default.enumerator(
            at: rootURL,
            includingPropertiesForKeys: keys,
            options: []
        ) else {
            return 0
        }

        var total: Int64 = 0
        var counter = 0
        for case let fileURL as URL in enumerator {
            counter += 1
            if counter % 128 == 0 && Task.isCancelled {
                return nil
            }
            guard let values = try? fileURL.resourceValues(forKeys: Set(keys)) else { continue }
            if values.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            if values.isRegularFile == true {
                let bytes = values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? values.fileSize ?? 0
                total += Int64(max(0, bytes))
            }
        }
        return total
    }
}
