import Foundation

extension QuickToolsTests {
    static func fileEvents() async throws {
        let store = QuickToolsStore(defaults: defaults, workspace: workspace, cache: cache)
        defer { store.stop() }
        store.setSearchingFiles(true)
        try await wait { !store.building }
        let before = store.summary?.count ?? 0
        let added = files.appendingPathComponent("new-file.pdf")
        let touch = Process()
        touch.executableURL = URL(fileURLWithPath: "/usr/bin/touch")
        touch.arguments = [added.path]
        try touch.run()
        touch.waitUntilExit()
        try await wait { store.summary?.count == before + 1 }
        check(try store.index.search("new-file", folders: [files.path]) == [added], "目录变化触发刷新")
        print("PASS 目录变更通知与自动刷新")
    }

    static func indexing() async throws {
        let extra = root.appendingPathComponent("files-other", isDirectory: true)
        let nested = files.appendingPathComponent("folder", isDirectory: true)
        try fm.createDirectory(at: extra, withIntermediateDirectories: true)
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        let outside = extra.appendingPathComponent("outside.txt")
        let unusual = nested.appendingPathComponent("Café 测试 100%_\"*\".txt")
        for url in [outside, unusual, files.appendingPathComponent(".hidden")] { try Data().write(to: url) }
        try fm.createSymbolicLink(at: files.appendingPathComponent("alias"), withDestinationURL: outside)
        try fm.createSymbolicLink(at: files.appendingPathComponent("alias-dir"), withDestinationURL: extra)
        check(!QuickFileIndex.contains(outside.path, in: files.path), "文件夹边界")
        let store = QuickToolsStore(defaults: defaults, workspace: workspace, cache: cache)
        defer { store.stop() }
        store.setFolders([files, nested, files])
        try await wait { !store.building }
        check(store.summary?.count == 2 && store.preferences.folders == [files.path], "范围去重，跳过隐藏文件和符号链接")
        let index = store.index
        let attributes = try fm.attributesOfItem(atPath: index.url.path)
        check(attributes[.posixPermissions] as? Int == 0o600, "文件名缓存仅当前用户可读写")
        func hits(_ term: String) throws -> [URL] { try index.search(term, folders: store.preferences.folders) }
        for term in ["Café", "CAFE", "测试", "测试 1", "%", "_", "\"*\"", "100%"] {
            check(try hits(term) == [unusual], "字面搜索 \(term)")
        }
        check(try hits("outside").isEmpty, "不跨范围")
        check(try hits("* OR 1=1").isEmpty, "搜索文本不会被解释为语句")
        check(try index.search("", folders: [extra.path]).isEmpty, "范围不一致时不读旧索引")
        let original = store.preferences
        var edited = original
        edited.filePrefix = "!"
        edited.projectMode = .shared
        edited.keywords["lock"] = "secure"
        edited.disabled.insert(.logout)
        edited.confirmations["sleep"] = true
        edited.exclusions.append("Fixture*")
        check(store.update(edited) == nil && !store.building, "非范围设置无需重建索引")
        var invalid = edited
        invalid.filePrefix = ""
        check(store.update(invalid) != nil && store.preferences == edited, "无效输入保持原设置")
        let restored = QuickToolsStore(defaults: defaults, workspace: workspace, cache: cache)
        check(restored.preferences == edited, "设置跨重启保留")
        check(restored.summary == store.summary, "重启恢复索引")
        restored.stop()
        store.update(original)
        try fm.removeItem(at: unusual)
        check(try hits("cafe").isEmpty, "已删除文件不显示")
        try fm.createSymbolicLink(at: unusual, withDestinationURL: outside)
        check(try hits("cafe").isEmpty, "索引后改成外部符号链接不显示")
        store.rebuild()
        store.setFolders([extra])
        check(store.summary == nil, "切换范围立即丢弃快照")
        try await wait { !store.building }
        check(try hits("outside") == [outside], "只发布最新构建")
        check(try hits("quintbar").isEmpty, "旧目录不可搜索")
        store.setFolders([])
        check(!fm.fileExists(atPath: index.url.path), "移除全部范围时删除索引")
        store.setFolders([files])
        try await wait { !store.building }
        print("PASS 本地持久索引、范围变更、异步取消、Unicode 和字面搜索")
    }
}
