import AppKit
import CoreGraphics
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

private enum PreviewComparisonMode: String, CaseIterable, Identifiable {
    case split
    case output
    case original

    var id: Self { self }

    var title: String {
        switch self {
        case .split: return "分屏对比"
        case .output: return "输出效果"
        case .original: return "原图"
        }
    }
}

@MainActor
private enum ImageQueueThumbnailCache {
    private static let cache: NSCache<NSURL, NSImage> = {
        let c = NSCache<NSURL, NSImage>()
        c.countLimit = 240
        return c
    }()

    static func cached(for url: URL) -> NSImage? {
        cache.object(forKey: url as NSURL)
    }

    static func load(for url: URL, maxPixelSize: Int = 88) async -> NSImage? {
        if let hit = cached(for: url) {
            return hit
        }
        let cgImage: CGImage? = await Task.detached(priority: .utility) {
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
            ]
            return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
        }.value
        guard let cgImage else { return nil }
        let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        cache.setObject(image, forKey: url as NSURL)
        return image
    }
}

struct ImageToolsView: View {
    @ObservedObject var controller: ImageToolsController
    @State private var previewMode: PreviewComparisonMode = .split
    @State private var splitRatio: CGFloat = 0.5
    @State private var isDropTargeted = false
    @State private var loadedOriginalURL: URL?
    @State private var loadedOriginalImage: NSImage?

    @Environment(\.colorScheme) private var scheme

    private var accent: Color { WorkbenchColors.accent(for: scheme) }
    private var controlTint: Color { WorkbenchColors.controlTint(for: scheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            heroSection
            workspaceGrid
            optionsCard
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleFileDrop(providers)
        }
        .task(id: controller.selectedItem?.sourceURL) {
            await loadSelectedOriginalPreview()
        }
    }

    // MARK: - Hero

    private var heroSection: some View {
        SettingsHero(
            symbol: "photo.on.rectangle.angled",
            tint: accent,
            title: "图片压缩与格式转换",
            caption: "纯本机 ImageIO 离线编解码，默认剥离 GPS 拍摄定位并输出独立副本（原图字节 100% 不变），实时对比输出体积与画质。"
        ) {
            Button("添加图片或文件夹…") {
                controller.openFilePicker()
            }
            .workbenchSecondaryButton()
            .disabled(controller.isRunningBatch)

            if controller.isRunningBatch {
                Button("取消处理", role: .destructive) {
                    controller.cancelBatch()
                }
                .workbenchGlassButton(prominent: true)
                .tint(.red)
            } else {
                Button("开始批量输出副本") {
                    controller.startBatch()
                }
                .workbenchGlassButton(prominent: true)
                .tint(controlTint)
                .disabled(controller.items.isEmpty)
            }

            if !controller.completedOutputURLs.isEmpty {
                Button("在 Finder 中显示成品") {
                    controller.revealOutputsInFinder()
                }
                .workbenchSecondaryButton()
            }

            if !controller.items.isEmpty && !controller.isRunningBatch {
                Button("清空队列") {
                    controller.clearAll()
                }
                .workbenchSecondaryButton()
            }
        } footer: {
            heroFooter
        }
    }

    @ViewBuilder
    private var heroFooter: some View {
        if controller.isRunningBatch {
            let total = max(1, controller.batchTotalCount)
            let progress = min(1.0, Double(controller.completedCount) / Double(total))
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在批量编码 \(controller.completedCount) / \(total)")
                        .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                    Spacer()
                    if let summary = controller.statusSummary, !summary.isEmpty {
                        Text(summary)
                            .font(.caption)
                            .workbenchSecondaryText()
                            .lineLimit(1)
                    }
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(scheme == .dark ? 0.10 : 0.07))
                        Capsule()
                            .fill(accent)
                            .frame(width: max(6, geo.size.width * progress))
                    }
                }
                .frame(height: 4)
            }
        } else {
            HStack(spacing: 10) {
                Circle()
                    .fill(controller.items.isEmpty ? Color.secondary.opacity(0.6) : WorkbenchColors.success(for: scheme))
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                Text(controller.items.isEmpty ? "就绪 · 支持拖入单张、多张或整个图片文件夹" : "队列共 \(controller.items.count) 张图片")
                    .font(.system(size: 12.5, weight: .medium))
                    .workbenchSecondaryText()
                Spacer()
                if let summary = controller.statusSummary, !summary.isEmpty {
                    Text(summary)
                        .font(.caption)
                        .workbenchTertiaryText()
                        .lineLimit(1)
                }
            }
        }
    }

    // MARK: - Workspace Grid (Dropzone vs Queue + Split Comparator)

    @ViewBuilder
    private var workspaceGrid: some View {
        if controller.items.isEmpty {
            emptyDropzoneCard
        } else {
            HStack(alignment: .top, spacing: 14) {
                queueListCard
                    .frame(minWidth: 332, maxWidth: 376)
                previewComparisonCard
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var emptyDropzoneCard: some View {
        let dashShape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return SettingsCard {
            VStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(accent.opacity(scheme == .dark ? 0.16 : 0.10))
                        .frame(width: 52, height: 52)
                    Image(systemName: isDropTargeted ? "arrow.down.doc.fill" : "photo.badge.plus")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(accent)
                }

                VStack(spacing: 4) {
                    Text(isDropTargeted ? "松开以加入待处理图片队列" : "拖入图片或文件夹开始处理")
                        .font(.system(size: 15, weight: .semibold))
                    Text("也可在 Finder 右键选中图片点击「压缩与转换图片…」，或通过快捷工具（⇧⌘K）直达。")
                        .font(.system(size: 12.5))
                        .workbenchSecondaryText()
                        .multilineTextAlignment(.center)
                }

                HStack(spacing: 6) {
                    ForEach(controller.availableFormats.filter { $0 != .keepOriginal }) { fmt in
                        Text(fmt.shortLabel)
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            .workbenchTertiaryText()
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.primary.opacity(0.05), in: Capsule())
                    }
                }

                Button("选择图片或文件夹…") {
                    controller.openFilePicker()
                }
                .workbenchGlassButton(prominent: true)
                .tint(controlTint)
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 26)
            .padding(.horizontal, 20)
            .background(
                dashShape.fill(isDropTargeted ? accent.opacity(scheme == .dark ? 0.10 : 0.06) : Color.primary.opacity(0.015))
            )
            .overlay {
                dashShape.strokeBorder(
                    isDropTargeted ? accent : Color.primary.opacity(scheme == .dark ? 0.16 : 0.12),
                    style: StrokeStyle(lineWidth: isDropTargeted ? 1.75 : 1, dash: [6, 5])
                )
            }
            .padding(12)
        }
    }

    private var queueListCard: some View {
        SettingsCard(
            title: "待处理队列（\(controller.items.count)）",
            caption: "点选任意图片即可在右侧拖动拉帘对比画质与体积。"
        ) {
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(controller.items) { item in
                        ImageQueueRow(
                            item: item,
                            isSelected: controller.selectedItem?.id == item.id,
                            accent: accent,
                            onSelect: { controller.selectedItemID = item.id },
                            onReveal: { controller.revealItemInFinder(item) },
                            onTranslate: controller.onTranslateImage.map { handler in { handler(item.sourceURL) } },
                            onRemove: { controller.removeItem(id: item.id) },
                            isBusy: controller.isRunningBatch
                        )
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
            .frame(height: 292)
        }
    }

    private var previewComparisonCard: some View {
        SettingsCard(
            title: "画质与预计体积对比",
            caption: controller.selectedItem?.fileName ?? "未选择图片"
        ) {
            VStack(alignment: .leading, spacing: 10) {
                if let item = controller.selectedItem {
                    HStack(spacing: 8) {
                        HStack(spacing: 4) {
                            ForEach(PreviewComparisonMode.allCases) { mode in
                                pillChoice(
                                    label: mode.title,
                                    selected: previewMode == mode
                                ) {
                                    previewMode = mode
                                }
                            }
                        }

                        Spacer(minLength: 6)

                        if controller.isEstimating {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("编码预估中…")
                                    .font(.caption)
                                    .workbenchSecondaryText()
                            }
                        } else if let est = controller.currentEstimate {
                            estimateBadge(est)
                        }
                    }

                    splitComparisonStage(for: item)
                        .frame(height: 214)
                        .frame(maxWidth: .infinity)
                        .contextMenu {
                            if let onTranslate = controller.onTranslateImage {
                                Button {
                                    onTranslate(item.sourceURL)
                                } label: {
                                    Label("翻译图片…", systemImage: "character.bubble")
                                }
                                Divider()
                            }
                            Button {
                                controller.revealItemInFinder(item)
                            } label: {
                                Label("在 Finder 中显示", systemImage: "folder")
                            }
                        }

                    if let err = controller.estimateError {
                        SettingsNotice(text: err, tone: WorkbenchColors.attention(for: scheme), symbol: "exclamationmark.triangle.fill")
                    } else if let est = controller.currentEstimate {
                        let dimText = (est.sourceWidth == est.outputWidth && est.sourceHeight == est.outputHeight)
                            ? String(format: "%d×%d px", est.outputWidth, est.outputHeight)
                            : String(format: "%d×%d → %d×%d", est.sourceWidth, est.sourceHeight, est.outputWidth, est.outputHeight)
                        HStack(spacing: 12) {
                            Label(dimText, systemImage: "aspectratio")
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                            if est.hadGPSStripped {
                                Label("已剥离定位", systemImage: "location.slash.fill")
                                    .foregroundStyle(WorkbenchColors.success(for: scheme))
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                            if est.hadAlphaFlattened {
                                Label("透明合成底色", systemImage: "square.stack.3d.up")
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                            Spacer(minLength: 4)
                            if previewMode == .split {
                                Text("左右拖动分割线")
                                    .lineLimit(1)
                                    .workbenchTertiaryText()
                            }
                        }
                        .font(.system(size: 11.5).monospacedDigit())
                        .workbenchSecondaryText()

                        if est.sizeIncreased {
                            SettingsNotice(
                                text: "当前参数预计输出体积不会减小（原图已高度压缩或转为了无损格式）；调低质量或限制最长边可进一步缩减体积。",
                                tone: WorkbenchColors.attention(for: scheme),
                                symbol: "arrow.up.right.circle"
                            )
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 10)
        }
    }

    @ViewBuilder
    private func estimateBadge(_ est: ImageEstimateResult) -> some View {
        let srcText = ByteCountFormatter.string(fromByteCount: Int64(est.sourceBytes), countStyle: .file)
        let outText = ByteCountFormatter.string(fromByteCount: Int64(est.estimatedBytes), countStyle: .file)
        let pct = est.savingsPercentage
        let deltaText = pct >= 0
            ? String(format: "省 %.1f%%", pct)
            : String(format: "+%.1f%%", abs(pct))
        let tone = est.sizeIncreased ? WorkbenchColors.attention(for: scheme) : WorkbenchColors.success(for: scheme)

        HStack(spacing: 6) {
            Text("\(srcText) → \(outText)")
                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                .workbenchSecondaryText()
            Text(deltaText)
                .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(tone)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(tone.opacity(scheme == .dark ? 0.18 : 0.12), in: Capsule())
        }
    }

    @ViewBuilder
    private func splitComparisonStage(for item: ImageBatchItem) -> some View {
        let stageShape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let originalImage: NSImage? = (loadedOriginalURL == item.sourceURL ? loadedOriginalImage : nil)
            ?? NSImage(contentsOf: item.sourceURL)
        let outputImage: NSImage? = {
            if let data = controller.currentEstimate?.previewData, let decoded = NSImage(data: data) {
                return decoded
            }
            return originalImage
        }()

        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let height = max(1, geo.size.height)
            let clampedRatio = min(max(splitRatio, 0.06), 0.94)
            let splitX = width * clampedRatio

            ZStack {
                stageShape
                    .fill(scheme == .dark ? Color.black.opacity(0.30) : Color.black.opacity(0.055))

                if let originalImage, let outputImage {
                    switch previewMode {
                    case .output:
                        stageImage(outputImage, width: width, height: height)
                        stageCornerBadge("输出预览", alignment: .topTrailing)

                    case .original:
                        stageImage(originalImage, width: width, height: height)
                        stageCornerBadge("原图", alignment: .topLeading)

                    case .split:
                        stageImage(outputImage, width: width, height: height)

                        stageImage(originalImage, width: width, height: height)
                            .mask(alignment: .leading) {
                                Rectangle()
                                    .frame(width: splitX, height: height)
                            }

                        stageCornerBadge("原图", alignment: .topLeading)
                        stageCornerBadge("输出预览", alignment: .topTrailing)

                        // Optical Curtain Divider & Handle
                        ZStack {
                            Rectangle()
                                .fill(Color.white.opacity(0.92))
                                .frame(width: 1.5, height: height)
                                .shadow(color: .black.opacity(0.35), radius: 2, x: 0, y: 0)

                            Circle()
                                .fill(Color(nsColor: .windowBackgroundColor).opacity(0.92))
                                .frame(width: 26, height: 26)
                                .overlay {
                                    Circle().strokeBorder(.white.opacity(0.75), lineWidth: 1)
                                }
                                .overlay {
                                    Image(systemName: "arrow.left.and.right")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(accent)
                                }
                                .shadow(color: .black.opacity(0.24), radius: 4, y: 1.5)
                        }
                        .position(x: splitX, y: height / 2)
                    }
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 18))
                            .workbenchTertiaryText()
                        Text("无法解码此文件的图像预览")
                            .font(.caption)
                            .workbenchSecondaryText()
                    }
                }
            }
            .clipShape(stageShape)
            .overlay {
                stageShape
                    .strokeBorder(.primary.opacity(scheme == .dark ? 0.14 : 0.10), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .contentShape(stageShape)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard previewMode == .split else { return }
                        let next = value.location.x / width
                        splitRatio = min(max(next, 0.06), 0.94)
                    }
            )
        }
    }

    private func stageImage(_ image: NSImage, width: CGFloat, height: CGFloat) -> some View {
        Image(nsImage: image)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .padding(10)
            .frame(width: width, height: height)
    }

    private func stageCornerBadge(_ title: String, alignment: Alignment) -> some View {
        Text(title)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(.white.opacity(0.92))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(.black.opacity(0.48), in: Capsule())
            .padding(9)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
            .allowsHitTesting(false)
    }

    private func loadSelectedOriginalPreview() async {
        guard let url = controller.selectedItem?.sourceURL else {
            loadedOriginalURL = nil
            loadedOriginalImage = nil
            return
        }
        if loadedOriginalURL == url, loadedOriginalImage != nil { return }
        let cg: CGImage? = await Task.detached(priority: .userInitiated) {
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1200
            ]
            return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
        }.value
        guard !Task.isCancelled, controller.selectedItem?.sourceURL == url else { return }
        if let cg {
            loadedOriginalImage = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            loadedOriginalURL = url
        } else {
            loadedOriginalImage = nil
            loadedOriginalURL = url
        }
    }

    // MARK: - Parameter Console

    private var optionsCard: some View {
        SettingsCard(
            title: "编码格式与输出参数",
            caption: "格式矩阵按当前 macOS ImageIO 实际可用编码器动态生成。"
        ) {
            SettingsRow(title: "目标格式", symbol: "doc.badge.gearshape") {
                HStack(spacing: 5) {
                    ForEach(controller.availableFormats) { fmt in
                        pillChoice(
                            label: fmt == .keepOriginal ? "保持原格式" : fmt.shortLabel,
                            selected: controller.options.outputFormat == fmt
                        ) {
                            controller.options.outputFormat = fmt
                        }
                    }
                }
            }
            SettingsDivider()
            SettingsRow(
                title: "压缩质量 · \(Int((controller.options.clampedQuality * 100).rounded()))%",
                caption: controller.supportsQualitySliderForCurrentSelection
                    ? "适用于 JPEG / HEIC / WebP 等有损编码，均衡档（82%）兼顾肉眼无损与高压缩率。"
                    : "当前目标为无损格式（如 PNG / TIFF），不适用有损质量系数。",
                symbol: "slider.horizontal.3"
            ) {
                HStack(spacing: 10) {
                    HStack(spacing: 4) {
                        qualityPresetPill(label: "精简 65%", target: 0.65)
                        qualityPresetPill(label: "均衡 82%", target: 0.82)
                        qualityPresetPill(label: "高画质 92%", target: 0.92)
                    }
                    Slider(value: $controller.options.quality, in: 0.15...1.00, step: 0.01)
                        .frame(width: 136)
                }
                .disabled(!controller.supportsQualitySliderForCurrentSelection)
                .opacity(controller.supportsQualitySliderForCurrentSelection ? 1.0 : 0.45)
            }
            SettingsDivider()
            SettingsRow(
                title: "限制最长边像素",
                caption: "仅按比例缩小超大图，绝不放大原图。",
                symbol: "arrow.down.right.and.arrow.up.left"
            ) {
                let currentEdge = controller.options.maxLongEdge ?? 0
                HStack(spacing: 5) {
                    ForEach(
                        [(0, "原尺寸"), (3840, "4K"), (2560, "2K"), (1920, "1080p"), (1280, "1280px")],
                        id: \.0
                    ) { edge, label in
                        pillChoice(label: label, selected: currentEdge == edge) {
                            controller.options.maxLongEdge = (edge == 0 ? nil : edge)
                        }
                    }
                }
            }
            SettingsDivider()
            SettingsRow(
                title: "透明合成底色与输出位置",
                caption: destinationCaption,
                symbol: "folder"
            ) {
                HStack(spacing: 8) {
                    HStack(spacing: 4) {
                        pillChoice(label: "白底", selected: controller.options.matteColor == .white) {
                            controller.options.matteColor = .white
                        }
                        pillChoice(label: "黑底", selected: controller.options.matteColor == .black) {
                            controller.options.matteColor = .black
                        }
                    }

                    Divider().frame(height: 16)

                    if case .customDirectory = controller.options.destination {
                        Button("恢复同目录") {
                            controller.options.destination = .sameDirectoryCopy
                        }
                        .controlSize(.small)
                        .workbenchSecondaryButton()
                    }
                    Button("指定文件夹…") {
                        controller.chooseOutputDirectory()
                    }
                    .controlSize(.small)
                    .workbenchSecondaryButton()
                }
            }
            SettingsDivider()
            SettingsRow(
                title: "拍摄隐私与动图保护",
                caption: "默认剥离 GPS 经纬度与 IPTC 城市国家标签；多帧 GIF / APNG 默认拒绝压成静态图。",
                symbol: "location.slash"
            ) {
                HStack(spacing: 14) {
                    Toggle("剥离定位", isOn: $controller.options.stripGPS)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .disabled(controller.options.stripAllMetadata)

                    Toggle("清空全部元数据", isOn: $controller.options.stripAllMetadata)
                        .toggleStyle(.switch)
                        .controlSize(.small)

                    Toggle("动图提首帧", isOn: $controller.options.allowAnimatedFirstFrameFallback)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                .font(.system(size: 12))
            }
        }
    }

    private func qualityPresetPill(label: String, target: Double) -> some View {
        let isMatch = abs(controller.options.clampedQuality - target) < 0.015
        return pillChoice(label: label, selected: isMatch) {
            controller.options.quality = target
        }
    }

    private func pillChoice(label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11.5, weight: selected ? .semibold : .medium, design: .rounded).monospacedDigit())
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(selected ? accent : .primary.opacity(0.78))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(selected ? accent.opacity(scheme == .dark ? 0.18 : 0.11) : Color.primary.opacity(0.045))
                )
                .overlay {
                    if selected {
                        Capsule().strokeBorder(accent.opacity(0.34), lineWidth: 1)
                    }
                }
        }
        .buttonStyle(WorkbenchPress())
    }

    private var destinationCaption: String {
        switch controller.options.destination {
        case .sameDirectoryCopy:
            return "透明图转 JPEG 时填充所选底色 · 输出至原图同目录独立副本（绝不覆盖原文件）"
        case .customDirectory(let path):
            let short = (path as NSString).abbreviatingWithTildeInPath
            return "统一输出至：\(short)"
        }
    }

    private func handleFileDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !providers.isEmpty else { return false }
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let resolvedURL: URL? = {
                    if let data = item as? Data {
                        return URL(dataRepresentation: data, relativeTo: nil)
                    }
                    if let url = item as? URL {
                        return url
                    }
                    return nil
                }()
                if let url = resolvedURL {
                    Task { @MainActor in
                        _ = controller.enqueue(urls: [url])
                    }
                }
            }
        }
        return true
    }
}

private struct ImageQueueRow: View {
    let item: ImageBatchItem
    let isSelected: Bool
    let accent: Color
    let onSelect: () -> Void
    let onReveal: () -> Void
    var onTranslate: (() -> Void)? = nil
    let onRemove: () -> Void
    let isBusy: Bool

    @State private var thumbnail: NSImage?
    @State private var hovered = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        HStack(spacing: 10) {
            thumbnailPlinth

            VStack(alignment: .leading, spacing: 2.5) {
                Text(item.fileName)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Text(subtitleText)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(subtitleColor)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            trailingStatusOrDelta

            Button(action: onReveal) {
                Image(systemName: "magnifyingglass.circle")
                    .font(.system(size: 13))
                    .workbenchSecondaryText()
            }
            .buttonStyle(.plain)
            .opacity(hovered || isSelected ? 1.0 : 0.65)
            .help("在 Finder 中定位")

            if !isBusy {
                Button(action: onRemove) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .workbenchTertiaryText()
                }
                .buttonStyle(.plain)
                .opacity(hovered || isSelected ? 1.0 : 0.55)
                .help("从队列移除")
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background {
            if isSelected {
                shape.fill(accent.opacity(scheme == .dark ? 0.18 : 0.11))
            } else if hovered {
                shape.fill(Color.primary.opacity(scheme == .dark ? 0.05 : 0.035))
            }
        }
        .overlay {
            if isSelected {
                shape.strokeBorder(accent.opacity(scheme == .dark ? 0.36 : 0.28), lineWidth: 1)
            }
        }
        .contentShape(shape)
        .onHover { hovered = $0 }
        .onTapGesture(perform: onSelect)
        .contextMenu {
            if let onTranslate {
                Button(action: onTranslate) {
                    Label("翻译图片…", systemImage: "character.bubble")
                }
                Divider()
            }
            Button(action: onReveal) {
                Label("在 Finder 中显示", systemImage: "folder")
            }
            if !isBusy {
                Divider()
                Button(role: .destructive, action: onRemove) {
                    Label("从队列移除", systemImage: "trash")
                }
            }
        }
        .task(id: item.sourceURL) {
            thumbnail = await ImageQueueThumbnailCache.load(for: item.sourceURL)
        }
    }

    @ViewBuilder
    private var thumbnailPlinth: some View {
        let thumbShape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        ZStack(alignment: .bottomTrailing) {
            if let thumbnail {
                Image(nsImage: thumbnail)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 36, height: 36)
                    .clipShape(thumbShape)
                    .overlay {
                        thumbShape.strokeBorder(.primary.opacity(0.14), lineWidth: 0.75)
                    }
            } else {
                ZStack {
                    thumbShape.fill(Color.primary.opacity(0.06))
                    Image(systemName: isFailed ? "exclamationmark.triangle" : "photo")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(isFailed ? .red : .secondary)
                }
                .frame(width: 36, height: 36)
            }

            statusOverlayDot
        }
    }

    private var isFailed: Bool {
        if case .failed = item.state { return true }
        return false
    }

    @ViewBuilder
    private var statusOverlayDot: some View {
        switch item.state {
        case .pending:
            EmptyView()
        case .processing:
            ProgressView()
                .controlSize(.mini)
                .padding(2)
                .background(.ultraThinMaterial, in: Circle())
        case .succeeded(let res):
            Image(systemName: res.sizeIncreasedWarning ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(res.sizeIncreasedWarning ? WorkbenchColors.attention(for: scheme) : WorkbenchColors.success(for: scheme))
                .background(Circle().fill(Color(nsColor: .windowBackgroundColor)).padding(1.5))
                .offset(x: 2, y: 2)
        case .failed:
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(.red)
                .background(Circle().fill(Color(nsColor: .windowBackgroundColor)).padding(1.5))
                .offset(x: 2, y: 2)
        case .cancelled:
            EmptyView()
        }
    }

    @ViewBuilder
    private var trailingStatusOrDelta: some View {
        if case .succeeded(let res) = item.state {
            let pct = res.savingsPercentage
            let label = pct >= 0 ? String(format: "-%.0f%%", pct) : String(format: "+%.0f%%", abs(pct))
            let tone = res.sizeIncreasedWarning ? WorkbenchColors.attention(for: scheme) : WorkbenchColors.success(for: scheme)
            Text(label)
                .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(tone)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(tone.opacity(scheme == .dark ? 0.16 : 0.11), in: Capsule())
        }
    }

    private var subtitleText: String {
        let src = ByteCountFormatter.string(fromByteCount: Int64(item.sourceBytes), countStyle: .file)
        let ext = item.sourceURL.pathExtension.uppercased()
        switch item.state {
        case .pending:
            return ext.isEmpty ? src : "\(ext) · \(src)"
        case .processing:
            return "正在编码…"
        case .succeeded(let res):
            let out = ByteCountFormatter.string(fromByteCount: Int64(res.outputBytes), countStyle: .file)
            return "\(src) → \(out)"
        case .failed(let reason):
            return reason
        case .cancelled:
            return "已取消"
        }
    }

    private var subtitleColor: Color {
        switch item.state {
        case .failed:
            return .red
        case .succeeded(let res) where res.sizeIncreasedWarning:
            return WorkbenchColors.attention(for: scheme)
        default:
            return WorkbenchColors.secondaryText(for: scheme)
        }
    }
}
