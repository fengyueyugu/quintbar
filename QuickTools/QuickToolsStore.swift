import Combine
import CoreServices
import Foundation

@MainActor final class QuickToolsStore: ObservableObject {
    private static let key = "quickTools.preferences.v1"
    private static let prefixMigrated = "quickTools.didMigrateFilePrefix"
    private static let homeScopeMigrated = "quickTools.didMigrateHomeScope"
    private static let frecencyKey = "quickTools.frecency.v1"
    private static let frecencyLimit = 100

    @Published private(set) var preferences: QuickPreferences
    @Published private(set) var summary: QuickFileIndex.Summary?
    @Published private(set) var indexedCount: Int?
    @Published private(set) var indexIssue: String?
    enum Change { case settings, files, projects, applications }
    let changed = PassthroughSubject<Change, Never>()

    private let defaults: UserDefaults
    private let loadApplications: @Sendable (Bool) -> [QuickApplication]
    let index: QuickFileIndex
    let workspace: URL
    private let cacheDirectory: URL
    private var indexTask: Task<Void, Never>?
    private var generation = 0
    private var stale = false
    private var lastBuildFinished: Date?
    private var watcher: QuickFolderWatcher?
    private var searchingFiles = false
    private var refreshTask: Task<Void, Never>?
    private var catalogTask: Task<Void, Never>?
    private var projectsTask: Task<Void, Never>?
    private var lastRefresh: Date?
    private(set) var applications: [QuickApplication] = []
    private(set) var projects: [URL] = []
    private(set) var frecency: [String: QuickFrecencyEntry] = [:]
    private(set) var workspaceUnavailable = false
    var catalogLoading: Bool { catalogTask != nil || projectsTask != nil }
    var projectsLoading: Bool { projectsTask != nil }
    var building: Bool { indexedCount != nil }

    init(defaults: UserDefaults = .standard, workspace: URL = QuickCatalog.workspace,
         cache: URL = URL.cachesDirectory.appendingPathComponent("QuintBar/QuickTools", isDirectory: true),
         loadApplications: @escaping @Sendable (Bool) -> [QuickApplication] = { QuickCatalog.applications(standardOnly: $0) }) {
        self.defaults = defaults
        self.loadApplications = loadApplications
        self.workspace = workspace
        self.cacheDirectory = cache
        let v2URL = cache.appendingPathComponent("files-v2.sqlite")
        let legacyURL = cache.appendingPathComponent("files-v1.sqlite")
        if FileManager.default.fileExists(atPath: legacyURL.path) {
            try? FileManager.default.removeItem(at: legacyURL)
        }
        index = QuickFileIndex(url: v2URL)

        if let data = defaults.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode(QuickPreferences.self, from: data), saved.validationIssue() == nil {
            var current = saved
            var modified = false
            if !defaults.bool(forKey: Self.prefixMigrated), saved.filePrefix == "·" {
                current.filePrefix = QuickPreferences.defaultFilePrefix
                // Retain the old settings if a custom system keyword already owns the new prefix.
                if current.validationIssue() == nil {
                    modified = true
                } else {
                    current = saved
                }
            }
            if !defaults.bool(forKey: Self.homeScopeMigrated), current.folders.isEmpty {
                current.folders = QuickPreferences.defaultFolders
                modified = true
            }
            if modified, let data = try? JSONEncoder().encode(current) {
                defaults.set(data, forKey: Self.key)
            }
            preferences = current
        } else {
            preferences = QuickPreferences()
        }
        // Run migrations once so the user can still deliberately choose the old symbol or clear folders later.
        if !defaults.bool(forKey: Self.prefixMigrated) { defaults.set(true, forKey: Self.prefixMigrated) }
        if !defaults.bool(forKey: Self.homeScopeMigrated) { defaults.set(true, forKey: Self.homeScopeMigrated) }

        if let fData = defaults.data(forKey: Self.frecencyKey),
           let savedFrecency = try? JSONDecoder().decode([String: QuickFrecencyEntry].self, from: fData) {
            frecency = savedFrecency
        }

        if !preferences.folders.isEmpty {
            if let existing = try? index.summary(),
               existing.folders == preferences.folders,
               (existing.schemaVersion ?? 1) == QuickFileIndex.schemaVersion {
                summary = existing
            }
            // Files could have changed while QuintBar was closed. Refresh on first use, retaining a valid snapshot.
            stale = true
        }
    }

    func recordUse(for operation: QuickOperation, at date: Date = Date()) {
        guard let key = operation.frecencyKey else { return }
        var entry = frecency[key] ?? QuickFrecencyEntry(count: 0, lastUsed: date)
        entry.count = min(999, entry.count + 1)
        entry.lastUsed = date
        frecency[key] = entry
        if frecency.count > Self.frecencyLimit {
            let kept = frecency.sorted {
                if $0.value.lastUsed != $1.value.lastUsed { return $0.value.lastUsed > $1.value.lastUsed }
                return $0.value.count > $1.value.count
            }.prefix(Self.frecencyLimit)
            frecency = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
        }
        if let data = try? JSONEncoder().encode(frecency) {
            defaults.set(data, forKey: Self.frecencyKey)
        }
    }

    @discardableResult
    func update(_ next: QuickPreferences) -> String? {
        if let issue = next.validationIssue() { return issue }
        guard next != preferences else { return nil }
        let scopesChanged = next.folders != preferences.folders
        preferences = next
        if let data = try? JSONEncoder().encode(next) { defaults.set(data, forKey: Self.key) }
        if scopesChanged {
            cancelBuild()
            watcher = nil
            summary = nil
            indexIssue = nil
            stale = false
            lastBuildFinished = nil
            // A removed scope must not remain searchable, even during a failed rebuild.
            try? FileManager.default.removeItem(at: index.url)
            if !next.folders.isEmpty { rebuild() }
        }
        changed.send(.settings)
        return nil
    }

    func setFolders(_ urls: [URL]) {
        var next = preferences
        next.folders = QuickFileIndex.normalizedFolders(urls)
        update(next)
    }

    func setSearchingFiles(_ active: Bool) {
        guard active != searchingFiles else { return }
        searchingFiles = active
        guard active, !preferences.folders.isEmpty else { return }
        ensureWatcher()
        if (stale || watcher == nil || summary == nil) && !building { rebuild() }
    }

    private func ensureWatcher() {
        if watcher == nil {
            let cache = QuickFileIndex.physicalPath(cacheDirectory.path) ?? cacheDirectory.path
            let home = QuickPreferences.defaultHomeFolder
            watcher = QuickFolderWatcher(folders: preferences.folders, home: home, cache: cache) { [weak self] in
                self?.markStale()
            }
        }
    }

    private func markStale() {
        stale = true
        refreshTask?.cancel()
        guard searchingFiles else { return }
        let watchesHome = preferences.folders.contains(QuickPreferences.defaultHomeFolder)
        let cooldown: TimeInterval = watchesHome ? 15 : 0
        let remainingCooldown: TimeInterval
        if let lastBuildFinished, cooldown > 0 {
            remainingCooldown = max(0, cooldown + lastBuildFinished.timeIntervalSinceNow)
        } else {
            remainingCooldown = 0
        }
        let delay = max(watchesHome ? 2.5 : 1.0, remainingCooldown)
        refreshTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard let self, self.searchingFiles, self.stale, !self.building else { return }
            self.rebuild()
        }
    }

    func rebuild() {
        let folders = preferences.folders
        guard !folders.isEmpty else { return }
        cancelBuild()
        ensureWatcher()
        stale = false
        indexedCount = 0
        indexIssue = nil
        let version = generation
        let stage = QuickFileIndex(url: index.url.deletingLastPathComponent()
            .appendingPathComponent(".build-\(UUID().uuidString).sqlite"))
        indexTask = Task.detached(priority: .utility) { [weak self] in
            defer { try? FileManager.default.removeItem(at: stage.url) }
            do {
                let result = try stage.build(folders: folders) { [weak self] count in
                    Task { @MainActor in
                        guard let self, self.generation == version, self.building else { return }
                        self.indexedCount = count
                    }
                }
                try Task.checkCancellation()
                await self?.finishBuild(version, result: result, stage: stage.url, error: nil)
            } catch {
                guard !Task.isCancelled else { return }
                await self?.finishBuild(version, result: nil, stage: stage.url, error: error.localizedDescription)
            }
        }
    }

    private func finishBuild(_ version: Int, result: QuickFileIndex.Summary?, stage: URL, error: String?) {
        guard version == generation else { return }
        lastBuildFinished = Date()
        if let result, result.folders == preferences.folders, rename(stage.path, index.url.path) == 0 {
            summary = result
            if result.skipped > 0 {
                indexIssue = "有 \(result.skipped) 个位置无法读取，已跳过。请检查文件夹是否存在并允许访问。"
            }
        } else {
            indexIssue = error ?? "无法保存文件索引，请检查可用磁盘空间并重试。"
        }
        indexTask = nil
        indexedCount = nil
        changed.send(.files)
        if stale { markStale() }
    }

    func cancelBuild() {
        generation += 1
        indexTask?.cancel()
        indexTask = nil
        indexedCount = nil
        refreshTask?.cancel()
        refreshTask = nil
    }

    func refreshCatalog(force: Bool = false) {
        projectsTask?.cancel()
        let root = workspace
        projectsTask = Task.detached(priority: .userInitiated) { [weak self] in
            let paths = try? QuickCatalog.projects(in: root)
            await self?.receiveProjects(paths)
        }
        guard force || (catalogTask == nil && (lastRefresh?.timeIntervalSinceNow ?? -60) < -30) else { return }
        catalogTask?.cancel()
        let firstLoad = applications.isEmpty
        catalogTask = Task.detached(priority: .userInitiated) { [weak self, loadApplications] in
            if firstLoad {
                let installed = loadApplications(true)
                await self?.receiveApplications(installed, complete: false)
            }
            guard !Task.isCancelled else { return }
            let all = loadApplications(false)
            await self?.receiveApplications(all, complete: true)
        }
    }

    private func receiveProjects(_ paths: [URL]?) {
        guard !Task.isCancelled else { return }
        projects = paths ?? []
        workspaceUnavailable = paths == nil
        projectsTask = nil
        changed.send(.projects)
    }

    private func receiveApplications(_ values: [QuickApplication], complete: Bool) {
        guard !Task.isCancelled else { return }
        applications = values
        if complete {
            lastRefresh = Date()
            catalogTask = nil
        }
        changed.send(.applications)
    }

    func stop() {
        cancelBuild()
        watcher = nil
        projectsTask?.cancel()
        catalogTask?.cancel()
        projectsTask = nil
        catalogTask = nil
    }
}

/// Coalesces changes when the launcher is in use and ignores noisy system/cache/hidden paths
/// so watching the entire home directory never triggers continuous rebuild loops.
private final class QuickFolderWatcher {
    private final class Callback {
        let folders: [String]
        let home: String
        let cache: String
        let changed: @MainActor () -> Void
        init(folders: [String], home: String, cache: String, changed: @escaping @MainActor () -> Void) {
            self.folders = folders
            self.home = home
            self.cache = cache
            self.changed = changed
        }
    }

    private let stream: FSEventStreamRef

    init?(folders: [String], home: String, cache: String, changed: @escaping @MainActor () -> Void) {
        let callback = Callback(folders: folders, home: home, cache: cache, changed: changed)
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(callback).toOpaque(),
            retain: { value in
                guard let value else { return nil }
                _ = Unmanaged<Callback>.fromOpaque(value).retain()
                return value
            }, release: { value in
                if let value { Unmanaged<Callback>.fromOpaque(value).release() }
            }, copyDescription: nil)
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagIgnoreSelf | kFSEventStreamCreateFlagWatchRoot)
        let latency: CFTimeInterval = folders.contains(home) ? 2.0 : 0.8
        guard let stream = withExtendedLifetime(callback, {
            FSEventStreamCreate(nil, { _, context, numEvents, eventPaths, _, _ in
                guard let context, numEvents > 0 else { return }
                let callback = Unmanaged<Callback>.fromOpaque(context).takeUnretainedValue()
                let paths = eventPaths.assumingMemoryBound(to: UnsafeMutablePointer<CChar>.self)
                var relevant = false
                for index in 0..<numEvents {
                    let path = String(cString: paths[index])
                    if !QuickFileIndex.shouldIgnoreEventPath(path, folders: callback.folders,
                                                             home: callback.home, cache: callback.cache) {
                        relevant = true
                        break
                    }
                }
                guard relevant else { return }
                MainActor.assumeIsolated { callback.changed() }
            }, &context, folders as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, flags)
        }) else { return nil }
        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, .main)
        guard FSEventStreamStart(stream) else { return nil }
    }

    deinit {
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}
