import AppKit
import Combine

@MainActor final class QuickToolsPanel: NSObject, NSWindowDelegate, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private(set) var window: QuickToolsWindow?
    private(set) var results: [QuickResult] = []
    private(set) var selected = 0
    private(set) var confirmation: QuickOperation?
    private var store: QuickToolsStore?
    private var observation: AnyCancellable?
    private var search: Task<Void, Never>?
    private var waiting = false
    private var resolvingDisks = false
    private var showingFallbackFiles = false
    private enum PendingKey { case enter, space, preview, menu }
    private var pending: PendingKey?
    private var movedSelection = false
    private var menu: NSMenu?
    private var menuOperations: [QuickOperation] = []
    private var openSettings: (() -> Void)?
    private var failure: ((String) -> Void)?
    var execute: (QuickOperation, QuickPreferences) async throws -> Void = QuickExecutor.perform
    var presentMenu: (NSMenu, NSPoint, NSView) -> Void = { menu, point, view in
        menu.popUp(positioning: menu.items.first, at: point, in: view)
    }
    var visible: Bool { window?.isVisible == true }

    func show(store: QuickToolsStore, screen: NSScreen?, settings: @escaping () -> Void, failure: @escaping (String) -> Void) {
        let panel = prepare(store: store, screen: screen, settings: settings, failure: failure)
        panel.orderFrontRegardless()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(panel.input)
    }

    func prepare(store: QuickToolsStore, screen: NSScreen?, settings: @escaping () -> Void,
                 failure: @escaping (String) -> Void) -> QuickToolsWindow {
        close()
        self.store = store
        openSettings = settings
        self.failure = failure
        let panel = QuickToolsWindow(on: screen)
        window = panel
        panel.delegate = self
        panel.input.delegate = self
        panel.table.delegate = self
        panel.table.dataSource = self
        panel.keyHandler = { [weak self] in self?.handle($0) == true }
        panel.previewContextMenuHandler = { [weak self] point, view in
            self?.showPreviewContextMenu(at: point, in: view)
        }
        panel.table.clicked = { [weak self] row, menu in
            guard let self, self.results.indices.contains(row) else { return }
            self.select(row)
            if menu { self.showMenu() } else { self.choose() }
        }
        panel.logo.target = self
        panel.logo.action = #selector(settingsPressed)
        panel.cancelButton.target = self
        panel.cancelButton.action = #selector(cancelConfirmation)
        panel.confirmButton.target = self
        panel.confirmButton.action = #selector(confirm)
        observation = store.changed.sink { [weak self] change in self?.sourceChanged(change) }
        store.refreshCatalog()
        refresh()
        return panel
    }

    func windowDidResignKey(_ notification: Notification) {
        if menu == nil { close() }
    }

    func close() {
        search?.cancel()
        search = nil
        observation = nil
        store?.setSearchingFiles(false)
        store = nil
        menu?.cancelTracking()
        menu = nil
        menuOperations = []
        confirmation = nil
        results = []
        selected = 0
        waiting = false
        showingFallbackFiles = false
        movedSelection = false
        pending = nil
        openSettings = nil
        failure = nil
        let panel = window
        window = nil
        panel?.delegate = nil
        panel?.input.delegate = nil
        panel?.table.delegate = nil
        panel?.table.dataSource = nil
        panel?.hidePreview()
        panel?.orderOut(nil)
        panel?.close()
    }

    func controlTextDidChange(_ obj: Notification) {
        // The input method owns Return, arrows and Space until the marked text is committed.
        if (window?.input.currentEditor() as? NSTextView)?.hasMarkedText() == true { return }
        refresh()
    }

    private func sourceChanged(_ change: QuickToolsStore.Change) {
        guard let store, let window, !resolvingDisks,
              (window.input.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
        let query = QuickQuery(window.input.stringValue, preferences: store.preferences)
        switch change {
        case .settings: break
        case .files: guard query.searchesFiles || showingFallbackFiles else { return }
        case .applications: guard query.scope == .general, !query.empty else { return }
        case .projects: guard query.scope != .files, !query.empty else { return }
        }
        refresh(keepingSelection: true)
    }

    private func refresh(keepingSelection: Bool = false) {
        guard let window, let store else { return }
        if keepingSelection && (confirmation != nil || window.previewing || menu != nil) { return }
        resolvingDisks = false
        let prefs = store.preferences
        let query = QuickQuery(window.input.stringValue, preferences: prefs)
        store.setSearchingFiles(query.searchesFiles)
        let placeholder = prefs.projectMode == .direct
            ? "搜索应用、项目、指令，或 \(prefs.filePrefix) 搜文件"
            : "搜索应用、指令，或 \(prefs.filePrefix) 搜文件"
        window.setPlaceholder(placeholder)
        search?.cancel()
        search = nil
        waiting = false
        showingFallbackFiles = false
        confirmation = nil
        if !keepingSelection {
            pending = nil
            movedSelection = false
            selected = 0
            results = []
            window.hidePreview()
        }
        if query.empty {
            window.showResults(count: 0, message: "")
            return
        }
        let targetRequest = QuickSearch.targetRequest(query, preferences: prefs)
        let needsRunning = QuickSearch.needsRunningApps(query, preferences: prefs)
        let needsVolumes = QuickSearch.needsVolumes(query, preferences: prefs)
        let running = needsRunning ? QuickCatalog.runningApplications() : []
        let apps = store.applications, projects = store.projects, frecency = store.frecency
        let index = query.searchesFiles && store.summary != nil ? store.index : nil

        if index == nil && !needsVolumes {
            var values = QuickSearch.results(query, preferences: prefs, applications: apps,
                                             projects: projects, running: running, frecency: frecency)
            // Smart empty-miss fallback: when general search yields nothing (or explicit file type hint)
            // and isn't a command target filter, seamlessly search indexed files or offer quick jump.
            let shouldTryFallback = query.scope == .general
                && targetRequest == nil
                && !prefs.folders.isEmpty
                && (values.isEmpty || (query.hasFileTypeHint && values.allSatisfy { $0.category == "文件" }))
                && !store.catalogLoading

            if shouldTryFallback && store.summary != nil {
                let fallbackIndex = store.index
                waiting = true
                if !keepingSelection { window.beginLookup() }
                search = Task.detached(priority: .userInitiated) { [weak self] in
                    do {
                        try await Task.sleep(for: .milliseconds(20))
                        let fileHits = try fallbackIndex.searchHits(query.term, folders: prefs.folders)
                        try Task.checkCancellation()
                        let fileQuery = QuickQuery(prefs.filePrefix + query.term, preferences: prefs)
                        let fileResults = QuickSearch.results(fileQuery, preferences: prefs, fileHits: fileHits)
                        await self?.publish(fileResults, query: query, error: nil, fallbackFiles: !fileResults.isEmpty)
                    } catch {
                        if !Task.isCancelled { await self?.publish([], query: query, error: nil) }
                    }
                }
                return
            }
            if shouldTryFallback && store.summary == nil && values.isEmpty && query.term.count >= 2 {
                values = [QuickResult(title: "在用户目录文件中搜索「\(query.term)」",
                                      subtitle: "按回车建立或刷新索引，切换至 \(prefs.filePrefix)\(query.term)",
                                      icon: "doc.text.magnifyingglass",
                                      operation: .complete(prefs.filePrefix + query.term))]
            }
            publish(values, query: query, error: nil)
            return
        }

        waiting = true
        if !keepingSelection { window.beginLookup() }
        search = Task.detached(priority: .userInitiated) { [weak self] in
            do {
                if index != nil { try await Task.sleep(for: .milliseconds(15)) }
                let fileHits = try index?.searchHits(query.term, folders: prefs.folders) ?? []
                let volumes = needsVolumes ? QuickCatalog.volumes() : []
                try Task.checkCancellation()
                let values = QuickSearch.results(query, preferences: prefs, applications: apps, projects: projects,
                                                 fileHits: fileHits, running: running, volumes: volumes,
                                                 frecency: frecency)
                await self?.publish(values, query: query, error: nil)
            } catch {
                if !Task.isCancelled { await self?.publish([], query: query, error: error.localizedDescription) }
            }
        }
    }

    private func publish(_ values: [QuickResult], query: QuickQuery, error: String?, fallbackFiles: Bool = false) {
        guard !Task.isCancelled, let window, let store, confirmation == nil, !window.previewing, menu == nil,
              query == QuickQuery(window.input.stringValue, preferences: store.preferences) else { return }
        let old = movedSelection && results.indices.contains(selected) ? results[selected].operation : nil
        results = values
        showingFallbackFiles = fallbackFiles
        selected = old.flatMap { previous in values.firstIndex(where: { $0.operation == previous }) } ?? 0
        waiting = false
        var message = "没有匹配的结果"
        if let error {
            message = error
        } else if query.searchesFiles && store.building {
            waiting = true
            if let count = store.indexedCount, count > 0 {
                message = "正在建立文件索引 · 已扫描 \(count.formatted()) 项…"
            } else {
                message = "正在建立文件索引…"
            }
        } else if query.searchesFiles && store.summary == nil {
            message = store.indexIssue ?? "未建立文件索引，按 ⌘R 重建或点击右上角图标设置。"
        } else if let target = QuickSearch.targetRequest(query, preferences: store.preferences)?.command {
            message = target == .eject ? "没有匹配的可推出磁盘" : "没有匹配的运行中应用"
        } else if (query.scope == .general && store.catalogLoading) ||
                    (query.scope == .projects && store.projectsLoading) {
            waiting = true
            message = "正在搜索…"
        } else if query.scope == .projects && store.workspaceUnavailable {
            message = "无法访问 ~/workspace，请检查目录是否存在。"
        } else if query.searchesFiles, let issue = store.indexIssue {
            message = issue
        }
        let fallbackNote = fallbackFiles ? "已自动从文件索引匹配 \(values.count) 项" : nil
        window.showResults(count: results.count, message: message, fileQuery: query.fileQuery, fallbackNote: fallbackNote)
        if !values.isEmpty {
            window.table.selectRowIndexes(IndexSet(integer: selected), byExtendingSelection: false)
            window.table.scrollRowToVisible(selected)
            window.showFileKeys(for: results[selected].operation, navigating: movedSelection,
                                searchingFiles: query.searchesFiles)
        }
        // A fast key belongs to this exact query only. Never queue a system command.
        if let key = pending, let first = results.first {
            pending = nil
            switch key {
            case .enter:
                switch first.operation {
                case .launch, .project, .reveal: choose()
                default: break
                }
            case .space:
                if let operation = first.operation.space { request(operation) }
            case .preview:
                if case .reveal(let url) = first.operation { preview(url) }
            case .menu:
                showMenu()
            }
        }
        if !waiting { pending = nil }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { results.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard results.indices.contains(row) else { return nil }
        let id = NSUserInterfaceItemIdentifier("QuickResultCell")
        let cell = tableView.makeView(withIdentifier: id, owner: nil) as? QuickResultCell ?? QuickResultCell(frame: .zero)
        cell.identifier = id
        cell.configure(results[row], row: row, selected: row == selected)
        return cell
    }

    private func select(_ index: Int) {
        guard let window, let store, results.indices.contains(index) else { return }
        let previous = selected
        selected = index
        movedSelection = true
        pending = nil
        let query = QuickQuery(window.input.stringValue, preferences: store.preferences)
        window.showFileKeys(for: results[index].operation, navigating: true, searchingFiles: query.searchesFiles)
        window.table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        window.table.scrollRowToVisible(index)
        for row in [previous, index] {
            let cell = window.table.view(atColumn: 0, row: row, makeIfNecessary: false) as? QuickResultCell
            cell?.highlight(row == selected, row: row)
        }
        if window.previewing {
            if case .preview(let url) = results[index].operation.space { preview(url) }
            else { dismissPreview() }
        }
    }

    private func autocompleteSelected() -> Bool {
        guard let window, let store, results.indices.contains(selected) else { return false }
        let op = results[selected].operation
        let replacement: String?
        switch op {
        case .complete(let text):
            replacement = text
        case .system(let cmd):
            replacement = store.preferences.keyword(cmd)
        case .running(let cmd, _), .eject(let cmd, _):
            replacement = store.preferences.keyword(cmd) + " "
        case .project(let url):
            let prefix = store.preferences.projectMode == .shared
                ? store.preferences.filePrefix
                : (store.preferences.projectMode == .custom ? store.preferences.projectPrefix : "")
            replacement = prefix + url.lastPathComponent
        case .reveal(let url):
            replacement = store.preferences.filePrefix + url.lastPathComponent
        default:
            replacement = nil
        }
        guard let replacement else { return false }
        window.input.stringValue = replacement
        window.input.currentEditor()?.selectedRange = NSRange(location: (replacement as NSString).length, length: 0)
        refresh()
        return true
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard let window, let store, event.type == .keyDown else { return false }
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if modifiers == .command, key == "w" { close(); return true }
        if modifiers.isEmpty, event.keyCode == 53 {
            if confirmation != nil { cancelConfirmation() }
            else if window.previewing { dismissPreview() }
            else { close() }
            return true
        }
        let enter = event.keyCode == 36 || event.keyCode == 76
        if confirmation != nil {
            if modifiers == .command, enter, !event.isARepeat { confirm() }
            return true
        }
        if modifiers == .command {
            if key == "t", window.previewing, let url = window.previewedURL {
                if QuickOperation.isSupportedImageFile(url) {
                    if !event.isARepeat { request(.builtinTool(.imageTranslation, [url])) }
                    return true
                } else if QuickOperation.isSupportedPDFFile(url) {
                    if !event.isARepeat { request(.builtinTool(.pdfTools, [url])) }
                    return true
                }
            }
            if key == "," { settingsPressed(); return true }
            if key == "y",
               QuickQuery(window.input.stringValue, preferences: store.preferences).searchesFiles || showingFallbackFiles {
                if event.isARepeat { return true }
                if window.previewing { dismissPreview() }
                else if results.isEmpty && waiting { pending = .preview }
                else if results.indices.contains(selected), case .reveal(let url) = results[selected].operation {
                    preview(url)
                }
                return true
            }
            if key == "r" {
                if !event.isARepeat {
                    store.refreshCatalog(force: true)
                    if QuickQuery(window.input.stringValue, preferences: store.preferences).searchesFiles || showingFallbackFiles {
                        store.rebuild()
                    }
                    refresh()
                }
                return true
            }
            if let digit = Int(key), (1...9).contains(digit) {
                if !event.isARepeat, results.indices.contains(digit - 1) { select(digit - 1); choose() }
                return true
            }
        }
        guard modifiers.isEmpty else { return false }
        switch event.keyCode {
        case 48:
            // Tab autocompletes the selected command/item like Alfred.
            if !event.isARepeat, !window.previewing { return autocompleteSelected() }
            return false
        case 42:
            // Chinese input sources can turn the initial backslash into a punctuation mark.
            guard window.input.stringValue.isEmpty, store.preferences.filePrefix == QuickPreferences.defaultFilePrefix,
                  ["\\", "、", "＼"].contains(key), let editor = window.input.currentEditor() as? NSTextView else { return false }
            editor.insertText(QuickPreferences.defaultFilePrefix, replacementRange: editor.selectedRange())
            return true
        case 125, 126:
            select(min(max(0, selected + (event.keyCode == 125 ? 1 : -1)), results.count - 1))
            return true
        case 36, 76:
            if !event.isARepeat {
                if results.isEmpty && waiting { pending = .enter } else { choose() }
            }
            return true
        case 49:
            if window.previewing { if !event.isARepeat { dismissPreview() }; return true }
            let query = QuickQuery(window.input.stringValue, preferences: store.preferences)
            // While typing, even an already highlighted file or shared-prefix project must
            // leave Space to the field editor. Arrow navigation explicitly selects a result.
            if (query.searchesFiles || showingFallbackFiles) && (!movedSelection || results.isEmpty) { return false }
            if waiting && results.isEmpty && query.scope != .general && !query.term.isEmpty {
                if !event.isARepeat { pending = .space }
                return true
            }
            guard results.indices.contains(selected), let operation = results[selected].operation.space else { return false }
            if !event.isARepeat { request(operation) }
            return true
        case 124:
            if let editor = window.input.currentEditor(), editor.selectedRange.location != (editor.string as NSString).length { return false }
            if waiting && results.isEmpty {
                if !event.isARepeat { pending = .menu }
                return true
            }
            guard results.indices.contains(selected), !results[selected].operation.menu.isEmpty else { return false }
            if !event.isARepeat { showMenu() }
            return true
        default: return false
        }
    }

    private func choose() {
        guard results.indices.contains(selected) else { return }
        request(results[selected].operation)
    }

    private func showMenu() {
        guard let window, results.indices.contains(selected) else { return }
        let items = results[selected].operation.menu
        guard !items.isEmpty else { return }
        let popup = NSMenu()
        menu = popup
        menuOperations = items.map(\.operation)
        for (index, action) in items.enumerated() {
            let item = popup.addItem(withTitle: action.title, action: #selector(menuItemPressed(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.image = NSImage(systemSymbolName: action.icon, accessibilityDescription: nil)
        }
        let rect = window.table.rect(ofRow: selected)
        let point = NSPoint(x: rect.maxX - 72, y: rect.midY)
        let wasKey = window.isKeyWindow
        presentMenu(popup, point, window.table)
        menu = nil
        menuOperations = []
        if self.window === window && wasKey && !window.isKeyWindow { close() }
    }

    private func showPreviewContextMenu(at point: NSPoint, in view: NSView) {
        guard let window, window.previewing, let url = window.previewedURL else { return }
        var prioritized: [(title: String, icon: String, operation: QuickOperation)] = []
        var standard: [(title: String, icon: String, operation: QuickOperation)] = []
        for entry in QuickOperation.reveal(url).menu {
            if case .preview = entry.operation { continue }
            if case .builtinTool = entry.operation {
                prioritized.append(entry)
            } else {
                standard.append(entry)
            }
        }
        let popup = NSMenu(title: "预览操作")
        menu = popup
        menuOperations = []
        func append(_ entry: (title: String, icon: String, operation: QuickOperation)) {
            let index = menuOperations.count
            menuOperations.append(entry.operation)
            let item = popup.addItem(withTitle: entry.title, action: #selector(menuItemPressed(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.image = NSImage(systemSymbolName: entry.icon, accessibilityDescription: nil)
        }
        for entry in prioritized { append(entry) }
        if !prioritized.isEmpty && !standard.isEmpty { popup.addItem(.separator()) }
        for entry in standard { append(entry) }
        if popup.numberOfItems > 0 { popup.addItem(.separator()) }
        let closeItem = popup.addItem(withTitle: "关闭预览", action: #selector(closePreviewFromMenu), keyEquivalent: "")
        closeItem.target = self
        closeItem.image = NSImage(systemSymbolName: "xmark.circle", accessibilityDescription: nil)

        let wasKey = window.isKeyWindow
        presentMenu(popup, point, view)
        menu = nil
        menuOperations = []
        if self.window === window && wasKey && !window.isKeyWindow { close() }
    }

    @objc private func closePreviewFromMenu() {
        dismissPreview()
    }

    @objc private func menuItemPressed(_ sender: NSMenuItem) {
        guard menuOperations.indices.contains(sender.tag) else { return }
        request(menuOperations[sender.tag])
    }

    private func preview(_ url: URL) {
        guard let store, QuickFileIndex.currentFile(url, folders: store.preferences.folders) else {
            failure?("文件已移动或不在搜索范围内。")
            return
        }
        window?.showPreview(url)
    }

    private func dismissPreview() {
        window?.hidePreview()
        resumeEditing()
    }

    private func resumeEditing() {
        guard let window, let store else { return }
        window.makeFirstResponder(window.input)
        let end = (window.input.stringValue as NSString).length
        window.input.currentEditor()?.selectedRange = NSRange(location: end, length: 0)
        let query = QuickQuery(window.input.stringValue, preferences: store.preferences)
        let fallbackNote = showingFallbackFiles ? "已自动从文件索引匹配 \(results.count) 项" : nil
        window.showResults(count: results.count, message: "", fileQuery: query.fileQuery, fallbackNote: fallbackNote)
        if results.indices.contains(selected) {
            window.table.scrollRowToVisible(selected)
            window.showFileKeys(for: results[selected].operation, navigating: movedSelection,
                                searchingFiles: query.searchesFiles)
        }
        refresh(keepingSelection: true)
    }

    @objc private func settingsPressed() {
        let action = openSettings
        close()
        action?()
    }

    private func request(_ operation: QuickOperation) {
        guard let window, let store else { return }
        let prefs = store.preferences
        if results.indices.contains(selected), case .reveal(let url) = results[selected].operation,
           !QuickFileIndex.currentFile(url, folders: prefs.folders) {
            failure?("文件已移动或不在搜索范围内。")
            refresh()
            return
        }
        switch operation {
        case .preview(let url):
            preview(url)
            return
        case .settings:
            settingsPressed()
            return
        case .complete(let value):
            window.input.stringValue = value
            window.input.currentEditor()?.selectedRange = NSRange(location: (value as NSString).length, length: 0)
            refresh()
            return
        case .system(.quitAll):
            let targets = QuickSearch.eligibleApps(QuickCatalog.runningApplications(), command: .quitAll)
            guard !targets.isEmpty else {
                results = []
                window.showResults(count: 0, message: "没有可退出的应用")
                return
            }
            request(.running(.quitAll, targets))
            return
        case .system(.ejectAll):
            search?.cancel()
            resolvingDisks = true
            results = []
            window.showResults(count: 0, message: "正在检查可推出的卷…")
            search = Task.detached(priority: .userInitiated) { [weak self] in
                let disks = QuickCatalog.volumes().filter { $0.matches(prefs) }
                await self?.requestEjectAll(disks)
            }
            return
        default: break
        }
        if let command = operation.command, prefs.confirms(command) {
            var title = command.label.title
            var warning = command.warning
            let names: [String]
            switch operation {
            case .running(_, let targets): names = targets.map(\.name)
            case .eject(_, let targets): names = targets.map(\.name)
            default: names = []
            }
            if names.count == 1 { title += " · " + names[0] }
            if names.count > 1 {
                title += "（\(names.count) 项）"
                warning += " " + names.joined(separator: "、")
            }
            confirmation = operation
            window.showConfirmation(title: title, warning: warning)
            return
        }
        perform(operation)
    }

    private func requestEjectAll(_ disks: [QuickVolume]) {
        guard !Task.isCancelled, let window else { return }
        resolvingDisks = false
        guard !disks.isEmpty else {
            window.showResults(count: 0, message: "当前范围内没有可推出的卷")
            return
        }
        request(.eject(.ejectAll, disks))
    }

    @objc private func cancelConfirmation() {
        confirmation = nil
        resumeEditing()
    }

    @objc private func confirm() {
        guard let confirmation else { return }
        perform(confirmation)
    }

    private func perform(_ operation: QuickOperation) {
        guard let store else { return }
        store.recordUse(for: operation)
        let prefs = store.preferences, failed = failure, run = execute
        close()
        Task {
            do { try await run(operation, prefs) }
            catch { failed?(error.localizedDescription) }
        }
    }
}
