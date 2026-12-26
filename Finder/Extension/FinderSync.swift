import AppKit
import FinderSync

@objc(QuintBarFinderSync)
final class QuintBarFinderSync: FIFinderSync {
    private let finder = FIFinderSyncController.default()

    override init() {
        super.init()
        updateVolumes()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            center.addObserver(self, selector: #selector(updateVolumes), name: name, object: nil)
        }
    }

    @objc private func updateVolumes() {
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: .skipHiddenVolumes) ?? []
        finder.directoryURLs = Set(volumes + [URL(fileURLWithPath: "/", isDirectory: true)])
    }

    private static let toolbarIcon = FinderMenuIcons.brandLogoImage(size: 18)

    override var toolbarItemName: String { "QuintBar" }
    override var toolbarItemToolTip: String { "QuintBar 快捷操作" }
    override var toolbarItemImage: NSImage { Self.toolbarIcon }

    override func menu(for kind: FIMenuKind) -> NSMenu? {
        let target = finder.targetedURL().flatMap { $0.isFileURL ? $0 : nil }
        let selected = (finder.selectedItemURLs() ?? []).filter(\.isFileURL)
        let hidden = FinderMenuPreferences.refresh()
        let defaultIconStyle = FinderMenuPreferences.refreshDefaultIconStyle()
        let iconStyles = FinderMenuPreferences.refreshCommandIconStyles()
        if kind == .toolbarItemMenu {
            return Self.toolbarMenu(
                hasSelection: !selected.isEmpty,
                hasContainer: target != nil,
                hidden: hidden,
                receiver: self,
                defaultIconStyle: defaultIconStyle,
                iconStyles: iconStyles
            )
        }
        guard target != nil || !selected.isEmpty else { return nil }
        let hasContainer = target != nil || kind == .contextualMenuForSidebar
        return Self.commandMenu(background: kind == .contextualMenuForContainer,
                                hidden: hidden,
                                receiver: self,
                                layout: FinderMenuPreferences.refreshLayout(),
                                hasContainer: hasContainer,
                                defaultIconStyle: defaultIconStyle,
                                iconStyles: iconStyles,
                                actionPlacements: FinderMenuPreferences.refreshActionPlacements(),
                                actionOrder: FinderMenuPreferences.refreshActionOrder())
    }

    private static let formatActions: [(FinderCommand, Selector, Selector)] = [
        (.newText, #selector(createText(_:)), #selector(createTextHere(_:))),
        (.newMarkdown, #selector(createMarkdown(_:)), #selector(createMarkdownHere(_:))),
        (.newWord, #selector(createWord(_:)), #selector(createWordHere(_:))),
        (.newExcel, #selector(createExcel(_:)), #selector(createExcelHere(_:))),
        (.newSlides, #selector(createSlides(_:)), #selector(createSlidesHere(_:))),
        (.newCSV, #selector(createCSV(_:)), #selector(createCSVHere(_:))),
        (.newJSON, #selector(createJSON(_:)), #selector(createJSONHere(_:)))
    ]

    private static let displayToggleActions: [(FinderCommand, Selector)] = [
        (.showHiddenFiles, #selector(showHiddenFiles(_:))),
        (.hideHiddenFiles, #selector(hideHiddenFiles(_:))),
        (.showExtensions, #selector(showExtensions(_:))),
        (.hideExtensions, #selector(hideExtensions(_:)))
    ]

    private static func makeMenuItem(
        _ command: FinderCommand,
        title: String,
        action: Selector,
        receiver: AnyObject,
        defaultIconStyle: FinderMenuIconStyle,
        iconStyles: [String: FinderMenuIconStyle]
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = receiver
        let style = iconStyles[command.rawValue] ?? defaultIconStyle
        item.image = FinderMenuIcons.finderMenuImage(symbol: command.semanticSymbol, style: style)
        applyMenuImageVisibility(item)
        return item
    }

    private static func makeCustomizeItem(receiver: AnyObject) -> NSMenuItem {
        let item = NSMenuItem(title: FinderCommand.openSettings.title, action: #selector(openFinderSettings(_:)), keyEquivalent: "")
        item.target = receiver
        item.image = FinderMenuIcons.monochromeSymbolImage(FinderCommand.openSettings.semanticSymbol, size: 16, forFinderIPC: true)
        applyMenuImageVisibility(item)
        return item
    }

    static func toolbarMenu(
        hasSelection: Bool,
        hasContainer: Bool,
        hidden: Set<String>,
        receiver: AnyObject,
        defaultIconStyle: FinderMenuIconStyle = .brandColor,
        iconStyles: [String: FinderMenuIconStyle] = [:]
    ) -> NSMenu {
        let menu = NSMenu(title: "QuintBar")
        menu.autoenablesItems = false

        if (hasSelection || hasContainer) && !hidden.contains(FinderCommand.copyPaths.rawValue) {
            let selector = hasSelection ? #selector(copyItems(_:)) : #selector(copyContainer(_:))
            menu.addItem(makeMenuItem(
                .copyPaths,
                title: FinderCommand.copyPaths.title,
                action: selector,
                receiver: receiver,
                defaultIconStyle: defaultIconStyle,
                iconStyles: iconStyles
            ))
        }

        let startOfSubmenus = menu.numberOfItems

        if hasContainer {
            let newMenu = NSMenu(title: "新建文件")
            newMenu.autoenablesItems = false
            for (command, _, containerSelector) in formatActions where !hidden.contains(command.rawValue) {
                newMenu.addItem(makeMenuItem(
                    command,
                    title: command.title,
                    action: containerSelector,
                    receiver: receiver,
                    defaultIconStyle: defaultIconStyle,
                    iconStyles: iconStyles
                ))
            }
            if newMenu.numberOfItems > 0 {
                newMenu.addItem(.separator())
                newMenu.addItem(makeCustomizeItem(receiver: receiver))
                let parent = NSMenuItem(title: "新建文件", action: nil, keyEquivalent: "")
                parent.image = FinderMenuIcons.finderMenuImage(symbol: FinderMenuIcons.newFilesSubmenuSymbol, style: defaultIconStyle)
                applyMenuImageVisibility(parent)
                parent.submenu = newMenu
                menu.addItem(parent)
            }
        }

        let toggleMenu = NSMenu(title: "显示开关")
        toggleMenu.autoenablesItems = false
        for (command, selector) in displayToggleActions where !hidden.contains(command.rawValue) {
            toggleMenu.addItem(makeMenuItem(
                command,
                title: command.title,
                action: selector,
                receiver: receiver,
                defaultIconStyle: defaultIconStyle,
                iconStyles: iconStyles
            ))
        }
        if toggleMenu.numberOfItems > 0 {
            toggleMenu.addItem(.separator())
            toggleMenu.addItem(makeCustomizeItem(receiver: receiver))
            let parent = NSMenuItem(title: "显示开关", action: nil, keyEquivalent: "")
            parent.image = FinderMenuIcons.finderMenuImage(symbol: "eye", style: defaultIconStyle)
            applyMenuImageVisibility(parent)
            parent.submenu = toggleMenu
            menu.addItem(parent)
        }

        if startOfSubmenus > 0 && menu.numberOfItems > startOfSubmenus {
            menu.insertItem(.separator(), at: startOfSubmenus)
        }
        if menu.numberOfItems == 0 {
            menu.addItem(makeCustomizeItem(receiver: receiver))
        }
        return menu
    }

    private static func applyMenuImageVisibility(_ item: NSMenuItem) {
        #if QUINTBAR_SDK_MACOS_27 || (!QUINTBAR_SDK_EXPLICIT && compiler(>=6.4))
        if #available(macOS 27.0, *) {
            item.preferredImageVisibility = .visible
        }
        #endif
    }

    private static func actionSelector(for command: FinderCommand, background: Bool) -> Selector? {
        switch command {
        case .copyPaths: return background ? #selector(copyContainer(_:)) : #selector(copyItems(_:))
        case .copyNames: return background ? #selector(copyContainerName(_:)) : #selector(copyNames(_:))
        case .cut: return background ? nil : #selector(cutItems(_:))
        case .copyTo: return background ? nil : #selector(copyToFolder(_:))
        case .moveTo: return background ? nil : #selector(moveToFolder(_:))
        case .stageForShelf: return background ? nil : #selector(stageForShelfItems(_:))
        case .imageTranslation: return background ? nil : #selector(imageTranslationItems(_:))
        case .imageTools: return background ? nil : #selector(imageToolsItems(_:))
        case .pdfTools: return background ? nil : #selector(pdfToolsItems(_:))
        case .paste: return background ? #selector(pasteInContainer(_:)) : #selector(pasteInItem(_:))
        case .terminal: return background ? #selector(terminalInContainer(_:)) : #selector(terminalInItem(_:))
        case .appleTerminal: return background ? #selector(systemTerminalInContainer(_:)) : #selector(systemTerminalInItem(_:))
        case .openInCode: return background ? #selector(codeInContainer(_:)) : #selector(codeInItem(_:))
        default: return nil
        }
    }

    static func commandMenu(
        background: Bool,
        hidden: Set<String>,
        receiver: AnyObject,
        layout: FinderMenuLayout = .tiled,
        hasContainer: Bool = true,
        defaultIconStyle: FinderMenuIconStyle = .brandColor,
        iconStyles: [String: FinderMenuIconStyle] = [:],
        actionPlacements: [String: FinderMenuPlacement] = [:],
        actionOrder: [String] = []
    ) -> NSMenu? {
        let topMenu = NSMenu(title: "QuintBar")
        topMenu.autoenablesItems = false
        let subMenu = NSMenu(title: "QuintBar")
        subMenu.autoenablesItems = false
        let defaultPlacement: FinderMenuPlacement = layout == .tiled ? .topLevel : .submenu

        func add(_ command: FinderCommand, _ selector: Selector, to targetMenu: NSMenu) {
            guard !hidden.contains(command.rawValue) else { return }
            let title = command.template == nil ? command.title : "新建" + command.title
            targetMenu.addItem(makeMenuItem(
                command,
                title: title,
                action: selector,
                receiver: receiver,
                defaultIconStyle: defaultIconStyle,
                iconStyles: iconStyles
            ))
        }

        if hasContainer {
            let formatTarget = defaultPlacement == .topLevel ? topMenu : subMenu
            for (command, selected, container) in formatActions {
                add(command, background ? container : selected, to: formatTarget)
            }
        }
        let topActionsStart = topMenu.numberOfItems
        let subActionsStart = subMenu.numberOfItems
        for command in FinderMenuPreferences.resolvedActionOrder(actionOrder) {
            if command == .paste && !hasContainer { continue }
            guard let selector = actionSelector(for: command, background: background) else { continue }
            let placement = actionPlacements[command.rawValue] ?? defaultPlacement
            add(command, selector, to: placement == .topLevel ? topMenu : subMenu)
        }
        if topActionsStart > 0 && topMenu.numberOfItems > topActionsStart {
            topMenu.insertItem(.separator(), at: topActionsStart)
        }
        if subActionsStart > 0 && subMenu.numberOfItems > subActionsStart {
            subMenu.insertItem(.separator(), at: subActionsStart)
        }

        guard topMenu.numberOfItems > 0 || subMenu.numberOfItems > 0 else { return nil }
        if subMenu.numberOfItems == 0 {
            return topMenu
        }
        if topMenu.numberOfItems > 0 {
            topMenu.addItem(.separator())
        }
        let root = NSMenuItem(title: "QuintBar", action: nil, keyEquivalent: "")
        // Always show QuintBar's colorful brand icon in front of the merged "QuintBar" primary menu item.
        root.image = FinderMenuIcons.brandLogoImage(size: 16)
        applyMenuImageVisibility(root)
        root.submenu = subMenu
        topMenu.addItem(root)
        return topMenu
    }

    @objc private func createText(_ sender: Any?) { run(.newText) }
    @objc private func createMarkdown(_ sender: Any?) { run(.newMarkdown) }
    @objc private func createTextHere(_ sender: Any?) { run(.newText, container: true) }
    @objc private func createMarkdownHere(_ sender: Any?) { run(.newMarkdown, container: true) }
    @objc private func createWord(_ sender: Any?) { run(.newWord) }
    @objc private func createWordHere(_ sender: Any?) { run(.newWord, container: true) }
    @objc private func createExcel(_ sender: Any?) { run(.newExcel) }
    @objc private func createExcelHere(_ sender: Any?) { run(.newExcel, container: true) }
    @objc private func createSlides(_ sender: Any?) { run(.newSlides) }
    @objc private func createSlidesHere(_ sender: Any?) { run(.newSlides, container: true) }
    @objc private func createCSV(_ sender: Any?) { run(.newCSV) }
    @objc private func createCSVHere(_ sender: Any?) { run(.newCSV, container: true) }
    @objc private func createJSON(_ sender: Any?) { run(.newJSON) }
    @objc private func createJSONHere(_ sender: Any?) { run(.newJSON, container: true) }
    @objc private func copyNames(_ sender: Any?) { run(.copyNames) }
    @objc private func copyContainerName(_ sender: Any?) { run(.copyNames, container: true) }
    @objc private func codeInItem(_ sender: Any?) { run(.openInCode) }
    @objc private func codeInContainer(_ sender: Any?) { run(.openInCode, container: true) }
    @objc private func copyToFolder(_ sender: Any?) { run(.copyTo) }
    @objc private func moveToFolder(_ sender: Any?) { run(.moveTo) }
    @objc private func systemTerminalInContainer(_ sender: Any?) { run(.appleTerminal, container: true) }
    @objc private func systemTerminalInItem(_ sender: Any?) { run(.appleTerminal) }
    @objc private func copyItems(_ sender: Any?) { run(.copyPaths) }
    @objc private func copyContainer(_ sender: Any?) { run(.copyPaths, container: true) }
    @objc private func cutItems(_ sender: Any?) { run(.cut) }
    @objc private func stageForShelfItems(_ sender: Any?) {
        let selected = finder.selectedItemURLs() ?? []
        guard !selected.isEmpty else { return }
        run(.stageForShelf)
    }
    @objc private func imageTranslationItems(_ sender: Any?) {
        let selected = finder.selectedItemURLs() ?? []
        guard !selected.isEmpty else { return }
        run(.imageTranslation)
    }
    @objc private func imageToolsItems(_ sender: Any?) {
        let selected = finder.selectedItemURLs() ?? []
        guard !selected.isEmpty else { return }
        run(.imageTools)
    }
    @objc private func pdfToolsItems(_ sender: Any?) {
        let selected = finder.selectedItemURLs() ?? []
        guard !selected.isEmpty else { return }
        run(.pdfTools)
    }
    @objc private func pasteInItem(_ sender: Any?) { run(.paste) }
    @objc private func pasteInContainer(_ sender: Any?) { run(.paste, container: true) }
    @objc private func terminalInItem(_ sender: Any?) { run(.terminal) }
    @objc private func terminalInContainer(_ sender: Any?) { run(.terminal, container: true) }
    @objc private func showHiddenFiles(_ sender: Any?) { run(.showHiddenFiles, allowFallbackRoot: true) }
    @objc private func hideHiddenFiles(_ sender: Any?) { run(.hideHiddenFiles, allowFallbackRoot: true) }
    @objc private func showExtensions(_ sender: Any?) { run(.showExtensions, allowFallbackRoot: true) }
    @objc private func hideExtensions(_ sender: Any?) { run(.hideExtensions, allowFallbackRoot: true) }
    @objc private func openFinderSettings(_ sender: Any?) { run(.openSettings, allowFallbackRoot: true) }

    private func run(_ command: FinderCommand, container: Bool = false, allowFallbackRoot: Bool = false) {
        let selected = container ? [] : (finder.selectedItemURLs() ?? []).filter(\.isFileURL)
        let target = finder.targetedURL().flatMap { $0.isFileURL ? $0 : nil }
        var urls = selected.isEmpty ? (target.map { [$0] } ?? []) : selected
        if urls.isEmpty && allowFallbackRoot {
            urls = [URL(fileURLWithPath: "/", isDirectory: true)]
        }
        guard !urls.isEmpty else {
            NSLog("QuintBar Finder has no active selection for %@", command.rawValue)
            return
        }
        let request = FinderRequest(command: command, urls: urls)
        do {
            let trigger = try FinderBridge.address(for: request)
            let host = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            let config = NSWorkspace.OpenConfiguration()
            config.activates = command == .copyTo || command == .moveTo || command == .openSettings
                || command == .imageTranslation || command == .imageTools || command == .pdfTools
            config.addsToRecentItems = false
            NSWorkspace.shared.open([trigger], withApplicationAt: host, configuration: config) { _, error in
                if let error {
                    DispatchQueue.main.async { self.report(error) }
                }
            }
        } catch {
            report(error)
        }
    }

    private func report(_ error: Error) {
        NSLog("QuintBar Finder action failed: %@", error.localizedDescription)
        let alert = NSAlert()
        alert.messageText = "Finder 操作未发出"
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "好")
        alert.runModal()
    }
}
