import AppKit

@main @MainActor enum QuickToolsTests {
    static func check(_ condition: Bool, _ message: String, line: UInt = #line) {
        guard condition else { fatalError("QuickTools L\(line): " + message) }
    }

    static func wait(_ predicate: @MainActor () -> Bool, line: UInt = #line) async throws {
        for _ in 0..<500 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        fatalError("QuickTools L\(line): timeout")
    }

    static let fm = FileManager.default
    static let root = URL(fileURLWithPath: QuickFileIndex.physicalPath(fm.temporaryDirectory.path)!, isDirectory: true)
        .appendingPathComponent("QuintBar-quick-tools-\(UUID().uuidString)", isDirectory: true)
    static let workspace = root.appendingPathComponent("workspace", isDirectory: true)
    static let project = workspace.appendingPathComponent("quintbar", isDirectory: true)
    static let files = root.appendingPathComponent("files", isDirectory: true)
    static let document = files.appendingPathComponent("QuintBar 使用说明.txt")
    static let cache = root.appendingPathComponent("cache", isDirectory: true)
    static let domain = "local.quintbar.tests.quick-tools." + UUID().uuidString
    static let defaults = UserDefaults(suiteName: domain)!

    static func main() async throws {
        defer {
            defaults.removePersistentDomain(forName: domain)
            try? fm.removeItem(at: root)
        }
        try fm.createDirectory(at: project.appendingPathComponent("nested"), withIntermediateDirectories: true)
        try fm.createDirectory(at: files, withIntermediateDirectories: true)
        try Data("QuintBar\n快速预览测试。".utf8).write(to: document)
        try searches()
        try pinyinAndSmartRanking()
        try commands()
        try prefixUpgrade()
        try fileTerms()
        try await indexing()
        if CommandLine.arguments.contains("--events") { try await fileEvents() }
        if CommandLine.arguments.contains("--ui") { try await interaction() }
        if CommandLine.arguments.contains("--catalog") { try await localCatalog() }
        print("PASS 快捷工具")
    }

    static func localCatalog() async throws {
        let start = Date()
        let apps = await Task.detached { QuickCatalog.applications(standardOnly: true) }.value
        let fast = Int(-start.timeIntervalSinceNow * 1000)
        let all = await Task.detached { QuickCatalog.applications(standardOnly: false) }.value
        let elapsed = Int(-start.timeIntervalSinceNow * 1000)
        let projects = try QuickCatalog.projects(in: QuickCatalog.workspace)
        let prefs = QuickPreferences()
        func lookup(_ input: String) -> [QuickResult] {
            QuickSearch.results(QuickQuery(input, preferences: prefs), preferences: prefs,
                                applications: all, projects: projects)
        }
        check(apps.contains { $0.url.lastPathComponent == "TextEdit.app" }, "标准应用目录")
        check(lookup("Finder").contains { $0.iconURL?.lastPathComponent == "Finder.app" }, "Finder")
        let checkout = QuickCatalog.workspace.appendingPathComponent("quintbar", isDirectory: true)
        if fm.fileExists(atPath: checkout.path) {
            check(lookup("quintbar").first?.operation == .project(checkout), "本机同名项目优先")
        }
        print("PASS 本机只读发现 · 标准目录 \(apps.count) 个应用（\(fast) ms）· 补充后 \(all.count) 个（共 \(elapsed) ms）")
    }

    static func searches() throws {
        var prefs = QuickPreferences()
        func query(_ text: String) -> QuickQuery { QuickQuery(text, preferences: prefs) }
        check(query("   ").empty, "空输入无操作")
        check(query(" \\ 计划").term == "计划" && query("\\").scope == .files, "去除文件前缀及首尾空格")
        check(query("quintbar").scope == .general && query("\\file").searchesFiles, "默认搜索范围")
        check(query("＼报告").term == "报告" && query("＼报告").scope == .files, "中文输入法全角反斜杠")
        check(query("·file").scope == .general, "默认不再用间隔号")
        let projects = try QuickCatalog.projects(in: workspace)
        check(projects == [project], "只取一级目录")
        check(!QuickCatalog.isLaunchableLocation(URL(fileURLWithPath: "/System/Library/CoreServices/loginwindow.app")),
              "不显示内部系统进程")
        check(QuickCatalog.isLaunchableLocation(URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")),
              "保留 Finder")
        let appURL = URL(fileURLWithPath: "/Applications/QuintBar.app")
        let apps = [QuickApplication(name: "QuintBar", url: appURL),
                    QuickApplication(name: "活动监视器", url: URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))]
        func lookup(_ term: String) -> [QuickResult] {
            QuickSearch.results(query(term), preferences: prefs, applications: apps, projects: projects, files: [document])
        }
        check(lookup("QuintBar").map(\.operation) == [.project(project), .launch(appURL)], "同名精确项目优先")
        check(lookup("quintbar")[0].operation.space == .terminal(project), "项目空格打开终端")
        check(lookup("quintbar")[1].operation.space == nil, "应用名称可输入空格")
        for term in ["监视", "monitor", "AM", "ＡＣＴＩＶＩＴＹ"] {
            check(lookup(term).contains { $0.title == "活动监视器" }, "本地化、英文名、首字母和全角")
        }
        check(lookup("图片压缩").contains { $0.operation == .builtinTool(.imageTools, []) }, "快捷工具内置图片压缩入口")
        check(lookup("图片翻译").contains { $0.operation == .builtinTool(.imageTranslation, []) }, "快捷工具内置图片翻译入口")
        check(lookup("压缩 pdf").contains { $0.operation == .builtinTool(.pdfTools, []) }, "快捷工具内置 PDF 处理入口")
        check(lookup("clipboard").contains { $0.operation == .builtinTool(.clipboardHistory, []) }, "快捷工具内置剪贴板入口")
        check(lookup("键位直达").contains { $0.operation == .builtinTool(.keyLauncher, []) }, "快捷工具内置键位直达入口")
        check(lookup("屏幕助手").contains { $0.operation == .builtinTool(.displayAssistant, []) }, "快捷工具内置屏幕助手入口")
        check(lookup("应用卸载").contains { $0.operation == .builtinTool(.appUninstaller, []) }, "快捷工具内置应用卸载入口")
        let sampleImage = URL(fileURLWithPath: "/tmp/photo.png")
        check(QuickOperation.reveal(sampleImage).menu.contains { $0.operation == .builtinTool(.imageTools, [sampleImage]) },
              "图片文件二级菜单包含压缩与转换入口")
        check(QuickOperation.reveal(sampleImage).menu.contains { $0.operation == .builtinTool(.imageTranslation, [sampleImage]) },
              "图片文件二级菜单包含翻译图片入口")
        let samplePDF = URL(fileURLWithPath: "/tmp/report.pdf")
        check(QuickOperation.reveal(samplePDF).menu.contains { $0.operation == .builtinTool(.pdfTools, [samplePDF]) },
              "PDF 文件二级菜单包含压缩与处理入口")
        prefs.folders = [files.path]
        check(lookup("\\quint").map(\.operation) == [.reveal(document)], "文件结果隔离")
        check(lookup("\\")[0].operation.space == .preview(document), "选中文件后空格预览")
        check(lookup("\\")[0].operation.menu.map(\.operation) == [.open(document), .preview(document), .reveal(document), .copyPath(document)], "文件菜单")
        prefs.projectMode = .custom
        prefs.projectPrefix = "!!"
        prefs.filePrefix = "!"
        check(lookup("!说明 quint txt").map(\.operation) == [.reveal(document)], "自定义前缀下的多词和类型")
        check(query("!!qu").scope == .projects && query("!qu").scope == .files, "重叠前缀用最长匹配")
        check(lookup("quintbar").map(\.operation) == [.launch(appURL)], "独立前缀不会挤占应用结果")
        prefs.projectMode = .shared
        check(lookup("!quintbar").map(\.operation) == [.project(project), .reveal(document)], "共享前缀保留两种动作")
        prefs.filePrefix = "~"
        check(query("~x").scope == .shared, "共享模式跟随文件前缀")
        prefs.projectMode = .custom
        prefs.projectPrefix = "~"
        check(query("~x").scope == .shared, "手动同前缀也可合并")
        prefs.filePrefix = ""
        check(prefs.validationIssue() != nil, "拒绝空前缀")
        print("PASS 应用、项目、前缀、排序、默认动作与右键菜单")
    }

    static func pinyinAndSmartRanking() throws {
        var prefs = QuickPreferences()
        check(prefs.folders == QuickPreferences.defaultFolders, "默认文件搜索范围为整个用户目录")
        let wechat = QuickApplication(name: "微信", url: URL(fileURLWithPath: "/Applications/WeChat.app"))
        let monitor = QuickApplication(name: "活动监视器", url: URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
        let calculator = QuickApplication(name: "计算器", url: URL(fileURLWithPath: "/System/Applications/Calculator.app"))
        let green = QuickApplication(name: "绿色方案", url: URL(fileURLWithPath: "/Applications/Green.app"))
        let apps = [wechat, monitor, calculator, green]
        func lookup(_ term: String, frecency: [String: QuickFrecencyEntry] = [:]) -> [QuickResult] {
            QuickSearch.results(QuickQuery(term, preferences: prefs), preferences: prefs,
                                applications: apps, frecency: frecency)
        }
        // 全拼、简拼、混拼、ü/v 容错
        for term in ["weixin", "wx", "weix"] {
            check(lookup(term).first?.title == "微信", "微信拼音检索 \(term)")
        }
        for term in ["huodong", "jianshi", "hdjsq", "huodjs"] {
            check(lookup(term).first?.title == "活动监视器", "活动监视器拼音/混拼 \(term)")
        }
        for term in ["jisuanqi", "jsq", "jisq"] {
            check(lookup(term).first?.title == "计算器", "计算器拼音 \(term)")
        }
        for term in ["lvse", "luse", "lsfa", "lvsefangan"] {
            check(lookup(term).first?.title == "绿色方案", "ü/v 拼音容错 \(term)")
        }
        // 多音字修正（CFStringTransform 默认将 重/调/乐/行 误判）
        for term in ["chongqi", "chongxinqidong", "cxqd", "cq", "重启"] {
            check(lookup(term).contains { $0.operation == .system(.restart) }, "重启多音字/别名 \(term)")
        }
        for term in ["tiaogao", "tgyl", "音量加"] {
            check(lookup(term).contains { $0.operation == .system(.volumeUp) }, "调高音量多音字/别名 \(term)")
        }
        for term in ["tuichuquanbu", "tcqb", "全部退出", "一键退出"] {
            check(lookup(term).contains { $0.operation == .system(.quitAll) }, "退出全部拼音/别名 \(term)")
        }
        for term in ["jiantieban", "jtb", "jiantb"] {
            check(lookup(term).contains { $0.operation == .builtinTool(.clipboardHistory, []) }, "剪贴板拼音/混拼 \(term)")
        }
        for term in ["tpfy", "tupianfanyi", "截图翻译"] {
            check(lookup(term).contains { $0.operation == .builtinTool(.imageTranslation, []) }, "图片翻译拼音/别名 \(term)")
        }
        for term in ["yyxz", "yingyongxiezai"] {
            check(lookup(term).contains { $0.operation == .builtinTool(.appUninstaller, []) }, "应用卸载拼音 \(term)")
        }
        // 拒绝无意义的音节中部子串误命中
        check(QuickPinyin.match("预算复盘", query: "ua", allowAcronym: false, allowFuzzy: false) == nil,
              "不应误命中音节中部子串 ua")
        // 高亮范围合法性
        let jtbMatch = QuickPinyin.match("剪贴板历史", query: "jtb")
        check(jtbMatch != nil && !jtbMatch!.ranges.isEmpty, "简拼返回高亮范围")
        check(String("剪贴板历史"[jtbMatch!.ranges[0]]) == "剪贴板", "简拼高亮精准覆盖剪贴板")
        let wxMatch = QuickPinyin.match("微信", query: "weixin")
        check(wxMatch != nil && !wxMatch!.ranges.isEmpty && String("微信"[wxMatch!.ranges[0]]) == "微信", "全拼高亮")
        // 轻度频次加权（不影响精确匹配）
        let boost = ["app:" + calculator.url.path: QuickFrecencyEntry(count: 15, lastUsed: Date())]
        check(lookup("j", frecency: boost).first?.title == "计算器", "常用应用在前缀竞争中靠前")
        // 系统指令前缀提示与 quit -> quitall 第一位
        prefs.disabled.removeAll()
        let withQuickTime = apps + [QuickApplication(name: "QuickTime Player", url: URL(fileURLWithPath: "/System/Applications/QuickTime Player.app"))]
        for prefix in ["qu", "qui", "quit"] {
            let hits = QuickSearch.results(QuickQuery(prefix, preferences: prefs), preferences: prefs, applications: withQuickTime)
            check(hits.first?.operation == .system(.quitAll), "\(prefix) 默认第一位应为 quitall")
            check(hits.dropFirst().first?.operation == .complete("quit "), "\(prefix) 第二位应为 quit")
        }
        check(QuickSearch.results(QuickQuery("re", preferences: prefs), preferences: prefs, applications: apps).first?.operation == .system(.restart), "re 提示 restart")
        check(QuickSearch.results(QuickQuery("sh", preferences: prefs), preferences: prefs, applications: apps).first?.operation == .system(.shutdown), "sh 提示 shutdown")
        check(QuickSearch.results(QuickQuery("ej", preferences: prefs), preferences: prefs, applications: apps).first?.operation == .system(.ejectAll), "ej 优先提示 ejectall")
        // 即使给 quit 刷高频次，quitall 仍排在 quit 之前
        let quitBoost = ["complete:quit": QuickFrecencyEntry(count: 50, lastUsed: Date())]
        check(lookup("quit", frecency: quitBoost).first?.operation == .system(.quitAll), "频次不覆盖 quit -> quitall")
        print("PASS 拼音全拼/简拼/混拼、多音字、ü/v、高亮范围、频次加权与指令前缀提示")
    }

    static func commands() throws {
        var prefs = QuickPreferences()
        let app = QuickRunningApp(pid: 999_998, bundleID: "fixture", launched: nil, name: "Example",
                                  url: URL(fileURLWithPath: "/Applications/Example.app"), hidden: false)
        let wx = QuickRunningApp(pid: 999_996, bundleID: "com.tencent.xinWeChat", launched: nil, name: "微信",
                                 url: URL(fileURLWithPath: "/Applications/WeChat.app"), hidden: false)
        let finder = QuickRunningApp(pid: 999_997, bundleID: "com.apple.finder", launched: nil, name: "Finder",
                                     url: URL(fileURLWithPath: "/Finder.app"), hidden: false)
        func disk(_ name: String, local: Bool = true, internalDisk: Bool = false) -> QuickVolume {
            QuickVolume(url: URL(fileURLWithPath: "/Volumes/" + name, isDirectory: true), name: name,
                        identifier: "fixture", local: local, removable: true, internalDisk: internalDisk)
        }
        let allowed = disk("USB")
        func lookup(_ keyword: String) -> [QuickResult] {
            QuickSearch.results(QuickQuery(keyword, preferences: prefs), preferences: prefs, running: [finder, app, wx],
                                volumes: [allowed, disk("Macintosh HD"), disk("2025-01-02-a.backup")])
        }
        let expected = "screensaver trash emptytrash logout sleep sleepdisplays lock restart shutdown hide quit forcequit quitall volup voldown mute eject ejectall"
        check(QuickCommand.allCases.map(\.rawValue) == expected.components(separatedBy: " "), "18 条系统指令清单")
        for command in QuickCommand.allCases {
            let word = prefs.keyword(command)
            let first = lookup(word).first?.operation
            if command == .quit {
                check(first == .system(.quitAll), "quit 默认首位应为 quitall")
            } else if command == .eject {
                check(first == .system(.ejectAll), "eject 默认首位应为 ejectall")
            } else if command.requiresTarget {
                check(first == .complete(word + " "), word + " 无空格时提示指令本身")
            } else {
                check(first?.command == command, word + " 按关键词匹配")
            }
            prefs.disabled.insert(command)
            check(!lookup(word).contains { $0.operation.command == command }, word + " 禁用")
            prefs.disabled.remove(command)
            if let script = command.script {
                var error: NSDictionary?
                let compiled = NSAppleScript(source: script)?.compileAndReturnError(&error)
                check(compiled == true, "编译固定脚本 \(word) \(String(describing: error))")
            }
        }
        let quitResults = lookup("quit")
        check(quitResults.first?.operation == .system(.quitAll), "quit 第一项为 quitall")
        check(quitResults.contains { $0.operation == .running(.quit, [app]) }, "quit 列表下方包含运行中应用")
        check(!quitResults.contains { $0.operation == .running(.quit, [finder]) }, "quit 不含 Finder")
        check(lookup("quit ").map(\.operation) == [.running(.quit, [app]), .running(.quit, [wx])], "quit 加空格直接进入应用筛选")
        check(lookup("quit weixin").map(\.operation) == [.running(.quit, [wx])], "quit 支持拼音筛选运行中应用")
        check(lookup("quit wx").map(\.operation) == [.running(.quit, [wx])], "quit 支持简拼筛选运行中应用")
        prefs.disabled.insert(.quitAll)
        check(lookup("quit").first?.operation == .complete("quit "), "停用 quitall 后 quit 回到首位")
        prefs.disabled.remove(.quitAll)
        check(lookup("hide ex").map(\.operation) == [.running(.hide, [app])], "按名称筛选隐藏目标")
        check(lookup("forcequit finder").isEmpty, "不强退 Finder")
        check(lookup("eject ").map(\.operation) == [.eject(.eject, [allowed])], "eject 加空格筛出可推出磁盘，排除内置与备份卷")
        check(lookup("eject").first?.operation == .system(.ejectAll), "eject 无空格优先提示 ejectall")
        check(lookup("eject").contains { $0.operation == .eject(.eject, [allowed]) }, "eject 下方同时展示可推出磁盘")
        check(!disk("SSD", internalDisk: true).matches(prefs), "排除内置盘")
        prefs.ejectScope = .network
        check(!allowed.matches(prefs) && disk("Share", local: false).matches(prefs), "网络卷范围")
        for command in [QuickCommand.emptyTrash, .logout, .forceQuit, .quitAll, .restart, .shutdown, .ejectAll] {
            check(prefs.confirms(command), "有影响的操作默认确认")
        }
        prefs.keywords["lock"] = "safe"
        check(lookup("safe").first?.operation == .system(.lock) && lookup("lock").isEmpty, "修改关键词")
        prefs.keywords["sleep"] = "SAFE"
        check(prefs.validationIssue() != nil, "关键词不能重复")
        print("PASS 18 条系统指令、开关、改名、确认、目标过滤和脚本编译（未执行）")
    }
}
