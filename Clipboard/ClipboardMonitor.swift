import AppKit
import Carbon
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct ClipboardPasteboardSnapshot: Sendable {
    var changeCount: Int
    var types: Set<String>
    var string: String?
    var rtfData: Data?
    var pngData: Data?
    var tiffData: Data?
    var fileURLs: [URL]
    var isTornRead: Bool = false
}

protocol ClipboardPasteboardAdapter: AnyObject {
    var changeCount: Int { get }
    func snapshot() -> ClipboardPasteboardSnapshot
    @discardableResult
    func writePayload(_ payload: ClipboardPayload, plainTextOnly: Bool) -> Bool
}

final class SystemClipboardPasteboardAdapter: ClipboardPasteboardAdapter {
    private let board: NSPasteboard

    init(board: NSPasteboard = .general) {
        self.board = board
    }

    var changeCount: Int {
        board.changeCount
    }

    func snapshot() -> ClipboardPasteboardSnapshot {
        let currentCount = board.changeCount
        let items = board.pasteboardItems ?? []
        var allTypes = Set<String>((board.types ?? []).map(\.rawValue))
        for item in items {
            for type in item.types {
                allTypes.insert(type.rawValue)
            }
        }

        // Fast-exit without pulling heavy payloads when confidential or replay markers exist.
        if ClipboardPrivacyFilter.matchedSensitiveType(in: allTypes) != nil ||
            allTypes.contains(ClipboardPrivacyFilter.replayMarkerRawValue) {
            return ClipboardPasteboardSnapshot(
                changeCount: currentCount,
                types: allTypes,
                string: nil,
                rtfData: nil,
                pngData: nil,
                tiffData: nil,
                fileURLs: []
            )
        }

        let urls = (board.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true
        ]) as? [URL]) ?? []

        let png = urls.isEmpty ? board.data(forType: .png) : nil
        let tiff = (urls.isEmpty && png == nil) ? board.data(forType: .tiff) : nil
        let str = board.string(forType: .string)
        let rtf = board.data(forType: .rtf)

        // Guard against torn reads: if another process (e.g. password manager writing ConcealedType)
        // mutated the pasteboard mid-read, discard this partial snapshot so the next tick re-reads cleanly.
        guard board.changeCount == currentCount else {
            return ClipboardPasteboardSnapshot(
                changeCount: currentCount,
                types: [],
                string: nil,
                rtfData: nil,
                pngData: nil,
                tiffData: nil,
                fileURLs: [],
                isTornRead: true
            )
        }

        return ClipboardPasteboardSnapshot(
            changeCount: currentCount,
            types: allTypes,
            string: str,
            rtfData: rtf,
            pngData: png,
            tiffData: tiff,
            fileURLs: urls,
            isTornRead: false
        )
    }

    @discardableResult
    func writePayload(_ payload: ClipboardPayload, plainTextOnly: Bool) -> Bool {
        let marker = NSPasteboard.PasteboardType(ClipboardPrivacyFilter.replayMarkerRawValue)
        board.clearContents()
        switch payload.kind {
        case .text:
            guard let text = payload.text else { return false }
            let item = NSPasteboardItem()
            item.setString(text, forType: .string)
            if !plainTextOnly, let rtf = payload.rtfData, !rtf.isEmpty {
                item.setData(rtf, forType: .rtf)
            }
            item.setData(Data(), forType: marker)
            return board.writeObjects([item])

        case .image:
            guard let png = payload.pngData, !png.isEmpty else { return false }
            if plainTextOnly {
                return false
            }
            let item = NSPasteboardItem()
            item.setData(png, forType: .png)
            item.setData(Data(), forType: marker)
            return board.writeObjects([item])

        case .fileURLs:
            guard let paths = payload.filePaths, !paths.isEmpty else { return false }
            if plainTextOnly {
                let item = NSPasteboardItem()
                item.setString(paths.joined(separator: "\n"), forType: .string)
                item.setData(Data(), forType: marker)
                return board.writeObjects([item])
            }
            var pbItems: [NSPasteboardItem] = []
            for (idx, path) in paths.enumerated() {
                let url = URL(fileURLWithPath: path).standardizedFileURL
                let item = NSPasteboardItem()
                item.setString(url.absoluteString, forType: .fileURL)
                if idx == 0 {
                    item.setData(Data(), forType: marker)
                }
                pbItems.append(item)
            }
            return board.writeObjects(pbItems)
        }
    }
}

enum ClipboardPrivacyFilter {
    static let replayMarkerRawValue = "local.quintbar.clipboard.replay"

    private static let exactBlockedTypesLowercased: Set<String> = [
        "org.nspasteboard.concealedtype",
        "org.nspasteboard.transienttype",
        "org.nspasteboard.autogeneratedtype",
        "de.petermaurer.transientpasteboardtype",
        "com.typeit4me.clipping",
        "pasteboard generator type",
        "net.antelle.keeweb"
    ]

    private static let blockedTypePrefixesLowercased: [String] = [
        "com.agilebits.onepassword",
        "com.1password.",
        "com.bitwarden.",
        "org.nspasteboard.concealed",
        "org.nspasteboard.transient"
    ]

    static func matchedSensitiveType(in rawTypes: Set<String>) -> String? {
        for raw in rawTypes {
            let lower = raw.lowercased()
            if exactBlockedTypesLowercased.contains(lower) {
                return raw
            }
            if blockedTypePrefixesLowercased.contains(where: { lower.hasPrefix($0) }) {
                return raw
            }
        }
        return nil
    }
}

enum ClipboardContentExtractor {
    private static let maxStoredRTFBytes = 2 * 1024 * 1024
    private static let thumbnailMaxPixelSize = 240

    static func extract(
        from snap: ClipboardPasteboardSnapshot,
        limits: ClipboardLimits,
        sourceBundleID: String?,
        sourceAppName: String?,
        now: Date = Date()
    ) -> Result<ClipboardCapturedCandidate, ClipboardSkipReason> {
        if snap.types.contains(ClipboardPrivacyFilter.replayMarkerRawValue) {
            return .failure(.selfReplay)
        }
        if let sensitive = ClipboardPrivacyFilter.matchedSensitiveType(in: snap.types) {
            return .failure(.concealedOrTransient(sensitive))
        }

        // 1. Local file references take precedence over Finder icon TIFF previews.
        let validFilePaths = snap.fileURLs
            .filter(\.isFileURL)
            .map { $0.standardizedFileURL.path }
            .filter { !$0.isEmpty }
        if !validFilePaths.isEmpty {
            var seen = Set<String>()
            let uniquePaths = validFilePaths.filter { seen.insert($0).inserted }
            let joined = uniquePaths.joined(separator: "\n")
            let byteCount = joined.utf8.count
            guard byteCount <= limits.maxSingleItemBytes else {
                return .failure(.oversized(actualBytes: byteCount, limitBytes: limits.maxSingleItemBytes))
            }
            let firstName = URL(fileURLWithPath: uniquePaths[0]).lastPathComponent
            let preview = uniquePaths.count == 1
                ? firstName
                : "\(firstName) 等 \(uniquePaths.count) 个项目"
            let hash = ClipboardCapturedCandidate.sha256Hex(Data(("files:\n" + joined).utf8))
            return .success(ClipboardCapturedCandidate(
                kind: .fileURLs,
                payload: .files(uniquePaths),
                thumbnailPNG: nil,
                previewText: preview,
                characterCount: nil,
                byteCount: max(byteCount, 1),
                imagePixelWidth: nil,
                imagePixelHeight: nil,
                filePaths: uniquePaths,
                sourceBundleID: sourceBundleID,
                sourceAppName: sourceAppName,
                contentHash: hash,
                capturedAt: now
            ))
        }

        // 2. Bitmap image (PNG or TIFF normalized to PNG).
        if let rawImage = snap.pngData ?? snap.tiffData, !rawImage.isEmpty {
            if rawImage.count > max(limits.maxSingleItemBytes * 3, 48 * 1024 * 1024) {
                return .failure(.oversized(actualBytes: rawImage.count, limitBytes: limits.maxSingleItemBytes))
            }
            if let normalized = normalizeImage(data: rawImage, preferOriginalPNG: snap.pngData != nil) {
                guard normalized.pngData.count <= limits.maxSingleItemBytes else {
                    return .failure(.oversized(actualBytes: normalized.pngData.count, limitBytes: limits.maxSingleItemBytes))
                }
                let hash = ClipboardCapturedCandidate.sha256Hex(Data("img:".utf8) + normalized.pngData)
                return .success(ClipboardCapturedCandidate(
                    kind: .image,
                    payload: .image(pngData: normalized.pngData),
                    thumbnailPNG: normalized.thumbnailPNG,
                    previewText: "图片 \(normalized.width)×\(normalized.height)",
                    characterCount: nil,
                    byteCount: normalized.pngData.count,
                    imagePixelWidth: normalized.width,
                    imagePixelHeight: normalized.height,
                    filePaths: nil,
                    sourceBundleID: sourceBundleID,
                    sourceAppName: sourceAppName,
                    contentHash: hash,
                    capturedAt: now
                ))
            }
        }

        // 3. Plain text or RTF fallback.
        let resolvedText: String? = {
            if let direct = snap.string, !direct.isEmpty {
                return direct
            }
            if let rtf = snap.rtfData, !rtf.isEmpty,
               let attr = NSAttributedString(rtf: rtf, documentAttributes: nil),
               !attr.string.isEmpty {
                return attr.string
            }
            return nil
        }()

        if let text = resolvedText, !text.isEmpty {
            let textBytes = text.utf8.count
            let attachedRTF: Data? = {
                guard let rtf = snap.rtfData, !rtf.isEmpty, rtf.count <= Self.maxStoredRTFBytes,
                      textBytes + rtf.count <= limits.maxSingleItemBytes else {
                    return nil
                }
                return rtf
            }()
            let totalBytes = textBytes + (attachedRTF?.count ?? 0)
            guard totalBytes <= limits.maxSingleItemBytes else {
                return .failure(.oversized(actualBytes: totalBytes, limitBytes: limits.maxSingleItemBytes))
            }
            let hash = ClipboardCapturedCandidate.sha256Hex(Data(("text:" + text).utf8))
            return .success(ClipboardCapturedCandidate(
                kind: .text,
                payload: .text(text, rtfData: attachedRTF),
                thumbnailPNG: nil,
                previewText: ClipboardCapturedCandidate.condensedPreview(for: text),
                characterCount: text.count,
                byteCount: max(totalBytes, 1),
                imagePixelWidth: nil,
                imagePixelHeight: nil,
                filePaths: nil,
                sourceBundleID: sourceBundleID,
                sourceAppName: sourceAppName,
                contentHash: hash,
                capturedAt: now
            ))
        }

        return .failure(.emptyOrUnsupported)
    }

    private static func normalizeImage(
        data: Data,
        preferOriginalPNG: Bool
    ) -> (pngData: Data, thumbnailPNG: Data?, width: Int, height: Int)? {
        return autoreleasepool {
            guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
                  CGImageSourceGetCount(source) > 0,
                  let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  cgImage.width > 0, cgImage.height > 0 else {
                return nil
            }
            let pngData: Data
            if preferOriginalPNG {
                pngData = data
            } else {
                guard let encoded = encodePNG(cgImage) else { return nil }
                pngData = encoded
            }
            let thumbOpts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: Self.thumbnailMaxPixelSize
            ]
            let thumbImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary)
            let thumbPNG = thumbImage.flatMap(encodePNG)
            return (pngData, thumbPNG, cgImage.width, cgImage.height)
        }
    }

    static func encodePNG(_ image: CGImage) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out as CFMutableData, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }
}

struct ClipboardFrontmostApp: Equatable, Sendable {
    var bundleID: String?
    var localizedName: String?
}

/// Polls `changeCount` with minimal overhead only while enabled and unpaused.
final class ClipboardMonitor: @unchecked Sendable {
    private let pasteboard: ClipboardPasteboardAdapter
    private let store: ClipboardCryptoStore
    private let isSecureInputEnabled: () -> Bool
    private let frontmostAppProvider: () -> ClipboardFrontmostApp
    private let nowProvider: () -> Date
    private let workerQueue = DispatchQueue(label: "local.quintbar.clipboard.worker", qos: .utility)
    private let stateLock = NSLock()

    private var timer: DispatchSourceTimer?
    private var lastObservedChangeCount: Int
    private var settings = ClipboardSettings()
    private var isPaused = false
    private let pollIntervalMilliseconds: Int

    var onItemsUpdated: (([ClipboardItemSummary]) -> Void)?
    var onSkipped: ((ClipboardSkipReason) -> Void)?
    var onError: ((ClipboardError) -> Void)?

    init(
        pasteboard: ClipboardPasteboardAdapter = SystemClipboardPasteboardAdapter(),
        store: ClipboardCryptoStore,
        pollIntervalMilliseconds: Int = 350,
        isSecureInputEnabled: @escaping () -> Bool = { IsSecureEventInputEnabled() },
        frontmostAppProvider: @escaping () -> ClipboardFrontmostApp = {
            let app = NSWorkspace.shared.frontmostApplication
            return ClipboardFrontmostApp(bundleID: app?.bundleIdentifier, localizedName: app?.localizedName)
        },
        nowProvider: @escaping () -> Date = { Date() }
    ) {
        self.pasteboard = pasteboard
        self.store = store
        self.pollIntervalMilliseconds = max(80, pollIntervalMilliseconds)
        self.isSecureInputEnabled = isSecureInputEnabled
        self.frontmostAppProvider = frontmostAppProvider
        self.nowProvider = nowProvider
        self.lastObservedChangeCount = pasteboard.changeCount
    }

    func applySettings(_ next: ClipboardSettings, paused: Bool) {
        let work = { [weak self] in
            guard let self else { return }
            self.stateLock.withLock {
                self.settings = next
                self.isPaused = paused
            }
            if next.enabled && !paused {
                self.startTimerOnMain()
            } else {
                self.stopTimerOnMain()
            }
        }
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }

    func stop() {
        let work = { [weak self] in
            guard let self else { return }
            self.stateLock.withLock {
                self.isPaused = true
            }
            self.stopTimerOnMain()
        }
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.sync(execute: work)
        }
    }

    /// Synchronous single-step evaluation used by deterministic tests (samples pasteboard on caller thread).
    @discardableResult
    func pollOnceSync() -> Result<ClipboardItemSummary, ClipboardSkipReason> {
        guard let sampled = sampleOnCurrentThread() else {
            return .failure(lastSkipReasonForSync)
        }
        return workerQueue.sync {
            processSampledSnapshot(sampled.snapshot, frontApp: sampled.frontApp, settings: sampled.settings)
        }
    }

    private var lastSkipReasonForSync: ClipboardSkipReason = .unchanged

    private func startTimerOnMain() {
        guard timer == nil else { return }
        stateLock.withLock {
            lastObservedChangeCount = pasteboard.changeCount
        }
        // Sample `NSPasteboard` and `NSWorkspace.frontmostApplication` strictly on the main thread
        // to eliminate AppKit cross-thread races, dispatching heavy encoding/encryption to `workerQueue`.
        let source = DispatchSource.makeTimerSource(queue: .main)
        source.schedule(
            deadline: .now() + .milliseconds(pollIntervalMilliseconds),
            repeating: .milliseconds(pollIntervalMilliseconds),
            leeway: .milliseconds(90)
        )
        source.setEventHandler { [weak self] in
            guard let self, let sampled = self.sampleOnCurrentThread() else { return }
            self.workerQueue.async { [weak self] in
                _ = self?.processSampledSnapshot(sampled.snapshot, frontApp: sampled.frontApp, settings: sampled.settings)
            }
        }
        timer = source
        source.resume()
    }

    private func stopTimerOnMain() {
        timer?.cancel()
        timer = nil
        stateLock.withLock {
            lastObservedChangeCount = pasteboard.changeCount
        }
    }

    private func sampleOnCurrentThread() -> (snapshot: ClipboardPasteboardSnapshot, frontApp: ClipboardFrontmostApp, settings: ClipboardSettings)? {
        let (activeSettings, paused, previousCount) = stateLock.withLock {
            (settings, isPaused, lastObservedChangeCount)
        }
        guard activeSettings.enabled && !paused else {
            lastSkipReasonForSync = .disabledOrPaused
            return nil
        }
        let currentCount = pasteboard.changeCount
        guard currentCount != previousCount else {
            lastSkipReasonForSync = .unchanged
            return nil
        }

        if isSecureInputEnabled() {
            stateLock.withLock { lastObservedChangeCount = currentCount }
            lastSkipReasonForSync = .secureInputActive
            notifySkipped(.secureInputActive)
            return nil
        }

        let frontApp = frontmostAppProvider()
        if let bundleID = frontApp.bundleID {
            let lower = bundleID.lowercased()
            if activeSettings.excludedBundleIDs.contains(where: { $0.lowercased() == lower }) {
                stateLock.withLock { lastObservedChangeCount = currentCount }
                let reason = ClipboardSkipReason.excludedApplication(bundleID)
                lastSkipReasonForSync = reason
                notifySkipped(reason)
                return nil
            }
        }

        let snap = pasteboard.snapshot()
        if snap.isTornRead {
            // Do NOT advance `lastObservedChangeCount` so the next tick safely re-samples the settled pasteboard!
            lastSkipReasonForSync = .tornRead
            return nil
        }
        stateLock.withLock { lastObservedChangeCount = snap.changeCount }
        return (snap, frontApp, activeSettings)
    }

    private func processSampledSnapshot(
        _ snap: ClipboardPasteboardSnapshot,
        frontApp: ClipboardFrontmostApp,
        settings: ClipboardSettings
    ) -> Result<ClipboardItemSummary, ClipboardSkipReason> {
        let extracted = ClipboardContentExtractor.extract(
            from: snap,
            limits: settings.limits,
            sourceBundleID: frontApp.bundleID,
            sourceAppName: frontApp.localizedName,
            now: nowProvider()
        )

        switch extracted {
        case .failure(let reason):
            notifySkipped(reason)
            return .failure(reason)
        case .success(let candidate):
            do {
                let updated = try store.record(candidate, limits: settings.limits)
                DispatchQueue.main.async { [weak self] in
                    self?.onItemsUpdated?(updated)
                }
                guard let head = updated.first else {
                    return .failure(.emptyOrUnsupported)
                }
                return .success(head)
            } catch let error as ClipboardError {
                DispatchQueue.main.async { [weak self] in
                    self?.onError?(error)
                }
                if case .itemTooLarge(let actual, let limit) = error {
                    let reason = ClipboardSkipReason.oversized(actualBytes: actual, limitBytes: limit)
                    notifySkipped(reason)
                    return .failure(reason)
                }
                return .failure(.emptyOrUnsupported)
            } catch {
                return .failure(.emptyOrUnsupported)
            }
        }
    }

    private func notifySkipped(_ reason: ClipboardSkipReason) {
        DispatchQueue.main.async { [weak self] in
            self?.onSkipped?(reason)
        }
    }
}
