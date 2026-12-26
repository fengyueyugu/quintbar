import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers

struct PDFBatchItem: Identifiable, Equatable, Sendable {
    enum State: Equatable, Sendable {
        case pending
        case processing
        case succeeded(PDFCompressResult)
        case failed(String)
        case cancelled
    }

    let id: UUID
    let sourceURL: URL
    let fileName: String
    var preflight: PDFPreflightReport
    var password: String?
    var state: State = .pending

    init(
        id: UUID = UUID(),
        sourceURL: URL,
        preflight: PDFPreflightReport,
        password: String? = nil,
        state: State = .pending
    ) {
        let std = sourceURL.standardizedFileURL
        self.id = id
        self.sourceURL = std
        self.fileName = std.lastPathComponent
        self.preflight = preflight
        self.password = password
        self.state = state
    }
}

@MainActor
final class PDFToolsController: ObservableObject {
    static let optionsStorageKey = "pdfTools.options.v1"
    static let maxConcurrency = 2

    @Published var mode: PDFToolMode = .compress
    @Published private(set) var items: [PDFBatchItem] = []
    @Published var selectedItemID: UUID? {
        didSet {
            if oldValue != selectedItemID {
                previewPageIndex = 0
                resetWorkshopPageEdits()
            }
        }
    }
    @Published var options: PDFCompressionOptions {
        didSet {
            if oldValue != options {
                persistOptions()
            }
        }
    }
    @Published var previewPageIndex: Int = 0

    // Workshop per-selected-document interactive state
    @Published var rangeExpression: String = ""
    @Published private(set) var extraRotations: [Int: Int] = [:]
    @Published private(set) var deletedPageIndices: Set<Int> = []
    @Published var exportImageFormat: PDFExportImageFormat = .png
    @Published var exportImageDPI: Int = 144

    @Published private(set) var isBusy: Bool = false
    @Published private(set) var completedCount: Int = 0
    @Published private(set) var batchTotalCount: Int = 0
    @Published private(set) var lastWorkshopOutputURLs: [URL] = []
    @Published var statusSummary: String?
    @Published var errorBanner: String?

    private let defaults: UserDefaults
    private var activeTask: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.optionsStorageKey),
           let saved = try? JSONDecoder().decode(PDFCompressionOptions.self, from: data) {
            self.options = saved
        } else {
            self.options = PDFCompressionOptions()
        }
    }

    var selectedItem: PDFBatchItem? {
        if let selectedItemID, let match = items.first(where: { $0.id == selectedItemID }) {
            return match
        }
        return items.first
    }

    var anySignedDocumentInQueue: Bool {
        items.contains { $0.preflight.hasDigitalSignature }
    }

    var anyEncryptedDocumentInQueue: Bool {
        items.contains { $0.preflight.isEncrypted }
    }

    var anyScannedDocumentInQueue: Bool {
        items.contains { !$0.preflight.isLocked && !$0.preflight.hasSelectableTextLayer && $0.preflight.pageCount > 0 }
    }

    var completedOutputURLs: [URL] {
        var urls = items.compactMap { item -> URL? in
            if case .succeeded(let res) = item.state { return res.outputURL }
            return nil
        }
        urls.append(contentsOf: lastWorkshopOutputURLs)
        return urls
    }

    // MARK: - Queue & Unlock Management

    @discardableResult
    func enqueueFromClipboard(pasteboard: NSPasteboard = .general) -> Int {
        guard !isBusy else { return 0 }
        let urls = (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        let pdfs = urls.filter { PDFPreflightInspector.isLikelyPDFFile($0) }
        guard !pdfs.isEmpty else {
            errorBanner = "当前系统剪贴板中没有已复制的 PDF 文件（可在 Finder 选中 PDF 按 ⌘C 后粘贴）。"
            return 0
        }
        return enqueue(urls: pdfs)
    }

    @discardableResult
    func enqueue(urls: [URL]) -> Int {
        guard !isBusy else { return 0 }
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
                where PDFPreflightInspector.isLikelyPDFFile(child) {
                    candidates.append(child.standardizedFileURL)
                }
            } else {
                candidates.append(std)
            }
        }

        var existingPaths = Set(items.map(\.sourceURL.path))
        var addedCount = 0
        var firstAddedID: UUID?
        var skippedErrors: [String] = []

        for url in candidates {
            guard existingPaths.insert(url.path).inserted else { continue }
            do {
                let report = try PDFPreflightInspector.inspect(url: url)
                let entry = PDFBatchItem(sourceURL: url, preflight: report)
                items.append(entry)
                if firstAddedID == nil { firstAddedID = entry.id }
                addedCount += 1
            } catch {
                skippedErrors.append("\(url.lastPathComponent)：\(error.localizedDescription)")
            }
        }

        if selectedItemID == nil, let nextID = firstAddedID ?? items.first?.id {
            selectedItemID = nextID
        }

        if !skippedErrors.isEmpty && addedCount == 0 {
            errorBanner = skippedErrors[0]
        } else if addedCount > 0 {
            errorBanner = nil
            statusSummary = "已加入 \(addedCount) 份 PDF（输出独立副本，原件零修改）"
        }
        return addedCount
    }

    @discardableResult
    func unlockItem(id: UUID, password: String) -> Bool {
        guard !isBusy, let idx = items.firstIndex(where: { $0.id == id }) else { return false }
        let trimmed = password.trimmingCharacters(in: .newlines)
        guard !trimmed.isEmpty else { return false }
        do {
            let report = try PDFPreflightInspector.inspect(url: items[idx].sourceURL, password: trimmed)
            guard !report.isLocked else {
                errorBanner = "「\(items[idx].fileName)」密码不正确。"
                return false
            }
            items[idx].password = trimmed
            items[idx].preflight = report
            if case .failed = items[idx].state {
                items[idx].state = .pending
            }
            errorBanner = nil
            statusSummary = "已解锁「\(items[idx].fileName)」（共 \(report.pageCount) 页）"
            return true
        } catch {
            errorBanner = error.localizedDescription
            return false
        }
    }

    func moveSelectedUpInMergeOrder() {
        guard !isBusy,
              let id = selectedItem?.id,
              let idx = items.firstIndex(where: { $0.id == id }),
              idx > 0 else { return }
        items.swapAt(idx, idx - 1)
    }

    func moveSelectedDownInMergeOrder() {
        guard !isBusy,
              let id = selectedItem?.id,
              let idx = items.firstIndex(where: { $0.id == id }),
              idx + 1 < items.count else { return }
        items.swapAt(idx, idx + 1)
    }

    func removeItem(id: UUID) {
        guard !isBusy else { return }
        items.removeAll { $0.id == id }
        if selectedItemID == id {
            selectedItemID = items.first?.id
        }
    }

    func clearAll() {
        guard !isBusy else { return }
        items.removeAll()
        selectedItemID = nil
        previewPageIndex = 0
        resetWorkshopPageEdits()
        lastWorkshopOutputURLs.removeAll()
        errorBanner = nil
        statusSummary = nil
    }

    // MARK: - Workshop Per-Page Edits

    func rotatePage(_ zeroBasedPage: Int, clockwise: Bool) {
        guard !isBusy else { return }
        let current = extraRotations[zeroBasedPage] ?? 0
        let next = (((current + (clockwise ? 90 : -90)) % 360) + 360) % 360
        if next == 0 {
            extraRotations.removeValue(forKey: zeroBasedPage)
        } else {
            extraRotations[zeroBasedPage] = next
        }
    }

    func toggleDeletePage(_ zeroBasedPage: Int) {
        guard !isBusy else { return }
        if deletedPageIndices.contains(zeroBasedPage) {
            deletedPageIndices.remove(zeroBasedPage)
        } else {
            deletedPageIndices.insert(zeroBasedPage)
        }
    }

    func resetWorkshopPageEdits() {
        guard !isBusy else { return }
        rangeExpression = ""
        extraRotations.removeAll()
        deletedPageIndices.removeAll()
    }

    // MARK: - Bounded-Concurrency Compression Batch

    func startCompressionBatch() {
        guard !isBusy, !items.isEmpty else { return }
        errorBanner = nil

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
                if !hasPending { items[idx].state = .pending }
            case .processing:
                items[idx].state = .pending
            }
        }

        let workList = items.filter {
            if case .pending = $0.state { return true }
            return false
        }
        guard !workList.isEmpty else { return }

        isBusy = true
        completedCount = 0
        batchTotalCount = workList.count
        statusSummary = "正在压缩 \(workList.count) 份 PDF…"

        let snapshotOptions = options
        activeTask = Task { [weak self] in
            guard let self else { return }
            await self.executeCompressionBatch(workList: workList, options: snapshotOptions)
        }
    }

    func runCompressionBatchNowForTesting() async {
        startCompressionBatch()
        await activeTask?.value
    }

    func cancelActiveTask() {
        guard isBusy else { return }
        activeTask?.cancel()
    }

    private func executeCompressionBatch(workList: [PDFBatchItem], options: PDFCompressionOptions) async {
        var successCount = 0
        var failureCount = 0
        var increasedCount = 0
        var totalSavedBytes: Int64 = 0

        func markProcessing(_ id: UUID) {
            if let idx = items.firstIndex(where: { $0.id == id }) {
                items[idx].state = .processing
            }
        }

        await withTaskGroup(of: (UUID, Result<PDFCompressResult, Error>).self) { group in
            var iterator = workList.makeIterator()
            var inFlight = 0

            while inFlight < Self.maxConcurrency, let next = iterator.next() {
                if Task.isCancelled { break }
                inFlight += 1
                let id = next.id
                let url = next.sourceURL
                let pw = next.password
                markProcessing(id)
                group.addTask(priority: .userInitiated) {
                    if Task.isCancelled { return (id, .failure(PDFToolError.cancelled)) }
                    do {
                        let res = try PDFCompressionEngine.compressToCopy(url: url, password: pw, options: options)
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
                    case .success(let res):
                        items[idx].state = .succeeded(res)
                        successCount += 1
                        if res.sizeIncreasedWarning { increasedCount += 1 }
                        totalSavedBytes += max(0, res.savingsBytes)
                    case .failure(let err):
                        if Task.isCancelled || (err as? PDFToolError) == .cancelled {
                            items[idx].state = .cancelled
                        } else {
                            items[idx].state = .failed(err.localizedDescription)
                            failureCount += 1
                            if errorBanner == nil {
                                errorBanner = err.localizedDescription
                            }
                        }
                    }
                }
                completedCount += 1

                if !Task.isCancelled, let next = iterator.next() {
                    inFlight += 1
                    let nextID = next.id
                    let nextURL = next.sourceURL
                    let nextPW = next.password
                    markProcessing(nextID)
                    group.addTask(priority: .userInitiated) {
                        if Task.isCancelled { return (nextID, .failure(PDFToolError.cancelled)) }
                        do {
                            let res = try PDFCompressionEngine.compressToCopy(url: nextURL, password: nextPW, options: options)
                            return (nextID, .success(res))
                        } catch {
                            return (nextID, .failure(error))
                        }
                    }
                }
            }
        }

        if Task.isCancelled {
            for idx in items.indices {
                if case .processing = items[idx].state { items[idx].state = .cancelled }
                else if case .pending = items[idx].state { items[idx].state = .cancelled }
            }
            statusSummary = "已取消处理（已完成 \(successCount) 份副本保留）"
        } else {
            var parts = ["处理完成：成功 \(successCount) 份"]
            if failureCount > 0 { parts.append("失败 \(failureCount) 份") }
            if totalSavedBytes > 0 {
                let savedStr = ByteCountFormatter.string(fromByteCount: totalSavedBytes, countStyle: .file)
                parts.append("净省 \(savedStr)")
            }
            if increasedCount > 0 {
                parts.append("\(increasedCount) 份主要为矢量文字（体积未缩减，原件不变）")
            }
            statusSummary = parts.joined(separator: " · ")
        }

        isBusy = false
        activeTask = nil
    }

    // MARK: - Workshop Actions

    private func runCancellableWorkshopWork(_ operation: @Sendable @escaping () throws -> PDFWorkshopResult) async {
        let worker = Task.detached(priority: .userInitiated) {
            try operation()
        }
        let wrapper = Task { [weak self] in
            do {
                let res = try await worker.value
                await MainActor.run {
                    self?.lastWorkshopOutputURLs = res.outputURLs
                    self?.statusSummary = res.summary
                }
            } catch PDFToolError.cancelled {
                await MainActor.run {
                    self?.statusSummary = "已取消处理"
                }
            } catch is CancellationError {
                await MainActor.run {
                    self?.statusSummary = "已取消处理"
                }
            } catch {
                await MainActor.run {
                    self?.errorBanner = error.localizedDescription
                }
            }
        }
        activeTask = Task {
            await withTaskCancellationHandler {
                await wrapper.value
            } onCancel: {
                worker.cancel()
                wrapper.cancel()
            }
        }
        await activeTask?.value
        activeTask = nil
        isBusy = false
    }

    func performMergeQueue() async {
        guard !isBusy else { return }
        guard items.count >= 2 else {
            errorBanner = PDFToolError.insufficientFilesForMerge.localizedDescription
            return
        }
        errorBanner = nil
        isBusy = true
        statusSummary = "正在合并 \(items.count) 份 PDF…"
        let inputs = items.map { ($0.sourceURL, $0.password) }
        let dest = options.destination
        await runCancellableWorkshopWork {
            try PDFPageWorkshop.mergeToCopy(inputs: inputs, destination: dest)
        }
    }

    func performExtractOrSaveEditedPages() async {
        guard !isBusy, let target = selectedItem else { return }
        errorBanner = nil
        isBusy = true
        statusSummary = "正在输出提取/编辑副本…"
        let url = target.sourceURL
        let pw = target.password
        let range = rangeExpression
        let rots = extraRotations
        let dels = deletedPageIndices
        let preserveEnc = options.preserveEncryptionOnOutput
        let dest = options.destination
        await runCancellableWorkshopWork {
            try PDFPageWorkshop.extractOrEditPagesToCopy(
                url: url,
                password: pw,
                rangeExpression: range,
                extraRotations: rots,
                deletedZeroBasedPages: dels,
                preserveEncryption: preserveEnc,
                destination: dest
            )
        }
    }

    func performExportPagesAsImages() async {
        guard !isBusy, let target = selectedItem else { return }
        errorBanner = nil
        isBusy = true
        statusSummary = "正在渲染导出页面图片…"
        let url = target.sourceURL
        let pw = target.password
        let range = rangeExpression
        let rots = extraRotations
        let dels = deletedPageIndices
        let fmt = exportImageFormat
        let dpi = exportImageDPI
        let dest = options.destination
        await runCancellableWorkshopWork {
            try PDFPageWorkshop.exportPagesAsImages(
                url: url,
                password: pw,
                rangeExpression: range,
                extraRotations: rots,
                deletedZeroBasedPages: dels,
                format: fmt,
                dpi: dpi,
                destination: dest
            )
        }
    }

    // MARK: - System Panels & Finder

    func openFilePicker() {
        let panel = NSOpenPanel()
        panel.title = "选择要处理的 PDF 文档或文件夹"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.pdf, .folder]
        guard panel.runModal() == .OK else { return }
        _ = enqueue(urls: panel.urls)
    }

    func chooseOutputDirectory() {
        let panel = NSOpenPanel()
        panel.title = "选择 PDF 输出副本保存目录"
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

    func revealItemInFinder(_ item: PDFBatchItem) {
        if case .succeeded(let res) = item.state {
            NSWorkspace.shared.activateFileViewerSelecting([res.outputURL])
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
