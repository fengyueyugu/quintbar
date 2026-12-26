import AppKit
import CoreGraphics
import Darwin
import SwiftUI
import UniformTypeIdentifiers

@MainActor
private enum PDFPageThumbnailCache {
    private static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 240
        return c
    }()

    static func load(url: URL, password: String?, pageIndex: Int, maxPixel: Int) async -> NSImage? {
        var st = stat()
        let stamp: String
        if stat(url.path, &st) == 0 {
            stamp = "\(st.st_size)-\(st.st_mtimespec.tv_sec)-\(st.st_mtimespec.tv_nsec)"
        } else {
            stamp = "0"
        }
        let pwTag = (password?.isEmpty == false) ? "pw1" : "pw0"
        let key = "\(url.path)#\(stamp)#\(pageIndex)#\(maxPixel)#\(pwTag)" as NSString
        if let hit = cache.object(forKey: key) {
            return hit
        }
        let cg: CGImage? = await Task.detached(priority: .utility) {
            PDFCompressionEngine.renderPagePreview(
                url: url,
                password: password,
                zeroBasedPageIndex: pageIndex,
                maxPixelDimension: maxPixel
            )
        }.value
        guard let cg else { return nil }
        let image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        cache.setObject(image, forKey: key)
        return image
    }
}

struct PDFToolsView: View {
    @ObservedObject var controller: PDFToolsController
    @State private var isDropTargeted = false
    @State private var splitRatio: CGFloat = 0.5
    @State private var showSplitCurtain = true
    @State private var passwordDraft = ""
    @State private var sourcePagePreview: NSImage?
    @State private var outputPagePreview: NSImage?

    @Environment(\.colorScheme) private var scheme

    private var accent: Color { WorkbenchColors.accent(for: scheme) }
    private var controlTint: Color { WorkbenchColors.controlTint(for: scheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            heroSection
            if let err = controller.errorBanner, !err.isEmpty {
                SettingsNotice(text: err, tone: WorkbenchColors.attention(for: scheme), symbol: "exclamationmark.triangle.fill")
            }
            workspaceArea
            if controller.mode == .compress {
                compressionOptionsCard
            } else {
                workshopControlsCard
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleFileDrop(providers)
        }
        .task(id: previewTaskToken) {
            await reloadComparisonPagePreviews()
        }
    }

    private var previewTaskToken: String {
        guard let item = controller.selectedItem else { return "none" }
        var outPath = ""
        if case .succeeded(let res) = item.state {
            outPath = res.outputURL.path
        }
        return "\(item.id)#\(controller.previewPageIndex)#\(item.preflight.isLocked)#\(outPath)"
    }

    // MARK: - Hero

    private var heroSection: some View {
        SettingsHero(
            symbol: "doc.richtext",
            tint: accent,
            title: "PDF 压缩与页面工坊",
            caption: "纯本机离线流式重编码嵌入大图、自动克隆回填目录书签并前置拦截数字签名风险；同步支持合并、按页提取与旋转，全部输出无冲突独立副本。"
        ) {
            HStack(spacing: 4) {
                ForEach(PDFToolMode.allCases) { m in
                    pillChoice(label: m.shortTitle, selected: controller.mode == m) {
                        controller.mode = m
                    }
                }
            }

            Divider().frame(height: 18)

            Button("添加 PDF…") {
                controller.openFilePicker()
            }
            .workbenchSecondaryButton()
            .disabled(controller.isBusy)

            Button("粘贴 PDF") {
                _ = controller.enqueueFromClipboard()
            }
            .workbenchSecondaryButton()
            .disabled(controller.isBusy)

            if controller.isBusy {
                Button("取消处理", role: .destructive) {
                    controller.cancelActiveTask()
                }
                .workbenchGlassButton(prominent: true)
                .tint(.red)
            } else if controller.mode == .compress {
                Button("开始批量输出压缩副本") {
                    controller.startCompressionBatch()
                }
                .workbenchGlassButton(prominent: true)
                .tint(controlTint)
                .disabled(controller.items.isEmpty)
            } else {
                Button("合并队列 PDF") {
                    Task { await controller.performMergeQueue() }
                }
                .workbenchGlassButton(prominent: true)
                .tint(controlTint)
                .disabled(controller.items.count < 2)
            }

            if !controller.completedOutputURLs.isEmpty {
                Button("在 Finder 中显示成品") {
                    controller.revealOutputsInFinder()
                }
                .workbenchSecondaryButton()
            }

            if !controller.items.isEmpty && !controller.isBusy {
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
        if controller.isBusy && controller.batchTotalCount > 0 {
            let total = max(1, controller.batchTotalCount)
            let progress = min(1.0, Double(controller.completedCount) / Double(total))
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在离线处理 \(controller.completedCount) / \(total)…")
                        .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                    Spacer()
                    if let summary = controller.statusSummary {
                        Text(summary).font(.caption).workbenchSecondaryText().lineLimit(1)
                    }
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(scheme == .dark ? 0.10 : 0.07))
                        Capsule().fill(accent).frame(width: max(6, geo.size.width * progress))
                    }
                }
                .frame(height: 4)
            }
        } else {
            HStack(spacing: 9) {
                Circle()
                    .fill(controller.items.isEmpty ? Color.secondary.opacity(0.6) : WorkbenchColors.success(for: scheme))
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                Text(controller.items.isEmpty
                     ? "就绪 · 支持拖入单份或多份 PDF，也可从 Finder 右键与快捷工具（⇧⌘K）直达"
                     : "队列共 \(controller.items.count) 份 PDF")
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

    // MARK: - Main Workspace

    @ViewBuilder
    private var workspaceArea: some View {
        if controller.items.isEmpty {
            emptyDropzoneCard
        } else {
            HStack(alignment: .top, spacing: 14) {
                queueListCard
                    .frame(minWidth: 264, idealWidth: 286, maxWidth: 306)
                if controller.mode == .compress {
                    compressionInspectorCard
                        .frame(maxWidth: .infinity)
                } else {
                    workshopPageGridCard
                        .frame(maxWidth: .infinity)
                }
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
                    Image(systemName: isDropTargeted ? "arrow.down.doc.fill" : "doc.badge.plus")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(accent)
                }
                VStack(spacing: 4) {
                    Text(isDropTargeted ? "松开以加入 PDF 处理队列" : "拖入 PDF 文档开始离线压缩或页面编排")
                        .font(.system(size: 15, weight: .semibold))
                    Text("自动预检数字签名、交互表单与加密锁；保留超链接与目录书签，原 PDF 字节 100% 不变。")
                        .font(.system(size: 12.5))
                        .workbenchSecondaryText()
                        .multilineTextAlignment(.center)
                }
                HStack(spacing: 6) {
                    ForEach(["高清 220DPI", "均衡 144DPI", "极限 96DPI", "合并 / 拆分 / 旋转"], id: \.self) { tag in
                        Text(tag)
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            .workbenchTertiaryText()
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.primary.opacity(0.05), in: Capsule())
                    }
                }
                Button("选择 PDF 文件…") {
                    controller.openFilePicker()
                }
                .workbenchGlassButton(prominent: true)
                .tint(controlTint)
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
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
            title: "PDF 队列（\(controller.items.count)）",
            caption: controller.mode == .workshop
                ? "点选文档可编辑页面；多份文档按此顺序合并。"
                : "点选文档可在右侧查看预检状态与压缩前后单页清晰度。"
        ) {
            VStack(spacing: 0) {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(controller.items) { item in
                            PDFQueueRow(
                                item: item,
                                isSelected: controller.selectedItem?.id == item.id,
                                accent: accent,
                                onSelect: { controller.selectedItemID = item.id },
                                onReveal: { controller.revealItemInFinder(item) },
                                onRemove: { controller.removeItem(id: item.id) },
                                isBusy: controller.isBusy
                            )
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                }
                .frame(height: controller.mode == .workshop && controller.items.count >= 2 ? 256 : 290)

                if controller.mode == .workshop && controller.items.count >= 2 {
                    Divider().opacity(0.6)
                    HStack(spacing: 8) {
                        Text("合并排序")
                            .font(.system(size: 11.5))
                            .workbenchTertiaryText()
                        Spacer()
                        Button {
                            controller.moveSelectedUpInMergeOrder()
                        } label: {
                            Label("上移", systemImage: "arrow.up")
                        }
                        .controlSize(.mini)
                        .workbenchSecondaryButton()

                        Button {
                            controller.moveSelectedDownInMergeOrder()
                        } label: {
                            Label("下移", systemImage: "arrow.down")
                        }
                        .controlSize(.mini)
                        .workbenchSecondaryButton()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                }
            }
        }
    }

    // MARK: - Right Card A: Compression Inspector & Page Loupe

    private var compressionInspectorCard: some View {
        SettingsCard(
            title: "预检诊断与单页清晰度对比",
            caption: controller.selectedItem?.fileName ?? "未选择文档"
        ) {
            VStack(alignment: .leading, spacing: 10) {
                if let item = controller.selectedItem {
                    if item.preflight.isLocked {
                        passwordUnlockSection(for: item)
                    } else {
                        HStack(spacing: 8) {
                            let maxPage = max(1, item.preflight.pageCount)
                            HStack(spacing: 5) {
                                Button {
                                    controller.previewPageIndex = max(0, controller.previewPageIndex - 1)
                                } label: {
                                    Image(systemName: "chevron.left")
                                }
                                .controlSize(.mini)
                                .workbenchSecondaryButton()
                                .disabled(controller.previewPageIndex <= 0)

                                Text("第 \(controller.previewPageIndex + 1) / \(maxPage) 页")
                                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)

                                Button {
                                    controller.previewPageIndex = min(maxPage - 1, controller.previewPageIndex + 1)
                                } label: {
                                    Image(systemName: "chevron.right")
                                }
                                .controlSize(.mini)
                                .workbenchSecondaryButton()
                                .disabled(controller.previewPageIndex + 1 >= maxPage)
                            }

                            if case .succeeded = item.state {
                                pillChoice(label: showSplitCurtain ? "分屏对比" : "仅看压缩成品", selected: showSplitCurtain) {
                                    showSplitCurtain.toggle()
                                }
                            }

                            Spacer(minLength: 4)
                            compressionDeltaBadge(for: item)
                        }

                        pdfComparisonStage(for: item)
                            .frame(height: 214)
                            .frame(maxWidth: .infinity)

                        preflightMetadataFooter(for: item)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 10)
        }
    }

    private func passwordUnlockSection(for item: PDFBatchItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsNotice(
                text: "此 PDF 受打开密码保护；密码仅在当前内存会话中使用，且输出压缩/拆分副本默认自动继承原密码保护（可在下方关闭）。",
                tone: WorkbenchColors.attention(for: scheme),
                symbol: "lock.fill"
            )
            HStack(spacing: 8) {
                SecureField("输入 PDF 打开密码…", text: $passwordDraft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        if controller.unlockItem(id: item.id, password: passwordDraft) {
                            passwordDraft = ""
                        }
                    }
                Button("解锁文档") {
                    if controller.unlockItem(id: item.id, password: passwordDraft) {
                        passwordDraft = ""
                    }
                }
                .workbenchGlassButton(prominent: true)
                .tint(controlTint)
                .disabled(passwordDraft.isEmpty)
            }
            Spacer().frame(height: 120)
        }
    }

    @ViewBuilder
    private func compressionDeltaBadge(for item: PDFBatchItem) -> some View {
        if case .succeeded(let res) = item.state {
            let srcStr = ByteCountFormatter.string(fromByteCount: res.sourceBytes, countStyle: .file)
            let outStr = ByteCountFormatter.string(fromByteCount: res.outputBytes, countStyle: .file)
            let pct = res.savingsPercentage
            let tag = pct >= 0 ? String(format: "省 %.1f%%", pct) : String(format: "+%.1f%%", abs(pct))
            let tone = res.sizeIncreasedWarning ? WorkbenchColors.attention(for: scheme) : WorkbenchColors.success(for: scheme)
            HStack(spacing: 6) {
                Text("\(srcStr) → \(outStr)")
                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                    .workbenchSecondaryText()
                Text(tag)
                    .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(tone)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(tone.opacity(scheme == .dark ? 0.18 : 0.12), in: Capsule())
            }
        } else {
            let srcStr = ByteCountFormatter.string(fromByteCount: item.preflight.sourceBytes, countStyle: .file)
            Text("原大小 \(srcStr)")
                .font(.system(size: 11.5).monospacedDigit())
                .workbenchTertiaryText()
        }
    }

    @ViewBuilder
    private func pdfComparisonStage(for item: PDFBatchItem) -> some View {
        let stageShape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let height = max(1, geo.size.height)
            let clamped = min(max(splitRatio, 0.08), 0.92)
            let splitX = width * clamped

            ZStack {
                stageShape
                    .fill(scheme == .dark ? Color.black.opacity(0.30) : Color.black.opacity(0.055))

                if let srcImg = sourcePagePreview {
                    if let outImg = outputPagePreview, showSplitCurtain {
                        Image(nsImage: outImg)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .padding(10)
                            .frame(width: width, height: height)

                        Image(nsImage: srcImg)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .padding(10)
                            .frame(width: width, height: height)
                            .mask(alignment: .leading) {
                                Rectangle().frame(width: splitX, height: height)
                            }

                        cornerBadge("原文档", alignment: .topLeading)
                        cornerBadge("压缩成品", alignment: .topTrailing)

                        ZStack {
                            Rectangle()
                                .fill(Color.white.opacity(0.92))
                                .frame(width: 1.5, height: height)
                                .shadow(color: .black.opacity(0.35), radius: 2)
                            Circle()
                                .fill(Color(nsColor: .windowBackgroundColor).opacity(0.92))
                                .frame(width: 26, height: 26)
                                .overlay { Circle().strokeBorder(.white.opacity(0.75), lineWidth: 1) }
                                .overlay {
                                    Image(systemName: "arrow.left.and.right")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(accent)
                                }
                                .shadow(color: .black.opacity(0.24), radius: 4, y: 1.5)
                        }
                        .position(x: splitX, y: height / 2)
                    } else {
                        let single = outputPagePreview ?? srcImg
                        Image(nsImage: single)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .padding(10)
                            .frame(width: width, height: height)
                        cornerBadge(outputPagePreview != nil ? "压缩成品" : "原文档预览", alignment: .topLeading)
                    }
                } else {
                    ProgressView().controlSize(.small)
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
                    .onChanged { val in
                        guard outputPagePreview != nil && showSplitCurtain else { return }
                        splitRatio = min(max(val.location.x / width, 0.08), 0.92)
                    }
            )
        }
    }

    private func preflightMetadataFooter(for item: PDFBatchItem) -> some View {
        let pf = item.preflight
        return HStack(spacing: 7) {
            metaChip("\(pf.pageCount) 页", symbol: "doc.on.doc", tone: nil)
            metaChip(pf.hasSelectableTextLayer ? "可选文字层" : "扫描件(无文字层)",
                     symbol: pf.hasSelectableTextLayer ? "text.magnifyingglass" : "scanner",
                     tone: pf.hasSelectableTextLayer ? WorkbenchColors.success(for: scheme) : nil)
            if pf.outlineCount > 0 {
                metaChip("\(pf.outlineCount) 书签", symbol: "list.bullet.indent", tone: nil)
            }
            if pf.hasDigitalSignature {
                metaChip("含数字签名", symbol: "signature", tone: WorkbenchColors.attention(for: scheme))
            }
            if pf.isEncrypted {
                metaChip("加密保护", symbol: "lock.shield", tone: WorkbenchColors.attention(for: scheme))
            }
            Spacer(minLength: 0)
        }
    }

    private func metaChip(_ label: String, symbol: String, tone: Color?) -> some View {
        Label(label, systemImage: symbol)
            .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(tone ?? WorkbenchColors.secondaryText(for: scheme))
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background((tone ?? Color.primary).opacity(tone != nil ? 0.12 : 0.045), in: Capsule())
    }

    // MARK: - Right Card B: Interactive Page Workshop Grid

    private var workshopPageGridCard: some View {
        SettingsCard(
            title: "页面可视化编排（旋转 / 剔除）",
            caption: controller.selectedItem.map { "\($0.fileName) · 共 \($0.preflight.pageCount) 页" } ?? "未选择文档"
        ) {
            if let item = controller.selectedItem {
                if item.preflight.isLocked {
                    passwordUnlockSection(for: item)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            let rotCount = controller.extraRotations.count
                            let delCount = controller.deletedPageIndices.count
                            Text(rotCount == 0 && delCount == 0
                                 ? "点击缩略图下方按钮可单页旋转 90° 或标记剔除（原文件不变）"
                                 : "待应用修改：旋转 \(rotCount) 页 · 剔除 \(delCount) 页")
                                .font(.system(size: 11.5))
                                .workbenchSecondaryText()
                            Spacer()
                            if rotCount > 0 || delCount > 0 || !controller.rangeExpression.isEmpty {
                                Button("重置改动") {
                                    controller.resetWorkshopPageEdits()
                                }
                                .controlSize(.mini)
                                .workbenchSecondaryButton()
                            }
                        }

                        ScrollView {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 10)], spacing: 10) {
                                ForEach(0..<min(item.preflight.pageCount, 200), id: \.self) { pageIdx in
                                    PDFWorkshopPageTile(
                                        url: item.sourceURL,
                                        password: item.password,
                                        pageIndex: pageIdx,
                                        extraRotation: controller.extraRotations[pageIdx] ?? 0,
                                        isDeleted: controller.deletedPageIndices.contains(pageIdx),
                                        accent: accent,
                                        onRotateLeft: { controller.rotatePage(pageIdx, clockwise: false) },
                                        onRotateRight: { controller.rotatePage(pageIdx, clockwise: true) },
                                        onToggleDelete: { controller.toggleDeletePage(pageIdx) }
                                    )
                                }
                            }
                            .padding(4)
                        }
                        .frame(height: 248)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 10)
                }
            }
        }
    }

    // MARK: - Bottom Parameter Consoles

    private var compressionOptionsCard: some View {
        SettingsCard(
            title: "压缩档位与安全保护",
            caption: controller.options.preset.caption
        ) {
            SettingsRow(title: "压缩预设档位", symbol: "dial.medium") {
                HStack(spacing: 6) {
                    ForEach(PDFCompressionPreset.allCases) { preset in
                        pillChoice(
                            label: "\(preset.title) (\(preset.targetDPI) DPI)",
                            selected: controller.options.preset == preset
                        ) {
                            controller.options.preset = preset
                        }
                    }
                }
            }
            if controller.anySignedDocumentInQueue {
                SettingsDivider()
                SettingsRow(
                    title: "知晓压缩副本中的数字签名（/Sig）将失效",
                    caption: "检测到队列内含电子签章文档；开启后仅输出未签名的新副本，原签名文件 100% 完好。",
                    symbol: "signature"
                ) {
                    Toggle("知晓副本数字签名失效", isOn: $controller.options.allowSignedDocumentCopy)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }
            if controller.anyEncryptedDocumentInQueue {
                SettingsDivider()
                SettingsRow(
                    title: "加密文档输出副本继续保留原打开密码",
                    caption: "默认开启，防止机密 PDF 压缩后意外降级为无密码明文副本。",
                    symbol: "lock.shield"
                ) {
                    Toggle("输出副本保留原打开密码", isOn: $controller.options.preserveEncryptionOnOutput)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }
            if controller.anyScannedDocumentInQueue {
                SettingsDivider()
                SettingsRow(
                    title: "为无文字层的纯扫描 PDF 离线嵌入可搜索 OCR 文本层",
                    caption: "仅对不含可选文字的扫描件生效，纯本机识别不联网。",
                    symbol: "text.viewfinder"
                ) {
                    Toggle("离线嵌入可搜索 OCR 层", isOn: $controller.options.embedOCRLayerForScannedPDF)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }
            SettingsDivider()
            outputFolderRow
        }
    }

    private var workshopControlsCard: some View {
        SettingsCard(
            title: "页面提取、旋转保存与导图输出",
            caption: "留空页码范围表示处理当前文档全部未剔除页面；所有操作均输出独立副本。"
        ) {
            SettingsRow(
                title: "提取页码范围（选填）",
                caption: "支持区间与单页组合，例如：1-3, 5, 8-10",
                symbol: "scissors"
            ) {
                HStack(spacing: 8) {
                    TextField("全部页面（如 1-3, 5）", text: $controller.rangeExpression)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 175)

                    Button("输出提取/编辑后 PDF 副本") {
                        Task { await controller.performExtractOrSaveEditedPages() }
                    }
                    .controlSize(.small)
                    .workbenchGlassButton(prominent: true)
                    .tint(controlTint)
                    .disabled(controller.selectedItem == nil || controller.isBusy)
                }
            }
            SettingsDivider()
            SettingsRow(
                title: "导出页面为独立图片",
                caption: "按上方页码范围与旋转角度，将每页渲染为高清图片副本。",
                symbol: "photo.stack"
            ) {
                HStack(spacing: 8) {
                    HStack(spacing: 4) {
                        ForEach(PDFExportImageFormat.allCases) { fmt in
                            pillChoice(label: fmt.title, selected: controller.exportImageFormat == fmt) {
                                controller.exportImageFormat = fmt
                            }
                        }
                    }
                    HStack(spacing: 4) {
                        ForEach([144, 220], id: \.self) { dpi in
                            pillChoice(label: "\(dpi) DPI", selected: controller.exportImageDPI == dpi) {
                                controller.exportImageDPI = dpi
                            }
                        }
                    }
                    Button("导出图片集") {
                        Task { await controller.performExportPagesAsImages() }
                    }
                    .controlSize(.small)
                    .workbenchSecondaryButton()
                    .disabled(controller.selectedItem == nil || controller.isBusy)
                }
            }
            SettingsDivider()
            outputFolderRow
        }
    }

    private var outputFolderRow: some View {
        SettingsRow(
            title: "输出副本保存位置",
            caption: destinationCaption,
            symbol: "folder"
        ) {
            HStack(spacing: 8) {
                if case .customDirectory = controller.options.destination {
                    Button("恢复原目录") {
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
    }

    private var destinationCaption: String {
        switch controller.options.destination {
        case .sameDirectoryCopy:
            return "在原 PDF 同目录生成自动避让的新文件（绝不覆盖原文件）"
        case .customDirectory(let path):
            return "统一输出至：\((path as NSString).abbreviatingWithTildeInPath)"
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

    private func cornerBadge(_ title: String, alignment: Alignment) -> some View {
        Text(title)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(.white.opacity(0.92))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(.black.opacity(0.50), in: Capsule())
            .padding(9)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
            .allowsHitTesting(false)
    }

    private func reloadComparisonPagePreviews() async {
        guard let item = controller.selectedItem, !item.preflight.isLocked else {
            sourcePagePreview = nil
            outputPagePreview = nil
            return
        }
        let pageIdx = min(max(0, controller.previewPageIndex), max(0, item.preflight.pageCount - 1))
        let src = await PDFPageThumbnailCache.load(
            url: item.sourceURL,
            password: item.password,
            pageIndex: pageIdx,
            maxPixel: 960
        )
        guard !Task.isCancelled else { return }
        sourcePagePreview = src

        if case .succeeded(let res) = item.state {
            let out = await PDFPageThumbnailCache.load(
                url: res.outputURL,
                password: res.preservedEncryption ? item.password : nil,
                pageIndex: pageIdx,
                maxPixel: 960
            )
            guard !Task.isCancelled else { return }
            outputPagePreview = out
        } else {
            outputPagePreview = nil
        }
    }

    private func handleFileDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !providers.isEmpty else { return false }
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let resolvedURL: URL? = {
                    if let data = item as? Data { return URL(dataRepresentation: data, relativeTo: nil) }
                    if let url = item as? URL { return url }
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

private struct PDFQueueRow: View {
    let item: PDFBatchItem
    let isSelected: Bool
    let accent: Color
    let onSelect: () -> Void
    let onReveal: () -> Void
    let onRemove: () -> Void
    let isBusy: Bool

    @State private var thumb: NSImage?
    @State private var hovered = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
                    .frame(width: 32, height: 40)
                if let thumb {
                    Image(nsImage: thumb)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 30, height: 38)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                } else {
                    Image(systemName: item.preflight.isLocked ? "lock.doc" : "doc.richtext")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(item.preflight.isLocked ? WorkbenchColors.attention(for: scheme) : .secondary)
                }
            }

            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 5) {
                    Text(item.fileName)
                        .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if item.preflight.hasDigitalSignature {
                        Image(systemName: "signature")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(WorkbenchColors.attention(for: scheme))
                            .help("包含数字签名")
                    }
                }
                Text(subtitleText)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(subtitleColor)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if case .succeeded(let res) = item.state {
                let pct = res.savingsPercentage
                let label = pct >= 0 ? String(format: "-%.0f%%", pct) : String(format: "+%.0f%%", abs(pct))
                let tone = res.sizeIncreasedWarning ? WorkbenchColors.attention(for: scheme) : WorkbenchColors.success(for: scheme)
                Text(label)
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(tone)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(tone.opacity(scheme == .dark ? 0.16 : 0.11), in: Capsule())
            }

            Button(action: onReveal) {
                Image(systemName: "magnifyingglass.circle")
                    .font(.system(size: 13))
                    .workbenchSecondaryText()
            }
            .buttonStyle(.plain)
            .help("在 Finder 中定位")

            if !isBusy {
                Button(action: onRemove) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .workbenchTertiaryText()
                }
                .buttonStyle(.plain)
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
        .task(id: "\(item.sourceURL.path)#\(item.preflight.isLocked)") {
            guard !item.preflight.isLocked else { thumb = nil; return }
            thumb = await PDFPageThumbnailCache.load(url: item.sourceURL, password: item.password, pageIndex: 0, maxPixel: 120)
        }
    }

    private var subtitleText: String {
        let src = ByteCountFormatter.string(fromByteCount: item.preflight.sourceBytes, countStyle: .file)
        if item.preflight.isLocked {
            return "\(src) · 需密码解锁"
        }
        switch item.state {
        case .pending:
            let badges = item.preflight.riskBadges
            let extra = badges.isEmpty ? "" : " · " + badges.joined(separator: "/")
            return "\(item.preflight.pageCount) 页 · \(src)\(extra)"
        case .processing:
            return "正在流式压缩…"
        case .succeeded(let res):
            let out = ByteCountFormatter.string(fromByteCount: res.outputBytes, countStyle: .file)
            return "\(src) → \(out)"
        case .failed(let msg):
            return msg
        case .cancelled:
            return "已取消"
        }
    }

    private var subtitleColor: Color {
        switch item.state {
        case .failed: return .red
        default:
            return item.preflight.isLocked
                ? WorkbenchColors.attention(for: scheme)
                : WorkbenchColors.secondaryText(for: scheme)
        }
    }
}

private struct PDFWorkshopPageTile: View {
    let url: URL
    let password: String?
    let pageIndex: Int
    let extraRotation: Int
    let isDeleted: Bool
    let accent: Color
    let onRotateLeft: () -> Void
    let onRotateRight: () -> Void
    let onToggleDelete: () -> Void

    @State private var thumb: NSImage?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(scheme == .dark ? Color.black.opacity(0.28) : Color.black.opacity(0.05))
                    .frame(height: 104)

                if let thumb {
                    Image(nsImage: thumb)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(height: 92)
                        .rotationEffect(.degrees(Double(extraRotation)))
                        .opacity(isDeleted ? 0.28 : 1.0)
                } else {
                    ProgressView().controlSize(.mini)
                }

                if isDeleted {
                    Text("已剔除")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.red.opacity(0.85), in: Capsule())
                } else if extraRotation != 0 {
                    Text("\(extraRotation)°")
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.60), in: Capsule())
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(5)
                }
            }

            HStack(spacing: 6) {
                Text("#\(pageIndex + 1)")
                    .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                    .workbenchSecondaryText()
                Spacer()
                Button(action: onRotateLeft) {
                    Image(systemName: "rotate.left")
                        .font(.system(size: 11))
                }
                .buttonStyle(.plain)
                .help("向左旋转 90°")

                Button(action: onRotateRight) {
                    Image(systemName: "rotate.right")
                        .font(.system(size: 11))
                }
                .buttonStyle(.plain)
                .help("向右旋转 90°")

                Button(action: onToggleDelete) {
                    Image(systemName: isDeleted ? "arrow.uturn.backward.circle.fill" : "trash")
                        .font(.system(size: 11))
                        .foregroundStyle(isDeleted ? accent : .red.opacity(0.85))
                }
                .buttonStyle(.plain)
                .help(isDeleted ? "恢复此页" : "剔除此页")
            }
        }
        .padding(8)
        .background(
            shape.fill(Color.primary.opacity(scheme == .dark ? 0.045 : 0.03))
        )
        .overlay {
            shape.strokeBorder(
                isDeleted ? Color.red.opacity(0.35) : Color.primary.opacity(0.10),
                lineWidth: 1
            )
        }
        .task(id: "\(url.path)#\(pageIndex)") {
            thumb = await PDFPageThumbnailCache.load(url: url, password: password, pageIndex: pageIndex, maxPixel: 220)
        }
    }
}
