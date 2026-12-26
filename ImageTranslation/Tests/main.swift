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

/// Minimal one-shot loopback HTTP server (`127.0.0.1:0`) to verify real CFNetwork HTTP 302 redirect blocking & header stripping.
private final class OneShotLoopbackHTTPServer: @unchecked Sendable {
    let port: UInt16
    private let listenFD: Int32
    private let lock = NSLock()
    private var capturedRequestRaw = ""

    init(rawHTTPResponse: String) throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        var yes: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")

        let bindRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                bind(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRes == 0, listen(fd, 4) == 0 else {
            close(fd)
            throw POSIXError(.EADDRINUSE)
        }

        var bound = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &bound) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                getsockname(fd, sa, &len)
            }
        }
        self.listenFD = fd
        self.port = UInt16(bigEndian: bound.sin_port)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let client = accept(fd, nil, nil)
            guard client >= 0 else { return }
            var buf = [UInt8](repeating: 0, count: 8192)
            let n = recv(client, &buf, buf.count, 0)
            if n > 0, let self {
                self.lock.lock()
                self.capturedRequestRaw = String(decoding: buf.prefix(n), as: UTF8.self)
                self.lock.unlock()
            }
            let bytes = Array(rawHTTPResponse.utf8)
            _ = bytes.withUnsafeBytes { rawPtr in
                send(client, rawPtr.baseAddress, bytes.count, 0)
            }
            shutdown(client, SHUT_RDWR)
            close(client)
        }
    }

    var lastRequestText: String {
        lock.lock()
        defer { lock.unlock() }
        return capturedRequestRaw
    }

    deinit {
        close(listenFD)
    }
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

    // Reject URLs embedding credentials, query parameters, or fragments
    var rejectedCredURL = false
    do {
        _ = try DefaultTranslationEngineRouter.validateEndpointURL(
            rawBaseURL: "http://user:secret@127.0.0.1:8000/v1",
            allowRemote: false
        )
    } catch ImageTranslationError.invalidEndpointURL {
        rejectedCredURL = true
    }
    expect(rejectedCredURL, "Endpoint URL with user:password credentials must be rejected")

    var rejectedQueryURL = false
    do {
        _ = try DefaultTranslationEngineRouter.validateEndpointURL(
            rawBaseURL: "http://127.0.0.1:8000/v1?foo=bar",
            allowRemote: false
        )
    } catch ImageTranslationError.invalidEndpointURL {
        rejectedQueryURL = true
    }
    expect(rejectedQueryURL, "Endpoint URL with query string must be rejected")

    let siblingModels = DefaultTranslationEngineRouter.appendEndpointPath(
        baseURL: URL(string: "http://127.0.0.1:8000/v1/chat/completions")!,
        suffix: "models"
    )
    expect(siblingModels.absoluteString == "http://127.0.0.1:8000/v1/models",
           "appendEndpointPath must normalize /chat/completions to sibling /models, got \(siblingModels.absoluteString)")

    // Smart model selection must skip OCR/Embedding specialist models and prefer active/last chat LLM
    let mockModelEntries: [[String: Any]] = [
        ["id": "GLM-OCR-bf16", "model_type": "vlm"],
        ["id": "PaddleOCR-VL-1.5-bf16", "model_type": "vlm"],
        ["id": "Qwen3-Embedding-8B-4bit-DWQ", "model_type": "embedding"],
        ["id": "NemoChonk-Nano-95B-A7B-Preview-oQ4e-mtp", "model_type": "vlm"],
        ["id": "Qwen4-35B-A3B-Dflash2", "model_type": "llm"],
        ["id": "Qwen4-35B-A3B-oQ4e-mtp", "model_type": "vlm"]
    ]
    let chosenDefault = DefaultTranslationEngineRouter.selectBestTranslationModel(from: mockModelEntries)
    expect(chosenDefault == "Qwen4-35B-A3B-Dflash2",
           "Must skip OCR/Embedding models and prefer <=35B LLM over 95B model, got \(chosenDefault ?? "nil")")
    let chosenLast = DefaultTranslationEngineRouter.selectBestTranslationModel(
        from: mockModelEntries,
        activeModelIDs: [],
        preferredLastModelID: "Qwen4-35B-A3B-oQ4e-mtp"
    )
    expect(chosenLast == "Qwen4-35B-A3B-oQ4e-mtp",
           "Must honor user's preferredLastModelID when chat-capable, got \(chosenLast ?? "nil")")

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

    // Regression check: Vision OCR on the rendered output CGImage MUST actually read back the drawn Chinese characters
    // (proving CoreText CTFrame did NOT drop single-line headings or truncate multi-line wrapped CJK text!).
    let renderedOCRBlocks = try await ImageParagraphClusterer.recognizeAndCluster(rendered)
    let renderedJoinedText = renderedOCRBlocks.map(\.sourceText).joined(separator: " ")
    expect(renderedJoinedText.contains("隐私") && renderedJoinedText.contains("备份"),
           "Rendered overlay image MUST visibly contain complete Chinese heading & body glyphs (OCR read back: '\(renderedJoinedText)')")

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

    // Verify oversized image clamping (`> 3200px` -> `3200px`) and stale state cleanup on failed file load
    let giantCtx = CGContext(
        data: nil,
        width: 4000,
        height: 2000,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    let clamped = ImageTranslationController.clampImageSizeIfNeeded(giantCtx.makeImage()!)
    expect(clamped.width == 3200 && clamped.height == 1600,
           "Oversized 4000x2000 CGImage must clamp proportionally to 3200x1600, got \(clamped.width)x\(clamped.height)")

    controller.translateFile(url: root.appendingPathComponent("missing-does-not-exist.png"))
    expect(controller.sourceImage == nil && controller.renderedImage == nil && controller.blocks.isEmpty && controller.errorMessage != nil,
           "Failed translateFile must clear stale sourceImage, renderedImage, and blocks")

    // Verify real CFNetwork HTTP 302 redirect escaping loopback is blocked by TranslationURLRedirectGuardDelegate (`[P0-1]`)
    let evilRedirectServer = try OneShotLoopbackHTTPServer(
        rawHTTPResponse: "HTTP/1.1 302 Found\r\nLocation: https://evil.example.com/v1/chat/completions\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
    )
    let guardedRouter = DefaultTranslationEngineRouter()
    var localSettings = ImageTranslationSettings()
    localSettings.enginePreference = .localOMLX
    localSettings.localEndpointBaseURL = "http://127.0.0.1:\(evilRedirectServer.port)/v1"
    localSettings.localModelID = "qwen3-local"
    localSettings.allowRemoteEndpoint = false

    var blockedRedirectToRemote = false
    do {
        _ = try await guardedRouter.translateBatch(
            texts: ["Secret local document text"],
            detectedSourceLanguageCode: "en",
            settings: localSettings,
            apiKey: nil
        )
    } catch ImageTranslationError.remoteEndpointBlockedByPrivacyGate(let blockedHost) {
        blockedRedirectToRemote = (blockedHost == "evil.example.com")
    }
    expect(blockedRedirectToRemote,
           "HTTP 302 redirect from 127.0.0.1 to external host MUST be blocked before sending any request!")

    // Verify cross-host redirect (`127.0.0.1` -> `localhost`) strips Authorization header (`[P0-1]`)
    let targetBody = #"{"choices":[{"message":{"content":"[{\"id\":0,\"translation\":\"安全\"}]"}}]}"#
    let secondHostServer = try OneShotLoopbackHTTPServer(
        rawHTTPResponse: "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(targetBody.utf8.count)\r\nConnection: close\r\n\r\n\(targetBody)"
    )
    let firstHostServer = try OneShotLoopbackHTTPServer(
        rawHTTPResponse: "HTTP/1.1 307 Temporary Redirect\r\nLocation: http://localhost:\(secondHostServer.port)/v1/chat/completions\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
    )
    var remoteSettings = ImageTranslationSettings()
    remoteSettings.enginePreference = .customOpenAI
    remoteSettings.customEndpointBaseURL = "http://127.0.0.1:\(firstHostServer.port)/v1"
    remoteSettings.customModelID = "gpt-test"
    remoteSettings.allowRemoteEndpoint = true
    let remoteOut = try await guardedRouter.translateBatch(
        texts: ["Safe"],
        detectedSourceLanguageCode: "en",
        settings: remoteSettings,
        apiKey: "synthetic-bearer-secret"
    )
    expect(firstHostServer.lastRequestText.localizedCaseInsensitiveContains("Authorization: Bearer synthetic-bearer-secret"),
           "Initial host must receive configured Authorization header")
    expect(remoteOut.translations == ["安全"] && !secondHostServer.lastRequestText.localizedCaseInsensitiveContains("Authorization:"),
           "Cross-host redirect MUST strip Authorization header to prevent credential leakage!")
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
