import AppKit
import Combine
import CoreGraphics
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

@MainActor
final class ImageTranslationController: ObservableObject {
    static let settingsStorageKey = "imageTranslation.settings.v1"

    @Published var settings: ImageTranslationSettings {
        didSet {
            if oldValue != settings {
                persistSettings()
            }
        }
    }
    @Published private(set) var sourceImage: CGImage?
    @Published private(set) var sourceFileURL: URL?
    @Published private(set) var sourceTitle: String = "未选择图片"
    @Published private(set) var renderedImage: CGImage?
    @Published var blocks: [ImageTextBlock] = []
    @Published var previewMode: ImageTranslationPreviewMode = .translated
    @Published private(set) var isTranslating: Bool = false
    @Published private(set) var engineBadge: String?
    @Published private(set) var lastSavedURL: URL?
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    /// Injected by AppDelegate to invoke QuintBar's native area-capture overlay and pipe the captured `CGImage` here.
    var onRequestScreenAreaCapture: (() -> Void)?

    private let defaults: UserDefaults
    private let secretStore: ImageTranslationSecretStore
    private let backend: ImageBatchTranslatorBackend
    private var activeTask: Task<Void, Never>?
    private var pipelineGeneration: UInt64 = 0
    private lazy var floatingPanelController = ImageTranslationPanelWindowController(controller: self)

    init(
        defaults: UserDefaults = .standard,
        secretStore: ImageTranslationSecretStore = ImageTranslationSecretStore(),
        backend: ImageBatchTranslatorBackend = DefaultTranslationEngineRouter()
    ) {
        self.defaults = defaults
        self.secretStore = secretStore
        self.backend = backend
        if let data = defaults.data(forKey: Self.settingsStorageKey),
           let decoded = try? JSONDecoder().decode(ImageTranslationSettings.self, from: data) {
            self.settings = decoded
        } else {
            self.settings = ImageTranslationSettings()
        }
    }

    var hasConfiguredAPIKey: Bool {
        secretStore.readAPIKey() != nil
    }

    func updateCustomAPIKey(_ rawKey: String?) {
        do {
            try secretStore.saveAPIKey(rawKey)
            statusMessage = (rawKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "已清除本地加密保存的 API Key"
                : "已在本机 0700/0600 目录下以 AES-GCM 加密保存 API Key"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    var combinedTranslatedText: String {
        blocks
            .map { $0.hasEffectiveTranslation ? $0.translatedText : $0.sourceText }
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n\n")
    }

    static let maxProcessingDimension = 3200

    static func clampImageSizeIfNeeded(_ image: CGImage) -> CGImage {
        let w = image.width
        let h = image.height
        let longest = max(w, h)
        guard longest > maxProcessingDimension, w > 0, h > 0 else {
            return image
        }
        let scale = Double(maxProcessingDimension) / Double(longest)
        let targetW = max(1, Int((Double(w) * scale).rounded()))
        let targetH = max(1, Int((Double(h) * scale).rounded()))
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: targetW,
            height: targetH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return image
        }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
        return ctx.makeImage() ?? image
    }

    // MARK: - Multi-Entry Triggers (File URL / Clipboard / Screen Capture / Floating Panel)

    func translateFile(url: URL, presentFloatingPanel: Bool = false) {
        if presentFloatingPanel {
            floatingPanelController.presentCentered()
        }
        pipelineGeneration &+= 1
        activeTask?.cancel()
        activeTask = nil
        errorMessage = nil
        lastSavedURL = nil

        do {
            let cg = try ImageParagraphClusterer.loadValidatedCGImage(from: url)
            sourceFileURL = url.standardizedFileURL
            sourceTitle = url.lastPathComponent
            startPipeline(cgImage: Self.clampImageSizeIfNeeded(cg))
        } catch {
            sourceImage = nil
            renderedImage = nil
            blocks = []
            engineBadge = nil
            sourceFileURL = nil
            sourceTitle = url.lastPathComponent
            statusMessage = nil
            isTranslating = false
            errorMessage = error.localizedDescription
        }
    }

    func translateCGImage(_ cgImage: CGImage, title: String = "屏幕截图 / 剪贴板图片", sourceURL: URL? = nil, presentFloatingPanel: Bool = false) {
        if presentFloatingPanel {
            floatingPanelController.presentCentered()
        }
        activeTask?.cancel()
        activeTask = nil
        errorMessage = nil
        lastSavedURL = nil
        sourceFileURL = sourceURL
        sourceTitle = title
        startPipeline(cgImage: Self.clampImageSizeIfNeeded(cgImage))
    }

    @discardableResult
    func translateFromClipboard(pasteboard: NSPasteboard = .general, presentFloatingPanel: Bool = false) -> Bool {
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let firstImg = urls.first(where: { Self.isSupportedImageExtension($0.pathExtension) }) {
            translateFile(url: firstImg, presentFloatingPanel: presentFloatingPanel)
            return true
        }
        if let img = NSImage(pasteboard: pasteboard),
           let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            translateCGImage(cg, title: "剪贴板图片 (\(cg.width)×\(cg.height))", presentFloatingPanel: presentFloatingPanel)
            return true
        }
        errorMessage = "当前系统剪贴板中没有可识别的图片或图片文件。"
        return false
    }

    func showFloatingPanel() {
        floatingPanelController.presentCentered()
    }

    func hideFloatingPanel() {
        floatingPanelController.dismiss()
    }

    var isFloatingPanelVisible: Bool {
        floatingPanelController.window?.isVisible == true
    }

    func retranslateCurrentImage() {
        guard let cg = sourceImage else { return }
        activeTask?.cancel()
        activeTask = nil
        startPipeline(cgImage: cg)
    }

    func cancelTranslation() {
        pipelineGeneration &+= 1
        activeTask?.cancel()
        activeTask = nil
        isTranslating = false
        statusMessage = "已取消翻译"
    }

    /// Re-renders the overlaid image instantaneously when the user manually edits any block's translation text.
    func refreshOverlayAfterManualEdit() {
        guard let src = sourceImage else { return }
        do {
            renderedImage = try ImageOverlayRenderer.renderTranslatedImage(sourceImage: src, blocks: blocks)
            statusMessage = "已按修改后的译文刷新版面"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Awaited directly by unit tests for deterministic pipeline verification.
    func runPipelineNowForTesting(cgImage: CGImage, title: String = "test.png") async {
        translateCGImage(cgImage, title: title, presentFloatingPanel: false)
        await activeTask?.value
    }

    func toggleOriginalTranslatedPreview() {
        switch previewMode {
        case .translated:
            previewMode = .split
        case .split:
            previewMode = .original
        case .original:
            previewMode = .translated
        }
    }

    private func startPipeline(cgImage: CGImage) {
        pipelineGeneration &+= 1
        let generation = pipelineGeneration

        previewMode = .translated
        sourceImage = cgImage
        renderedImage = nil
        blocks = []
        engineBadge = nil
        isTranslating = true
        statusMessage = "正在本机识别图片文字与版面段落…"

        let snapshotSettings = settings
        let apiKey = secretStore.readAPIKey()
        let translator = backend

        activeTask = Task { [weak self] in
            guard let self else { return }
            do {
                let detectedBlocks = try await ImageParagraphClusterer.recognizeAndCluster(cgImage)
                try Task.checkCancellation()
                guard self.pipelineGeneration == generation else { return }

                guard !detectedBlocks.isEmpty else {
                    throw ImageTranslationError.noRecognizableText
                }

                // Only translate blocks that are NOT already in the target language!
                var indicesToTranslate: [Int] = []
                var textsToTranslate: [String] = []
                for (idx, blk) in detectedBlocks.enumerated() {
                    if !ImageParagraphClusterer.isAlreadyInTargetLanguage(blk, target: snapshotSettings.targetLanguage) {
                        indicesToTranslate.append(idx)
                        textsToTranslate.append(blk.sourceText)
                    }
                }

                guard !textsToTranslate.isEmpty else {
                    self.blocks = detectedBlocks
                    self.renderedImage = cgImage
                    self.isTranslating = false
                    throw ImageTranslationError.allTextAlreadyInTargetLanguage(snapshotSettings.targetLanguage.title)
                }

                self.statusMessage = "已识别 \(textsToTranslate.count) 处外文段落，正在翻译…"

                var langWeights: [String: Int] = [:]
                for idx in indicesToTranslate {
                    if let code = detectedBlocks[idx].detectedLanguageCode {
                        langWeights[code, default: 0] += max(1, detectedBlocks[idx].sourceText.count)
                    }
                }
                let primarySourceCode = langWeights.max(by: { $0.value < $1.value })?.key

                let outcome = try await translator.translateBatch(
                    texts: textsToTranslate,
                    detectedSourceLanguageCode: primarySourceCode,
                    settings: snapshotSettings,
                    apiKey: apiKey
                )
                try Task.checkCancellation()
                guard self.pipelineGeneration == generation else { return }

                var updatedBlocks = detectedBlocks
                for (offset, blockIndex) in indicesToTranslate.enumerated() where outcome.translations.indices.contains(offset) {
                    updatedBlocks[blockIndex].translatedText = outcome.translations[offset]
                }

                let composited = try await Task.detached(priority: .userInitiated) {
                    try ImageOverlayRenderer.renderTranslatedImage(sourceImage: cgImage, blocks: updatedBlocks)
                }.value
                try Task.checkCancellation()
                guard self.pipelineGeneration == generation else { return }

                self.blocks = updatedBlocks
                self.renderedImage = composited
                self.engineBadge = outcome.engineUsedLabel
                self.isTranslating = false
                self.errorMessage = nil
                self.statusMessage = "已完成 \(indicesToTranslate.count) 处段落翻译与版面回填 · \(outcome.engineUsedLabel)"
            } catch is CancellationError {
                guard self.pipelineGeneration == generation else { return }
                self.isTranslating = false
            } catch let err as ImageTranslationError where err == .cancelled {
                guard self.pipelineGeneration == generation else { return }
                self.isTranslating = false
            } catch {
                guard self.pipelineGeneration == generation else { return }
                self.isTranslating = false
                self.errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Copy & Atomic Save Copy (`O_CREAT | O_EXCL`)

    func copyAllTranslations(to pasteboard: NSPasteboard = .general) {
        let text = combinedTranslatedText
        guard !text.isEmpty else { return }
        pasteboard.clearContents()
        _ = pasteboard.setString(text, forType: .string)
        statusMessage = "已复制全部译文（\(text.count) 字符）到系统剪贴板"
    }

    func copyRenderedImage(to pasteboard: NSPasteboard = .general) {
        guard let cg = renderedImage ?? sourceImage else { return }
        let nsImg = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        pasteboard.clearContents()
        pasteboard.writeObjects([nsImg])
        statusMessage = "已复制译文合成图片到剪贴板"
    }

    @discardableResult
    func saveTranslatedImageCopy(to customDirectory: URL? = nil) throws -> URL {
        guard let cg = renderedImage else {
            throw ImageTranslationError.outputWriteFailed("当前没有可保存的译文合成图像。")
        }

        let pngData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            pngData as CFMutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw ImageTranslationError.outputWriteFailed("无法创建 PNG 图像编码器。")
        }
        CGImageDestinationAddImage(dest, cg, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw ImageTranslationError.outputWriteFailed("PNG 编码失败。")
        }

        let baseDir: URL = {
            if let customDirectory { return customDirectory.standardizedFileURL }
            if let srcURL = sourceFileURL { return srcURL.deletingLastPathComponent().standardizedFileURL }
            return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads")
        }()

        try FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
        let stem: String = {
            if let srcURL = sourceFileURL {
                let s = srcURL.deletingPathExtension().lastPathComponent
                if !s.isEmpty { return s }
            }
            return "quintbar-translated"
        }()

        for attempt in 0..<1000 {
            let name = attempt == 0 ? "\(stem)-translated.png" : "\(stem)-translated-\(attempt).png"
            let candidate = baseDir.appendingPathComponent(name).standardizedFileURL
            if let srcURL = sourceFileURL, candidate.path == srcURL.standardizedFileURL.path {
                continue
            }
            let fd = open(candidate.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)
            if fd < 0 {
                if errno == EEXIST { continue }
                throw ImageTranslationError.outputWriteFailed(String(cString: strerror(errno)))
            }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            do {
                try handle.write(contentsOf: pngData as Data)
                try handle.synchronize()
                try handle.close()
                lastSavedURL = candidate
                statusMessage = "已保存独立译文副本：\(candidate.lastPathComponent)"
                return candidate
            } catch {
                try? handle.close()
                _ = unlink(candidate.path)
                throw ImageTranslationError.outputWriteFailed(error.localizedDescription)
            }
        }
        throw ImageTranslationError.outputWriteFailed("同名译文副本超过 1000 个上限。")
    }

    func openFilePicker() {
        let panel = NSOpenPanel()
        panel.title = "选择要翻译的图片"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        translateFile(url: url, presentFloatingPanel: false)
    }

    func revealLastSavedInFinder() {
        guard let url = lastSavedURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    static func isSupportedImageExtension(_ ext: String) -> Bool {
        ["jpg", "jpeg", "png", "heic", "heif", "webp", "tif", "tiff", "bmp", "gif"].contains(ext.lowercased())
    }

    private func persistSettings() {
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: Self.settingsStorageKey)
        }
    }
}
