import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers

struct ImageBatchItem: Identifiable, Equatable, Sendable {
    enum State: Equatable, Sendable {
        case pending
        case processing
        case succeeded(ImageProcessResult)
        case failed(String)
        case cancelled
    }

    let id: UUID
    let sourceURL: URL
    let fileName: String
    let sourceBytes: Int
    var state: State = .pending

    init(id: UUID = UUID(), sourceURL: URL, sourceBytes: Int, state: State = .pending) {
        let std = sourceURL.standardizedFileURL
        self.id = id
        self.sourceURL = std
        self.fileName = std.lastPathComponent
        self.sourceBytes = sourceBytes
        self.state = state
    }
}

@MainActor
final class ImageToolsController: ObservableObject {
    static let optionsStorageKey = "imageTools.options.v1"
    static let maxConcurrency = 3

    @Published private(set) var items: [ImageBatchItem] = []
    @Published var selectedItemID: UUID? {
        didSet {
            if oldValue != selectedItemID {
                scheduleEstimate()
            }
        }
    }
    @Published var options: ImageJobOptions {
        didSet {
            if oldValue != options {
                persistOptions()
                scheduleEstimate()
            }
        }
    }
    @Published private(set) var availableFormats: [ImageOutputFormat]
    @Published private(set) var currentEstimate: ImageEstimateResult?
    @Published private(set) var isEstimating: Bool = false
    @Published private(set) var estimateError: String?
    @Published private(set) var isRunningBatch: Bool = false
    @Published private(set) var completedCount: Int = 0
    @Published private(set) var batchTotalCount: Int = 0
    @Published var statusSummary: String?
    var onTranslateImage: ((URL) -> Void)?

    private let defaults: UserDefaults
    private let destinationTypes: Set<String>
    private let debounceNanoseconds: UInt64
    private var estimateTask: Task<Void, Never>?
    private var batchTask: Task<Void, Never>?

    init(
        defaults: UserDefaults = .standard,
        destinationTypes: Set<String> = ImageOutputFormat.supportedDestinationTypeIdentifiers(),
        debounceMilliseconds: Int = 200
    ) {
        self.defaults = defaults
        self.destinationTypes = destinationTypes
        self.debounceNanoseconds = UInt64(max(0, debounceMilliseconds)) * 1_000_000
        let supported = ImageOutputFormat.availableOutputFormats(destinationTypes: destinationTypes)
        self.availableFormats = supported

        if let data = defaults.data(forKey: Self.optionsStorageKey),
           var saved = try? JSONDecoder().decode(ImageJobOptions.self, from: data) {
            if !supported.contains(saved.outputFormat) {
                saved.outputFormat = .keepOriginal
            }
            self.options = saved
        } else {
            self.options = ImageJobOptions()
        }
    }

    var selectedItem: ImageBatchItem? {
        if let selectedItemID, let match = items.first(where: { $0.id == selectedItemID }) {
            return match
        }
        return items.first
    }

    var completedOutputURLs: [URL] {
        items.compactMap { item in
            if case .succeeded(let result) = item.state {
                return result.outputURL
            }
            return nil
        }
    }

    var supportsQualitySliderForCurrentSelection: Bool {
        if let ut = options.outputFormat.utTypeIdentifier {
            return ImageOutputFormat.supportsLossyQuality(utType: ut)
        }
        if let est = currentEstimate {
            return ImageOutputFormat.supportsLossyQuality(utType: est.resolvedUTType)
        }
        if let item = selectedItem {
            let ext = item.sourceURL.pathExtension.lowercased()
            return ["jpg", "jpeg", "heic", "heif", "webp"].contains(ext)
        }
        return true
    }

    // MARK: - Queue Management

    @discardableResult
    func enqueue(urls: [URL]) -> Int {
        var candidates: [URL] = []
        let fm = FileManager.default
        for raw in urls where raw.isFileURL {
            let std = raw.standardizedFileURL
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: std.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                let children = (try? fm.contentsOfDirectory(
                    at: std,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles]
                )) ?? []
                for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
                where ImageProcessor.isLikelySupportedImageFile(child) {
                    candidates.append(child.standardizedFileURL)
                }
            } else {
                candidates.append(std)
            }
        }

        var existingPendingPaths = Set(
            items.compactMap { item -> String? in
                if case .pending = item.state { return item.sourceURL.path }
                if case .processing = item.state { return item.sourceURL.path }
                return nil
            }
        )

        var addedCount = 0
        var firstAddedID: UUID?
        var skippedErrors: [String] = []

        for url in candidates {
            guard existingPendingPaths.insert(url.path).inserted else { continue }
            do {
                let bytes = try ImageProcessor.validateRegularInputFile(url)
                let entry = ImageBatchItem(sourceURL: url, sourceBytes: bytes)
                items.append(entry)
                if firstAddedID == nil { firstAddedID = entry.id }
                addedCount += 1
            } catch {
                skippedErrors.append("\(url.lastPathComponent)：\(error.localizedDescription)")
            }
        }

        if selectedItemID == nil, let nextID = firstAddedID ?? items.first?.id {
            selectedItemID = nextID
        } else if firstAddedID != nil && currentEstimate == nil {
            scheduleEstimate()
        }

        if !skippedErrors.isEmpty && addedCount == 0 {
            statusSummary = skippedErrors[0]
        } else if addedCount > 0 {
            statusSummary = "已加入 \(addedCount) 张图片（默认移除 GPS、输出独立副本）"
        }
        return addedCount
    }

    func removeItem(id: UUID) {
        items.removeAll { $0.id == id }
        if selectedItemID == id {
            selectedItemID = items.first?.id
        }
        if items.isEmpty {
            currentEstimate = nil
            estimateError = nil
        }
    }

    func clearCompleted() {
        items.removeAll {
            if case .succeeded = $0.state { return true }
            return false
        }
        if let selectedItemID, !items.contains(where: { $0.id == selectedItemID }) {
            self.selectedItemID = items.first?.id
        }
    }

    func clearAll() {
        guard !isRunningBatch else { return }
        estimateTask?.cancel()
        items.removeAll()
        selectedItemID = nil
        currentEstimate = nil
        estimateError = nil
        completedCount = 0
        statusSummary = nil
    }

    // MARK: - Debounced Size & Quality Estimation

    func scheduleEstimate() {
        estimateTask?.cancel()
        guard let target = selectedItem else {
            currentEstimate = nil
            estimateError = nil
            isEstimating = false
            return
        }
        let targetURL = target.sourceURL
        let targetID = target.id
        let snapshotOptions = options
        let destTypes = destinationTypes
        let delay = debounceNanoseconds

        isEstimating = true
        estimateError = nil

        estimateTask = Task { [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
            }
            guard !Task.isCancelled else { return }
            let outcome: Result<ImageEstimateResult, Error> = await Task.detached(priority: .userInitiated) {
                do {
                    let est = try ImageProcessor.estimate(
                        url: targetURL,
                        options: snapshotOptions,
                        destinationTypes: destTypes
                    )
                    return .success(est)
                } catch {
                    return .failure(error)
                }
            }.value

            guard !Task.isCancelled, let self else { return }
            guard self.selectedItem?.id == targetID, self.options == snapshotOptions else { return }
            self.isEstimating = false
            switch outcome {
            case .success(let result):
                self.currentEstimate = result
                self.estimateError = nil
            case .failure(let error):
                if (error as? ImageToolError) != .cancelled {
                    self.currentEstimate = nil
                    self.estimateError = error.localizedDescription
                }
            }
        }
    }

    // MARK: - Bounded-Concurrency Cancellable Batch Processing

    func startBatch() {
        guard !isRunningBatch else { return }
        // Reset previously failed/cancelled/completed items to pending if no pending items exist,
        // or process all non-succeeded items.
        let hasPending = items.contains {
            if case .pending = $0.state { return true }
            return false
        }
        for idx in items.indices {
            switch items[idx].state {
            case .pending:
                break
            case .failed, .cancelled:
                items[idx].state = .pending
            case .succeeded:
                if !hasPending {
                    items[idx].state = .pending
                }
            case .processing:
                items[idx].state = .pending
            }
        }

        let workList = items.filter {
            if case .pending = $0.state { return true }
            return false
        }
        guard !workList.isEmpty else { return }

        isRunningBatch = true
        completedCount = 0
        batchTotalCount = workList.count
        statusSummary = "正在处理 \(workList.count) 张图片…"

        let snapshotOptions = options
        let destTypes = destinationTypes

        batchTask = Task { [weak self] in
            guard let self else { return }
            await self.executeBatch(workList: workList, options: snapshotOptions, destinationTypes: destTypes)
        }
    }

    /// Awaited directly by unit tests for deterministic verification.
    func runBatchNow() async {
        startBatch()
        await batchTask?.value
    }

    func cancelBatch() {
        guard isRunningBatch else { return }
        batchTask?.cancel()
    }

    private func executeBatch(
        workList: [ImageBatchItem],
        options: ImageJobOptions,
        destinationTypes: Set<String>
    ) async {
        var successCount = 0
        var failureCount = 0
        var increasedCount = 0
        var totalSavedBytes: Int64 = 0

        func markProcessing(_ id: UUID) {
            if let idx = items.firstIndex(where: { $0.id == id }) {
                items[idx].state = .processing
            }
        }

        await withTaskGroup(of: (UUID, Result<ImageProcessResult, Error>).self) { group in
            var iterator = workList.makeIterator()
            var inFlight = 0

            while inFlight < Self.maxConcurrency, let next = iterator.next() {
                if Task.isCancelled { break }
                inFlight += 1
                let id = next.id
                let url = next.sourceURL
                markProcessing(id)
                group.addTask(priority: .userInitiated) {
                    if Task.isCancelled { return (id, .failure(ImageToolError.cancelled)) }
                    do {
                        let res = try ImageProcessor.processToCopy(
                            url: url,
                            options: options,
                            destinationTypes: destinationTypes
                        )
                        return (id, .success(res))
                    } catch {
                        return (id, .failure(error))
                    }
                }
            }

            while let (id, result) = await group.next() {
                inFlight -= 1
                if let idx = items.firstIndex(where: { $0.id == id }) {
                    switch result {
                    case .success(let proc):
                        items[idx].state = .succeeded(proc)
                        successCount += 1
                        if proc.sizeIncreasedWarning { increasedCount += 1 }
                        totalSavedBytes += Int64(proc.sourceBytes - proc.outputBytes)
                    case .failure(let err):
                        if Task.isCancelled || (err as? ImageToolError) == .cancelled {
                            items[idx].state = .cancelled
                        } else {
                            items[idx].state = .failed(err.localizedDescription)
                            failureCount += 1
                        }
                    }
                }
                completedCount += 1

                if !Task.isCancelled, let next = iterator.next() {
                    inFlight += 1
                    let nextID = next.id
                    let nextURL = next.sourceURL
                    markProcessing(nextID)
                    group.addTask(priority: .userInitiated) {
                        if Task.isCancelled { return (nextID, .failure(ImageToolError.cancelled)) }
                        do {
                            let res = try ImageProcessor.processToCopy(
                                url: nextURL,
                                options: options,
                                destinationTypes: destinationTypes
                            )
                            return (nextID, .success(res))
                        } catch {
                            return (nextID, .failure(error))
                        }
                    }
                }
            }
        }

        let wasCancelled = Task.isCancelled
        if wasCancelled {
            for idx in items.indices {
                if case .processing = items[idx].state {
                    items[idx].state = .cancelled
                } else if case .pending = items[idx].state {
                    items[idx].state = .cancelled
                }
            }
        }

        isRunningBatch = false
        batchTask = nil

        if wasCancelled {
            statusSummary = "已取消批次（已完成 \(successCount) 张有效副本保留，未完成项已清理）"
        } else {
            let savedStr = ByteCountFormatter.string(fromByteCount: max(0, totalSavedBytes), countStyle: .file)
            var parts = ["处理完成：成功 \(successCount) 张"]
            if failureCount > 0 { parts.append("失败 \(failureCount) 张") }
            if totalSavedBytes > 0 { parts.append("净省 \(savedStr)") }
            if increasedCount > 0 { parts.append("\(increasedCount) 张输出体积未减小（原图未受影响）") }
            statusSummary = parts.joined(separator: " · ")
        }
    }

    // MARK: - System Panels & Finder Reveal

    func openFilePicker() {
        let panel = NSOpenPanel()
        panel.title = "选择要压缩或转换格式的图片"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image, .folder]
        guard panel.runModal() == .OK else { return }
        _ = enqueue(urls: panel.urls)
    }

    func chooseOutputDirectory() {
        let panel = NSOpenPanel()
        panel.title = "选择图片输出副本保存目录"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        options.destination = .customDirectory(folder.standardizedFileURL.path)
    }

    func revealOutputsInFinder() {
        let urls = completedOutputURLs
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    func revealItemInFinder(_ item: ImageBatchItem) {
        if case .succeeded(let result) = item.state {
            NSWorkspace.shared.activateFileViewerSelecting([result.outputURL])
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([item.sourceURL])
        }
    }

    private func persistOptions() {
        if let data = try? JSONEncoder().encode(options) {
            defaults.set(data, forKey: Self.optionsStorageKey)
        }
    }
}
