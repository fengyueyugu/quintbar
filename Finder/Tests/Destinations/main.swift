import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let fm = FileManager.default
let root = fm.temporaryDirectory.appendingPathComponent("quintbar-destination-" + UUID().uuidString, isDirectory: true)
try fm.createDirectory(at: root, withIntermediateDirectories: false)
defer { try? fm.removeItem(at: root) }

func folder(_ name: String) throws -> URL {
    let url = root.appendingPathComponent(name, isDirectory: true)
    try fm.createDirectory(at: url, withIntermediateDirectories: false)
    return url
}

let sources = try folder("sources")
let firstDestination = try folder("one")
let secondDestination = try folder("two")
// Upgrading from a version with a saved favorite must not expose it as a command or a transfer target.
precondition(FinderCommand(rawValue: "favorite") == nil)
precondition(FinderCommand.allCases.contains(.copyTo) && FinderCommand.allCases.contains(.moveTo))
let favorite = try folder("favorite")
UserDefaults.standard.register(defaults: ["finder.favoriteDirectory": favorite.path])
let model = FinderIntegration()
var panels = 0
var completions = 0
for copy in [true, false] {
    for destination: URL? in [nil, firstDestination, secondDestination] {
        let source = sources.appendingPathComponent("item-\(panels)")
        let contents = Data(source.lastPathComponent.utf8)
        try contents.write(to: source)
        let previous = panels
        try model.chooseAndTransfer([source], copy: copy) { panel in
            panels += 1
            precondition(panel.canChooseDirectories && !panel.canChooseFiles && panel.canCreateDirectories)
            precondition(panel.title == (copy ? "选择复制目标" : "选择移动目标"))
            precondition(panel.prompt == (copy ? "复制到这里" : "移动到这里"))
            guard panel.directoryURL?.resolvingSymlinksInPath().path == sources.resolvingSymlinksInPath().path else {
                fputs("The destination picker must start at the current Finder directory.\n", stderr)
                exit(1)
            }
            // A second menu event during this dialog must not open another picker or start a transfer.
            do {
                try model.chooseAndTransfer([source], copy: copy) { _ in fatalError("A duplicate picker was opened") }
            } catch { fatalError("Unexpected nested command error: \(error)") }
            return destination
        }
        precondition(panels == previous + 1)
        if let destination {
            let deadline = Date().addingTimeInterval(5)
            while model.activeID != nil && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            precondition(model.activeID == nil && model.receipts.first?.completedCount == 1)
            let actual = try Data(contentsOf: destination.appendingPathComponent(source.lastPathComponent))
            precondition(actual == contents && fm.fileExists(atPath: source.path) == copy)
            completions += 1
        } else {
            let untouched = try Data(contentsOf: source)
            precondition(model.activeID == nil && untouched == contents)
        }
        precondition(model.receipts.count == completions)
    }
}
let favoriteContents = try fm.contentsOfDirectory(atPath: favorite.path)
precondition(panels == 6 && completions == 4 && favoriteContents.isEmpty)
print("Six native Finder picker configurations passed: two cancellations, four distinct transfer requests, reentrant dialogs suppressed.")

// Test FinderDisplaySettings live zero-flash toggles against isolated temporary CFPreferences domains.
let testDomain = ("local.quintbar.findertest." + UUID().uuidString) as CFString
defer {
    CFPreferencesSetValue(FinderDisplaySettings.hiddenFilesKey, nil, testDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    CFPreferencesSetValue(FinderDisplaySettings.fileExtensionsKey, nil, testDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    CFPreferencesSynchronize(testDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
}
FinderDisplaySettings.resetHiddenStateCacheForTesting()
var liveProcess = FinderDisplaySettings.FinderProcess(pid: 1001, launchDate: Date(timeIntervalSince1970: 100))
var liveToggles: [pid_t] = []
let changedHiddenOn = try FinderDisplaySettings.setHiddenFilesVisible(true, domain: testDomain, finder: { liveProcess }) { liveToggles.append($0) }
precondition(changedHiddenOn && liveToggles == [1001])
precondition(FinderDisplaySettings.readBool(key: FinderDisplaySettings.hiddenFilesKey, domain: testDomain) == true)
let repeatHiddenOn = try FinderDisplaySettings.setHiddenFilesVisible(true, domain: testDomain, finder: { liveProcess }) { liveToggles.append($0) }
precondition(!repeatHiddenOn && liveToggles == [1001])
let changedHiddenOff = try FinderDisplaySettings.setHiddenFilesVisible(false, domain: testDomain, finder: { liveProcess }) { liveToggles.append($0) }
precondition(changedHiddenOff && liveToggles == [1001, 1001])
precondition(FinderDisplaySettings.readBool(key: FinderDisplaySettings.hiddenFilesKey, domain: testDomain) == false)

// A new Finder PID re-seeds effective live state from persisted disk preference.
liveProcess = FinderDisplaySettings.FinderProcess(pid: 2002, launchDate: Date(timeIntervalSince1970: 200))
let changedHiddenOnNewPID = try FinderDisplaySettings.setHiddenFilesVisible(true, domain: testDomain, finder: { liveProcess }) { liveToggles.append($0) }
precondition(changedHiddenOnNewPID && liveToggles == [1001, 1001, 2002])

var extCalls: [Bool] = []
let changedExtOn = try FinderDisplaySettings.setFileExtensionsVisible(true, domain: testDomain, finder: { liveProcess }) { extCalls.append($0) }
precondition(changedExtOn && extCalls == [true])
let changedExtOff = try FinderDisplaySettings.setFileExtensionsVisible(false, domain: testDomain, finder: { liveProcess }) { extCalls.append($0) }
precondition(changedExtOff && extCalls == [true, false])
// When Finder is not running, falls back to writing NSGlobalDomain directly.
let fallbackExtOn = try FinderDisplaySettings.setFileExtensionsVisible(true, domain: testDomain, finder: { nil }) { extCalls.append($0) }
precondition(fallbackExtOn && extCalls == [true, false])
precondition(FinderDisplaySettings.readBool(key: FinderDisplaySettings.fileExtensionsKey, domain: testDomain) == true)
let fallbackExtRepeat = try FinderDisplaySettings.setFileExtensionsVisible(true, domain: testDomain, finder: { nil }) { extCalls.append($0) }
precondition(!fallbackExtRepeat && extCalls == [true, false])
print("Finder live zero-flash hidden-files & extensions toggles, idempotence, PID cache reset and offline fallback passed.")

// Test per-file extensionHidden batching (skips plain folders, dotfiles, symlinks, and `/`).
let extDir = root.appendingPathComponent("ext-batch", isDirectory: true)
try fm.createDirectory(at: extDir, withIntermediateDirectories: false)
let pdfFile = extDir.appendingPathComponent("report.pdf")
let txtFile = extDir.appendingPathComponent("notes.txt")
let appPkg = extDir.appendingPathComponent("Demo.app", isDirectory: true)
let plainDir = extDir.appendingPathComponent("gource-0.55", isDirectory: true)
let dotFile = extDir.appendingPathComponent(".env")
let symlinkFile = extDir.appendingPathComponent("alias.pdf")
try Data("pdf".utf8).write(to: pdfFile)
try Data("txt".utf8).write(to: txtFile)
try fm.createDirectory(at: appPkg, withIntermediateDirectories: false)
try fm.createDirectory(at: plainDir, withIntermediateDirectories: false)
try Data("SECRET=1".utf8).write(to: dotFile)
try fm.createSymbolicLink(at: symlinkFile, withDestinationURL: pdfFile)
func isExtHidden(_ url: URL) throws -> Bool {
    (try fm.attributesOfItem(atPath: url.path)[.extensionHidden] as? Bool) ?? false
}
let hiddenCount = FinderDisplaySettings.applyExtensionHidden(true, to: [extDir])
precondition(hiddenCount == 2, "report.pdf and notes.txt should transition to hidden; .app is already hidden by macOS")
let pdfHidden = try isExtHidden(pdfFile)
let txtHidden = try isExtHidden(txtFile)
let appHidden = try isExtHidden(appPkg)
let dirHidden = try isExtHidden(plainDir)
let dotHidden = try isExtHidden(dotFile)
precondition(pdfHidden && txtHidden && appHidden && !dirHidden && !dotHidden)
precondition(FinderDisplaySettings.applyExtensionHidden(true, to: [URL(fileURLWithPath: "/")]) == 0)
let singleShow = FinderDisplaySettings.applyExtensionHidden(false, to: [pdfFile])
precondition(singleShow == 1)
let pdfAfterSingle = try isExtHidden(pdfFile)
let txtAfterSingle = try isExtHidden(txtFile)
precondition(!pdfAfterSingle && txtAfterSingle)
let folderShowCalls = try FinderDisplaySettings.setFileExtensionsVisible(true, urls: [extDir], domain: testDomain, finder: { liveProcess }) { extCalls.append($0) }
precondition(folderShowCalls && extCalls.last == true)
let txtAfterFolderShow = try isExtHidden(txtFile)
precondition(!txtAfterFolderShow)
print("Finder per-file extensionHidden batching (files, packages, folder/dotfile/symlink/root guards) passed.")

// Test FinderDisplaySettings.ensureToolbarItem against isolated temporary CFPreferences domains.
let toolbarDomain = ("local.quintbar.findertoolbar." + UUID().uuidString) as CFString
defer {
    CFPreferencesSetValue(FinderDisplaySettings.toolbarConfigKey, nil, toolbarDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    CFPreferencesSynchronize(toolbarDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
}
let extID = "local.quintbar.app.finder"
var toolbarRelaunches = 0
// Missing config returns false safely without creating a broken dict or relaunching.
let missingInserted = try FinderDisplaySettings.ensureToolbarItem(extensionID: extID, domain: toolbarDomain) { toolbarRelaunches += 1 }
precondition(!missingInserted)
precondition(toolbarRelaunches == 0)
precondition(!FinderDisplaySettings.isToolbarItemPresent(extensionID: extID, domain: toolbarDomain))

// Existing config with SRCH inserts right before SRCH and preserves unrelated keys.
let initialToolbar: [String: Any] = [
    "TB Display Mode": 2,
    "TB Is Shown": 1,
    FinderDisplaySettings.toolbarItemIdentifiersKey: [
        "com.apple.finder.BACK",
        "me.vkr.fg.finder",
        FinderDisplaySettings.toolbarSearchItemIdentifier
    ]
]
CFPreferencesSetValue(FinderDisplaySettings.toolbarConfigKey, initialToolbar as CFDictionary, toolbarDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
CFPreferencesSynchronize(toolbarDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
let inserted = try FinderDisplaySettings.ensureToolbarItem(extensionID: extID, domain: toolbarDomain) { toolbarRelaunches += 1 }
precondition(inserted)
precondition(toolbarRelaunches == 1)
precondition(FinderDisplaySettings.isToolbarItemPresent(extensionID: extID, domain: toolbarDomain))
let updatedToolbar = CFPreferencesCopyValue(FinderDisplaySettings.toolbarConfigKey, toolbarDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as! [String: Any]
precondition((updatedToolbar["TB Display Mode"] as? Int) == 2 && (updatedToolbar["TB Is Shown"] as? Int) == 1)
precondition((updatedToolbar[FinderDisplaySettings.toolbarItemIdentifiersKey] as? [String]) == [
    "com.apple.finder.BACK",
    "me.vkr.fg.finder",
    extID,
    FinderDisplaySettings.toolbarSearchItemIdentifier
])
// Repeat call is idempotent.
let repeatedInsert = try FinderDisplaySettings.ensureToolbarItem(extensionID: extID, domain: toolbarDomain) { toolbarRelaunches += 1 }
precondition(!repeatedInsert)
precondition(toolbarRelaunches == 1)

// Dict without SRCH appends at the end; missing TB Item Identifiers falls back to TB Default Item Identifiers.
let noSearchToolbar: [String: Any] = [
    FinderDisplaySettings.toolbarDefaultIdentifiersKey: ["com.apple.finder.BACK", "com.apple.finder.SWCH"]
]
CFPreferencesSetValue(FinderDisplaySettings.toolbarConfigKey, noSearchToolbar as CFDictionary, toolbarDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
CFPreferencesSynchronize(toolbarDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
let fallbackInserted = try FinderDisplaySettings.ensureToolbarItem(extensionID: extID, domain: toolbarDomain) { toolbarRelaunches += 1 }
precondition(fallbackInserted)
precondition(toolbarRelaunches == 2)
let fallbackToolbar = CFPreferencesCopyValue(FinderDisplaySettings.toolbarConfigKey, toolbarDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as! [String: Any]
precondition((fallbackToolbar[FinderDisplaySettings.toolbarItemIdentifiersKey] as? [String]) == ["com.apple.finder.BACK", "com.apple.finder.SWCH", extID])
print("Finder toolbar automatic registration, idempotence, default fallback and key preservation passed.")
