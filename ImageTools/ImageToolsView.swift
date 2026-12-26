import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ImageToolsView: View {
    @ObservedObject var controller: ImageToolsController
    @State private var showingOriginalInPreview = false
    @State private var isDropTargeted = false

    private let tint = FeatureTint.capture

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            heroSection
            SettingsNotice(
                text: "纯本机 ImageIO 离线处理，图片与元数据绝不上传网络；默认剥离 GPS 拍摄定位标签并输出独立副本，原图字节 100% 不变。",
                tone: tint,
                symbol: "photo.badge.checkmark"
            )
            workspaceGrid
            optionsCard
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleFileDrop(providers)
        }
    }

    private var heroSection: some View {
        SettingsHero(
            symbol: "photo.on.rectangle.angled",
            tint: tint,
            title: "图片压缩与格式转换",
            caption: "批量压缩体积或按当前 macOS 原生编解码能力转换格式，实时预估输出大小与画质变化。"
        ) {
            Button("添加图片或文件夹…") {
                controller.openFilePicker()
            }
            .disabled(controller.isRunningBatch)

            if controller.isRunningBatch {
                Button("取消处理", role: .destructive) {
                    controller.cancelBatch()
                }
                .buttonStyle(.borderedProminent)
            } else {
                Button("开始批量输出副本") {
                    controller.startBatch()
                }
                .buttonStyle(.borderedProminent)
                .tint(tint)
                .disabled(controller.items.isEmpty)
            }

            if !controller.completedOutputURLs.isEmpty {
                Button("在 Finder 中显示成品") {
                    controller.revealOutputsInFinder()
                }
            }

            if !controller.items.isEmpty && !controller.isRunningBatch {
                Button("清空队列") {
                    controller.clearAll()
                }
            }
        } footer: {
            HStack(spacing: 8) {
                if controller.isRunningBatch {
                    ProgressView()
                        .controlSize(.small)
                    Text("已完成 \(controller.completedCount) / \(max(1, controller.batchTotalCount))")
                        .font(.callout.monospacedDigit())
                } else {
                    Text("队列共 \(controller.items.count) 张图片")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let summary = controller.statusSummary, !summary.isEmpty {
                    Text(summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    @ViewBuilder
    private var workspaceGrid: some View {
        if controller.items.isEmpty {
            SettingsCard {
                QuintBarEmptyStateView(
                    isDropTargeted ? "松开以加入图片队列" : "拖入图片或文件夹开始处理",
                    systemImage: "photo.badge.plus",
                    description: "也可在 Finder 中右键选中图片点击「压缩与转换图片…」，或通过快捷工具（⇧⌘K）进入。"
                ) {
                    Button("选择图片…") {
                        controller.openFilePicker()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(tint)
                }
                .frame(minHeight: 210)
            }
            .overlay {
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(tint, lineWidth: 2)
                }
            }
        } else {
            HStack(alignment: .top, spacing: 14) {
                queueListCard
                    .frame(minWidth: 340, maxWidth: 400)
                previewComparisonCard
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var queueListCard: some View {
        SettingsCard(title: "待处理图片队列（\(controller.items.count)）", caption: "点选任意图片可在右侧实时预览输出体积与画质。") {
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(controller.items) { item in
                        ImageQueueRow(
                            item: item,
                            isSelected: controller.selectedItem?.id == item.id,
                            onSelect: { controller.selectedItemID = item.id },
                            onReveal: { controller.revealItemInFinder(item) },
                            onRemove: { controller.removeItem(id: item.id) },
                            isBusy: controller.isRunningBatch
                        )
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
            .frame(minHeight: 260, maxHeight: 320)
        }
    }

    private var previewComparisonCard: some View {
        SettingsCard(
            title: "单张效果与预计体积预览",
            caption: controller.selectedItem?.fileName ?? "未选择图片"
        ) {
            VStack(alignment: .leading, spacing: 10) {
                if let item = controller.selectedItem {
                    HStack {
                        Picker("预览画面", selection: $showingOriginalInPreview) {
                            Text("输出预览").tag(false)
                            Text("原图对照").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 180)

                        Spacer()
                        if controller.isEstimating {
                            ProgressView().controlSize(.small)
                            Text("计算中…").font(.caption).foregroundStyle(.secondary)
                        } else if let est = controller.currentEstimate {
                            estimateBadge(est)
                        }
                    }

                    previewCanvas(for: item)
                        .frame(height: 200)
                        .frame(maxWidth: .infinity)
                        .background(Color.black.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                    if let err = controller.estimateError {
                        SettingsNotice(text: err, tone: .orange, symbol: "exclamationmark.triangle.fill")
                    } else if let est = controller.currentEstimate {
                        HStack(spacing: 10) {
                            Text("尺寸：\(est.sourceWidth)×\(est.sourceHeight) → \(est.outputWidth)×\(est.outputHeight)")
                            if est.hadGPSStripped {
                                Label("已剥离 GPS", systemImage: "location.slash.fill")
                                    .foregroundStyle(.green)
                            }
                            if est.hadAlphaFlattened {
                                Label("透明通道已合成底色", systemImage: "square.stack.3d.up")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)

                        if est.sizeIncreased {
                            SettingsNotice(
                                text: "当前参数预计输出体积不会变小（原图可能已高度压缩或转为了无损格式）；调低质量或限制最长边可进一步减小体积。",
                                tone: .orange,
                                symbol: "arrow.up.right.circle"
                            )
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    @ViewBuilder
    private func estimateBadge(_ est: ImageEstimateResult) -> some View {
        let srcText = ByteCountFormatter.string(fromByteCount: Int64(est.sourceBytes), countStyle: .file)
        let outText = ByteCountFormatter.string(fromByteCount: Int64(est.estimatedBytes), countStyle: .file)
        let pct = est.savingsPercentage
        let deltaText = pct >= 0
            ? String(format: "预计省 %.1f%%", pct)
            : String(format: "+%.1f%%", abs(pct))
        Text("\(srcText) → \(outText)（\(deltaText)）")
            .font(.caption.weight(.semibold).monospacedDigit())
            .foregroundStyle(est.sizeIncreased ? .orange : .green)
    }

    @ViewBuilder
    private func previewCanvas(for item: ImageBatchItem) -> some View {
        let imageToDisplay: NSImage? = {
            if showingOriginalInPreview {
                return NSImage(contentsOf: item.sourceURL)
            }
            if let data = controller.currentEstimate?.previewData, let img = NSImage(data: data) {
                return img
            }
            return NSImage(contentsOf: item.sourceURL)
        }()

        if let nsImage = imageToDisplay {
            Image(nsImage: nsImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .padding(8)
        } else {
            Text("无法渲染图像预览")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var optionsCard: some View {
        SettingsCard(
            title: "压缩与格式转换参数",
            caption: "格式列表根据当前 macOS ImageIO 实际支持的图像编码器动态生成。"
        ) {
            SettingsRow(title: "目标格式", symbol: "doc.badge.gearshape") {
                Picker("目标格式", selection: $controller.options.outputFormat) {
                    ForEach(controller.availableFormats) { fmt in
                        Text(fmt.title).tag(fmt)
                    }
                }
                .labelsHidden()
                .frame(width: 170)
            }
            SettingsDivider()
            SettingsRow(
                title: "压缩质量（\(Int((controller.options.clampedQuality * 100).rounded()))%）",
                caption: controller.supportsQualitySliderForCurrentSelection
                    ? "适用于 JPEG / HEIC / WebP 等有损编码格式，推荐 75%–85%。"
                    : "当前目标为无损格式（如 PNG / TIFF），质量滑杆不适用。",
                symbol: "slider.horizontal.3"
            ) {
                Slider(value: $controller.options.quality, in: 0.15...1.00, step: 0.05)
                    .frame(width: 200)
                    .disabled(!controller.supportsQualitySliderForCurrentSelection)
            }
            SettingsDivider()
            SettingsRow(title: "限制最长边像素", caption: "仅缩小大图，绝不放大小图。", symbol: "arrow.down.right.and.arrow.up.left") {
                Picker("限制最长边像素", selection: Binding<Int>(
                    get: { controller.options.maxLongEdge ?? 0 },
                    set: { controller.options.maxLongEdge = ($0 == 0 ? nil : $0) }
                )) {
                    Text("保持原始像素尺寸").tag(0)
                    Text("最长边 ≤ 3840 px (4K)").tag(3840)
                    Text("最长边 ≤ 2560 px (2K)").tag(2560)
                    Text("最长边 ≤ 1920 px (1080p)").tag(1920)
                    Text("最长边 ≤ 1280 px").tag(1280)
                }
                .labelsHidden()
                .frame(width: 190)
            }
            SettingsDivider()
            SettingsRow(
                title: "透明图片转不透明格式时的底色",
                caption: "当带透明通道的图片（如 PNG）转为 JPEG 时填充的背景颜色。",
                symbol: "paintbrush"
            ) {
                Picker("填充底色", selection: Binding<Bool>(
                    get: { controller.options.matteColor == .white },
                    set: { controller.options.matteColor = $0 ? .white : .black }
                )) {
                    Text("纯白背景").tag(true)
                    Text("纯黑背景").tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 170)
            }
            SettingsDivider()
            SettingsRow(
                title: "默认移除 GPS 拍摄位置信息",
                caption: "保护照片地理位置隐私，保留色彩配置与正常方向。",
                symbol: "location.slash"
            ) {
                Toggle("默认移除 GPS 拍摄位置信息", isOn: $controller.options.stripGPS)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(controller.options.stripAllMetadata)
            }
            SettingsDivider()
            SettingsRow(
                title: "移除全部拍摄元数据（EXIF / TIFF / IPTC）",
                caption: "仅保留像素与色彩空间，进一步减小小图体积。",
                symbol: "sparkles"
            ) {
                Toggle("移除全部拍摄元数据", isOn: $controller.options.stripAllMetadata)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            SettingsDivider()
            SettingsRow(
                title: "多帧动图（GIF / APNG）允许提取首帧输出",
                caption: "默认关闭以防误将动图压成静态图。",
                symbol: "square.stack"
            ) {
                Toggle("多帧动图允许提取首帧输出", isOn: $controller.options.allowAnimatedFirstFrameFallback)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            SettingsDivider()
            SettingsRow(
                title: "输出副本保存位置",
                caption: destinationCaption,
                symbol: "folder"
            ) {
                HStack(spacing: 8) {
                    if case .customDirectory = controller.options.destination {
                        Button("恢复原图同目录") {
                            controller.options.destination = .sameDirectoryCopy
                        }
                        .controlSize(.small)
                    }
                    Button("指定文件夹…") {
                        controller.chooseOutputDirectory()
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    private var destinationCaption: String {
        switch controller.options.destination {
        case .sameDirectoryCopy:
            return "与原图同目录生成不冲突的新文件（绝不覆盖原文件）"
        case .customDirectory(let path):
            return "统一输出到：\(path)"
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
    let onSelect: () -> Void
    let onReveal: () -> Void
    let onRemove: () -> Void
    let isBusy: Bool

    var body: some View {
        HStack(spacing: 8) {
            statusIcon
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.fileName)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .white : .primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(subtitleText)
                    .font(.system(size: 11))
                    .foregroundStyle(isSelected ? .white.opacity(0.85) : subtitleColor)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button(action: onReveal) {
                Image(systemName: "magnifyingglass.circle")
                    .foregroundStyle(isSelected ? .white : .secondary)
            }
            .buttonStyle(.plain)
            .help("在 Finder 中定位")

            if !isBusy {
                Button(action: onRemove) {
                    Image(systemName: "xmark.circle")
                        .foregroundStyle(isSelected ? .white.opacity(0.9) : .secondary)
                }
                .buttonStyle(.plain)
                .help("从队列移除")
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? FeatureTint.capture : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch item.state {
        case .pending:
            Image(systemName: "photo")
                .foregroundStyle(isSelected ? .white : .secondary)
        case .processing:
            ProgressView().controlSize(.mini)
        case .succeeded(let res):
            Image(systemName: res.sizeIncreasedWarning ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isSelected ? .white : (res.sizeIncreasedWarning ? .orange : .green))
        case .failed:
            Image(systemName: "xmark.octagon.fill")
                .foregroundStyle(isSelected ? .white : .red)
        case .cancelled:
            Image(systemName: "slash.circle")
                .foregroundStyle(isSelected ? .white : .secondary)
        }
    }

    private var subtitleText: String {
        let src = ByteCountFormatter.string(fromByteCount: Int64(item.sourceBytes), countStyle: .file)
        switch item.state {
        case .pending:
            return "原大小 \(src) · 待处理"
        case .processing:
            return "正在编码…"
        case .succeeded(let res):
            let out = ByteCountFormatter.string(fromByteCount: Int64(res.outputBytes), countStyle: .file)
            let pct = res.savingsPercentage
            let tag = pct >= 0 ? String(format: "省 %.1f%%", pct) : String(format: "+%.1f%%", abs(pct))
            return "\(src) → \(out)（\(tag)）"
        case .failed(let reason):
            return reason
        case .cancelled:
            return "已取消"
        }
    }

    private var subtitleColor: Color {
        switch item.state {
        case .failed: return .red
        case .succeeded(let res): return res.sizeIncreasedWarning ? .orange : .secondary
        default: return .secondary
        }
    }
}
