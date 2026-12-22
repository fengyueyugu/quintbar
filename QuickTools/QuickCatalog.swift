import AppKit

enum QuickCatalog {
    static var workspace: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("workspace", isDirectory: true)
    }

    static func projects(in root: URL) throws -> [URL] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]
        let contents = try FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
        return contents.filter {
            guard let resource = try? $0.resourceValues(forKeys: keys) else { return false }
            return resource.isDirectory == true && resource.isSymbolicLink != true && resource.isPackage != true
        }
    }

    // Reuse bundle validation and deduplication without reading other apps' menus, permissions or shortcuts.
    static func applications(standardOnly: Bool) -> [QuickApplication] {
        var report = ShortcutReport()
        let sources = {
            let candidates = standardOnly ? AppShortcutScan.standardApplicationURLs() : AppShortcutScan.discoverInstalledApps()
            return candidates.filter(isLaunchableLocation)
        }
        return AppShortcutScan.inventory(running: [], scope: .all, report: &report, discoverInstalled: sources).map { app in
            let aliases = ["CFBundleName", "CFBundleDisplayName"].compactMap { key in app.info[key] as? String }
            return QuickApplication(name: app.name, url: app.url, aliases: aliases)
        }
    }

    static func isLaunchableLocation(_ url: URL) -> Bool {
        let path = url.path
        if path == "/System/Library/CoreServices/Finder.app" ||
            path.hasPrefix("/System/Library/CoreServices/Applications/") { return true }
        // Spotlight also returns private macOS agents, installers and transient development bundles.
        let excluded = ["/System/Library/", "/Library/", "/DerivedData/", "/build/", "/Build/",
                        "/AppTranslocation/", "/.build/", "/.Trash/", "/Contents/", "/private/var/"]
        guard url.pathExtension.lowercased() == "app", !excluded.contains(where: path.contains) else { return false }
        if path.hasPrefix("/Volumes/") { return path.contains("/Applications/") }
        return !path.hasPrefix(FileManager.default.homeDirectoryForCurrentUser.path + "/Downloads/")
    }

    @MainActor static func runningApplications() -> [QuickRunningApp] {
        let workspace = NSWorkspace.shared
        let front = workspace.frontmostApplication?.processIdentifier
        return workspace.runningApplications.compactMap { app -> QuickRunningApp? in
            guard app.activationPolicy == .regular, !app.isTerminated, app.processIdentifier != getpid(),
                  let id = app.bundleIdentifier, let url = app.bundleURL, let name = app.localizedName else { return nil }
            return QuickRunningApp(pid: app.processIdentifier, bundleID: id, launched: app.launchDate,
                                   name: name, url: url, hidden: app.isHidden)
        }.sorted {
            if $0.pid == front || $1.pid == front { return $0.pid == front && $1.pid != front }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    static func volumes() -> [QuickVolume] {
        let keys: Set<URLResourceKey> = [.volumeNameKey, .volumeIsInternalKey, .volumeIsLocalKey,
            .volumeIsEjectableKey, .volumeIsRemovableKey, .volumeUUIDStringKey, .volumeIdentifierKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys),
                                                          options: .skipHiddenVolumes) ?? []
        return urls.compactMap { url in
            guard url.deletingLastPathComponent().path == "/Volumes",
                  let info = try? url.resourceValues(forKeys: keys), let name = info.volumeName,
                  let local = info.volumeIsLocal, let device = info.volumeIdentifier else { return nil }
            let identifier = "\(device):" + (info.volumeUUIDString ?? "")
            return QuickVolume(url: url, name: name, identifier: identifier, local: local,
                               removable: info.volumeIsRemovable == true || info.volumeIsEjectable == true,
                               internalDisk: info.volumeIsInternal == true)
        }
    }
}
