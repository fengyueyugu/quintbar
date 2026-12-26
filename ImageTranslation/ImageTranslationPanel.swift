import AppKit
import SwiftUI

@MainActor
final class ImageTranslationNSPanel: NSPanel {
    var onKeyEvent: ((NSEvent) -> Bool)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if onKeyEvent?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, onKeyEvent?(event) == true { return }
        super.sendEvent(event)
    }
}

@MainActor
final class ImageTranslationPanelWindowController: NSObject, NSWindowDelegate {
    private unowned let controller: ImageTranslationController
    private(set) var window: ImageTranslationNSPanel?

    init(controller: ImageTranslationController) {
        self.controller = controller
        super.init()
    }

    func presentCentered() {
        let panel = ensurePanel()
        let mouse = NSEvent.mouseLocation
        let activeScreen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        if let visible = activeScreen?.visibleFrame {
            let size = panel.frame.size
            let origin = NSPoint(
                x: round(visible.midX - size.width / 2),
                y: round(visible.midY - size.height / 2 + 16)
            )
            panel.setFrameOrigin(origin)
        }
        QuintBarAppKitCompat.activateApp()
        panel.makeKeyAndOrderFront(nil)
    }

    func dismiss() {
        window?.orderOut(nil)
    }

    private func ensurePanel() -> ImageTranslationNSPanel {
        if let existing = window { return existing }
        let frame = NSRect(x: 0, y: 0, width: 864, height: 536)
        let panel = ImageTranslationNSPanel(
            contentRect: frame,
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.title = "QuintBar 图片翻译预览"
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = false
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.delegate = self

        let hosting = NSHostingView(rootView: ImageTranslationFloatingPanelView(controller: controller))
        hosting.frame = NSRect(origin: .zero, size: frame.size)
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting

        panel.onKeyEvent = { [weak self] event in
            guard let self else { return false }
            if let editor = self.window?.firstResponder as? NSTextView, editor.hasMarkedText() {
                return false
            }
            let isEditingText = (self.window?.firstResponder is NSTextView)
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])

            if event.keyCode == 53 { // Esc
                self.dismiss()
                return true
            }
            if !isEditingText && flags.isEmpty && event.keyCode == 49 { // Spacebar cycles view mode
                if !event.isARepeat {
                    self.controller.toggleOriginalTranslatedPreview()
                }
                return true
            }
            if flags == .command, let ch = event.charactersIgnoringModifiers?.lowercased() {
                switch ch {
                case "1":
                    self.controller.previewMode = .split
                    return true
                case "2":
                    self.controller.previewMode = .translated
                    return true
                case "3":
                    self.controller.previewMode = .original
                    return true
                case "c" where !isEditingText:
                    if !event.isARepeat { self.controller.copyAllTranslations() }
                    return true
                case "s":
                    if !event.isARepeat {
                        _ = try? self.controller.saveTranslatedImageCopy()
                    }
                    return true
                default:
                    break
                }
            }
            return false
        }

        window = panel
        return panel
    }
}

struct ImageTranslationFloatingPanelView: View {
    @ObservedObject var controller: ImageTranslationController
    @Environment(\.colorScheme) private var scheme

    private var accent: Color { WorkbenchColors.accent(for: scheme) }

    var body: some View {
        let outerShape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "character.bubble.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(accent)
                Text("图片翻译对照")
                    .font(.system(size: 14.5, weight: .semibold))
                Text("·")
                    .workbenchTertiaryText()
                Text(controller.sourceTitle)
                    .font(.system(size: 12.5))
                    .workbenchSecondaryText()
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer()

                if let onCapture = controller.onRequestScreenAreaCapture {
                    Button("重新框选") {
                        controller.hideFloatingPanel()
                        onCapture()
                    }
                    .controlSize(.small)
                    .workbenchSecondaryButton()
                }

                Button {
                    controller.hideFloatingPanel()
                } label: {
                    Text("Esc")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .workbenchSecondaryText()
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("关闭翻译对照窗（Esc）")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)

            Rectangle().fill(.primary.opacity(0.09)).frame(height: 1)

            VStack(alignment: .leading, spacing: 8) {
                if let err = controller.errorMessage, !err.isEmpty {
                    SettingsNotice(text: err, tone: WorkbenchColors.attention(for: scheme), symbol: "exclamationmark.triangle.fill")
                }
                if controller.sourceImage != nil {
                    ImageTranslationComparisonWorkspace(controller: controller, compactFloatingMode: true)
                } else {
                    Spacer()
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Rectangle().fill(.primary.opacity(0.09)).frame(height: 1)

            HStack(spacing: 12) {
                Text(controller.statusMessage ?? "纯本机离线识别与版面回填，原图文件保持不变")
                    .font(.system(size: 11.5))
                    .workbenchSecondaryText()
                    .lineLimit(1)
                Spacer(minLength: 8)
                HStack(spacing: 10) {
                    keyHint("Space", "切换对比")
                    keyHint("⌘1-3", "视图")
                    keyHint("⌘C", "复制译文")
                    keyHint("⌘S", "另存副本")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(scheme == .dark ? 0.03 : 0.02))
        }
        .frame(width: 864, height: 536)
        .background { WorkbenchBackdrop() }
        .clipShape(outerShape)
        .overlay {
            outerShape
                .strokeBorder(.primary.opacity(scheme == .dark ? 0.16 : 0.12), lineWidth: 1)
                .allowsHitTesting(false)
        }
    }

    private func keyHint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(key)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundStyle(.primary.opacity(0.75))
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            Text(label)
                .font(.system(size: 10.5))
                .workbenchTertiaryText()
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}
