import Foundation
import SQLite3

extension QuickToolsTests {
    static func prefixUpgrade() throws {
        let key = "quickTools.preferences.v1"
        for prefix in ["·", "!", "~", "\\"] {
            let suite = domain + "." + UUID().uuidString
            let prefs = UserDefaults(suiteName: suite)!
            defer { prefs.removePersistentDomain(forName: suite) }
            var saved = QuickPreferences()
            saved.filePrefix = prefix
            saved.projectMode = .shared
            saved.folders = [files.path]
            saved.keywords["lock"] = "secure"
            saved.disabled = [.shutdown]
            prefs.set(try JSONEncoder().encode(saved), forKey: key)
            let store = QuickToolsStore(defaults: prefs, workspace: workspace, cache: cache)
            defer { store.stop() }
            if prefix == "·" { saved.filePrefix = "\\" }
            check(store.preferences == saved, "只迁移旧文件前缀并保留其他设置")
            let fromDisk = try JSONDecoder().decode(QuickPreferences.self, from: prefs.data(forKey: key)!)
            check(fromDisk == saved, "前缀升级保存到本机")
            check(QuickQuery(saved.filePrefix + "xx ppt", preferences: saved).scope == .shared, "共享项目前缀跟随")
            saved.filePrefix = "·"
            store.update(saved)
            let reopened = QuickToolsStore(defaults: prefs, workspace: workspace, cache: cache)
            check(reopened.preferences.filePrefix == "·", "之后主动选择的间隔号不会再次被替换")
            reopened.stop()
        }
        // Empty folders saved before home-scope migration should migrate once to ~, then respect user clearing.
        let suite = domain + ".home-migration"
        let prefs = UserDefaults(suiteName: suite)!
        defer { prefs.removePersistentDomain(forName: suite) }
        var emptySaved = QuickPreferences()
        emptySaved.folders = []
        prefs.set(try JSONEncoder().encode(emptySaved), forKey: key)
        let migrated = QuickToolsStore(defaults: prefs, workspace: workspace, cache: cache)
        check(migrated.preferences.folders == QuickPreferences.defaultFolders, "旧空目录配置一次迁移为整个用户目录")
        migrated.setFolders([])
        migrated.stop()
        let cleared = QuickToolsStore(defaults: prefs, workspace: workspace, cache: cache)
        check(cleared.preferences.folders.isEmpty, "用户之后主动清空目录不再被覆盖")
        cleared.stop()
        print("PASS 默认反斜杠、默认用户目录迁移和自定义前缀")
    }

    static func fileTerms() throws {
        let folder = root.appendingPathComponent("xx parent", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let names = [
            "xx.ppt", "XX 预算复盘.PPTX", "年度销售-xx-预算.pptm", "xx ppt.pdf", "xx.pptx.bak",
            "xx 预算.ppt.txt", "xx.pptx.zip", "季度汇报.PPTX", "市场部2026年预算.xlsx",
            "预算 2026 市场.docx", "2026市场报告.pdf", "My-report 2026-final.PDF",
            "Café 「示例」_100%\".txt", "draft notes.swift", "2026 市场.doc", "a-xx.csv",
            "旅游攻略.md", "银行流水2026.xlsx", "产品演示视频.mp4"
        ]
        let urls = names.map { folder.appendingPathComponent($0) }
        for (offset, url) in urls.enumerated() {
            try Data().write(to: url)
            try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(offset * 3600))],
                                 ofItemAtPath: url.path)
        }
        let index = QuickFileIndex(url: cache.appendingPathComponent("terms.sqlite"))
        var prefs = QuickPreferences()
        prefs.folders = [folder.path]
        let summary = try index.build(folders: prefs.folders)
        check(summary.schemaVersion == QuickFileIndex.schemaVersion, "写入 v2 索引结构")
        let slides = ["xx.ppt", "XX 预算复盘.PPTX", "年度销售-xx-预算.pptm"]
        var shared = prefs
        shared.projectMode = .shared
        let mixed = QuickSearch.results(QuickQuery("\\xx ppt", preferences: shared), preferences: shared,
                                        projects: [workspace.appendingPathComponent("xx ppt")], files: urls)
        check(Set(mixed.map(\.title)) == Set(slides), "指定文件类型时不混入同名项目")
        func verify(_ term: String, _ expected: [String], line: UInt = #line) throws {
            let query = QuickQuery("\\" + term, preferences: prefs)
            let indexed = try index.search(query.term, folders: prefs.folders)
            let displayed = QuickSearch.results(query, preferences: prefs, files: indexed)
            let independent = QuickSearch.results(query, preferences: prefs, files: urls)
            check(Set(indexed.map(\.lastPathComponent)) == Set(expected), "索引命中 \(term) \(indexed.map(\.lastPathComponent))", line: line)
            check(Set(independent.map(\.title)) == Set(expected) && displayed == independent,
                  "列表与索引一致 \(term)", line: line)
        }
        for pass in 0..<(summary.usesTrigrams ? 2 : 1) {
            if pass == 1 {
                // Simulate an existing index created on a SQLite runtime without FTS5 trigram.
                var db: OpaquePointer?
                check(sqlite3_open(index.url.path, &db) == SQLITE_OK, "打开测试索引")
                defer { sqlite3_close(db) }
                let sql = #"UPDATE metadata SET info=replace(info,'"usesTrigrams":true','"usesTrigrams":false')"#
                check(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK, "切换普通索引")
                check(try !index.summary().usesTrigrams, "普通检索分支")
            }
            for term in ["xx ppt", "x ppt", "PPT XX", " ＸＸ　ＰＰＴ  ", "xx    ppt", "xx\tppt"] {
                try verify(term, slides)
            }
            try verify("xx .ppt", ["xx.ppt"])
            try verify("xx pptx", ["XX 预算复盘.PPTX"])
            try verify("xx 销售   预算 ppt", ["年度销售-xx-预算.pptm"])
            try verify("ppt", slides + ["季度汇报.PPTX"])
            try verify("xx ppt pdf", ["xx ppt.pdf"])
            try verify("市场 预算", ["市场部2026年预算.xlsx", "预算 2026 市场.docx"])
            try verify("预算 2026 市场 excel", ["市场部2026年预算.xlsx"])
            try verify("市场 word", ["预算 2026 市场.docx", "2026 市场.doc"])
            try verify("FINAL report pdf", ["My-report 2026-final.PDF"])
            try verify("Café 100%\" 示例", ["Café 「示例」_100%\".txt"])
            try verify("notes .swift", ["draft notes.swift"])
            try verify("xx.ppt", ["xx.ppt", "xx.pptx.bak", "xx.pptx.zip"])
            try verify("xx pptx absent", [])
            try verify("xx\" OR ppt", [])
            // 汉语拼音与新类型词检索
            try verify("yusuan ppt", ["XX 预算复盘.PPTX", "年度销售-xx-预算.pptm"])
            try verify("ysfp", ["XX 预算复盘.PPTX"])
            try verify("shichang excel", ["市场部2026年预算.xlsx"])
            try verify("lvyou", ["旅游攻略.md"])
            try verify("luyou", ["旅游攻略.md"])
            try verify("yinhang", ["银行流水2026.xlsx"])
            try verify("shipin 视频", ["产品演示视频.mp4"])
            try verify("notes 代码", ["draft notes.swift"])
            try verify("ua", [])
            check(try index.search("xx ppt", folders: prefs.folders).first?.lastPathComponent == "xx.ppt", "名称完全匹配优先")
            check(try index.search("", folders: prefs.folders).first?.lastPathComponent == "产品演示视频.mp4", "空文件查询按修改时间倒序")
        }
        // Directory skip rules for home directory indexing
        let home = "/Users/tester"
        check(QuickFileIndex.shouldSkipDirectory(path: home + "/Library", name: "Library", root: home, home: home, cache: nil),
              "索引整个用户目录时跳过 ~/Library")
        check(!QuickFileIndex.shouldSkipDirectory(path: home + "/Library/Mobile Documents", name: "Mobile Documents",
                                                  root: home + "/Library/Mobile Documents", home: home, cache: nil),
              "显式选择 ~/Library 子目录时不跳过")
        check(QuickFileIndex.shouldSkipDirectory(path: home + "/workspace/app/node_modules", name: "node_modules",
                                                 root: home, home: home, cache: nil), "跳过 node_modules")
        check(QuickFileIndex.shouldIgnoreEventPath(home + "/Library/Caches/foo", folders: [home], home: home, cache: nil),
              "监听用户目录时忽略 ~/Library 变更")
        check(!QuickFileIndex.shouldIgnoreEventPath(home + "/Documents/plan.md", folders: [home], home: home, cache: nil),
              "监听用户目录时保留文档变更")
        check(QuickFileIndex.shouldIgnoreEventPath(home + "/workspace/app/node_modules/a.js", folders: [home], home: home, cache: nil),
              "监听用户目录时忽略 node_modules 变更")
        check(QuickFileIndex.shouldIgnoreEventPath(home + "/workspace/.git/index", folders: [home], home: home, cache: nil),
              "监听用户目录时忽略隐藏目录变更")
        let noisy = root.appendingPathComponent("many", isDirectory: true)
        try fm.createDirectory(at: noisy, withIntermediateDirectories: true)
        for i in 0..<200 {
            try Data().write(to: noisy.appendingPathComponent("xx\(i).txt"))
            try Data().write(to: noisy.appendingPathComponent("d\(i).pptx"))
        }
        let target = noisy.appendingPathComponent("2026 年新版 xx 销售汇报.pptx")
        try Data().write(to: target)
        let many = QuickFileIndex(url: cache.appendingPathComponent("many.sqlite"))
        _ = try many.build(folders: [noisy.path])
        check(try many.search("xx ppt", folders: [noisy.path]) == [target], "先按所有词和扩展名筛选再截取结果")
        print("PASS 多词、文件类型、中英文、全角、短词、字面符号、排序与截断前过滤")
    }
}
