import Combine
import CoreServices
import Foundation

@MainActor final class QuickToolsStore: ObservableObject {
    private static let key = "quickTools.preferences.v1"
    private static let prefixMigrated = "quickTools.didMigrateFilePrefix"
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
    private var indexTask: Task<Void, Never>?
    private var generation = 0
    private var stale = false
    private var watcher: QuickFolderWatcher?
    private var searchingFiles = false
    private var refreshTask: Task<Void, Never>?
    private var catalogTask: Task<Void, Never>?
    private var projectsTask: Task<Void, Never>?
    private var lastRefresh: Date?
    private(set) var applications: [QuickApplication] = []
    private(set) var projects: [URL] = []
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
        index = QuickFileIndex(url: cache.appendingPathComponent("files-v1.sqlite"))
        if let data = defaults.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode(QuickPreferences.self, from: data), saved.validationIssue() == nil {
            var current = saved
            if !defaults.bool(forKey: Self.prefixMigrated), saved.filePrefix == "·" {
                current.filePrefix = QuickPreferences.defaultFilePrefix
                // Retain the old settings if a custom system keyword already owns the new prefix.
                if current.validationIssue() == nil, let data = try? JSONEncoder().encode(current) {
                    defaults.set(data, forKey: Self.key)
                } else {
                    current = saved
                }
            }
            preferences = current
        } else {
            preferences = QuickPreferences()
        }
        // Run once, so the user can still deliberately choose the old symbol later.
        if !defaults.bool(forKey: Self.prefixMigrated) { defaults.set(true, forKey: Self.prefixMigrated) }
        if !preferences.folders.isEmpty {
            if let existing = try? index.summary(), existing.folders == preferences.folders { summary = existing }
            // Files could have changed while QuintBar was closed. Refresh on first use, retaining a valid snapshot.
            stale = true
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
        if (stale || watcher == nil) && !building { rebuild() }
    }

    private func ensureWatcher() {
        if watcher == nil {
            watcher = QuickFolderWatcher(folders: preferences.folders) { [weak self] in
                self?.markStale()
            }
        }
    }

    private func markStale() {
        stale = true
        refreshTask?.cancel()
        guard searchingFiles else { return }
        refreshTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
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

/// Coalesce changes when the launcher is in use. While it is closed, only mark the snapshot stale.
private final class QuickFolderWatcher {
    private final class Callback {
        let changed: @MainActor () -> Void
        init(_ changed: @escaping @MainActor () -> Void) { self.changed = changed }
    }

    private let stream: FSEventStreamRef

    init?(folders: [String], changed: @escaping @MainActor () -> Void) {
        let callback = Callback(changed)
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(callback).toOpaque(),
            retain: { value in
                guard let value else { return nil }
                _ = Unmanaged<Callback>.fromOpaque(value).retain()
                return value
            }, release: { value in
                if let value { Unmanaged<Callback>.fromOpaque(value).release() }
            }, copyDescription: nil)
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagIgnoreSelf | kFSEventStreamCreateFlagWatchRoot)
        guard let stream = withExtendedLifetime(callback, {
            FSEventStreamCreate(nil, { _, context, _, _, _, _ in
                guard let context else { return }
                let callback = Unmanaged<Callback>.fromOpaque(context).takeUnretainedValue()
                MainActor.assumeIsolated { callback.changed() }
            }, &context, folders as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.8, flags)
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
