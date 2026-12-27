import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum ImageTranslationPreviewMode: String, CaseIterable, Identifiable {
    case split
    case translated
    case original

    var id: Self { self }

    var title: String {
        switch self {
        case .split: return "分屏对比"
        case .translated: return "译文覆盖"
        case .original: return "原图"
        }
    }
}

struct ImageTranslationComparisonWorkspace: View {
    @ObservedObject var controller: ImageTranslationController
    var compactFloatingMode: Bool = false

    @State private var splitRatio: CGFloat = 0.48
    @State private var showParagraphSidebar: Bool = true
    @Environment(\.colorScheme) private var scheme

    private var accent: Color { WorkbenchColors.accent(for: scheme) }
    private var controlTint: Color { WorkbenchColors.controlTint(for: scheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            toolbarStrip

            HStack(alignment: .top, spacing: 12) {
                opticalCanvas
                    .frame(maxWidth: .infinity)
                    .frame(height: compactFloatingMode ? 392 : 324)

                if showParagraphSidebar && !controller.blocks.isEmpty {
                    paragraphSidebar
                        .frame(width: compactFloatingMode ? 268 : 264)
                        .frame(height: compactFloatingMode ? 392 : 324)
                }
            }
        }
    }

    private var toolbarStrip: some View {
        HStack(spacing: 6) {
            HStack(spacing: 4) {
                ForEach(ImageTranslationPreviewMode.allCases) { mode in
                    pillButton(label: mode.title, selected: controller.previewMode == mode) {
                        controller.previewMode = mode
                    }
                }
            }

            if let badge = controller.engineBadge {
                Text(badge)
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 168)
                    .foregroundStyle(WorkbenchColors.success(for: scheme))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(WorkbenchColors.success(for: scheme).opacity(0.14), in: Capsule())
                    .help(badge)
            }

            Spacer(minLength: 4)

            if !controller.blocks.isEmpty {
                Button(showParagraphSidebar ? "收起对照" : "双语对照 (\(controller.blocks.count))") {
                    showParagraphSidebar.toggle()
                }
                .controlSize(.small)
                .workbenchSecondaryButton()

                Button("复制译文") {
                    controller.copyAllTranslations()
                }
                .controlSize(.small)
                .workbenchSecondaryButton()
            }

            if controller.renderedImage != nil {
                Button("复制译图") {
                    controller.copyRenderedImage()
                }
                .controlSize(.small)
                .workbenchSecondaryButton()

                Button("另存副本") {
                    do {
                        _ = try controller.saveTranslatedImageCopy()
                    } catch {
                        controller.errorMessage = error.localizedDescription
                    }
                }
                .controlSize(.small)
                .workbenchGlassButton(prominent: true)
                .tint(controlTint)
            }
        }
    }

    private var opticalCanvas: some View {
        let stageShape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return GeometryReader { geo in
            let width = max(1, geo.size.width)
            let height = max(1, geo.size.height)
            let clamped = min(max(splitRatio, 0.06), 0.94)
            let splitX = width * clamped

            ZStack {
                stageShape
                    .fill(scheme == .dark ? Color.black.opacity(0.32) : Color.black.opacity(0.055))

                if let srcCG = controller.sourceImage {
                    let srcNS = NSImage(cgImage: srcCG, size: NSSize(width: srcCG.width, height: srcCG.height))
                    let outNS: NSImage = {
                        if let outCG = controller.renderedImage {
                            return NSImage(cgImage: outCG, size: NSSize(width: outCG.width, height: outCG.height))
                        }
                        return srcNS
                    }()

                    switch controller.previewMode {
                    case .translated:
                        stageImage(outNS, width: width, height: height)
                        cornerTag(controller.renderedImage != nil ? "译文回填" : "原图", alignment: .topTrailing)

                    case .original:
                        stageImage(srcNS, width: width, height: height)
                        cornerTag("原图", alignment: .topLeading)

                    case .split:
                        stageImage(outNS, width: width, height: height)
                        stageImage(srcNS, width: width, height: height)
                            .mask(alignment: .leading) {
                                Rectangle().frame(width: splitX, height: height)
                            }

                        cornerTag("原图", alignment: .topLeading)
                        cornerTag("译文回填", alignment: .topTrailing)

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
                    }

                    if controller.isTranslating {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                                .colorScheme(.dark)
                            Text(controller.statusMessage ?? "正在本机识别与翻译…")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.white.opacity(0.95))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.black.opacity(0.76), in: Capsule())
                        .overlay { Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.8) }
                        .shadow(color: .black.opacity(0.28), radius: 8, y: 2)
                    }
                }
            }
            .clipShape(stageShape)
            .overlay {
                stageShape
                    .strokeBorder(.primary.opacity(scheme == .dark ? 0.15 : 0.10), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .contentShape(stageShape)
            .contextMenu {
                if controller.renderedImage != nil {
                    Button {
                        controller.copyRenderedImage()
                    } label: {
                        Label("复制译图", systemImage: "doc.on.doc")
                    }
                    Button {
                        do {
                            _ = try controller.saveTranslatedImageCopy()
                        } catch {
                            controller.errorMessage = error.localizedDescription
                        }
                    } label: {
                        Label("另存译图副本…", systemImage: "square.and.arrow.down")
                    }
                }
                if !controller.blocks.isEmpty {
                    Button {
                        controller.copyAllTranslations()
                    } label: {
                        Label("复制译文文本", systemImage: "doc.plaintext")
                    }
                }
                if controller.sourceImage != nil && !controller.isTranslating {
                    Divider()
                    Button {
                        controller.retranslateCurrentImage()
                    } label: {
                        Label("重新翻译", systemImage: "arrow.clockwise")
                    }
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard controller.previewMode == .split else { return }
                        splitRatio = min(max(value.location.x / width, 0.06), 0.94)
                    }
            )
        }
    }

    private var paragraphSidebar: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("双语段落校对（\(controller.blocks.count)）")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Button("刷新排版") {
                    controller.refreshOverlayAfterManualEdit()
                }
                .controlSize(.mini)
                .workbenchSecondaryButton()
                .help("修改下方译文文字后，无需重新翻译即可即时重绘图片版面")
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8)

            Divider().opacity(0.6)

            ScrollView {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach($controller.blocks) { $block in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 5) {
                                if let code = block.detectedLanguageCode {
                                    Text(code.uppercased())
                                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                        .foregroundStyle(accent)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(accent.opacity(0.14), in: Capsule())
                                }
                                Text(block.sourceText)
                                    .font(.system(size: 11))
                                    .workbenchSecondaryText()
                                    .lineLimit(2)
                            }
                            TextField("译文（留空则保留原图文字）", text: $block.translatedText)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12))
                                .onSubmit {
                                    controller.refreshOverlayAfterManualEdit()
                                }
                        }
                        .padding(8)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.primary.opacity(scheme == .dark ? 0.045 : 0.03))
                        )
                    }
                }
                .padding(8)
            }
        }
        .background(shape.fill(Color(nsColor: .controlBackgroundColor).opacity(0.75)))
        .overlay {
            shape.strokeBorder(.primary.opacity(0.10), lineWidth: 1)
        }
    }

    private func stageImage(_ image: NSImage, width: CGFloat, height: CGFloat) -> some View {
        Image(nsImage: image)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .padding(10)
            .frame(width: width, height: height)
    }

    private func cornerTag(_ title: String, alignment: Alignment) -> some View {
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

    private func pillButton(label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11.5, weight: selected ? .semibold : .medium, design: .rounded))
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
}

struct ImageTranslationView: View {
    @ObservedObject var controller: ImageTranslationController
    var shortcutRow: AnyView? = nil

    @State private var isDropTargeted = false
    @State private var apiKeyInput = ""
    @State private var showingAPIKeyEditor = false
    @Environment(\.colorScheme) private var scheme

    private var accent: Color { WorkbenchColors.accent(for: scheme) }
    private var controlTint: Color { WorkbenchColors.controlTint(for: scheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            heroSection
            if let err = controller.errorMessage, !err.isEmpty {
                SettingsNotice(text: err, tone: WorkbenchColors.attention(for: scheme), symbol: "exclamationmark.triangle.fill")
            }
            mainContentCard
            if let shortcutRow {
                SettingsCard(title: "全局呼出与跨入口直达") {
                    shortcutRow
                }
            }
            engineAndPrivacyCard
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers)
        }
    }

    private var heroSection: some View {
        SettingsHero(
            symbol: "character.bubble",
            tint: accent,
            title: "图片翻译与原位版面回填",
            caption: "基于 Vision 33 语种段落聚类，联合 Apple 原生离线翻译与本机 oMLX 引擎将外文覆盖回原图版面，支持拉帘对比与双语微调。"
        ) {
            if controller.sourceImage == nil {
                Button("选择图片…") {
                    controller.openFilePicker()
                }
                .workbenchSecondaryButton()
                .disabled(controller.isTranslating)
            } else {
                Button("更换图片…") {
                    controller.openFilePicker()
                }
                .workbenchSecondaryButton()
                .disabled(controller.isTranslating)
            }

            if let onCapture = controller.onRequestScreenAreaCapture {
                Button("框选屏幕翻译") {
                    onCapture()
                }
                .workbenchSecondaryButton()
                .disabled(controller.isTranslating)
            }

            Button("翻译剪贴板图片") {
                _ = controller.translateFromClipboard()
            }
            .workbenchSecondaryButton()
            .disabled(controller.isTranslating)

            if controller.sourceImage != nil {
                if controller.isTranslating {
                    Button("取消", role: .destructive) {
                        controller.cancelTranslation()
                    }
                    .workbenchGlassButton(prominent: true)
                    .tint(.red)
                } else {
                    Button("重新翻译") {
                        controller.retranslateCurrentImage()
                    }
                    .workbenchSecondaryButton()
                }
            }

            if controller.lastSavedURL != nil {
                Button("显示已存副本") {
                    controller.revealLastSavedInFinder()
                }
                .workbenchSecondaryButton()
            }
        } footer: {
            HStack(spacing: 8) {
                Circle()
                    .fill(controller.isTranslating ? WorkbenchColors.attention(for: scheme) : WorkbenchColors.success(for: scheme))
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                Text(controller.sourceImage == nil
                     ? "支持 Finder 右键「翻译图片…」、快捷工具（⇧⌘K）空格预览按 ⌘T、剪贴板浮窗及框选截图直达"
                     : controller.sourceTitle)
                    .font(.system(size: 12.5, weight: .medium))
                    .workbenchSecondaryText()
                    .lineLimit(1)
                Spacer()
                if let msg = controller.statusMessage, !msg.isEmpty {
                    Text(msg)
                        .font(.caption)
                        .workbenchTertiaryText()
                        .lineLimit(1)
                }
            }
        }
    }

    @ViewBuilder
    private var mainContentCard: some View {
        if controller.sourceImage == nil {
            let dashShape = RoundedRectangle(cornerRadius: 12, style: .continuous)
            SettingsCard {
                VStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(accent.opacity(scheme == .dark ? 0.16 : 0.10))
                            .frame(width: 52, height: 52)
                        Image(systemName: isDropTargeted ? "arrow.down.doc.fill" : "character.bubble.fill")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(accent)
                    }
                    VStack(spacing: 4) {
                        Text(isDropTargeted ? "松开以识别并翻译图片文字" : "拖入外文图片、截图或从剪贴板导入")
                            .font(.system(size: 15, weight: .semibold))
                        Text("自动合并跨行段落、智能采样外环底色或毛玻璃遮罩覆盖原文，原图文件 100% 不变。")
                            .font(.system(size: 12.5))
                            .workbenchSecondaryText()
                            .multilineTextAlignment(.center)
                    }
                    HStack(spacing: 6) {
                        ForEach(["英 / 日 / 韩 / 法 / 德 / 西 33 语种", "Apple 原生离线", "本机 oMLX 协同", "光学分屏拉帘"], id: \.self) { tag in
                            Text(tag)
                                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                .workbenchTertiaryText()
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.primary.opacity(0.05), in: Capsule())
                        }
                    }
                    HStack(spacing: 10) {
                        Button("选择图片文件…") {
                            controller.openFilePicker()
                        }
                        .workbenchGlassButton(prominent: true)
                        .tint(controlTint)

                        Button("从剪贴板读取") {
                            _ = controller.translateFromClipboard()
                        }
                        .workbenchSecondaryButton()
                    }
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
        } else {
            SettingsCard {
                ImageTranslationComparisonWorkspace(controller: controller, compactFloatingMode: false)
                    .padding(14)
            }
        }
    }

    private var engineAndPrivacyCard: some View {
        SettingsCard(
            title: "翻译引擎与本地优先隐私边界",
            caption: "默认仅使用本机离线能力（macOS 15+ Apple 系统离线翻译 + 本机 127.0.0.1 oMLX 服务），图片与识别文本不出本机。"
        ) {
            SettingsRow(title: "目标译文语言", symbol: "globe.asia.australia") {
                HStack(spacing: 5) {
                    ForEach(ImageTranslationTargetLanguage.allCases) { lang in
                        pillChoice(label: lang.title, selected: controller.settings.targetLanguage == lang) {
                            controller.settings.targetLanguage = lang
                        }
                    }
                }
            }
            SettingsDivider()
            SettingsRow(title: "翻译引擎策略", symbol: "cpu") {
                HStack(spacing: 5) {
                    ForEach(ImageTranslationEnginePreference.allCases) { pref in
                        pillChoice(label: pref.title, selected: controller.settings.enginePreference == pref) {
                            controller.settings.enginePreference = pref
                        }
                    }
                }
            }
            SettingsDivider()
            SettingsRow(
                title: "本机 oMLX 离线端点（回环地址）",
                caption: "自动探测 ~/.omlx 实际监听端口（如 8001/8000）与活跃对话模型，并跳过 OCR / Embedding 专用模型。",
                symbol: "desktopcomputer"
            ) {
                HStack(spacing: 6) {
                    TextField("http://127.0.0.1:8000/v1", text: $controller.settings.localEndpointBaseURL)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 195)
                    TextField("模型 (auto)", text: $controller.settings.localModelID)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 105)
                }
            }
            SettingsDivider()
            SettingsRow(
                title: "允许连接非本机远端 OpenAI 兼容 API",
                caption: "默认关闭；开启后仅发送识别出的纯文本段落 JSON，绝不上传原图像素。",
                symbol: "network.badge.shield.half.filled"
            ) {
                Toggle("允许远端 API", isOn: $controller.settings.allowRemoteEndpoint)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }

            if controller.settings.allowRemoteEndpoint || controller.settings.enginePreference == .customOpenAI {
                SettingsDivider()
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        TextField("自定义端点 URL（如 https://api.example.com/v1）", text: $controller.settings.customEndpointBaseURL)
                            .textFieldStyle(.roundedBorder)
                        TextField("模型 ID", text: $controller.settings.customModelID)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 130)
                        Button(showingAPIKeyEditor ? "收起密钥" : (controller.hasConfiguredAPIKey ? "更新密钥…" : "配置密钥…")) {
                            showingAPIKeyEditor.toggle()
                        }
                        .controlSize(.small)
                        .workbenchSecondaryButton()
                    }
                    if showingAPIKeyEditor {
                        HStack(spacing: 8) {
                            SecureField("输入 API Key（以本机 0700/0600 AES-GCM 加密保存）", text: $apiKeyInput)
                                .textFieldStyle(.roundedBorder)
                            Button("加密保存") {
                                controller.updateCustomAPIKey(apiKeyInput)
                                apiKeyInput = ""
                                showingAPIKeyEditor = false
                            }
                            .controlSize(.small)
                            .workbenchGlassButton(prominent: true)
                            .tint(controlTint)
                            if controller.hasConfiguredAPIKey {
                                Button("清除密钥", role: .destructive) {
                                    controller.updateCustomAPIKey(nil)
                                    apiKeyInput = ""
                                }
                                .controlSize(.small)
                                .workbenchSecondaryButton()
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
            }
        }
    }

    private func pillChoice(label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11.5, weight: selected ? .semibold : .medium, design: .rounded))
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

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let first = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        first.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let resolvedURL: URL? = {
                if let data = item as? Data { return URL(dataRepresentation: data, relativeTo: nil) }
                if let url = item as? URL { return url }
                return nil
            }()
            if let url = resolvedURL {
                Task { @MainActor in
                    controller.translateFile(url: url, presentFloatingPanel: false)
                }
            }
        }
        return true
    }
}
