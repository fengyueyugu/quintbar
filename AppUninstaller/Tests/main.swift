import AppKit
import Darwin
import Foundation
import SwiftUI

private var passedChecks = 0

private func expect(_ condition: @autoclosure () throws -> Bool, _ message: String, file: StaticString = #file, line: UInt = #line) rethrows {
    if !(try condition()) {
        fputs("FAIL [\(file):\(line)] \(message)\n", stderr)
        exit(1)
    }
    passedChecks += 1
}

@discardableResult
private func createMockAppBundle(
    in parentDir: URL,
    folderName: String,
    bundleID: String,
    displayName: String,
    version: String = "1.2.0",
    payloadSize: Int = 4096
) throws -> URL {
    let appURL = parentDir.appendingPathComponent(folderName, isDirectory: true)
    let contentsURL = appURL.appendingPathComponent("Contents", isDirectory: true)
    let macosURL = contentsURL.appendingPathComponent("MacOS", isDirectory: true)
    try FileManager.default.createDirectory(at: macosURL, withIntermediateDirectories: true)

    let plist: [String: Any] = [
        "CFBundleIdentifier": bundleID,
        "CFBundleDisplayName": displayName,
        "CFBundleName": displayName,
        "CFBundleShortVersionString": version,
        "CFBundleExecutable": "MockBin"
    ]
    let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    try plistData.write(to: contentsURL.appendingPathComponent("Info.plist"))
    try Data(repeating: 0x5A, count: payloadSize).write(to: macosURL.appendingPathComponent("MockBin"))
    return appURL
}

private func testInventoryProtectionAndResidualGuardrails() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("qb-uninstaller-test-\(UUID().uuidString)")
    let appsDir = root.appendingPathComponent("Applications", isDirectory: true)
    let fakeHome = root.appendingPathComponent("Home", isDirectory: true)
    let fakeLibrary = fakeHome.appendingPathComponent("Library", isDirectory: true)
    let fakeDocs = fakeHome.appendingPathComponent("Documents", isDirectory: true)
    try FileManager.default.createDirectory(at: appsDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: fakeDocs, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    // Create 1) QuintBar itself, 2) Finder mock, 3) Third-party SampleApp, 4) Short-name app ("Git")
    let selfAppURL = try createMockAppBundle(
        in: appsDir,
        folderName: "QuintBar.app",
        bundleID: "local.quintbar.app",
        displayName: "QuintBar"
    )
    _ = try createMockAppBundle(
        in: appsDir,
        folderName: "FakeFinder.app",
        bundleID: "com.apple.finder",
        displayName: "Finder"
    )
    let demoAppURL = try createMockAppBundle(
        in: appsDir,
        folderName: "AcmeStudio.app",
        bundleID: "com.acme.studio",
        displayName: "AcmeStudio",
        payloadSize: 32_768
    )
    _ = try createMockAppBundle(
        in: appsDir,
        folderName: "GoogleHelper.app",
        bundleID: "com.vendor.googlehelper",
        displayName: "Google" // intentionally collides with shared vendor name "Google"
    )

    // Symlinked `.app` in Applications must be ignored during inventory discovery
    try FileManager.default.createSymbolicLink(
        at: appsDir.appendingPathComponent("SymlinkedApp.app"),
        withDestinationURL: demoAppURL
    )

    let fixedDate = Date(timeIntervalSince1970: 1_710_000_000)
    let scanner = AppInventoryScanner(
        searchRoots: [appsDir],
        selfBundleURL: selfAppURL,
        selfBundleID: "local.quintbar.app"
    )
    let discovered = scanner.discoverApplications { url in
        url.standardizedFileURL.path == demoAppURL.standardizedFileURL.path ? fixedDate : nil
    }
    expect(discovered.count == 4, "Expected 4 real app bundles (symlink skipped), got \(discovered.count)")

    let selfRec = discovered.first { $0.bundleID == "local.quintbar.app" }!
    expect(selfRec.protection == .selfApplication && selfRec.isProtected, "QuintBar itself must be marked protected")

    let finderRec = discovered.first { $0.bundleID == "com.apple.finder" }!
    expect(finderRec.isProtected, "com.apple.finder must be marked systemProtected")

    var demoRec = discovered.first { $0.bundleID == "com.acme.studio" }!
    expect(!demoRec.isProtected, "User-writable third-party app must be uninstallable")
    expect(demoRec.lastUsedAt == fixedDate, "Expected Spotlight lastUsedAt date when available")
    expect(selfRec.lastUsedAt == nil, "Missing Spotlight date must remain nil (never fabricated)")

    demoRec.allocatedBytes = AppInventoryScanner.computeAllocatedBytes(at: demoRec.url)
    expect((demoRec.allocatedBytes ?? 0) >= 32_768, "Allocated bytes must include bundle payload")

    // Populate `~/Library` whitelisted directories + dangerous traps
    let appSupport = fakeLibrary.appendingPathComponent("Application Support", isDirectory: true)
    let caches = fakeLibrary.appendingPathComponent("Caches", isDirectory: true)
    let prefs = fakeLibrary.appendingPathComponent("Preferences", isDirectory: true)
    let byHost = prefs.appendingPathComponent("ByHost", isDirectory: true)
    let savedState = fakeLibrary.appendingPathComponent("Saved Application State", isDirectory: true)
    let containers = fakeLibrary.appendingPathComponent("Containers", isDirectory: true)
    for dir in [appSupport, caches, byHost, savedState, containers] {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    // Legitimate exact Bundle ID residuals
    let exactSupport = appSupport.appendingPathComponent("com.acme.studio", isDirectory: true)
    try FileManager.default.createDirectory(at: exactSupport, withIntermediateDirectories: true)
    try Data("db".utf8).write(to: exactSupport.appendingPathComponent("state.db"))

    let exactPref = prefs.appendingPathComponent("com.acme.studio.plist")
    try Data("plist".utf8).write(to: exactPref)

    let exactByHost = byHost.appendingPathComponent("com.acme.studio.ABC-123.plist")
    try Data("byhost".utf8).write(to: exactByHost)

    let exactSaved = savedState.appendingPathComponent("com.acme.studio.savedState", isDirectory: true)
    try FileManager.default.createDirectory(at: exactSaved, withIntermediateDirectories: true)

    // Sibling installed app `com.acme.studio.pro` data MUST NOT be claimed by `com.acme.studio`!
    let siblingSupport = appSupport.appendingPathComponent("com.acme.studio.pro", isDirectory: true)
    try FileManager.default.createDirectory(at: siblingSupport, withIntermediateDirectories: true)
    let siblingByHost = byHost.appendingPathComponent("com.acme.studio.pro.ABC-123.plist")
    try Data("pro-byhost".utf8).write(to: siblingByHost)

    // Uninstalled helper sub-directory `com.acme.studio.helper` must degrade to `.needsManualReview` (not `.exactBundleID`)
    let derivedHelper = appSupport.appendingPathComponent("com.acme.studio.helper", isDirectory: true)
    try FileManager.default.createDirectory(at: derivedHelper, withIntermediateDirectories: true)

    // Manual-review app-name residual
    let reviewSupport = appSupport.appendingPathComponent("AcmeStudio", isDirectory: true)
    try FileManager.default.createDirectory(at: reviewSupport, withIntermediateDirectories: true)

    // TRAP 1: Symlink inside `~/Library/Caches/com.acme.studio` pointing to `~/Documents/ImportantNotes`!
    let userNotes = fakeDocs.appendingPathComponent("ImportantNotes", isDirectory: true)
    try FileManager.default.createDirectory(at: userNotes, withIntermediateDirectories: true)
    try Data("PRECIOUS_DOC".utf8).write(to: userNotes.appendingPathComponent("thesis.md"))
    try FileManager.default.createSymbolicLink(
        at: caches.appendingPathComponent("com.acme.studio"),
        withDestinationURL: userNotes
    )

    // TRAP 2: Shared vendor directory `~/Library/Application Support/Google`
    let sharedGoogle = appSupport.appendingPathComponent("Google", isDirectory: true)
    try FileManager.default.createDirectory(at: sharedGoogle, withIntermediateDirectories: true)

    let residualScanner = AppResidualScanner(userHomeDirectory: fakeHome)
    let demoScan = residualScanner.scanResiduals(
        for: demoRec,
        otherInstalledBundleIDs: ["com.acme.studio.pro"]
    )

    // Every discovered residual MUST default to `isSelected == false` (Decision A4)!
    expect(demoScan.items.allSatisfy { $0.isSelected == false },
           "Every associated residual MUST default to unselected (isSelected == false)")
    expect(demoScan.exactItems.count == 4, "Expected 4 exact Bundle ID residuals (support, plist, byHost, savedState), got \(demoScan.exactItems.count)")
    expect(!demoScan.items.contains { $0.url.lastPathComponent.contains("com.acme.studio.pro") },
           "Installed sibling app com.acme.studio.pro data & ByHost plist MUST NOT be matched!")
    expect(demoScan.reviewItems.count == 2,
           "Expected 2 manual-review items (AcmeStudio + com.acme.studio.helper), got \(demoScan.reviewItems.count)")
    expect(!demoScan.items.contains { $0.url.path.contains("Caches/com.acme.studio") },
           "Symlink residual pointing to ~/Documents MUST be rejected by lstat guard")

    // Verify shared vendor directory "Google" is NEVER offered even when an app is named "Google"
    let googleAppRec = discovered.first { $0.bundleID == "com.vendor.googlehelper" }!
    let googleScan = residualScanner.scanResiduals(for: googleAppRec)
    expect(!googleScan.items.contains { $0.url.lastPathComponent == "Google" },
           "Shared vendor directory ~/Library/Application Support/Google must NEVER be offered for removal")
}

private func testExecutorRunningCheckTOCTOUAndTrashOnly() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("qb-uninstaller-exec-\(UUID().uuidString)")
    let appsDir = root.appendingPathComponent("Applications", isDirectory: true)
    let fakeHome = root.appendingPathComponent("Home", isDirectory: true)
    let fakeTrash = root.appendingPathComponent("SimulatedTrash", isDirectory: true)
    let fakePrefs = fakeHome.appendingPathComponent("Library/Preferences", isDirectory: true)
    let fakeCaches = fakeHome.appendingPathComponent("Library/Caches", isDirectory: true)
    for dir in [appsDir, fakeTrash, fakePrefs, fakeCaches] {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    defer { try? FileManager.default.removeItem(at: root) }

    let targetURL = try createMockAppBundle(
        in: appsDir,
        folderName: " disposable.app".trimmingCharacters(in: .whitespaces),
        bundleID: "com.disposable.tool",
        displayName: "DisposableTool"
    )
    let prefFile = fakePrefs.appendingPathComponent("com.disposable.tool.plist")
    let cacheDir = fakeCaches.appendingPathComponent("com.disposable.tool", isDirectory: true)
    try Data("pref-bytes".utf8).write(to: prefFile)
    try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
    try Data("cache-bytes".utf8).write(to: cacheDir.appendingPathComponent("blob.bin"))

    let invScanner = AppInventoryScanner(
        searchRoots: [appsDir],
        selfBundleURL: URL(fileURLWithPath: "/Applications/QuintBar.app"),
        selfBundleID: "local.quintbar.app"
    )
    let appRecord = invScanner.discoverApplications().first { $0.bundleID == "com.disposable.tool" }!
    let resScanner = AppResidualScanner(userHomeDirectory: fakeHome)
    var residuals = resScanner.scanResiduals(for: appRecord).items
    expect(residuals.count == 2, "Expected pref + cache residuals")

    var simulatedRunning: [RunningProcessSnapshot] = [
        RunningProcessSnapshot(pid: 4242, bundleID: "com.disposable.tool", bundleURL: targetURL)
    ]

    let makeExecutor = {
        AppUninstallExecutor(
            scanner: invScanner,
            userHomeDirectory: fakeHome,
            runningProcessesProvider: { simulatedRunning },
            gracefulTerminateHandler: { _ in
                simulatedRunning.removeAll()
                return true
            },
            trashItemHandler: { url in
                let dest = fakeTrash.appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent)
                try FileManager.default.moveItem(at: url, to: dest)
                return dest
            }
        )
    }

    // 1. Must block when target app is running and `requestQuitIfRunning == false`
    var blockedRunning = false
    do {
        _ = try await makeExecutor().uninstall(app: appRecord, residuals: residuals, requestQuitIfRunning: false)
    } catch AppUninstallError.runningProcessesActive {
        blockedRunning = true
    }
    expect(blockedRunning, "Uninstaller must block when target app is still running")
    // 1b. Nested LoginItem / Helper process inside `<App.app>/Contents/...` must also block uninstall!
    simulatedRunning = [
        RunningProcessSnapshot(
            pid: 4343,
            bundleID: "com.disposable.tool.loginhelper",
            bundleURL: targetURL.appendingPathComponent("Contents/Library/LoginItems/Helper.app")
        )
    ]
    var blockedNestedHelper = false
    do {
        _ = try await makeExecutor().uninstall(app: appRecord, residuals: residuals, requestQuitIfRunning: false)
    } catch AppUninstallError.runningProcessesActive {
        blockedNestedHelper = true
    }
    expect(blockedNestedHelper, "Nested helper running inside .app bundle must also block uninstall")

    // 2. TOCTOU protection: tamper with `Info.plist` CFBundleIdentifier after scan -> must abort!
    let plistPath = targetURL.appendingPathComponent("Contents/Info.plist")
    let originalPlist = try Data(contentsOf: plistPath)
    let tamperedPlist = try PropertyListSerialization.data(
        fromPropertyList: ["CFBundleIdentifier": "com.other.replaced"],
        format: .xml,
        options: 0
    )
    try tamperedPlist.write(to: plistPath)
    simulatedRunning.removeAll()
    var caughtTOCTOU = false
    do {
        _ = try await makeExecutor().uninstall(app: appRecord, residuals: residuals, requestQuitIfRunning: false)
    } catch AppUninstallError.identityChangedOrReplaced {
        caughtTOCTOU = true
    }
    expect(caughtTOCTOU, "TOCTOU mismatch in CFBundleIdentifier must abort uninstall")
    try originalPlist.write(to: plistPath)

    // 3. Select ONLY `cacheDir` (leave `prefFile` unselected = false), simulate running -> graceful quit -> move to Trash
    for idx in residuals.indices {
        residuals[idx].isSelected = (residuals[idx].category == .caches)
    }
    simulatedRunning = [RunningProcessSnapshot(pid: 5151, bundleID: "com.disposable.tool", bundleURL: targetURL)]
    let receipt = try await makeExecutor().uninstall(app: appRecord, residuals: residuals, requestQuitIfRunning: true)

    expect(!FileManager.default.fileExists(atPath: targetURL.path), ".app must be moved out of Applications")
    expect(FileManager.default.fileExists(atPath: receipt.appRecycled.trashedURL.path), ".app must exist intact inside Trash for Put Back recovery")
    expect(receipt.residualsRecycled.count == 1, "Only the 1 selected residual must be moved to Trash")
    expect(!FileManager.default.fileExists(atPath: cacheDir.path), "Selected cache residual must be moved to Trash")
    expect(FileManager.default.fileExists(atPath: prefFile.path), "Unselected preference file MUST remain untouched")

    // 4. Source code audit assertion: `AppUninstaller/` production files must NEVER invoke `removeItem(`!
    let moduleDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("AppUninstaller")
    let swiftFiles = try FileManager.default.contentsOfDirectory(at: moduleDir, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "swift" }
    for file in swiftFiles {
        let source = try String(contentsOf: file, encoding: .utf8)
        expect(!source.contains("removeItem("),
               "Production file \(file.lastPathComponent) must NEVER call FileManager.removeItem (Trash only!)")
    }
}

@MainActor
private func testControllerSortingSelectionAndUI() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("qb-uninstaller-ui-\(UUID().uuidString)")
    let appsDir = root.appendingPathComponent("Applications", isDirectory: true)
    let fakeHome = root.appendingPathComponent("Home", isDirectory: true)
    let appSupport = fakeHome.appendingPathComponent("Library/Application Support", isDirectory: true)
    try FileManager.default.createDirectory(at: appsDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let smallURL = try createMockAppBundle(
        in: appsDir,
        folderName: "SmallApp.app",
        bundleID: "com.demo.small",
        displayName: "SmallApp",
        payloadSize: 2048
    )
    let largeURL = try createMockAppBundle(
        in: appsDir,
        folderName: "LargeSuite.app",
        bundleID: "com.demo.large",
        displayName: "LargeSuite",
        payloadSize: 65_536
    )

    // Create 1 exact Bundle ID residual + 1 name-only manual review residual for LargeSuite
    try FileManager.default.createDirectory(
        at: appSupport.appendingPathComponent("com.demo.large"),
        withIntermediateDirectories: true
    )
    try FileManager.default.createDirectory(
        at: appSupport.appendingPathComponent("LargeSuite"),
        withIntermediateDirectories: true
    )

    let inv = AppInventoryScanner(
        searchRoots: [appsDir],
        selfBundleURL: URL(fileURLWithPath: "/Applications/QuintBar.app"),
        selfBundleID: "local.quintbar.app"
    )
    let res = AppResidualScanner(userHomeDirectory: fakeHome)
    let recentDate = Date(timeIntervalSince1970: 1_720_000_000)

    let controller = AppUninstallerController(
        inventoryScanner: inv,
        residualScanner: res,
        lastUsedDateProvider: { url in
            url.standardizedFileURL.path == largeURL.standardizedFileURL.path ? recentDate : nil
        }
    )

    await controller.runScanNowForTesting()
    expect(controller.apps.count == 2, "Controller must discover both test apps")

    // Default sort is `.sizeDescending` -> LargeSuite first
    expect(controller.filteredApps.first?.bundleID == "com.demo.large", "Size descending must place LargeSuite first")

    // Switch to `.leastRecentlyUsed` -> SmallApp (`nil` lastUsedAt) comes before recently used LargeSuite
    controller.sortOrder = .leastRecentlyUsed
    expect(controller.filteredApps.first?.bundleID == "com.demo.small", "LRU sort must surface never-used app first")
    _ = smallURL

    // Regression for live GUI E2E finding: filtering via `query` must immediately reconcile `selectedApp`
    // so the right-hand detail/recycle button NEVER points to a filtered-out hidden application!
    controller.selectedAppID = largeURL.standardizedFileURL.path
    expect(controller.selectedApp?.bundleID == "com.demo.large", "Selected LargeSuite initially")
    controller.query = "SmallApp"
    expect(controller.filteredApps.count == 1 && controller.selectedApp?.bundleID == "com.demo.small",
           "Filtering to SmallApp must immediately switch selectedApp away from hidden LargeSuite!")
    controller.query = ""

    // Select LargeSuite and verify `selectAllExactResiduals()` NEVER selects `.needsManualReview`
    controller.selectedAppID = largeURL.standardizedFileURL.path
    try? await Task.sleep(nanoseconds: 100_000_000)
    expect(controller.residualScan.exactItems.count == 1 && controller.residualScan.reviewItems.count == 1,
           "Expected 1 exact + 1 manual review residual")
    expect(controller.selectedResidualCount == 0, "Initial selected residual count must be 0")
    controller.selectAllExactResiduals()
    expect(controller.selectedResidualCount == 1, "selectAllExactResiduals must select ONLY exact items")
    expect(controller.residualScan.reviewItems.allSatisfy { !$0.isSelected },
           "Manual-review residuals must remain unselected after selectAllExactResiduals")

    // Offscreen SwiftUI mounting verification
    let host = NSHostingView(rootView: AppUninstallerView(controller: controller))
    host.frame = NSRect(x: 0, y: 0, width: 860, height: 720)
    host.layoutSubtreeIfNeeded()
    expect(host.fittingSize.height > 150, "AppUninstallerView must lay out cleanly")
}

private func testBackgroundServiceDetectionAndStopBeforeTrash() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("qb-uninstaller-bgsvc-\(UUID().uuidString)")
    let appsDir = root.appendingPathComponent("Applications", isDirectory: true)
    let fakeHome = root.appendingPathComponent("Home", isDirectory: true)
    let fakeTrash = root.appendingPathComponent("SimulatedTrash", isDirectory: true)
    let userAgentsDir = fakeHome.appendingPathComponent("Library/LaunchAgents", isDirectory: true)
    let sysDaemonsDir = root.appendingPathComponent("SystemLaunchDaemons", isDirectory: true)
    let sysAgentsDir = root.appendingPathComponent("SystemLaunchAgents", isDirectory: true)
    for dir in [appsDir, fakeTrash, userAgentsDir, sysDaemonsDir, sysAgentsDir] {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    defer { try? FileManager.default.removeItem(at: root) }

    // Create Karabiner-style app bundle with embedded SMAppService LaunchAgents, LaunchDaemons, and SystemExtension
    let appURL = try createMockAppBundle(
        in: appsDir,
        folderName: "KarabinerMock.app",
        bundleID: "org.pqrs.Karabiner-Elements",
        displayName: "Karabiner-Elements"
    )
    let embeddedAgents = appURL.appendingPathComponent("Contents/Library/LaunchAgents", isDirectory: true)
    let embeddedDaemons = appURL.appendingPathComponent("Contents/Library/LaunchDaemons", isDirectory: true)
    let embeddedSysExt = appURL.appendingPathComponent("Contents/Library/SystemExtensions/org.pqrs.Driver.systemextension/Contents", isDirectory: true)
    for dir in [embeddedAgents, embeddedDaemons, embeddedSysExt] {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    let agentPlist: [String: Any] = [
        "Label": "org.pqrs.service.agent.Karabiner-Core-Service-v3",
        "BundleProgram": "Contents/Helpers/Karabiner-Core-Service.app/Contents/MacOS/Karabiner-Core-Service"
    ]
    try PropertyListSerialization.data(fromPropertyList: agentPlist, format: .xml, options: 0)
        .write(to: embeddedAgents.appendingPathComponent("org.pqrs.service.agent.Karabiner-Core-Service-v3.plist"))

    // Malicious label injection attempt MUST be ignored by `isSafeLaunchdLabel`
    let maliciousPlist: [String: Any] = [
        "Label": "org.evil;rm -rf /",
        "BundleProgram": "Contents/MacOS/MockBin"
    ]
    try PropertyListSerialization.data(fromPropertyList: maliciousPlist, format: .xml, options: 0)
        .write(to: embeddedAgents.appendingPathComponent("malicious.plist"))

    let daemonPlist: [String: Any] = [
        "Label": "org.pqrs.service.daemon.Karabiner-Core-Service-v3",
        "BundleProgram": "Contents/Helpers/Karabiner-Core-Service.app/Contents/MacOS/Karabiner-Core-Service"
    ]
    try PropertyListSerialization.data(fromPropertyList: daemonPlist, format: .xml, options: 0)
        .write(to: embeddedDaemons.appendingPathComponent("org.pqrs.service.daemon.Karabiner-Core-Service-v3.plist"))

    let sysExtInfo: [String: Any] = [
        "CFBundleIdentifier": "org.pqrs.Karabiner-DriverKit-VirtualHIDDevice"
    ]
    try PropertyListSerialization.data(fromPropertyList: sysExtInfo, format: .xml, options: 0)
        .write(to: embeddedSysExt.appendingPathComponent("Info.plist"))

    // Legacy external ~/Library/LaunchAgents plist pointing into the `.app` bundle
    let legacyAgentPlist: [String: Any] = [
        "Label": "org.pqrs.legacy.helper",
        "ProgramArguments": [appURL.appendingPathComponent("Contents/Helpers/LegacyHelper").path]
    ]
    let legacyPlistURL = userAgentsDir.appendingPathComponent("org.pqrs.legacy.helper.plist")
    try PropertyListSerialization.data(fromPropertyList: legacyAgentPlist, format: .xml, options: 0)
        .write(to: legacyPlistURL)

    let invScanner = AppInventoryScanner(
        searchRoots: [appsDir],
        selfBundleURL: URL(fileURLWithPath: "/Applications/QuintBar.app"),
        selfBundleID: "local.quintbar.app"
    )
    let appRecord = invScanner.discoverApplications().first { $0.bundleID == "org.pqrs.Karabiner-Elements" }!

    // Residual scanner must also discover the matching ~/Library/LaunchAgents plist (default unselected!)
    let resScanner = AppResidualScanner(userHomeDirectory: fakeHome)
    let residualResult = resScanner.scanResiduals(for: appRecord)
    expect(residualResult.exactItems.contains { $0.category == .launchAgents && $0.url.lastPathComponent == "org.pqrs.legacy.helper.plist" },
           "Residual scanner must detect matching ~/Library/LaunchAgents plist as exact match")
    expect(residualResult.items.allSatisfy { !$0.isSelected },
           "LaunchAgents residual must still default to unselected")

    // Mock launchctl + BSD process table (including reverse-mapped PID and standalone headless helper)
    final class MockState: @unchecked Sendable {
        let lock = NSLock()
        var events: [String] = []
        var alivePIDs: Set<pid_t> = [1003, 999, 7777, 547]

        func record(_ event: String) {
            lock.lock()
            events.append(event)
            lock.unlock()
        }

        func killPID(_ pid: pid_t, sig: Int32) {
            lock.lock()
            events.append("signal:\(pid):\(sig)")
            alivePIDs.remove(pid)
            lock.unlock()
        }

        func isAlive(_ pid: pid_t) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return alivePIDs.contains(pid)
        }

        func snapshotEvents() -> [String] {
            lock.lock()
            defer { lock.unlock() }
            return events
        }
    }
    let state = MockState()

    let mockInspector = AppBackgroundServiceInspector(
        currentUID: 501,
        userHomeDirectory: fakeHome,
        systemLaunchDaemonsDirectory: sysDaemonsDir,
        systemLaunchAgentsDirectory: sysAgentsDir,
        launchctlRunner: { args in
            if args == ["list"] {
                return LaunchctlCommandResult(exitCode: 0, output: """
                PID\tStatus\tLabel
                1003\t0\torg.pqrs.service.agent.Karabiner-Core-Service-v3
                999\t0\torg.pqrs.service.agent.Karabiner-Console-User-Server-v3
                -\t0\torg.pqrs.legacy.helper
                """)
            }
            state.record("launchctl:" + args.joined(separator: " "))
            return LaunchctlCommandResult(exitCode: 0, output: "")
        },
        bsdProcessProvider: {
            [
                BSDProcessEntry(pid: 1003, uid: 501, executablePath: appURL.appendingPathComponent("Contents/Helpers/Karabiner-Core-Service.app/Contents/MacOS/Karabiner-Core-Service").path),
                BSDProcessEntry(pid: 999, uid: 501, executablePath: appURL.appendingPathComponent("Contents/Helpers/Karabiner-Console-User-Server.app/Contents/MacOS/Karabiner-Console-User-Server").path),
                BSDProcessEntry(pid: 7777, uid: 501, executablePath: appURL.appendingPathComponent("Contents/Helpers/HeadlessDaemon").path),
                BSDProcessEntry(pid: 547, uid: 0, executablePath: appURL.appendingPathComponent("Contents/Helpers/Karabiner-Core-Service.app/Contents/MacOS/Karabiner-Core-Service").path)
            ]
        },
        signalHandler: { pid, sig in
            state.killPID(pid, sig: sig)
            return 0
        },
        processAliveCheck: { pid in
            state.isAlive(pid)
        }
    )

    let services = mockInspector.inspectServices(for: appRecord)
    let userLabels = Set(services.filter { !$0.requiresAdministrator }.map(\.label))
    let adminLabels = Set(services.filter(\.requiresAdministrator).map(\.label))

    expect(userLabels.contains("org.pqrs.service.agent.Karabiner-Core-Service-v3"),
           "Must detect embedded SMAppService user LaunchAgent")
    expect(userLabels.contains("org.pqrs.service.agent.Karabiner-Console-User-Server-v3"),
           "Must reverse-map running user SMAppService PID via launchctl list")
    expect(userLabels.contains("org.pqrs.legacy.helper"),
           "Must detect external ~/Library/LaunchAgents plist referencing bundle")
    expect(userLabels.contains("HeadlessDaemon"),
           "Must detect standalone user headless helper running from inside bundle")
    expect(!userLabels.contains("org.evil;rm -rf /"),
           "Malicious launchd label must be rejected")
    expect(adminLabels.contains("org.pqrs.service.daemon.Karabiner-Core-Service-v3"),
           "Must detect embedded root LaunchDaemon as administrator-required")
    expect(adminLabels.contains("org.pqrs.Karabiner-DriverKit-VirtualHIDDevice"),
           "Must detect embedded SystemExtension as administrator-required")

    let executor = AppUninstallExecutor(
        scanner: invScanner,
        userHomeDirectory: fakeHome,
        backgroundServiceInspector: mockInspector,
        runningProcessesProvider: { [] },
        gracefulTerminateHandler: { _ in true },
        trashItemHandler: { url in
            state.record("trash:\(url.lastPathComponent)")
            let dest = fakeTrash.appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: dest)
            return dest
        }
    )

    let receipt = try await executor.uninstall(
        app: appRecord,
        residuals: residualResult.items,
        backgroundServices: services,
        requestQuitIfRunning: false
    )

    // Verify disable + bootout happened BEFORE `.app` was trashed!
    let recordedEvents = state.snapshotEvents()
    let trashIndex = recordedEvents.firstIndex(of: "trash:KarabinerMock.app")
    let disableCoreIdx = recordedEvents.firstIndex(of: "launchctl:disable gui/501/org.pqrs.service.agent.Karabiner-Core-Service-v3")
    let bootoutCoreIdx = recordedEvents.firstIndex(of: "launchctl:bootout gui/501/org.pqrs.service.agent.Karabiner-Core-Service-v3")
    let disableConsoleIdx = recordedEvents.firstIndex(of: "launchctl:disable gui/501/org.pqrs.service.agent.Karabiner-Console-User-Server-v3")
    let signalHeadlessIdx = recordedEvents.firstIndex(of: "signal:7777:\(SIGTERM)")

    expect(trashIndex != nil && disableCoreIdx != nil && bootoutCoreIdx != nil && disableConsoleIdx != nil && signalHeadlessIdx != nil,
           "Expected disable/bootout/signal and trash events, got \(recordedEvents)")
    expect(disableCoreIdx! < trashIndex! && bootoutCoreIdx! < trashIndex! && disableConsoleIdx! < trashIndex! && signalHeadlessIdx! < trashIndex!,
           "All user background services MUST be disabled/stopped BEFORE moving .app to Trash!")
    expect(!recordedEvents.contains { $0.contains("system/org.pqrs.service.daemon") },
           "Must NEVER run launchctl against root system daemons without admin escalation")
    expect(!recordedEvents.contains { $0.contains("signal:547:") },
           "Must NEVER signal root-owned PIDs")
    expect(receipt.stoppedBackgroundServices.count == 4,
           "Expected 4 stopped user background services, got \(receipt.stoppedBackgroundServices)")
    expect(receipt.remainingAdminServices.count == 2,
           "Expected 2 remaining admin services (root daemon + SystemExtension), got \(receipt.remainingAdminServices.count)")
    expect(receipt.remainingAdminCleanupCommands?.contains("sudo launchctl disable system/org.pqrs.service.daemon.Karabiner-Core-Service-v3") == true,
           "Receipt must include exact sudo cleanup command for root daemon")
}

do {
    try testInventoryProtectionAndResidualGuardrails()
    let sem = DispatchSemaphore(value: 0)
    var asyncError: Error?
    Task { @MainActor in
        _ = NSApplication.shared
        do {
            try await testExecutorRunningCheckTOCTOUAndTrashOnly()
            try await testControllerSortingSelectionAndUI()
            try await testBackgroundServiceDetectionAndStopBeforeTrash()
        } catch {
            asyncError = error
        }
        sem.signal()
    }
    while sem.wait(timeout: .now() + 0.02) == .timedOut {
        RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    }
    if let asyncError { throw asyncError }
    print("AppUninstaller T3.1–T3.4 checks passed: \(passedChecks) assertions, 0 failures")
} catch {
    fputs("FAIL unexpected error: \(error)\n", stderr)
    exit(1)
}
