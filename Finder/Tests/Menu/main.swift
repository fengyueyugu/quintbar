import AppKit

let target = NSObject()
func menu(_ background: Bool, _ hidden: Set<String> = [], layout: FinderMenuLayout = .tiled) -> [NSMenuItem] {
    QuintBarFinderSync.commandMenu(background: background, hidden: hidden, receiver: target, layout: layout)?.items ?? []
}
for background in [false, true] {
    // 1. Tiled mode: flat first-level items with colorful brand icons by default.
    let items = menu(background, layout: .tiled)
    precondition(!items.isEmpty && items.allSatisfy { $0.submenu == nil })
    precondition(!items.first!.isSeparatorItem && !items.last!.isSeparatorItem)
    precondition(items.filter { !$0.isSeparatorItem }.allSatisfy {
        $0.target === target && $0.action != nil && $0.image != nil && $0.image?.isTemplate == false
    })
    precondition(items.contains { $0.title.hasPrefix("新建Markdown") && $0.action ==
        NSSelectorFromString(background ? "createMarkdownHere:" : "createMarkdown:") })
    precondition(items.contains { $0.title == FinderCommand.stageForShelf.title } == !background)
    let all = Set(FinderCommand.allCases.map(\.rawValue))
    precondition(menu(background, all, layout: .tiled).isEmpty)
    precondition(menu(background, all, layout: .merged).isEmpty)
    precondition(menu(background, all.subtracting(["copyPaths"]), layout: .tiled).map(\.title) == ["复制路径"])

    // 2. Merged mode: single top-level "QuintBar" item with colorful brand icon, wrapping all enabled items.
    let merged = menu(background, layout: .merged)
    precondition(merged.count == 1)
    let root = merged[0]
    precondition(root.title == "QuintBar" && root.submenu != nil)
    precondition(root.image != nil && root.image?.isTemplate == false, "merged QuintBar root item must have colorful brand icon")
    let subItems = (root.submenu?.items ?? []).filter { !$0.isSeparatorItem }
    precondition(!subItems.isEmpty && subItems.allSatisfy { $0.target === target && $0.action != nil && $0.image != nil })
    precondition(subItems.contains { $0.title.hasPrefix("新建Markdown") })

    // 3. Per-item and default icon style choice (colorful brand logo vs tailored semantic monochrome).
    let mixed = QuintBarFinderSync.commandMenu(
        background: background,
        hidden: [],
        receiver: target,
        layout: .merged,
        defaultIconStyle: .monochrome,
        iconStyles: [FinderCommand.appleTerminal.rawValue: .brandColor]
    )?.items ?? []
    precondition(mixed.first?.image?.isTemplate == false, "QuintBar parent always keeps colorful brand icon even when items are monochrome")
    let mixedChildren = mixed.first?.submenu?.items ?? []
    let copyPathItem = mixedChildren.first { $0.title == FinderCommand.copyPaths.title }
    let terminalItem = mixedChildren.first { $0.title == FinderCommand.appleTerminal.title }
    precondition(copyPathItem?.image?.isTemplate == true, "copyPaths uses monochrome symbol")
    precondition(terminalItem?.image?.isTemplate == false, "appleTerminal overridden to colorful brand icon")

    // 4. Containerless views (Recents / Search / Smart Folders) omit new-file creation & paste while keeping file actions.
    if !background {
        let containerless = QuintBarFinderSync.commandMenu(
            background: false,
            hidden: [],
            receiver: target,
            layout: .merged,
            hasContainer: false
        )?.items.first?.submenu?.items ?? []
        precondition(!containerless.isEmpty)
        precondition(!containerless.contains { $0.title.hasPrefix("新建") || $0.title == FinderCommand.paste.title })
        precondition(containerless.contains { $0.title == FinderCommand.copyPaths.title })
        precondition(containerless.contains { $0.title == FinderCommand.stageForShelf.title })
    }
}
print("Tiled & merged QuintBar Finder menus, colorful/monochrome icons, containerless selections and selectors passed")
