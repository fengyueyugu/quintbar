import AppKit
import CoreGraphics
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

private final class MockPasteboardAdapter: ClipboardPasteboardAdapter {
    var currentChangeCount = 0
    var currentSnapshot = ClipboardPasteboardSnapshot(
        changeCount: 0,
        types: [],
        string: nil,
        rtfData: nil,
        pngData: nil,
        tiffData: nil,
        fileURLs: []
    )

    var changeCount: Int { currentChangeCount }

    func snapshot() -> ClipboardPasteboardSnapshot {
        var copy = currentSnapshot
        copy.changeCount = currentChangeCount
        return copy
    }

    func pushText(_ text: String, extraTypes: Set<String> = []) {
        currentChangeCount += 1
        currentSnapshot = ClipboardPasteboardSnapshot(
            changeCount: currentChangeCount,
            types: Set([NSPasteboard.PasteboardType.string.rawValue]).union(extraTypes),
            string: text,
            rtfData: nil,
            pngData: nil,
            tiffData: nil,
            fileURLs: []
        )
    }

    func pushPNG(_ png: Data, extraTypes: Set<String> = []) {
        currentChangeCount += 1
        currentSnapshot = ClipboardPasteboardSnapshot(
            changeCount: currentChangeCount,
            types: Set([NSPasteboard.PasteboardType.png.rawValue]).union(extraTypes),
            string: nil,
            rtfData: nil,
            pngData: png,
            tiffData: nil,
            fileURLs: []
        )
    }

    func pushFiles(_ urls: [URL], iconTIFF: Data? = nil) {
        currentChangeCount += 1
        var types: Set<String> = [NSPasteboard.PasteboardType.fileURL.rawValue]
        if iconTIFF != nil { types.insert(NSPasteboard.PasteboardType.tiff.rawValue) }
        currentSnapshot = ClipboardPasteboardSnapshot(
            changeCount: currentChangeCount,
            types: types,
            string: nil,
            rtfData: nil,
            pngData: nil,
            tiffData: iconTIFF,
            fileURLs: urls
        )
    }

    @discardableResult
    func writePayload(_ payload: ClipboardPayload, plainTextOnly: Bool) -> Bool {
        currentChangeCount += 1
        currentSnapshot = ClipboardPasteboardSnapshot(
            changeCount: currentChangeCount,
            types: [ClipboardPrivacyFilter.replayMarkerRawValue, NSPasteboard.PasteboardType.string.rawValue],
            string: payload.text,
            rtfData: plainTextOnly ? nil : payload.rtfData,
            pngData: payload.pngData,
            tiffData: nil,
            fileURLs: (payload.filePaths ?? []).map { URL(fileURLWithPath: $0) }
        )
        return true
    }
}

private func makeSamplePNG(width: Int, height: Int) -> Data {
    let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        fatalError("Failed to create CGContext")
    }
    ctx.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1.0))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    guard let cg = ctx.makeImage(), let png = ClipboardContentExtractor.encodePNG(cg) else {
        fatalError("Failed to encode test PNG")
    }
    return png
}

private func testEncryptedStorageAndPermissions() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("qb-clipboard-test-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }

    let storeDir = root.appendingPathComponent("ClipboardHistory")
    let store = ClipboardCryptoStore(directory: storeDir)
    let limits = ClipboardLimits(maxItems: 5, maxTotalBytes: 2 * 1024 * 1024, maxSingleItemBytes: 1 * 1024 * 1024)

    let secretSentence = "TOP_SECRET_CLIPBOARD_TOKEN_987654321"
    let snap = ClipboardPasteboardSnapshot(
        changeCount: 1,
        types: [NSPasteboard.PasteboardType.string.rawValue],
        string: secretSentence,
        rtfData: nil,
        pngData: nil,
        tiffData: nil,
        fileURLs: []
    )
    guard case .success(let candidate) = ClipboardContentExtractor.extract(
        from: snap,
        limits: limits,
        sourceBundleID: "com.apple.TextEdit",
        sourceAppName: "文本编辑"
    ) else {
        expect(false, "Expected text candidate extraction to succeed")
        return
    }

    let summaries = try store.record(candidate, limits: limits)
    expect(summaries.count == 1, "Expected 1 stored summary")
    let itemID = summaries[0].id

    // Verify 0700 directory permission and 0600 file permissions, plus zero plaintext leakage on disk.
    var dirStat = stat()
    expect(lstat(storeDir.path, &dirStat) == 0, "Expected store directory to exist")
    expect((dirStat.st_mode & 0o777) == 0o700, "Expected store directory mode 0700")

    let files = try FileManager.default.contentsOfDirectory(at: storeDir, includingPropertiesForKeys: nil)
    expect(!files.isEmpty, "Expected encrypted files on disk")
    for file in files {
        var fileStat = stat()
        expect(lstat(file.path, &fileStat) == 0, "Expected file lstat success")
        expect((fileStat.st_mode & 0o777) == 0o600, "Expected file \(file.lastPathComponent) mode 0600")
        let rawDiskBytes = try Data(contentsOf: file)
        expect(rawDiskBytes.range(of: Data(secretSentence.utf8)) == nil,
               "Plaintext clipboard content must NEVER appear unencrypted on disk")
    }

    // Round-trip decryption across store re-instantiation.
    let reloadedStore = ClipboardCryptoStore(directory: storeDir)
    let reloadedSummaries = try reloadedStore.loadSummaries()
    expect(reloadedSummaries.count == 1, "Expected persisted summary across restart")
    expect(reloadedSummaries[0].previewText == secretSentence, "Expected decrypted preview text match")
    let payload = try reloadedStore.readPayload(id: itemID)
    expect(payload.text == secretSentence, "Expected decrypted full payload match")

    // Ciphertext tamper rejection.
    let payloadFile = storeDir.appendingPathComponent("\(itemID.uuidString.lowercased()).payload.sealed")
    var tampered = try Data(contentsOf: payloadFile)
    tampered[tampered.count - 1] ^= 0xFF
    try tampered.write(to: payloadFile)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: payloadFile.path)
    var tamperRejected = false
    do {
        _ = try reloadedStore.readPayload(id: itemID)
    } catch ClipboardError.corruptedRecord {
        tamperRejected = true
    }
    expect(tamperRejected, "Expected AES-GCM authentication failure on tampered ciphertext")
}

private func testPrivacyFiltersAndSelfReplay() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("qb-clipboard-privacy-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let store = ClipboardCryptoStore(directory: root.appendingPathComponent("ClipboardHistory"))
    let mockBoard = MockPasteboardAdapter()
    var secureInput = false
    var frontApp = ClipboardFrontmostApp(bundleID: "com.apple.Safari", localizedName: "Safari")

    let monitor = ClipboardMonitor(
        pasteboard: mockBoard,
        store: store,
        isSecureInputEnabled: { secureInput },
        frontmostAppProvider: { frontApp }
    )
    var settings = ClipboardSettings()
    settings.enabled = true
    monitor.applySettings(settings, paused: false)

    // 1. Confidential / transient / password manager pasteboard markers must all be skipped.
    let blockedMarkers = [
        "org.nspasteboard.ConcealedType",
        "org.nspasteboard.TransientType",
        "org.nspasteboard.AutoGeneratedType",
        "com.agilebits.onepassword"
    ]
    for marker in blockedMarkers {
        mockBoard.pushText("hunter2-password", extraTypes: [marker])
        let res = monitor.pollOnceSync()
        if case .failure(.concealedOrTransient) = res {
            expect(true, "Blocked \(marker)")
        } else {
            expect(false, "Expected \(marker) to be blocked, got \(res)")
        }
    }

    // 2. Secure Input active must skip capture.
    secureInput = true
    mockBoard.pushText("typed-during-secure-input")
    expect(monitor.pollOnceSync() == .failure(.secureInputActive), "Expected SecureInput skip")
    secureInput = false

    // 3. Excluded password manager bundle ID must skip capture.
    frontApp = ClipboardFrontmostApp(bundleID: "com.1password.1password", localizedName: "1Password")
    mockBoard.pushText("vault-secret")
    expect(monitor.pollOnceSync() == .failure(.excludedApplication("com.1password.1password")), "Expected excluded app skip")
    frontApp = ClipboardFrontmostApp(bundleID: "com.apple.Notes", localizedName: "备忘录")

    // 4. Normal capture succeeds.
    mockBoard.pushText("hello-normal-note")
    guard case .success(let captured) = monitor.pollOnceSync() else {
        expect(false, "Expected normal text capture to succeed")
        return
    }
    expect(captured.previewText == "hello-normal-note", "Expected captured note preview")

    // 5. Self-replay writeback must not re-record or duplicate.
    let payload = try store.readPayload(id: captured.id)
    _ = mockBoard.writePayload(payload, plainTextOnly: false)
    expect(monitor.pollOnceSync() == .failure(.selfReplay), "Expected self-replay marker to prevent re-capture")
    try expect(try store.loadSummaries().count == 1, "Store must still contain exactly 1 item")

    // 6. Real NSPasteboard round-trip with replay marker verification (both .text and .fileURLs!).
    let realBoard = NSPasteboard.withUniqueName()
    let realAdapter = SystemClipboardPasteboardAdapter(board: realBoard)
    expect(realAdapter.writePayload(.text("real-pasteboard-check"), plainTextOnly: false), "Real board text write")
    let realSnap = realAdapter.snapshot()
    expect(realSnap.types.contains(ClipboardPrivacyFilter.replayMarkerRawValue), "Real board text must carry replay marker")

    let tmpFileA = root.appendingPathComponent("docA.txt")
    let tmpFileB = root.appendingPathComponent("docB.txt")
    try Data("a".utf8).write(to: tmpFileA)
    try Data("b".utf8).write(to: tmpFileB)
    expect(realAdapter.writePayload(.files([tmpFileA.path, tmpFileB.path]), plainTextOnly: false), "Real board atomic fileURLs write")
    let fileSnap = realAdapter.snapshot()
    expect(fileSnap.types.contains(ClipboardPrivacyFilter.replayMarkerRawValue),
           "Real board .fileURLs write must atomically include replay marker")
    realBoard.releaseGlobally()

    // 7. Torn-read simulation: must return .tornRead without advancing changeCount so next poll captures settled board.
    mockBoard.currentChangeCount += 1
    mockBoard.currentSnapshot = ClipboardPasteboardSnapshot(
        changeCount: mockBoard.currentChangeCount,
        types: [NSPasteboard.PasteboardType.string.rawValue],
        string: nil,
        rtfData: nil,
        pngData: nil,
        tiffData: nil,
        fileURLs: [],
        isTornRead: true
    )
    expect(monitor.pollOnceSync() == .failure(.tornRead), "Torn pasteboard read must be skipped")
    // Now board settles at the SAME changeCount with ConcealedType -> must re-read and block!
    mockBoard.currentSnapshot = ClipboardPasteboardSnapshot(
        changeCount: mockBoard.currentChangeCount,
        types: [NSPasteboard.PasteboardType.string.rawValue, "org.nspasteboard.ConcealedType"],
        string: "settled-secret",
        rtfData: nil,
        pngData: nil,
        tiffData: nil,
        fileURLs: [],
        isTornRead: false
    )
    if case .failure(.concealedOrTransient) = monitor.pollOnceSync() {
        expect(true, "Settled board after torn read re-evaluated at same changeCount and blocked secret")
    } else {
        expect(false, "Expected settled secret after torn read to be re-read and blocked")
    }

    // 8. Corrupted index.sealed must throw on record() and NEVER wipe existing pinned/saved payload files!
    let storeDir = root.appendingPathComponent("ClipboardHistory")
    let indexFile = storeDir.appendingPathComponent("index.sealed")
    let savedPayloadsBefore = try FileManager.default.contentsOfDirectory(atPath: storeDir.path)
        .filter { $0.hasSuffix(".payload.sealed") }
    expect(savedPayloadsBefore.count == 1, "Expected 1 existing payload before index corruption test")
    var badIndex = try Data(contentsOf: indexFile)
    badIndex[badIndex.count - 1] ^= 0xAA
    try badIndex.write(to: indexFile)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: indexFile.path)
    let validCandidate = ClipboardCapturedCandidate(
        kind: .text,
        payload: .text("new-item"),
        thumbnailPNG: nil,
        previewText: "new-item",
        characterCount: 8,
        byteCount: 8,
        imagePixelWidth: nil,
        imagePixelHeight: nil,
        filePaths: nil,
        sourceBundleID: nil,
        sourceAppName: nil,
        contentHash: "hash123",
        capturedAt: Date()
    )
    var indexCorruptionCaught = false
    do {
        _ = try store.record(validCandidate, limits: settings.limits)
    } catch ClipboardError.corruptedRecord {
        indexCorruptionCaught = true
    }
    expect(indexCorruptionCaught, "record() must propagate index.sealed corruption rather than overwriting with empty array")
    let savedPayloadsAfter = try FileManager.default.contentsOfDirectory(atPath: storeDir.path)
        .filter { $0.hasSuffix(".payload.sealed") }
    expect(savedPayloadsAfter == savedPayloadsBefore, "Existing encrypted payload files must survive index read error")
}

private func testEvictionDeduplicationImageFilesAndPurge() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("qb-clipboard-evict-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let storeDir = root.appendingPathComponent("ClipboardHistory")
    let store = ClipboardCryptoStore(directory: storeDir)
    let mockBoard = MockPasteboardAdapter()
    var clock = Date(timeIntervalSince1970: 1_700_000_000)

    let monitor = ClipboardMonitor(
        pasteboard: mockBoard,
        store: store,
        isSecureInputEnabled: { false },
        frontmostAppProvider: { .init(bundleID: "com.apple.Finder", localizedName: "访达") },
        nowProvider: {
            clock.addTimeInterval(10)
            return clock
        }
    )

    var settings = ClipboardSettings()
    settings.enabled = true
    settings.maxItems = 5 // minimum clamped limit is 5
    monitor.applySettings(settings, paused: false)

    // Record 5 items: A, B, C, D, E
    for label in ["Item-A", "Item-B", "Item-C", "Item-D", "Item-E"] {
        mockBoard.pushText(label)
        _ = monitor.pollOnceSync()
    }
    var list = try store.loadSummaries()
    expect(list.map(\.previewText) == ["Item-E", "Item-D", "Item-C", "Item-B", "Item-A"], "Expected LIFO display order")

    // Pin the oldest item ("Item-A"), then copy "Item-C" again (dedup promotion) and "Item-F" (evicts oldest unpinned "Item-B").
    let itemAID = list.last!.id
    _ = try store.setPinned(true, id: itemAID)

    mockBoard.pushText("Item-C")
    _ = monitor.pollOnceSync()
    list = try store.loadSummaries()
    expect(list.count == 5 && list.first?.previewText == "Item-C", "Duplicate copy must promote to head without increasing count")

    mockBoard.pushText("Item-F")
    _ = monitor.pollOnceSync()
    list = try store.loadSummaries()
    expect(list.count == 5, "Count must stay capped at 5")
    expect(list.contains(where: { $0.previewText == "Item-A" && $0.isPinned }), "Pinned Item-A must survive FIFO eviction")
    expect(!list.contains(where: { $0.previewText == "Item-B" }), "Oldest unpinned Item-B must be evicted")

    // Verify no orphan payload files left on disk.
    let sealedPayloads = try FileManager.default.contentsOfDirectory(atPath: storeDir.path)
        .filter { $0.hasSuffix(".payload.sealed") }
    expect(sealedPayloads.count == list.count, "Expected zero orphan payload files on disk")

    // File URLs must take precedence over Finder icon TIFF data.
    let sampleIcon = makeSamplePNG(width: 64, height: 64)
    let dummyFile = root.appendingPathComponent("architecture.pdf")
    try Data("pdf".utf8).write(to: dummyFile)
    mockBoard.pushFiles([dummyFile], iconTIFF: sampleIcon)
    guard case .success(let fileSummary) = monitor.pollOnceSync() else {
        expect(false, "Expected file URL capture")
        return
    }
    expect(fileSummary.kind == .fileURLs, "File copy must be classified as .fileURLs, not .image")
    expect(fileSummary.filePaths == [dummyFile.standardizedFileURL.path], "Expected standardized file path")

    // Image capture + encrypted thumbnail generation.
    let bigPNG = makeSamplePNG(width: 640, height: 360)
    mockBoard.pushPNG(bigPNG)
    guard case .success(let imgSummary) = monitor.pollOnceSync() else {
        expect(false, "Expected image capture")
        return
    }
    expect(imgSummary.kind == .image && imgSummary.imagePixelWidth == 640 && imgSummary.imagePixelHeight == 360,
           "Expected 640x360 image summary")
    let thumb = store.readThumbnailData(id: imgSummary.id)
    expect(thumb != nil && !(thumb!.isEmpty), "Expected encrypted thumbnail to be generated and readable")

    // Purge all (`clearOnQuit` backing mechanism).
    try store.purgeAll()
    try expect(try store.loadSummaries().isEmpty, "Expected empty summaries after purgeAll()")
    let remaining = try FileManager.default.contentsOfDirectory(atPath: storeDir.path)
    expect(remaining.isEmpty, "Expected all sealed and master key files deleted on purgeAll()")
}

@MainActor
private func testControllerAutoPasteDegradationAndUI() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("qb-clipboard-ctrl-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let suiteName = "test.quintbar.clipboard.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let store = ClipboardCryptoStore(directory: root.appendingPathComponent("ClipboardHistory"))
    let mockBoard = MockPasteboardAdapter()
    var axTrusted = false
    var secureInput = false
    var hasExternalTarget = true
    var postedCmdVCount = 0

    let controller = ClipboardController(
        store: store,
        defaults: defaults,
        pasteboard: mockBoard,
        pasteDelayMilliseconds: 0,
        isAccessibilityTrusted: { axTrusted },
        isSecureInputEnabled: { secureInput },
        frontmostAppProvider: { .init(bundleID: "com.apple.TextEdit", localizedName: "文本编辑") },
        hasExternalPasteTargetOverride: { hasExternalTarget },
        pasteKeyPoster: {
            postedCmdVCount += 1
            return true
        }
    )

    expect(!controller.settings.enabled, "Clipboard History must default to OFF")
    controller.setEnabled(true)
    expect(controller.settings.enabled && controller.settings.hasAcceptedPrivacyNotice, "Enabling persists privacy acceptance")

    mockBoard.pushText("alpha-snippet")
    _ = controller.pollNowForTesting()
    mockBoard.pushText("beta-snippet")
    _ = controller.pollNowForTesting()

    let missingFile = root.appendingPathComponent("ephemeral.txt")
    try Data("123".utf8).write(to: missingFile)
    mockBoard.pushFiles([missingFile])
    _ = controller.pollNowForTesting()
    expect(controller.items.count == 3, "Expected 3 items in controller")

    // Filtering & keyboard navigation
    controller.query = "alpha"
    expect(controller.filteredItems.count == 1 && controller.selectedItem?.previewText == "alpha-snippet", "Query filter match")
    controller.query = ""
    controller.category = .text
    expect(controller.filteredItems.count == 2, "Text category filter")
    controller.selectNext()
    expect(controller.selectedItem?.previewText == "alpha-snippet", "Down arrow navigation")
    controller.selectPrevious()
    expect(controller.selectedItem?.previewText == "beta-snippet", "Up arrow navigation")
    controller.category = .all

    // Auto-paste degradation when AX is untrusted -> copy only, 0 Cmd+V posted
    controller.setAutoPaste(true)
    axTrusted = false
    let betaID = controller.items.first(where: { $0.previewText == "beta-snippet" })!.id
    let untrustedOutcome = controller.activateItem(id: betaID)
    if case .copiedOnly = untrustedOutcome {
        expect(postedCmdVCount == 0, "Must not post Cmd+V without Accessibility permission")
    } else {
        expect(false, "Expected graceful .copiedOnly when AX untrusted")
    }

    // Auto-paste degradation when SecureInput is active even if AX is trusted
    axTrusted = true
    secureInput = true
    let secureOutcome = controller.activateItem(id: betaID)
    if case .copiedOnly = secureOutcome {
        expect(postedCmdVCount == 0, "Must not post Cmd+V during SecureInput")
    } else {
        expect(false, "Expected graceful .copiedOnly during SecureInput")
    }

    // Auto-paste succeeds when AX is trusted, SecureInput is off, and external target exists
    secureInput = false
    let pastedOutcome = controller.activateItem(id: betaID)
    expect(pastedOutcome == .pastedToFrontApp && postedCmdVCount == 1, "Expected Cmd+V posted once when authorized")

    // Quick-index activation (`⌘1`...`⌘9`)
    let quickIdxOutcome = controller.activateVisibleIndex(0)
    expect(quickIdxOutcome == .pastedToFrontApp && postedCmdVCount == 2, "Expected Cmd+1 quick index to activate visible item 0")
    if case .failed = controller.activateVisibleIndex(99) {
        expect(true, "Out-of-bounds quick index returns .failed")
    } else {
        expect(false, "Out-of-bounds quick index must return .failed")
    }

    // When invoked from QuintBar workbench itself (no external target), must degrade to copy-only without blind Cmd+V!
    hasExternalTarget = false
    let internalOutcome = controller.activateItem(id: betaID)
    if case .copiedOnly = internalOutcome {
        expect(postedCmdVCount == 2, "Must NOT post blind Cmd+V when no external target window exists")
    } else {
        expect(false, "Expected .copiedOnly when no external target exists")
    }
    hasExternalTarget = true

    // Missing referenced file writeback must fail cleanly without silent crash
    try FileManager.default.removeItem(at: missingFile)
    let fileItemID = controller.items.first(where: { $0.kind == .fileURLs })!.id
    if case .failed(let msg) = controller.activateItem(id: fileItemID) {
        expect(msg.contains("ephemeral.txt"), "Missing file error message must name missing file")
    } else {
        expect(false, "Expected missing file activation to return .failed")
    }

    // Offscreen SwiftUI mounting verification for both SettingsView and PanelView
    let settingsHost = NSHostingView(rootView: ClipboardSettingsView(controller: controller))
    settingsHost.frame = NSRect(x: 0, y: 0, width: 820, height: 680)
    settingsHost.layoutSubtreeIfNeeded()
    expect(settingsHost.fittingSize.height > 120, "ClipboardSettingsView must lay out cleanly")

    let panelHost = NSHostingView(rootView: ClipboardPanelView(controller: controller))
    panelHost.frame = NSRect(x: 0, y: 0, width: 792, height: 504)
    panelHost.layoutSubtreeIfNeeded()
    expect(panelHost.fittingSize.width == 792, "ClipboardPanelView must lay out cleanly")

    // clearOnQuit verification via shutdown()
    controller.setClearOnQuit(true)
    controller.shutdown()
    expect(controller.items.isEmpty, "Items cleared in memory on clearOnQuit shutdown")
    try expect(try store.loadSummaries().isEmpty, "Encrypted disk files wiped on clearOnQuit shutdown")
}

do {
    try testEncryptedStorageAndPermissions()
    try testPrivacyFiltersAndSelfReplay()
    try testEvictionDeduplicationImageFilesAndPurge()
    try MainActor.assumeIsolated {
        _ = NSApplication.shared
        try testControllerAutoPasteDegradationAndUI()
    }
    print("Clipboard T1.1+T1.2 checks passed: \(passedChecks) assertions, 0 failures")
} catch {
    fputs("FAIL unexpected error: \(error)\n", stderr)
    exit(1)
}
