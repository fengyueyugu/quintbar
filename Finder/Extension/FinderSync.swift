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

    override func menu(for kind: FIMenuKind) -> NSMenu? {
        guard kind != .toolbarItemMenu else { return nil }
        let target = finder.targetedURL().flatMap { $0.isFileURL ? $0 : nil }
        let selected = (finder.selectedItemURLs() ?? []).filter(\.isFileURL)
        guard target != nil || !selected.isEmpty else { return nil }
        let hasContainer = target != nil || kind == .contextualMenuForSidebar
        return Self.commandMenu(background: kind == .contextualMenuForContainer,
                                hidden: FinderMenuPreferences.refresh(),
                                receiver: self,
                                layout: FinderMenuPreferences.refreshLayout(),
                                hasContainer: hasContainer,
                                defaultIconStyle: FinderMenuPreferences.refreshDefaultIconStyle(),
                                iconStyles: FinderMenuPreferences.refreshCommandIconStyles())
    }

    private static func applyMenuImageVisibility(_ item: NSMenuItem) {
        #if QUINTBAR_SDK_MACOS_27 || (!QUINTBAR_SDK_EXPLICIT && compiler(>=6.4))
        if #available(macOS 27.0, *) {
            item.preferredImageVisibility = .visible
        }
        #endif
    }

    static func commandMenu(
        background: Bool,
        hidden: Set<String>,
        receiver: AnyObject,
        layout: FinderMenuLayout = .tiled,
        hasContainer: Bool = true,
        defaultIconStyle: FinderMenuIconStyle = .brandColor,
        iconStyles: [String: FinderMenuIconStyle] = [:]
    ) -> NSMenu? {
        let contentMenu = NSMenu(title: "QuintBar")
        contentMenu.autoenablesItems = false
        func add(_ command: FinderCommand, _ selector: Selector) {
            guard !hidden.contains(command.rawValue) else { return }
            let title = command.template == nil ? command.title : "新建" + command.title
            let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
            item.target = receiver
            let style = iconStyles[command.rawValue] ?? defaultIconStyle
            item.image = FinderMenuIcons.finderMenuImage(symbol: command.semanticSymbol, style: style)
            applyMenuImageVisibility(item)
            contentMenu.addItem(item)
        }
        let formats: [(FinderCommand, Selector, Selector)] = [
            (.newText, #selector(createText(_:)), #selector(createTextHere(_:))),
            (.newMarkdown, #selector(createMarkdown(_:)), #selector(createMarkdownHere(_:))),
            (.newWord, #selector(createWord(_:)), #selector(createWordHere(_:))),
            (.newExcel, #selector(createExcel(_:)), #selector(createExcelHere(_:))),
            (.newSlides, #selector(createSlides(_:)), #selector(createSlidesHere(_:))),
            (.newCSV, #selector(createCSV(_:)), #selector(createCSVHere(_:))),
            (.newJSON, #selector(createJSON(_:)), #selector(createJSONHere(_:)))
        ]
        if hasContainer {
            for (command, selected, container) in formats {
                add(command, background ? container : selected)
            }
        }
        let startOfActions = contentMenu.numberOfItems
        add(.copyPaths, background ? #selector(copyContainer(_:)) : #selector(copyItems(_:)))
        add(.copyNames, background ? #selector(copyContainerName(_:)) : #selector(copyNames(_:)))
        if !background {
            add(.cut, #selector(cutItems(_:)))
            add(.copyTo, #selector(copyToFolder(_:)))
            add(.moveTo, #selector(moveToFolder(_:)))
            add(.stageForShelf, #selector(stageForShelfItems(_:)))
        }
        if hasContainer {
            add(.paste, background ? #selector(pasteInContainer(_:)) : #selector(pasteInItem(_:)))
        }
        if startOfActions > 0 && contentMenu.numberOfItems > startOfActions {
            contentMenu.insertItem(.separator(), at: startOfActions)
        }
        let startOfOpen = contentMenu.numberOfItems
        add(.terminal, background ? #selector(terminalInContainer(_:)) : #selector(terminalInItem(_:)))
        add(.appleTerminal, background ? #selector(systemTerminalInContainer(_:)) : #selector(systemTerminalInItem(_:)))
        add(.openInCode, background ? #selector(codeInContainer(_:)) : #selector(codeInItem(_:)))
        if startOfOpen > 0 && contentMenu.numberOfItems > startOfOpen {
            contentMenu.insertItem(.separator(), at: startOfOpen)
        }
        guard !contentMenu.items.isEmpty else { return nil }

        switch layout {
        case .tiled:
            return contentMenu
        case .merged:
            let outer = NSMenu(title: "QuintBar")
            outer.autoenablesItems = false
            let root = NSMenuItem(title: "QuintBar", action: nil, keyEquivalent: "")
            // Always show QuintBar's colorful brand icon in front of the merged "QuintBar" primary menu item.
            root.image = FinderMenuIcons.brandLogoImage(size: 16)
            applyMenuImageVisibility(root)
            root.submenu = contentMenu
            outer.addItem(root)
            return outer
        }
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
    @objc private func pasteInItem(_ sender: Any?) { run(.paste) }
    @objc private func pasteInContainer(_ sender: Any?) { run(.paste, container: true) }
    @objc private func terminalInItem(_ sender: Any?) { run(.terminal) }
    @objc private func terminalInContainer(_ sender: Any?) { run(.terminal, container: true) }

    private func run(_ command: FinderCommand, container: Bool = false) {
        let selected = container ? [] : (finder.selectedItemURLs() ?? []).filter(\.isFileURL)
        let target = finder.targetedURL().flatMap { $0.isFileURL ? $0 : nil }
        let urls = selected.isEmpty ? (target.map { [$0] } ?? []) : selected
        guard !urls.isEmpty else {
            NSLog("QuintBar Finder has no active selection for %@", command.rawValue)
            return
        }
        let request = FinderRequest(command: command, urls: urls)
        do {
            let trigger = try FinderBridge.address(for: request)
            let host = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            let config = NSWorkspace.OpenConfiguration()
            config.activates = command == .copyTo || command == .moveTo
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
