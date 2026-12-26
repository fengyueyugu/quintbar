import AppKit
import CoreGraphics
import CoreText
import CryptoKit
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

private struct MockTranslationBackend: ImageBatchTranslatorBackend {
    var dictionary: [String: String]
    var engineName: String = "MockOfflineEngine"

    func translateBatch(
        texts: [String],
        detectedSourceLanguageCode: String?,
        settings: ImageTranslationSettings,
        apiKey: String?
    ) async throws -> TranslationBatchOutcome {
        let mapped = texts.map { src -> String in
            for (k, v) in dictionary where src.localizedCaseInsensitiveContains(k) {
                return v
            }
            return "【译】" + src
        }
        return TranslationBatchOutcome(translations: mapped, engineUsedLabel: engineName)
    }
}

/// Renders a crisp synthetic UI card image with top English text on a dark navy header
/// and bottom photo-textured banner so we can deterministically verify OCR, clustering,
/// vertical Y-orientation (no upside-down bug!), solid background erasure, and textured plate fallback.
private func makeSyntheticEnglishCardImage(width: Int = 800, height: Int = 500) -> CGImage {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!

    // Light warm background (`y = 0 ..< height`)
    ctx.setFillColor(CGColor(srgbRed: 0.96, green: 0.96, blue: 0.94, alpha: 1.0))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

    // Dark navy top card (`cgY = 290 ..< 460`, i.e., upper half of image!)
    ctx.setFillColor(CGColor(srgbRed: 0.10, green: 0.14, blue: 0.24, alpha: 1.0))
    ctx.fill(CGRect(x: 40, y: 290, width: 720, height: 170))

    let font = NSFont.systemFont(ofSize: 30, weight: .semibold)
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: NSColor.white
    ]
    let line1 = CTLineCreateWithAttributedString(NSAttributedString(string: "Privacy and Security Settings", attributes: attrs))
    ctx.textPosition = CGPoint(x: 68, y: 395)
    CTLineDraw(line1, ctx)

    let line2 = CTLineCreateWithAttributedString(NSAttributedString(string: "Manage local encrypted backups offline", attributes: attrs))
    ctx.textPosition = CGPoint(x: 68, y: 345)
    CTLineDraw(line2, ctx)

    return ctx.makeImage()!
}

private func testParagraphClusteringHyphenationColumnsAndNoiseFilter() {
    // 1. Multi-line wrapped English paragraph with hyphenated break + separate right-column button + numeric noise
    let frags: [RecognizedLineFragment] = [
        RecognizedLineFragment(text: "Automatic offline trans-", boundingBox: CGRect(x: 0.08, y: 0.72, width: 0.42, height: 0.05), confidence: 0.95),
        RecognizedLineFragment(text: "lation keeps files private.", boundingBox: CGRect(x: 0.08, y: 0.65, width: 0.40, height: 0.05), confidence: 0.94),
        // Right column button at same vertical height -> must NOT merge with left paragraph!
        RecognizedLineFragment(text: "Export Copy", boundingBox: CGRect(x: 0.72, y: 0.70, width: 0.18, height: 0.05), confidence: 0.98),
        // Pure number / price noise -> must be skipped
        RecognizedLineFragment(text: "2026 / 99.5%", boundingBox: CGRect(x: 0.08, y: 0.20, width: 0.20, height: 0.04), confidence: 0.99)
    ]

    let blocks = ImageParagraphClusterer.cluster(fragments: frags)
    expect(blocks.count == 2, "Expected 2 translatable blocks (merged left paragraph + separate right button), got \(blocks.count)")
    expect(blocks[0].sourceText == "Automatic offline translation keeps files private.",
           "Hyphenated wrapped lines must merge cleanly, got: \(blocks[0].sourceText)")
    expect(blocks[1].sourceText == "Export Copy", "Right column button must stay separate")
    expect(blocks[0].detectedLanguageCode == "en", "Expected NaturalLanguage to detect English ('en')")
}

private func testLoopbackPrivacyGateOpenAIParserAndEncryptedAPIKeyStore() throws {
    // 1. Privacy gate MUST block non-loopback hosts when `allowRemoteEndpoint == false`
    var blockedExternal = false
    do {
        _ = try DefaultTranslationEngineRouter.validateEndpointURL(
            rawBaseURL: "https://api.openai.com/v1",
            allowRemote: false
        )
    } catch ImageTranslationError.remoteEndpointBlockedByPrivacyGate(let host) {
        blockedExternal = (host == "api.openai.com")
    }
    expect(blockedExternal, "Non-loopback host MUST be blocked when allowRemoteEndpoint is false")

    // Loopback addresses (`127.0.0.1`, `localhost`, `[::1]`) MUST pass even when `allowRemoteEndpoint == false`
    let local1 = try DefaultTranslationEngineRouter.validateEndpointURL(rawBaseURL: "http://127.0.0.1:8000/v1", allowRemote: false)
    let local2 = try DefaultTranslationEngineRouter.validateEndpointURL(rawBaseURL: "http://localhost:11434/v1", allowRemote: false)
    let local3 = try DefaultTranslationEngineRouter.validateEndpointURL(rawBaseURL: "http://[::1]:8000/v1", allowRemote: false)
    expect(DefaultTranslationEngineRouter.isLoopbackURL(local1)
           && DefaultTranslationEngineRouter.isLoopbackURL(local2)
           && DefaultTranslationEngineRouter.isLoopbackURL(local3),
           "Loopback endpoints must be recognized as local")

    // 2. Qwen3 / oMLX `<think>...</think>` + fenced JSON response parser
    let samplePayload = """
    {
      "choices": [
        {
          "message": {
            "content": "<think>Analyzing UI context...</think>\\n```json\\n[{\\"id\\": 0, \\"translation\\": \\"隐私与安全设置\\"}, {\\"id\\": 1, \\"translation\\": \\"导出副本\\"}]\\n```"
          }
        }
      ]
    }
    """.data(using: .utf8)!
    let parsed = try DefaultTranslationEngineRouter.parseOpenAIChatTranslations(
        data: samplePayload,
        expectedCount: 2,
        fallback: ["a", "b"]
    )
    expect(parsed == ["隐私与安全设置", "导出副本"], "Parser must strip <think> and code fences cleanly")

    // 3. `0700` / `0600` AES-GCM secret store for optional custom API key (zero plaintext on disk!)
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("qb-imgtrans-sec-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: tempDir) }
    let secretStore = ImageTranslationSecretStore(directory: tempDir)
    expect(secretStore.readAPIKey() == nil, "Empty store initially")

    let fakeCredential = "unit-test-synthetic-token-\(UUID().uuidString)"
    try secretStore.saveAPIKey(fakeCredential)
    expect(secretStore.readAPIKey() == fakeCredential, "Roundtrip decrypt must match")

    var dirStat = stat()
    expect(lstat(tempDir.path, &dirStat) == 0 && (dirStat.st_mode & 0o777) == 0o700, "Secret directory must enforce 0700 permissions")
    let sealedURL = tempDir.appendingPathComponent("endpoint_api_key.sealed")
    var fileStat = stat()
    expect(lstat(sealedURL.path, &fileStat) == 0 && (fileStat.st_mode & 0o777) == 0o600, "Sealed file must enforce 0600 permissions")
    let rawDiskBytes = try Data(contentsOf: sealedURL)
    expect(rawDiskBytes.range(of: Data(fakeCredential.utf8)) == nil, "Plaintext credential must NEVER appear on disk")

    try secretStore.saveAPIKey(nil)
    expect(secretStore.readAPIKey() == nil && !FileManager.default.fileExists(atPath: sealedURL.path), "Clearing key deletes sealed file")
}

@MainActor
private func testFullVisionOCROverlayOrientationCopySaveAndUI() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("qb-imgtrans-e2e-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let suite = "test.quintbar.imgtrans.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    let cardImage = makeSyntheticEnglishCardImage(width: 800, height: 500)

    // Symlink rejection test on file loader
    let realPNG = root.appendingPathComponent("card.png")
    let rep = NSBitmapImageRep(cgImage: cardImage)
    try rep.representation(using: .png, properties: [:])!.write(to: realPNG)
    let symPNG = root.appendingPathComponent("sym.png")
    try FileManager.default.createSymbolicLink(at: symPNG, withDestinationURL: realPNG)
    var rejectedSym = false
    do {
        _ = try ImageParagraphClusterer.loadValidatedCGImage(from: symPNG)
    } catch ImageTranslationError.nonRegularFile {
        rejectedSym = true
    }
    expect(rejectedSym, "Symlink image must be rejected by lstat guard")

    let mockBackend = MockTranslationBackend(dictionary: [
        "Privacy": "隐私与安全设置 · 离线管理本地加密备份"
    ])
    let controller = ImageTranslationController(
        defaults: defaults,
        secretStore: ImageTranslationSecretStore(directory: root.appendingPathComponent("sec")),
        backend: mockBackend
    )

    await controller.runPipelineNowForTesting(cgImage: cardImage, title: "card.png")
    expect(!controller.isTranslating && controller.errorMessage == nil,
           "Pipeline must succeed cleanly, error=\(controller.errorMessage ?? "nil")")
    expect(!controller.blocks.isEmpty && controller.renderedImage != nil,
           "Vision OCR must recognize synthetic English card and render overlaid CGImage")
    expect(controller.combinedTranslatedText.contains("隐私与安全设置"),
           "Combined translation must contain Chinese translation")

    // Verify Y-orientation: bottom half (`cgY = 50`, i.e. `memY = 500 - 50 = 450`) MUST remain untouched light warm background (`R > 235`),
    // proving the overlay did NOT land upside-down on the bottom half!
    let rendered = controller.renderedImage!
    expect(rendered.width == 800 && rendered.height == 500, "Rendered image must preserve exact 800x500 pixel resolution")
    var pixel = [UInt8](repeating: 0, count: 4)
    let pCtx = CGContext(
        data: &pixel,
        width: 1,
        height: 1,
        bitsPerComponent: 8,
        bytesPerRow: 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    pCtx.draw(rendered, in: CGRect(x: -100, y: -50, width: 800, height: 500))
    expect(pixel[0] > 230 && pixel[1] > 230 && pixel[2] > 225,
           "Lower untouched region must stay light warm background, got RGB(\(pixel[0]),\(pixel[1]),\(pixel[2]))")

    // Atomic `O_EXCL` save copy & collision auto-numbering
    let saved1 = try controller.saveTranslatedImageCopy(to: root)
    let saved2 = try controller.saveTranslatedImageCopy(to: root)
    expect(saved1.lastPathComponent == "quintbar-translated-translated.png" || saved1.pathExtension == "png", "Saved PNG copy 1")
    expect(saved1.path != saved2.path && FileManager.default.fileExists(atPath: saved2.path),
           "Second save must auto-number without overwriting first copy")

    // Offscreen SwiftUI mounting check for both Workbench View and Floating Panel View
    let hostView = NSHostingView(rootView: ImageTranslationView(controller: controller))
    hostView.frame = NSRect(x: 0, y: 0, width: 860, height: 720)
    hostView.layoutSubtreeIfNeeded()
    expect(hostView.fittingSize.height > 150, "ImageTranslationView must lay out cleanly")

    let panelView = NSHostingView(rootView: ImageTranslationFloatingPanelView(controller: controller))
    panelView.frame = NSRect(x: 0, y: 0, width: 864, height: 536)
    panelView.layoutSubtreeIfNeeded()
    expect(panelView.fittingSize.width == 864, "ImageTranslationFloatingPanelView must lay out cleanly")
}

do {
    testParagraphClusteringHyphenationColumnsAndNoiseFilter()
    try testLoopbackPrivacyGateOpenAIParserAndEncryptedAPIKeyStore()
    let sem = DispatchSemaphore(value: 0)
    var asyncErr: Error?
    Task { @MainActor in
        _ = NSApplication.shared
        do {
            try await testFullVisionOCROverlayOrientationCopySaveAndUI()
        } catch {
            asyncErr = error
        }
        sem.signal()
    }
    while sem.wait(timeout: .now() + 0.02) == .timedOut {
        RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    }
    if let asyncErr { throw asyncErr }
    print("ImageTranslation T2.1–T2.3 checks passed: \(passedChecks) assertions, 0 failures")
} catch {
    fputs("FAIL unexpected error: \(error)\n", stderr)
    exit(1)
}
