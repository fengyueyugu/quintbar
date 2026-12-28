import AppKit

let target = NSObject()
func menu(_ background: Bool, _ hidden: Set<String> = [], layout: FinderMenuLayout = .tiled) -> [NSMenuItem] {
    QuintBarFinderSync.commandMenu(background: background, hidden: hidden, receiver: target, layout: layout)?.items ?? []
}
for background in [false, true] {
    // 1. Tiled mode: flat first-level items always use semantic monochrome icons.
    let items = menu(background, layout: .tiled)
    precondition(!items.isEmpty && items.allSatisfy { $0.submenu == nil })
    precondition(!items.first!.isSeparatorItem && !items.last!.isSeparatorItem)
    precondition(items.filter { !$0.isSeparatorItem }.allSatisfy {
        $0.target === target && $0.action != nil && $0.image != nil && $0.image?.isTemplate == true
    })
    precondition(items.contains { $0.title.hasPrefix("新建Markdown") && $0.action ==
        NSSelectorFromString(background ? "createMarkdownHere:" : "createMarkdown:") })
    precondition(items.contains { $0.title == FinderCommand.stageForShelf.title } == !background)
    precondition(items.contains { $0.title == FinderCommand.imageTranslation.title } == !background)
    precondition(items.contains { $0.title == FinderCommand.imageTools.title } == !background)
    precondition(items.contains { $0.title == FinderCommand.pdfTools.title } == !background)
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

    // 3. Even if legacy brand-color overrides are passed, only the QuintBar root item uses the brand logo;
    //    every action item always uses its tailored semantic monochrome icon.
    let mixed = QuintBarFinderSync.commandMenu(
        background: background,
        hidden: [],
        receiver: target,
        layout: .merged,
        defaultIconStyle: .brandColor,
        iconStyles: [FinderCommand.appleTerminal.rawValue: .brandColor]
    )?.items ?? []
    precondition(mixed.first?.image?.isTemplate == false, "QuintBar parent always keeps colorful brand icon")
    let mixedChildren = mixed.first?.submenu?.items ?? []
    let copyPathItem = mixedChildren.first { $0.title == FinderCommand.copyPaths.title }
    let terminalItem = mixedChildren.first { $0.title == FinderCommand.appleTerminal.title }
    precondition(copyPathItem?.image?.isTemplate == true, "copyPaths always uses semantic monochrome symbol")
    precondition(terminalItem?.image?.isTemplate == true, "appleTerminal always uses semantic monochrome symbol")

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
        precondition(containerless.contains { $0.title == FinderCommand.imageTranslation.title })
        precondition(containerless.contains { $0.title == FinderCommand.imageTools.title })
        precondition(containerless.contains { $0.title == FinderCommand.pdfTools.title })
    }
}
print("Tiled & merged QuintBar Finder menus, colorful/monochrome icons, containerless selections and selectors passed")

// 5. Toolbar item menu: copyPaths + user-checked 新建文件 + 显示开关, plus 自定义… entries.
let toolbarSelected = QuintBarFinderSync.toolbarMenu(hasSelection: true, hasContainer: true, hidden: [], receiver: target)
precondition(toolbarSelected.items.count == 4, "copyPaths, separator, 新建文件, 显示开关")
precondition(toolbarSelected.items[0].title == FinderCommand.copyPaths.title)
precondition(toolbarSelected.items[0].action == NSSelectorFromString("copyItems:"))
precondition(toolbarSelected.items[1].isSeparatorItem)
let newFileParent = toolbarSelected.items[2]
precondition(newFileParent.title == "新建文件" && newFileParent.submenu != nil)
let newFileItems = newFileParent.submenu!.items
precondition(newFileItems.count == 9, "7 formats + separator + 自定义…")
precondition(newFileItems.prefix(7).allSatisfy { $0.target === target && $0.action != nil })
precondition(newFileItems[0].action == NSSelectorFromString("createTextHere:"))
precondition(newFileItems[7].isSeparatorItem)
precondition(newFileItems[8].title == FinderCommand.openSettings.title)
precondition(newFileItems[8].action == NSSelectorFromString("openFinderSettings:"))
let toggleParent = toolbarSelected.items[3]
precondition(toggleParent.title == "显示开关" && toggleParent.submenu != nil)
let toggleItems = toggleParent.submenu!.items
precondition(toggleItems.count == 6, "4 toggles + separator + 自定义…")
precondition(toggleItems[0].title == "显示隐藏文件" && toggleItems[0].action == NSSelectorFromString("showHiddenFiles:"))
precondition(toggleItems[1].title == "不显示隐藏文件" && toggleItems[1].action == NSSelectorFromString("hideHiddenFiles:"))
precondition(toggleItems[2].title == "显示文件扩展名" && toggleItems[2].action == NSSelectorFromString("showExtensions:"))
precondition(toggleItems[3].title == "隐藏文件扩展名" && toggleItems[3].action == NSSelectorFromString("hideExtensions:"))
precondition(toggleItems[4].isSeparatorItem)
precondition(toggleItems[5].title == FinderCommand.openSettings.title)

// Container-only copies current folder path.
let toolbarContainer = QuintBarFinderSync.toolbarMenu(hasSelection: false, hasContainer: true, hidden: [], receiver: target)
precondition(toolbarContainer.items[0].action == NSSelectorFromString("copyContainer:"))

// Subset of checked new-file formats.
let limitedFormats: Set<String> = [
    FinderCommand.newWord.rawValue,
    FinderCommand.newExcel.rawValue,
    FinderCommand.newSlides.rawValue,
    FinderCommand.newCSV.rawValue,
    FinderCommand.newJSON.rawValue
]
let toolbarFiltered = QuintBarFinderSync.toolbarMenu(hasSelection: false, hasContainer: true, hidden: limitedFormats, receiver: target)
let filteredNewItems = toolbarFiltered.items[2].submenu!.items
precondition(filteredNewItems.count == 4, "txt + md + separator + 自定义…")
precondition(filteredNewItems[0].title == FinderCommand.newText.title)
precondition(filteredNewItems[1].title == FinderCommand.newMarkdown.title)

// Containerless view omits copyPaths and 新建文件 while keeping 显示开关.
let toolbarEmpty = QuintBarFinderSync.toolbarMenu(hasSelection: false, hasContainer: false, hidden: [], receiver: target)
precondition(toolbarEmpty.items.count == 1 && toolbarEmpty.items[0].title == "显示开关")

// Hiding all configurable commands falls back to a single 自定义… entry.
let allConfigurable = Set(FinderCommand.allCases.filter(\.isConfigurable).map(\.rawValue))
let toolbarFallback = QuintBarFinderSync.toolbarMenu(hasSelection: true, hasContainer: true, hidden: allConfigurable, receiver: target)
precondition(toolbarFallback.items.count == 1 && toolbarFallback.items[0].action == NSSelectorFromString("openFinderSettings:"))

// Context menus do not include the 4 toolbar display toggles or openSettings.
let contextTitles = menu(false, layout: .tiled).map(\.title)
precondition(!contextTitles.contains("显示隐藏文件") && !contextTitles.contains("显示文件扩展名") && !contextTitles.contains("自定义…"))

// Toolbar item metadata is configured.
let ext = QuintBarFinderSync()
precondition(ext.toolbarItemName == "QuintBar" && !ext.toolbarItemToolTip.isEmpty && ext.toolbarItemImage.size.width > 0)
print("Finder toolbar quick-actions menu, format filtering, containerless view, fallback and metadata passed")

// 6. Per-item 1st/2nd-level placement and custom drag ordering.
let normalizedOrder = FinderMenuPreferences.resolvedActionOrder([
    FinderCommand.openInCode.rawValue,
    "unknownCommand",
    FinderCommand.copyPaths.rawValue,
    FinderCommand.openInCode.rawValue,
    FinderCommand.newText.rawValue
])
precondition(normalizedOrder.prefix(2) == [.openInCode, .copyPaths])
precondition(normalizedOrder.count == FinderMenuPreferences.defaultActionOrder.count)

let mixedPlacementMenu = QuintBarFinderSync.commandMenu(
    background: false,
    hidden: [],
    receiver: target,
    layout: .merged,
    actionPlacements: [
        FinderCommand.openInCode.rawValue: .topLevel,
        FinderCommand.copyPaths.rawValue: .topLevel
    ],
    actionOrder: [
        FinderCommand.openInCode.rawValue,
        FinderCommand.copyPaths.rawValue,
        FinderCommand.appleTerminal.rawValue,
        FinderCommand.cut.rawValue
    ]
)!.items
precondition(mixedPlacementMenu.count == 4, "openInCode, copyPaths, separator, QuintBar")
precondition(mixedPlacementMenu[0].title == FinderCommand.openInCode.title)
precondition(mixedPlacementMenu[1].title == FinderCommand.copyPaths.title)
precondition(mixedPlacementMenu[2].isSeparatorItem)
precondition(mixedPlacementMenu[3].title == "QuintBar" && mixedPlacementMenu[3].submenu != nil)
let subActionTitles = mixedPlacementMenu[3].submenu!.items.filter { !$0.isSeparatorItem }.map(\.title)
let terminalPos = subActionTitles.firstIndex(of: FinderCommand.appleTerminal.title)!
let cutPos = subActionTitles.firstIndex(of: FinderCommand.cut.title)!
precondition(terminalPos < cutPos, "custom actionOrder must be preserved inside submenu")
precondition(!subActionTitles.contains(FinderCommand.openInCode.title) && !subActionTitles.contains(FinderCommand.copyPaths.title))
print("Finder per-item 1st/2nd-level placement and custom drag order passed")
