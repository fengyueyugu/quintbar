import Darwin
import Foundation

enum AppResidualPathGuard {
    static let allowedLibrarySubfolders: [(folderName: String, category: AppResidualCategory)] = [
        ("Application Support", .applicationSupport),
        ("Caches", .caches),
        ("Preferences", .preferences),
        ("Containers", .containers),
        ("Group Containers", .groupContainers),
        ("Saved Application State", .savedState),
        ("HTTPStorages", .httpStorages),
        ("WebKit", .webKit),
        ("Logs", .logs),
        ("LaunchAgents", .launchAgents)
    ]

    /// Shared vendor parent directories or generic tokens that must NEVER be offered for removal.
    static let blockedSharedNamesLowercased: Set<String> = [
        "apple", "google", "microsoft", "adobe", "jetbrains", "mozilla",
        "electron", "chromium", "webkit", "common", "default", "shared",
        "user", "users", "system", "library", "caches", "preferences",
        "containers", "quintbar", "icloud", "cloudkit", "homebrew"
    ]

    static func isStructurallyValidBundleID(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 5, !trimmed.contains("/"), !trimmed.contains("..") else {
            return false
        }
        let segments = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard segments.count >= 2, segments.allSatisfy({ !$0.isEmpty }) else {
            return false
        }
        let lower = trimmed.lowercased()
        if lower == "com.apple" || lower == "com.apple.finder" {
            return false
        }
        return true
    }

    /// Verifies with `lstat` that `candidateURL` is a real regular file or directory (NEVER a symlink),
    /// strictly inside one of the 9 whitelisted `~/Library/<Subfolder>/` locations, and never equal
    /// to a whitelisted root itself or a forbidden shared vendor folder.
    static func validateCandidate(
        _ candidateURL: URL,
        userHomeDirectory: URL
    ) -> (deviceID: dev_t, inode: ino_t, relativeDisplayPath: String)? {
        let stdHome = userHomeDirectory.standardizedFileURL
        let libraryRoot = stdHome.appendingPathComponent("Library", isDirectory: true).standardizedFileURL
        let stdCandidate = candidateURL.standardizedFileURL
        let candidatePath = stdCandidate.path

        guard !candidatePath.contains("\0") else { return nil }

        // Ensure `~/Library` itself is a real directory (not a symlink swapped post-scan).
        var libStat = stat()
        guard lstat(libraryRoot.path, &libStat) == 0,
              (libStat.st_mode & S_IFMT) == S_IFDIR else {
            return nil
        }

        // Must reside strictly beneath `<Home>/Library/<AllowedSubfolder>/<Child...>`
        var matchedCategoryFolder: URL?
        for (folderName, _) in allowedLibrarySubfolders {
            let allowedBase = libraryRoot.appendingPathComponent(folderName, isDirectory: true).standardizedFileURL
            let prefix = allowedBase.path + "/"
            if candidatePath.hasPrefix(prefix) && candidatePath.count > prefix.count {
                matchedCategoryFolder = allowedBase
                break
            }
        }
        guard let baseFolder = matchedCategoryFolder else {
            return nil
        }

        // Ensure `~/Library/<AllowedSubfolder>` itself is a real directory (not a symlink).
        var baseStat = stat()
        guard lstat(baseFolder.path, &baseStat) == 0,
              (baseStat.st_mode & S_IFMT) == S_IFDIR else {
            return nil
        }

        // First path component under `<AllowedSubfolder>` must not be a shared vendor root!
        let suffixUnderBase = String(candidatePath.dropFirst(baseFolder.path.count + 1))
        guard let topComponent = suffixUnderBase.split(separator: "/").first.map(String.init),
              !topComponent.isEmpty,
              topComponent != ".",
              topComponent != ".." else {
            return nil
        }
        let stemLower = URL(fileURLWithPath: topComponent).deletingPathExtension().lastPathComponent.lowercased()
        if blockedSharedNamesLowercased.contains(topComponent.lowercased()) ||
            blockedSharedNamesLowercased.contains(stemLower) {
            return nil
        }

        // Verify neither the intermediate parent (like `Preferences/ByHost`) nor the candidate itself is a symlink!
        if suffixUnderBase.contains("/") {
            var cursor = baseFolder
            let parts = suffixUnderBase.split(separator: "/").map(String.init)
            for part in parts.dropLast() {
                cursor = cursor.appendingPathComponent(part)
                var midStat = stat()
                guard lstat(cursor.path, &midStat) == 0,
                      (midStat.st_mode & S_IFMT) == S_IFDIR else {
                    return nil
                }
            }
        }

        var info = stat()
        guard lstat(candidatePath, &info) == 0 else {
            return nil
        }
        let fileType = info.st_mode & S_IFMT
        // Reject symbolic links (`S_IFLNK`), sockets, FIFOs, and device nodes.
        guard fileType == S_IFREG || fileType == S_IFDIR else {
            return nil
        }
        guard info.st_uid == geteuid() else {
            return nil
        }

        let homePrefix = stdHome.path + "/"
        let displayPath = candidatePath.hasPrefix(homePrefix)
            ? "~/" + String(candidatePath.dropFirst(homePrefix.count))
            : candidatePath

        return (info.st_dev, info.st_ino, displayPath)
    }
}

struct AppResidualScanner: Sendable {
    let userHomeDirectory: URL

    init(userHomeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.userHomeDirectory = userHomeDirectory.standardizedFileURL
    }

    func scanResiduals(
        for app: InstalledAppRecord,
        otherInstalledBundleIDs: Set<String> = []
    ) -> AppResidualScanResult {
        guard AppResidualPathGuard.isStructurallyValidBundleID(app.bundleID) else {
            return AppResidualScanResult(items: [], tccSkippedCount: 0)
        }
        let fm = FileManager.default
        let libraryRoot = userHomeDirectory.appendingPathComponent("Library", isDirectory: true)
        let bundleLower = app.bundleID.lowercased()
        let siblingLowerIDs = Set(
            otherInstalledBundleIDs
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty && $0 != bundleLower }
        )
        let cleanAppName = app.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowNameReviewMatch = cleanAppName.count >= 4 &&
            !AppResidualPathGuard.blockedSharedNamesLowercased.contains(cleanAppName.lowercased())

        func belongsToAnotherInstalledApp(_ lowerEntryName: String) -> Bool {
            for other in siblingLowerIDs {
                if lowerEntryName == other
                    || lowerEntryName == "\(other).plist"
                    || lowerEntryName == "\(other).plist.lockfile"
                    || lowerEntryName == "\(other).savedstate"
                    || lowerEntryName == "\(other).binarycookies"
                    || lowerEntryName.hasPrefix("\(other).")
                    || lowerEntryName.hasSuffix(".\(other)") {
                    return true
                }
            }
            return false
        }

        var results: [AppResidualItem] = []
        var seenPaths = Set<String>()
        var tccSkipped = 0

        func tryAdd(_ url: URL, category: AppResidualCategory, confidence: AppResidualConfidence) {
            if Task.isCancelled { return }
            let std = url.standardizedFileURL
            guard seenPaths.insert(std.path).inserted else { return }
            guard let verified = AppResidualPathGuard.validateCandidate(std, userHomeDirectory: userHomeDirectory) else {
                return
            }
            let bytes = AppInventoryScanner.computeAllocatedBytes(at: std) ?? 0
            results.append(AppResidualItem(
                url: std,
                relativeDisplayPath: verified.relativeDisplayPath,
                category: category,
                confidence: confidence,
                allocatedBytes: bytes,
                deviceID: verified.deviceID,
                inode: verified.inode,
                isSelected: false
            ))
        }

        for (folderName, category) in AppResidualPathGuard.allowedLibrarySubfolders {
            if Task.isCancelled { break }
            let folderURL = libraryRoot.appendingPathComponent(folderName, isDirectory: true)
            var dirStat = stat()
            guard lstat(folderURL.path, &dirStat) == 0, (dirStat.st_mode & S_IFMT) == S_IFDIR else {
                continue
            }

            let entries: [URL]
            do {
                entries = try fm.contentsOfDirectory(
                    at: folderURL,
                    includingPropertiesForKeys: nil,
                    options: [.skipsHiddenFiles]
                )
            } catch let nsError as NSError {
                if nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileReadNoPermissionError {
                    tccSkipped += 1
                } else if nsError.domain == NSPOSIXErrorDomain && (nsError.code == Int(EPERM) || nsError.code == Int(EACCES)) {
                    tccSkipped += 1
                }
                continue
            }

            for entry in entries {
                if Task.isCancelled { break }
                let fileName = entry.lastPathComponent
                let lowerName = fileName.lowercased()

                if belongsToAnotherInstalledApp(lowerName) {
                    continue
                }

                switch category {
                case .preferences:
                    if lowerName == "\(bundleLower).plist" || lowerName == "\(bundleLower).plist.lockfile" {
                        tryAdd(entry, category: .preferences, confidence: .exactBundleID)
                    } else if lowerName == "byhost" {
                        let byHostEntries = (try? fm.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
                        let expectedPrefix = "\(bundleLower)."
                        let expectedSuffix = ".plist"
                        for hostEntry in byHostEntries {
                            let hostLower = hostEntry.lastPathComponent.lowercased()
                            if belongsToAnotherInstalledApp(hostLower) { continue }
                            if hostLower.hasPrefix(expectedPrefix) && hostLower.hasSuffix(expectedSuffix) {
                                let middleStart = hostLower.index(hostLower.startIndex, offsetBy: expectedPrefix.count)
                                let middleEnd = hostLower.index(hostLower.endIndex, offsetBy: -expectedSuffix.count)
                                if middleStart < middleEnd {
                                    let hostUUIDToken = hostLower[middleStart..<middleEnd]
                                    if !hostUUIDToken.isEmpty && !hostUUIDToken.contains(".") {
                                        tryAdd(hostEntry, category: .preferences, confidence: .exactBundleID)
                                    }
                                }
                            }
                        }
                    }

                case .savedState:
                    if lowerName == "\(bundleLower).savedstate" {
                        tryAdd(entry, category: .savedState, confidence: .exactBundleID)
                    }

                case .httpStorages:
                    if lowerName == bundleLower || lowerName == "\(bundleLower).binarycookies" {
                        tryAdd(entry, category: .httpStorages, confidence: .exactBundleID)
                    }

                case .groupContainers:
                    if lowerName == bundleLower || lowerName.hasSuffix(".\(bundleLower)") {
                        tryAdd(entry, category: .groupContainers, confidence: .exactBundleID)
                    }

                case .containers, .webKit:
                    if lowerName == bundleLower {
                        tryAdd(entry, category: category, confidence: .exactBundleID)
                    }

                case .applicationSupport, .caches, .logs:
                    if lowerName == bundleLower || lowerName == "\(bundleLower).shipit" {
                        tryAdd(entry, category: category, confidence: .exactBundleID)
                    } else if lowerName.hasPrefix("\(bundleLower).") {
                        tryAdd(entry, category: category, confidence: .needsManualReview)
                    } else if allowNameReviewMatch && lowerName == cleanAppName.lowercased() {
                        tryAdd(entry, category: category, confidence: .needsManualReview)
                    }

                case .launchAgents:
                    guard lowerName.hasSuffix(".plist") else { continue }
                    let appPath = app.url.standardizedFileURL.path
                    let appPrefix = appPath + "/"
                    let parsed = AppBackgroundServiceInspector.parseLaunchdPlist(at: entry)
                    let programMatchesApp: Bool = {
                        guard let prog = parsed?.program, prog.hasPrefix("/") else { return false }
                        let stdProg = URL(fileURLWithPath: prog).standardizedFileURL.path
                        return stdProg == appPath || stdProg.hasPrefix(appPrefix)
                    }()
                    let associatedMatchesApp = parsed?.associatedBundleIDs.contains {
                        $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == bundleLower
                    } ?? false
                    let exactLabelMatchesApp = (parsed?.label?.lowercased() == bundleLower)

                    if lowerName == "\(bundleLower).plist" || programMatchesApp || associatedMatchesApp || exactLabelMatchesApp {
                        tryAdd(entry, category: .launchAgents, confidence: .exactBundleID)
                    } else if lowerName.hasPrefix("\(bundleLower).") {
                        tryAdd(entry, category: .launchAgents, confidence: .needsManualReview)
                    }
                }
            }
        }

        results.sort { lhs, rhs in
            if lhs.confidence != rhs.confidence {
                return lhs.confidence == .exactBundleID
            }
            if lhs.allocatedBytes != rhs.allocatedBytes {
                return lhs.allocatedBytes > rhs.allocatedBytes
            }
            return lhs.relativeDisplayPath < rhs.relativeDisplayPath
        }

        return AppResidualScanResult(items: results, tccSkippedCount: tccSkipped)
    }
}
