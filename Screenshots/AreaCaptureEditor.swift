import AppKit

enum CaptureDestination { case clipboard, file, pin, shelf, translate }

@MainActor private final class CaptureScreenPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor final class AreaCaptureEditor: NSObject {
    enum Phase { case selecting, fetching, editing }
    private enum Picker { case format, border, color }
    private struct ResizeDrag {
        let region: CGRect
        let cursor: CGPoint
        let corner: CaptureGeometry.Corner
    }
    private struct MarkDrag {
        let index: Int
        let original: CaptureMark
        let cursor: CGPoint
        let visibleAnchor: CGPoint
    }

    static let fileFormats = [("png", "PNG"), ("jpg", "JPEG"), ("tiff", "TIFF")]
    private(set) var phase = Phase.selecting
    private(set) var selection = CGRect.zero
    private(set) var image: CGImage?
    private(set) var imageRegion = CGRect.zero
    private(set) var marks: [CaptureMark] = []
    private(set) var draft: CaptureMark?
    private(set) var tool: MarkupTool = .arrow
    private(set) var markColor: CaptureColor = .crimson
    private(set) var message: String?
    private(set) var fileFormat: String
    private(set) var hoveredCorner: CaptureGeometry.Corner?
    private(set) var selectedMark: Int?
    private(set) var imageShadow = false
    private var changes: [CaptureMarkChange] = []
    private var undone: [CaptureMarkChange] = []
    private var anchor: CGPoint?
    private var snapTargets: CaptureSnapTargets?
    private(set) var snapPreview: CaptureSnapTargets.Target?
    private var resizeDrag: ResizeDrag?
    private var markDrag: MarkDrag?
    private var panels: [CaptureScreenPanel] = []
    private var toolbar: NSView?
    private var toolButtons: [MarkupTool: CaptureHUDButton] = [:]
    private var undoButton: NSButton?
    private var redoButton: NSButton?
    private var shadowButton: CaptureHUDButton?
    private var deleteButton: CaptureHUDButton?
    private var formatButton: CaptureHUDButton?
    private var borderButton: CaptureHUDButton?
    private var borderPickerButton: CaptureHUDButton?
    private var borderGroup: NSView?
    private var colorButton: CaptureHUDButton?
    private var borderTool = MarkupTool.rectangle
    private var picker: Picker?
    private var pickerView: NSView?
    private var pickerItems: [CaptureHUDButton] = []
    private var pickerFocus = 0
    var textField: NSTextField?
    private var textPoint: CGPoint?
    private(set) var editingMark: Int?
    private var snapshotTask: Task<Void, Never>?
    private var exportTask: Task<Void, Never>?
    var exporting: Bool { exportTask != nil }
    private var observations: [(NotificationCenter, NSObjectProtocol)] = []
    private var completion: CheckedContinuation<Void, Error>?
    private let surfaces: () -> [(NSScreen, CGRect)]
    private let windowFrames: (CGFloat) async -> [CGRect]
    private var scene: CaptureScene?
    var menuTiles: [CaptureTile] { scene?.tiles ?? [] }
    private let snapshot: (CGRect) async throws -> CGImage
    private let onSelectRegion: ((CGRect) -> Void)?
    private let deliver: (CGImage, CaptureEditDocument, CaptureDestination) async throws -> Void
    private let initialSelection: CGRect?
    private let initialDocument: CaptureEditDocument?
    let choosesScrollRegion: Bool
    var editsPin: Bool { initialDocument != nil }
    var editingText: Bool { textField != nil }
    var draggingCorner: CaptureGeometry.Corner? { resizeDrag?.corner }
    var draggingMark: Bool { markDrag != nil }
    var showsCorners: Bool { !editsPin && phase == .editing && draft == nil && !draggingMark && !editingText && pickerView == nil }
    var nextNumber: Int { (marks.lazy.filter { $0.tool == .number }.compactMap { Int($0.caption) }.max() ?? 0) + 1 }

    var markupSize: CGSize { initialDocument?.size ?? selection.size }
    var previewScale: CGSize {
        guard editsPin, !selection.isEmpty else { return CGSize(width: 1, height: 1) }
        return CGSize(width: selection.width / markupSize.width, height: selection.height / markupSize.height)
    }

    private var markBounds: CGRect { CGRect(origin: .zero, size: markupSize) }
    var selectedBounds: CGRect? {
        guard phase == .editing, !editingText, resizeDrag == nil, let selectedMark, marks.indices.contains(selectedMark) else { return nil }
        return marks[selectedMark].editableBounds(in: markBounds)
    }

    var outputSize: CGSize {
        if let image, imageRegion.contains(selection) {
            return CGSize(width: (selection.width * CGFloat(image.width) / imageRegion.width).rounded(),
                          height: (selection.height * CGFloat(image.height) / imageRegion.height).rounded())
        }
        let scale = panels.filter { $0.frame.intersects(selection) }.map(\.backingScaleFactor).max() ?? 1
        return CGSize(width: (selection.width * scale).rounded(), height: (selection.height * scale).rounded())
    }

    var exportSize: CGSize {
        let size = outputSize
        guard imageShadow, markupSize.width > 0, markupSize.height > 0 else { return size }
        let scale = max(size.width / markupSize.width, size.height / markupSize.height)
        let extra = CGFloat(CaptureImageShadow.padding(at: scale) * 2)
        return CGSize(width: size.width + extra, height: size.height + extra)
    }

    var placementHint: String? {
        guard phase == .editing, resizeDrag == nil, !editingText, !choosesScrollRegion else { return nil }
        if let selectedMark, selectedBounds != nil {
            switch marks[selectedMark].tool {
            case .text: return "拖动文字 · 双击编辑 · Delete 删除"
            case .number: return "拖动序号 · Delete 删除"
            default: return "拖动标注 · Delete 删除"
            }
        }
        switch tool {
        case .text: return "文字 · 点按画面输入"
        case .number: return "序号 \(nextNumber) · 点按画面放置"
        default: return nil
        }
    }

    init(surfaces: @escaping () -> [(NSScreen, CGRect)] = { NSScreen.screens.map { ($0, $0.frame) } },
         windowFrames: @escaping (CGFloat) async -> [CGRect] = { await CaptureSnapTargets.visibleWindows(primaryTop: $0) },
         scene: CaptureScene? = nil,
         initialSelection: CGRect? = nil,
         initialMessage: String? = nil,
         initialDocument: CaptureEditDocument? = nil,
         choosesScrollRegion: Bool = false,
         fileFormat: String = "png",
         onSelectRegion: ((CGRect) -> Void)? = nil,
         snapshot: @escaping (CGRect) async throws -> CGImage = {
        try await CaptureRaster.capture($0, excludingApp: ProcessInfo.processInfo.processIdentifier)
    }, deliver: @escaping (CGImage, CaptureEditDocument, CaptureDestination) async throws -> Void) {
        self.surfaces = surfaces
        self.windowFrames = windowFrames
        self.scene = scene
        if let scene, !scene.tiles.isEmpty {
            self.snapshot = { rect in try await scene.capture(rect, live: snapshot) }
        } else { self.snapshot = snapshot }
        self.onSelectRegion = onSelectRegion
        self.deliver = deliver
        self.initialSelection = initialSelection
        self.initialDocument = initialDocument
        self.choosesScrollRegion = choosesScrollRegion
        self.fileFormat = Self.fileFormats.contains(where: { $0.0 == fileFormat }) ? fileFormat : "png"
        self.message = initialMessage
    }

    func run() async throws {
        try Task.checkCancellation()
        let windows: [CGRect]?
        if initialSelection != nil { windows = nil }
        else if let scene { windows = scene.windows }
        else { windows = await snapWindows() }
        try Task.checkCancellation()
        try await withCheckedThrowingContinuation { continuation in
            self.completion = continuation
            // A background menu can open the picker before macOS grants app
            // activation. The panel must still receive Esc before the first click.
            let style: NSWindow.StyleMask = NSApp.isActive || editsPin
                ? [.borderless] : [.borderless, .nonactivatingPanel]
            for (screen, frame) in surfaces() {
                let panel = CaptureScreenPanel(contentRect: frame, styleMask: style,
                                               backing: .buffered, defer: false, screen: screen)
                panel.setFrame(frame, display: false)
                panel.level = editsPin ? .floating : .screenSaver
                panel.hasShadow = editsPin
                if editsPin { panel.title = "编辑钉图" }
                panel.isOpaque = false
                panel.backgroundColor = .clear
                panel.hidesOnDeactivate = false
                panel.isReleasedWhenClosed = false
                panel.isMovable = false
                panel.acceptsMouseMovedEvents = true
                panel.animationBehavior = .none
                panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
                let canvas = RegionCanvas(editor: self, screenFrame: frame)
                panel.contentView = canvas
                panels.append(panel)
            }
            guard !panels.isEmpty else { finish(.failure(AreaCaptureError.displayChanged)); return }
            let initial = NSEvent.mouseLocation
            if let windows { startSnapping(windows, at: initial) }
            watch(.default, NSApplication.didChangeScreenParametersNotification) { [weak self] in
                self?.finish(.failure(AreaCaptureError.displayChanged))
            }
            watch(NSWorkspace.shared.notificationCenter, NSWorkspace.willSleepNotification) { [weak self] in self?.cancel() }
            watch(.default, NSApplication.didResignActiveNotification) { [weak self] in self?.cancel() }
            QuintBarAppKitCompat.activateApp()
            for panel in panels { panel.orderFrontRegardless() }
            let focusPoint = initialSelection.map { CGPoint(x: $0.midX, y: $0.midY) } ?? initial
            let focus = panels.first { $0.frame.contains(focusPoint) } ?? panels[0]
            focus.makeKeyAndOrderFront(nil)
            focus.makeFirstResponder(focus.contentView)
            if let initialSelection {
                selection = initialSelection
                if let initialDocument {
                    image = initialDocument.image
                    imageRegion = initialSelection
                    marks = initialDocument.marks
                    imageShadow = initialDocument.shadow
                    phase = .editing
                    attachToolbar(near: focusPoint)
                    refresh()
                } else { fetch(near: focusPoint) }
            }
        }
    }

    private func snapWindows() async -> [CGRect]? {
        // The same canvas is also used for drag-only OCR, recording and scrolling.
        guard !editsPin, !choosesScrollRegion, onSelectRegion == nil,
              let top = NSScreen.screens.first?.frame.maxY else { return nil }
        // A dismissed menu is no longer in WindowServer's list on reselect.
        if let scene, !scene.tiles.isEmpty { return scene.windows }
        return await windowFrames(top)
    }

    private func startSnapping(_ windows: [CGRect], at point: CGPoint) {
        snapTargets = CaptureSnapTargets(screens: panels.map(\.frame), windows: windows, menus: scene?.menus ?? [])
        snapPreview = snapTargets?.target(at: point)
        updateSelectionOverlay()
    }

    func hoverSelection(at point: CGPoint) {
        guard phase == .selecting, anchor == nil, let snapTargets else { return }
        let target = snapTargets.target(at: point)
        guard target != snapPreview else { return }
        snapPreview = target
        updateSelectionOverlay(animated: true)
    }

    private func updateSelectionOverlay(animated: Bool = false) {
        let rect = snapPreview?.rect ?? selection
        let hint: String
        if let message { hint = message }
        else if let snapPreview {
            let isMenu = scene?.menus.contains(where: { $0.contains(snapPreview.rect) }) == true
            let subject = snapPreview.isScreen ? "屏幕" : (isMenu ? "菜单" : "窗口")
            hint = "单击选中\(subject)　·　拖动框选　·　Esc 取消"
        } else { hint = "\(Int(rect.width)) × \(Int(rect.height)) pt" }
        for panel in panels {
            (panel.contentView as? RegionCanvas)?.showPreview(rect, hint: hint, animated: animated)
        }
    }

    private func watch(_ center: NotificationCenter, _ name: Notification.Name, _ action: @escaping () -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { _ in action() }
        observations.append((center, token))
    }

    func cancel() { finish(.failure(CancellationError())) }

    private func finish(_ result: Result<Void, Error>) {
        guard let completion else { return }
        self.completion = nil
        exportTask?.cancel()
        exportTask = nil
        snapshotTask?.cancel()
        snapshotTask = nil
        for (center, token) in observations { center.removeObserver(token) }
        observations.removeAll()
        finishText(commit: false)
        clearToolbar()
        for panel in panels { panel.orderOut(nil); panel.contentView = nil; panel.close() }
        panels.removeAll()
        snapTargets = nil
        snapPreview = nil
        scene = nil
        anchor = nil
        image = nil
        resizeDrag = nil
        markDrag = nil
        selectedMark = nil
        deleteButton?.removeFromSuperview()
        deleteButton = nil
        marks.removeAll()
        changes.removeAll()
        undone.removeAll()
        completion.resume(with: result)
    }

    private var displayedColor: CaptureColor {
        if let selectedMark, marks.indices.contains(selectedMark),
           marks[selectedMark].tool != .cover, !marks[selectedMark].isSealed {
            return marks[selectedMark].color
        }
        return markColor
    }

    private func refresh() {
        panels.forEach { $0.contentView?.needsDisplay = true }
        undoButton?.isEnabled = !changes.isEmpty
        redoButton?.isEnabled = !undone.isEmpty
        updateColorSwatch()
        positionDeleteButton()
    }

    func corner(at point: CGPoint) -> CaptureGeometry.Corner? {
        if let resizeDrag { return resizeDrag.corner }
        guard showsCorners else { return nil }
        return CaptureGeometry.corner(at: point, in: selection)
    }

    func hoverCorner(_ corner: CaptureGeometry.Corner?) {
        guard hoveredCorner != corner else { return }
        hoveredCorner = corner
        refresh()
    }

    func editableMark(at point: CGPoint) -> Int? {
        guard phase == .editing, selection.contains(point), resizeDrag == nil else { return nil }
        let local = localPoint(point)
        let tolerance = 7 / previewScale.width
        for index in marks.indices.reversed() {
            let mark = marks[index]
            if mark.hitTest(local, in: markBounds, tolerance: tolerance) { return index }
            if mark.covers(local) { return nil }
        }
        return nil
    }

    func beginDrag(_ p: CGPoint, clickCount: Int = 1) {
        guard completion != nil, phase != .fetching else { return }
        if closePicker() { return }
        message = nil
        if phase == .selecting {
            anchor = p
            selection = .zero
            if let snapTargets {
                // Freeze the mouse-down target, even if the last move was coalesced.
                snapPreview = snapTargets.target(at: p)
                updateSelectionOverlay()
                return
            }
        } else if let corner = corner(at: p) {
            resizeDrag = ResizeDrag(region: selection, cursor: p, corner: corner)
            toolbar?.isHidden = true
        } else if !choosesScrollRegion, selection.contains(p) {
            guard finishText(commit: true) else { return }
            let local = localPoint(p)
            if let index = editableMark(at: p) {
                selectedMark = index
                if clickCount > 1, marks[index].tool == .text {
                    beginText(at: p, editing: index)
                } else {
                    let mark = marks[index]
                    let visible = mark.editableAnchor(in: markBounds) ?? mark.start
                    markDrag = MarkDrag(index: index, original: mark, cursor: local, visibleAnchor: visible)
                }
                refresh()
                return
            }
            selectedMark = nil
            if tool == .text { beginText(at: p); return }
            if tool == .number {
                append(CaptureMark(tool: .number, start: local, end: local, caption: String(nextNumber), color: markColor))
                return
            }
            draft = CaptureMark(tool: tool, start: local, end: local, color: markColor)
        }
        refresh()
    }

    func drag(_ p: CGPoint) {
        if let resizeDrag {
            let delta = CGVector(dx: p.x - resizeDrag.cursor.x, dy: p.y - resizeDrag.cursor.y)
            let resized = CaptureGeometry.resize(resizeDrag.region, corner: resizeDrag.corner, by: delta, within: panels.map(\.frame))
            if selection != resized {
                let damage = selection.union(resized).insetBy(dx: -30, dy: -38)
                selection = resized
                let labelRoom = CGRect(x: damage.minX, y: damage.minY, width: max(damage.width, 260), height: damage.height)
                invalidate(labelRoom)
            }
        } else if let markDrag {
            let current = localPoint(p)
            let dx = current.x - markDrag.cursor.x, dy = current.y - markDrag.cursor.y
            let bounds = CGRect(origin: .zero, size: CGSize(width: max(0, markupSize.width - 1), height: max(0, markupSize.height - 1)))
            let origin = markDrag.original.start
            let clamped = CaptureGeometry.point(CGPoint(x: markDrag.visibleAnchor.x + dx, y: markDrag.visibleAnchor.y + dy), inside: bounds)
            let moves = hypot(dx * previewScale.width, dy * previewScale.height) >= 2
            let moved: CaptureMark
            if !moves { moved = markDrag.original }
            else if markDrag.original.isEditableLabel {
                moved = markDrag.original.translated(x: clamped.x - origin.x, y: clamped.y - origin.y)
            } else {
                let shape = CaptureGeometry.rect(between: origin, and: markDrag.original.end)
                let x = min(max(0, markBounds.maxX - shape.maxX), max(min(0, markBounds.minX - shape.minX), dx))
                let y = min(max(0, markBounds.maxY - shape.maxY), max(min(0, markBounds.minY - shape.minY), dy))
                moved = markDrag.original.translated(x: x, y: y)
            }
            if marks[markDrag.index] == moved { return }
            let oldBounds = marks[markDrag.index].editableBounds(in: markBounds)
            marks[markDrag.index] = moved
            let newBounds = moved.editableBounds(in: markBounds)
            let damage = (oldBounds ?? .null).union(newBounds ?? .null)
            if !damage.isNull { invalidate(displayRect(damage).insetBy(dx: -5, dy: -5)) }
        } else if phase == .selecting, let anchor {
            if snapPreview != nil {
                // Ignore click jitter. After crossing the threshold, even dragging
                // back to the origin must never commit the whole window.
                guard max(abs(p.x - anchor.x), abs(p.y - anchor.y)) >= 3 else { return }
                snapPreview = nil
            }
            let rect = CaptureGeometry.rect(between: anchor, and: p).integral
            guard selection != rect else { return }
            selection = rect
            if snapTargets != nil { updateSelectionOverlay() }
            else { refresh() }
        } else if phase == .editing, var mark = draft {
            let oldBounds = CaptureGeometry.rect(between: mark.start, and: mark.end)
            let destination = localPoint(p)
            mark.end = mark.tool == .circle ? CaptureGeometry.circleEnd(from: mark.start, toward: destination, within: markBounds)
                : destination
            draft = mark
            let newBounds = CaptureGeometry.rect(between: mark.start, and: mark.end)
            // Only repaint the growing/shrinking stroke; the frozen image can be multi-display Retina.
            let region = displayRect(oldBounds.union(newBounds)).insetBy(dx: -20, dy: -20)
            invalidate(region)
        }
    }

    private func invalidate(_ region: CGRect) {
        for panel in panels where panel.frame.intersects(region) {
            panel.contentView?.setNeedsDisplay(panel.convertFromScreen(region.intersection(panel.frame)))
        }
    }

    func endDrag(_ p: CGPoint) {
        if let resizeDrag {
            drag(p)
            self.resizeDrag = nil
            if selection == resizeDrag.region {
                toolbar?.isHidden = false
                refresh()
            } else { fetch(near: p, preservingImage: true) }
        } else if let markDrag {
            drag(p)
            self.markDrag = nil
            let edited = marks[markDrag.index]
            if edited != markDrag.original {
                record(CaptureMarkChange(index: markDrag.index, before: markDrag.original, after: edited))
            } else { refresh() }
        } else if phase == .selecting, anchor != nil {
            drag(p)
            anchor = nil
            if let snapPreview { selection = snapPreview.rect }
            guard selection.width >= 3 && selection.height >= 3 else {
                selection = .zero
                hoverSelection(at: p)
                if snapTargets == nil { refresh() }
                return
            }
            if snapTargets != nil {
                snapTargets = nil
                snapPreview = nil
                for panel in panels { (panel.contentView as? RegionCanvas)?.clearPreview() }
            }
            if let onSelectRegion {
                let confirmed = selection
                onSelectRegion(confirmed)
                finish(.success(()))
                return
            }
            fetch(near: p)
        } else if phase == .editing, draft != nil {
            drag(p)
            let mark = draft
            draft = nil
            if let mark, mark.isVisible { append(mark) }
            else { refresh() }
        }
    }

    private func fetch(near point: CGPoint, debounced: Bool = false, preservingImage: Bool = false) {
        snapshotTask?.cancel()
        let previous = image
        let original = imageRegion
        phase = .fetching
        if !preservingImage { image = nil }
        hoveredCorner = nil
        clearToolbar()
        refresh()
        let rect = selection
        snapshotTask = Task { [weak self, snapshot] in
            do {
                if debounced { try await Task.sleep(for: .milliseconds(24)) }
                let bitmap: CGImage
                if preservingImage, let previous {
                    let fresh = original.contains(rect) ? nil : try await snapshot(rect)
                    try Task.checkCancellation()
                    bitmap = try await CaptureWorker.shared.run {
                        try CaptureRaster.reframe(previous, from: original, to: rect, adding: fresh)
                    }
                } else { bitmap = try await snapshot(rect) }
                guard let self, !Task.isCancelled, self.completion != nil else { return }
                if previous != nil || !original.isEmpty {
                    let dx = original.minX - rect.minX, dy = original.minY - rect.minY
                    self.marks = self.marks.map { $0.translated(x: dx, y: dy) }
                    self.changes = self.changes.map { $0.translated(x: dx, y: dy) }
                    self.undone = self.undone.map { $0.translated(x: dx, y: dy) }
                }
                self.image = bitmap
                self.imageRegion = rect
                self.phase = .editing
                self.attachToolbar(near: point)
                self.refresh()
            } catch {
                guard let self, !Task.isCancelled, self.completion != nil else { return }
                if preservingImage, let previous {
                    self.selection = original
                    self.image = previous
                    self.phase = .editing
                    self.message = error.localizedDescription
                    self.attachToolbar(near: point)
                    self.refresh()
                } else { self.finish(.failure(error)) }
            }
        }
    }

    func adjust(by delta: CGVector, resizing: Bool) {
        guard !exporting, !editsPin, phase != .selecting, resizeDrag == nil, !draggingMark, draft == nil, !editingText,
              resizing || (marks.isEmpty && undone.isEmpty) else { return }
        guard let rect = CaptureGeometry.nudge(selection, by: delta, resizing: resizing, within: panels.map(\.frame)) else { return }
        selection = rect
        fetch(near: CGPoint(x: rect.midX, y: rect.midY), debounced: true, preservingImage: resizing)
    }

    private func append(_ mark: CaptureMark) {
        let change = CaptureMarkChange(index: marks.count, before: nil, after: mark)
        marks.append(mark)
        record(change)
    }

    private func record(_ change: CaptureMarkChange) {
        changes.append(change)
        undone.removeAll()
        refresh()
    }

    private func beginText(at point: CGPoint, editing index: Int? = nil) {
        guard let panel = panels.first(where: { $0.frame.contains(point) }), let canvas = panel.contentView else { return }
        let landed = panel.convertPoint(fromScreen: point)
        let width = min(238, canvas.bounds.width - 12)
        let height: CGFloat = 26
        let field = NSTextField(frame: CGRect(x: min(landed.x, canvas.bounds.width - width - 6),
                                              y: min(max(6, landed.y - height / 2), canvas.bounds.height - height - 6),
                                              width: width, height: height))
        field.placeholderString = "输入文字，回车确认"
        field.font = .systemFont(ofSize: 14, weight: .medium)
        field.usesSingleLineMode = true
        field.delegate = self
        field.setAccessibilityLabel("截图标注文字")
        if let index { field.stringValue = marks[index].caption }
        canvas.addSubview(field)
        textPoint = index.map { marks[$0].start } ?? localPoint(point)
        editingMark = index
        textField = field
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
        if index != nil, let fieldEditor = field.currentEditor() {
            fieldEditor.selectedRange = NSRange(location: 0, length: (fieldEditor.string as NSString).length)
        }
        refresh()
    }

    @discardableResult
    func finishText(commit: Bool) -> Bool {
        guard let field = textField, let point = textPoint else { return true }
        if commit, (field.currentEditor() as? NSTextView)?.hasMarkedText() == true {
            message = "请先确认正在输入的文字。"
            refresh()
            return false
        }
        let value = (field.currentEditor()?.string ?? field.stringValue).trimmingCharacters(in: .whitespacesAndNewlines)
        let editing = editingMark
        textField = nil
        textPoint = nil
        editingMark = nil
        field.delegate = nil
        field.window?.makeFirstResponder(field.superview)
        field.removeFromSuperview()
        message = nil
        if commit, let editing {
            let old = marks[editing]
            if value.isEmpty { removeMark(at: editing) }
            else {
                var revised = old
                revised.caption = String(value.prefix(100))
                if revised != old {
                    marks[editing] = revised
                    record(CaptureMarkChange(index: editing, before: old, after: revised))
                }
            }
        } else if commit, !value.isEmpty {
            append(CaptureMark(tool: .text, start: point, end: point, caption: String(value.prefix(100)), color: markColor))
        }
        refresh()
        return true
    }

    private func localPoint(_ p: CGPoint) -> CGPoint {
        let clamped = CaptureGeometry.point(p, inside: selection)
        return CGPoint(x: (clamped.x - selection.minX) / previewScale.width,
                       y: (clamped.y - selection.minY) / previewScale.height)
    }

    private func displayRect(_ model: CGRect) -> CGRect {
        let scale = previewScale
        return CGRect(x: selection.minX + model.minX * scale.width, y: selection.minY + model.minY * scale.height,
                      width: model.width * scale.width, height: model.height * scale.height)
    }

    func setTool(_ newTool: MarkupTool) {
        guard resizeDrag == nil, !draggingMark, !choosesScrollRegion else { return }
        guard finishText(commit: true) else { return }
        closePicker()
        tool = newTool
        if newTool.isBorder { borderTool = newTool }
        selectedMark = nil
        message = nil
        updateToolSelection()
        refresh()
    }

    func setColor(_ newColor: CaptureColor) {
        guard resizeDrag == nil, !draggingMark, finishText(commit: true) else { return }
        closePicker()
        if let index = selectedMark, marks.indices.contains(index),
           marks[index].tool != .cover, !marks[index].isSealed {
            let old = marks[index]
            if old.color != newColor {
                var updated = old
                updated.color = newColor
                marks[index] = updated
                record(CaptureMarkChange(index: index, before: old, after: updated))
            }
            markColor = newColor
        } else {
            markColor = newColor
        }
        updateColorSwatch()
        refresh()
    }

    private func updateColorSwatch() {
        guard let colorButton else { return }
        let current = displayedColor
        colorButton.image = Self.colorSwatchImage(current, selected: false, size: 15)
        colorButton.toolTip = "标注颜色 · \(current.title)"
        colorButton.setAccessibilityValue(current.title)
        styleSelection(colorButton, on: picker == .color)
    }

    private static func colorSwatchImage(_ color: CaptureColor, selected: Bool, size: CGFloat) -> NSImage {
        let canvas = size + (selected ? 10 : 6)
        let image = NSImage(size: CGSize(width: canvas, height: canvas), flipped: false) { bounds in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let center = CGRect(x: (bounds.width - size) / 2, y: (bounds.height - size) / 2, width: size, height: size)
            if selected {
                ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.95))
                ctx.setLineWidth(1.6)
                ctx.strokeEllipse(in: center.insetBy(dx: -2.8, dy: -2.8))
            }
            ctx.setFillColor(color.strokeCGColor)
            ctx.fillEllipse(in: center)
            let ringAlpha: CGFloat = color == .obsidian ? 0.65 : 0.30
            ctx.setStrokeColor(CGColor(gray: 1, alpha: ringAlpha))
            ctx.setLineWidth(1.0)
            ctx.strokeEllipse(in: center.insetBy(dx: 0.5, dy: 0.5))
            return true
        }
        image.isTemplate = false
        return image
    }

    private func updateToolSelection() {
        for (kind, button) in toolButtons {
            button.state = kind == tool ? .on : .off
            styleSelection(button, on: kind == tool)
            button.setAccessibilityValue(kind == tool ? "已选择" : "未选择")
        }
        if let borderButton {
            borderButton.image = borderTool.borderGlyph.image()
            borderButton.state = tool.isBorder ? .on : .off
            styleSelection(borderButton, on: tool.isBorder)
            borderButton.setAccessibilityValue(borderTool.borderLabel)
            borderButton.toolTip = "\(borderTool.borderLabel) (R)"
        }
        if let borderPickerButton {
            styleSelection(borderPickerButton, on: picker == .border)
        }
        if let borderGroup {
            let active = tool.isBorder || picker == .border
            borderGroup.layer?.backgroundColor = NSColor.white.withAlphaComponent(active ? 0.08 : 0.04).cgColor
            borderGroup.layer?.borderColor = NSColor.white.withAlphaComponent(active ? 0.22 : 0.08).cgColor
        }
        updateColorSwatch()
    }

    private func styleSelection(_ button: CaptureHUDButton, on: Bool) {
        button.contentTintColor = on ? .white : NSColor.white.withAlphaComponent(0.84)
        button.fill = on ? NSColor.white.withAlphaComponent(0.18) : .clear
        if !button.title.isEmpty {
            button.attributedTitle = NSAttributedString(string: button.title, attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: on ? .semibold : .medium),
                .foregroundColor: on ? NSColor.white : NSColor.white.withAlphaComponent(0.88)
            ])
        }
    }

    @objc private func arrow() { setTool(.arrow) }
    @objc private func selectBorderToolAction() { selectBorderTool() }
    func selectBorderTool() { setTool(borderTool) }
    @objc private func cover() { setTool(.cover) }
    @objc private func text() { setTool(.text) }
    @objc private func number() { setTool(.number) }
    @objc private func toggleImageShadow() {
        guard phase == .editing, resizeDrag == nil, !draggingMark, finishText(commit: true) else { return }
        closePicker()
        imageShadow.toggle()
        if let shadowButton {
            styleSelection(shadowButton, on: imageShadow)
            shadowButton.setAccessibilityValue(imageShadow ? "已开启" : "已关闭")
        }
        message = nil
        refresh()
    }

    @objc func deleteSelectedMark() {
        guard !draggingMark, let selectedMark, selectedBounds != nil else { return }
        removeMark(at: selectedMark)
    }

    private func removeMark(at index: Int) {
        let removed = marks.remove(at: index)
        selectedMark = nil
        record(CaptureMarkChange(index: index, before: removed, after: nil))
    }

    private func positionDeleteButton() {
        guard !draggingMark, pickerView == nil, let mark = selectedBounds else {
            deleteButton?.isHidden = true
            return
        }
        let global = displayRect(mark)
        guard let panel = panels.first(where: { $0.frame.contains(CGPoint(x: global.midX, y: global.midY)) }),
              let canvas = panel.contentView else {
            deleteButton?.isHidden = true
            return
        }
        let control: CaptureHUDButton
        if let deleteButton { control = deleteButton }
        else {
            control = hudButton("删除标注 (Delete)", glyph: .close, action: #selector(deleteSelectedMark))
            control.appearance = NSAppearance(named: .darkAqua)
            control.fill = NSColor(white: 0.10, alpha: 0.96)
            control.layer?.borderColor = NSColor.white.withAlphaComponent(0.38).cgColor
            control.layer?.borderWidth = 1
            deleteButton = control
        }
        if control.superview !== canvas {
            control.removeFromSuperview()
            canvas.addSubview(control)
        }
        let local = panel.convertFromScreen(global)
        let size: CGFloat = 22
        let x = local.maxX + size + 5 <= canvas.bounds.maxX ? local.maxX + 4 : max(1, local.minX - size - 4)
        let y = min(canvas.bounds.maxY - size - 1, max(1, local.maxY - size))
        control.frame = CGRect(x: x, y: y, width: size, height: size)
        control.isHidden = false
    }

    @objc func undo() {
        guard resizeDrag == nil, !draggingMark, finishText(commit: true) else { return }
        closePicker()
        guard let change = changes.popLast() else { return }
        change.applying(to: &marks, forward: false)
        undone.append(change)
        selectedMark = nil
        message = nil
        refresh()
    }
    @objc func redo() {
        guard resizeDrag == nil, !draggingMark, finishText(commit: true) else { return }
        closePicker()
        guard let change = undone.popLast() else { return }
        change.applying(to: &marks, forward: true)
        changes.append(change)
        selectedMark = nil
        message = nil
        refresh()
    }
    @objc func reselect() {
        guard !editsPin, phase == .editing, resizeDrag == nil, !draggingMark else { return }
        finishText(commit: false)
        phase = .fetching
        snapshotTask = Task {
            let windows = await snapWindows()
            guard !Task.isCancelled, completion != nil else { return }
            resetSelection(windows: windows)
        }
    }

    private func resetSelection(windows: [CGRect]?) {
        clearToolbar()
        marks.removeAll(); changes.removeAll(); undone.removeAll(); draft = nil; image = nil; selection = .zero; message = nil
        selectedMark = nil
        imageRegion = .zero
        hoveredCorner = nil
        phase = .selecting
        if let windows { startSnapping(windows, at: NSEvent.mouseLocation) }
        refresh()
    }

    @objc private func cancelButton() { cancel() }
    @objc private func copyButton() { complete(.clipboard) }
    @objc private func saveButton() { complete(.file) }
    @objc private func pinButton() { complete(.pin) }
    @objc private func shelfButton() { complete(.shelf) }
    @objc private func translateButton() { complete(.translate) }

    func escape() {
        if exporting { cancel(); return }
        if closePicker() { return }
        if let markDrag {
            marks[markDrag.index] = markDrag.original
            self.markDrag = nil
            refresh()
        } else if let resizeDrag {
            selection = resizeDrag.region
            self.resizeDrag = nil
            hoveredCorner = nil
            toolbar?.isHidden = false
            refresh()
        } else if selectedMark != nil {
            selectedMark = nil
            refresh()
        } else { cancel() }
    }

    func complete(_ destination: CaptureDestination) {
        guard phase == .editing, resizeDrag == nil, !draggingMark, draft == nil, let image else { return }
        guard finishText(commit: true) else { return }
        closePicker()
        let size = markupSize, annotations = marks, shadow = imageShadow
        phase = .fetching
        toolbar?.isHidden = true
        message = "正在生成成品，Esc 取消"
        exportTask = Task { [weak self] in
            do {
                let (document, output) = try await CaptureWorker.shared.run {
                    let document = try CaptureEditDocument(image: image, size: size, marks: annotations, shadow: shadow)
                    return (document, try document.rendered())
                }
                guard let self, self.completion != nil, !Task.isCancelled else { return }
                try await self.deliver(output, document, destination)
                self.finish(.success(()))
            } catch {
                guard let self, self.completion != nil, !Task.isCancelled else { return }
                self.exportTask = nil
                self.phase = .editing
                self.toolbar?.isHidden = false
                self.message = destination == .file && !self.editsPin ? "保存失败，可改用复制。 " + error.localizedDescription : error.localizedDescription
                self.refresh()
            }
        }
        refresh()
    }

    private func clearToolbar() {
        closePicker()
        toolbar?.removeFromSuperview()
        toolbar = nil
        toolButtons.removeAll()
        undoButton = nil
        redoButton = nil
        shadowButton = nil
        formatButton = nil
        borderButton = nil
        borderPickerButton = nil
        borderGroup = nil
        colorButton = nil
    }

    private var formatTitle: String {
        Self.fileFormats.first(where: { $0.0 == fileFormat })?.1 ?? "PNG"
    }

    @discardableResult
    private func closePicker() -> Bool {
        guard let pickerView else { return false }
        pickerView.removeFromSuperview()
        self.pickerView = nil
        picker = nil
        pickerItems.removeAll()
        if let formatButton {
            styleSelection(formatButton, on: false)
            formatButton.fill = NSColor.white.withAlphaComponent(0.07)
        }
        updateToolSelection()
        refresh()
        return true
    }

    @objc private func selectFileFormat() { showPicker(.format) }
    @objc private func selectBorderShape() { showPicker(.border) }
    @objc private func selectMarkColor() { showPicker(.color) }

    private func showPicker(_ kind: Picker) {
        if picker == kind { closePicker(); return }
        closePicker()
        guard !draggingMark, finishText(commit: true) else { return }
        let anchorButton: CaptureHUDButton?
        switch kind {
        case .format: anchorButton = formatButton
        case .border: anchorButton = borderPickerButton ?? borderButton
        case .color: anchorButton = colorButton
        }
        guard let button = anchorButton, let canvas = button.window?.contentView else { return }
        let position = canvas.convert(button.bounds, from: button)

        let size: CGSize
        switch kind {
        case .color:
            size = CGSize(width: 16 + CGFloat(CaptureColor.allCases.count) * 30, height: 42)
        case .format:
            size = CGSize(width: 108, height: 12 + 30 * CGFloat(Self.fileFormats.count))
        case .border:
            size = CGSize(width: 108, height: 12 + 30 * CGFloat(MarkupTool.borders.count))
        }
        let x = min(max(8, position.midX - size.width / 2), canvas.bounds.maxX - size.width - 8)
        let above = position.maxY + 12
        let y = above + size.height <= canvas.bounds.maxY - 8 ? above : max(8, position.minY - size.height - 12)
        let list = hud(frame: CGRect(origin: CGPoint(x: x, y: y), size: size))
        let content = hudContent(of: list)
        switch kind {
        case .color:
            list.setAccessibilityLabel("标注颜色")
            let current = displayedColor
            pickerFocus = CaptureColor.allCases.firstIndex(of: current) ?? 0
            for (index, swatch) in CaptureColor.allCases.enumerated() {
                let item = CaptureHUDButton(frame: CGRect(x: 8 + CGFloat(index) * 30, y: 6, width: 30, height: 30))
                item.target = self
                item.action = #selector(applyPickerItem(_:))
                item.tag = index
                item.isBordered = false
                item.bezelStyle = .accessoryBarAction
                item.setButtonType(.momentaryPushIn)
                item.refusesFirstResponder = true
                item.imagePosition = .imageOnly
                item.image = Self.colorSwatchImage(swatch, selected: index == pickerFocus, size: 15)
                item.wantsLayer = true
                item.layer?.cornerRadius = 15
                item.toolTip = swatch.title
                item.setAccessibilityLabel(swatch.title)
                item.setAccessibilityValue(index == pickerFocus ? "已选择" : "未选择")
                content.addSubview(item)
                pickerItems.append(item)
            }
        case .format, .border:
            let options: [(String, CaptureGlyph?)]
            if kind == .format {
                options = Self.fileFormats.map { ($0.1, $0.0 == fileFormat ? .check : nil) }
                pickerFocus = Self.fileFormats.firstIndex(where: { $0.0 == fileFormat }) ?? 0
                list.setAccessibilityLabel("截图文件格式")
            } else {
                options = MarkupTool.borders.map { ($0.borderLabel, $0.borderGlyph) }
                pickerFocus = MarkupTool.borders.firstIndex(of: borderTool) ?? 0
                list.setAccessibilityLabel("边框形状")
            }
            for (index, option) in options.enumerated() {
                let item = hudButton(option.0, glyph: option.1, action: #selector(applyPickerItem(_:)), title: option.0)
                item.tag = index
                item.frame = CGRect(x: 6, y: size.height - 36 - CGFloat(index) * 30, width: size.width - 12, height: 28)
                content.addSubview(item)
                pickerItems.append(item)
                styleSelection(item, on: index == pickerFocus)
            }
        }
        canvas.addSubview(list)
        pickerView = list
        picker = kind
        if kind == .format { styleSelection(button, on: true) }
        updateToolSelection()
        hoverCorner(nil)
        refresh()
    }

    @objc private func applyPickerItem(_ sender: NSButton) {
        guard let picker, pickerItems.indices.contains(sender.tag) else { return }
        let tag = sender.tag
        closePicker()
        if picker == .border {
            setTool(MarkupTool.borders[tag])
            return
        }
        if picker == .color {
            setColor(CaptureColor.allCases[tag])
            return
        }
        fileFormat = Self.fileFormats[tag].0
        if let formatButton {
            formatButton.title = formatTitle
            formatButton.setAccessibilityValue(formatTitle)
            styleSelection(formatButton, on: false)
            formatButton.fill = NSColor.white.withAlphaComponent(0.07)
        }
    }

    func handlePickerKey(_ key: UInt16) -> Bool {
        guard pickerView != nil, let picker else { return false }
        switch key {
        case 53: closePicker()
        case 36, 76: applyPickerItem(pickerItems[pickerFocus])
        case 123, 126:
            pickerFocus = (pickerFocus - 1 + pickerItems.count) % pickerItems.count
            updatePickerFocus(for: picker)
        case 124, 125:
            pickerFocus = (pickerFocus + 1) % pickerItems.count
            updatePickerFocus(for: picker)
        default: break
        }
        return true
    }

    private func updatePickerFocus(for picker: Picker) {
        for (index, item) in pickerItems.enumerated() {
            if picker == .color {
                let swatch = CaptureColor.allCases[index]
                item.image = Self.colorSwatchImage(swatch, selected: index == pickerFocus, size: 15)
            } else {
                styleSelection(item, on: index == pickerFocus)
            }
        }
    }

    private func hudContent(of container: NSView) -> NSView {
        container.subviews.first ?? container
    }

    private func hud(frame: CGRect = .zero) -> NSView {
        let wrapper = NSView(frame: frame)
        wrapper.appearance = NSAppearance(named: .darkAqua)
        wrapper.wantsLayer = true
        wrapper.layer?.masksToBounds = false
        let shadow = NSShadow()
        shadow.shadowOffset = NSSize(width: 0, height: -6)
        shadow.shadowBlurRadius = 18
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.42)
        wrapper.shadow = shadow

        let opaque = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let surface: NSView
        if opaque {
            let solid = NSView(frame: wrapper.bounds)
            solid.wantsLayer = true
            solid.layer?.backgroundColor = NSColor(srgbRed: 0.11, green: 0.12, blue: 0.14, alpha: 1).cgColor
            surface = solid
        } else {
            let blur = NSVisualEffectView(frame: wrapper.bounds)
            blur.material = .hudWindow
            blur.blendingMode = .withinWindow
            blur.state = .active
            blur.appearance = NSAppearance(named: .darkAqua)
            blur.wantsLayer = true
            blur.layer?.backgroundColor = NSColor(srgbRed: 0.09, green: 0.10, blue: 0.12, alpha: 0.68).cgColor
            surface = blur
        }
        surface.autoresizingMask = [.width, .height]
        surface.layer?.cornerRadius = 13
        surface.layer?.masksToBounds = true
        surface.layer?.borderWidth = 1
        surface.layer?.borderColor = NSColor.white.withAlphaComponent(contrast ? 0.36 : 0.14).cgColor
        wrapper.addSubview(surface)
        return wrapper
    }

    private func hudButton(_ label: String, glyph: CaptureGlyph?, action: Selector, title: String = "") -> CaptureHUDButton {
        let button = CaptureHUDButton(frame: .zero)
        button.title = title
        button.target = self
        button.action = action
        button.image = glyph?.image()
        button.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        button.font = .systemFont(ofSize: 12, weight: .medium)
        button.bezelStyle = .accessoryBarAction
        button.isBordered = false
        button.setButtonType(.momentaryPushIn)
        button.refusesFirstResponder = true
        button.toolTip = label
        button.setAccessibilityLabel(label)
        button.wantsLayer = true
        button.layer?.cornerRadius = 8
        styleSelection(button, on: false)
        return button
    }

    private func attachToolbar(near point: CGPoint) {
        let panel = panels.first { $0.frame.contains(point) }
            ?? panels.max(by: { a, b in
                let lhs = a.frame.intersection(selection), rhs = b.frame.intersection(selection)
                return lhs.width * lhs.height < rhs.width * rhs.height
            })
        guard let panel, let canvas = panel.contentView else { return }
        let stack = NSStackView()
        let compact = panel.frame.width < 800
        let iconSize: CGFloat = compact ? 24 : 30
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = compact ? 1 : 4
        stack.edgeInsets = NSEdgeInsets(top: 7, left: compact ? 5 : 8, bottom: 7, right: compact ? 5 : 8)
        func control(_ label: String, _ glyph: CaptureGlyph?, _ selector: Selector, text: String = "", width: CGFloat? = nil) -> CaptureHUDButton {
            let button = hudButton(label, glyph: glyph, action: selector, title: text)
            NSLayoutConstraint.activate([button.widthAnchor.constraint(equalToConstant: width ?? iconSize),
                                         button.heightAnchor.constraint(equalToConstant: 30)])
            stack.addArrangedSubview(button)
            return button
        }
        func divider() {
            let line = NSView()
            line.wantsLayer = true
            line.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.14).cgColor
            NSLayoutConstraint.activate([line.widthAnchor.constraint(equalToConstant: 1),
                                         line.heightAnchor.constraint(equalToConstant: 18)])
            stack.addArrangedSubview(line)
        }
        if !choosesScrollRegion {
            toolButtons[.arrow] = control("画箭头 (A)", .arrow, #selector(arrow))

            let groupWidth: CGFloat = compact ? 38 : 45
            let mainWidth: CGFloat = compact ? 24 : 29
            let chevWidth: CGFloat = groupWidth - mainWidth - 1
            let group = NSView()
            group.wantsLayer = true
            group.layer?.cornerRadius = 8
            group.layer?.borderWidth = 1
            group.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([group.widthAnchor.constraint(equalToConstant: groupWidth),
                                         group.heightAnchor.constraint(equalToConstant: 30)])
            let mainShape = hudButton("边框形状", glyph: borderTool.borderGlyph, action: #selector(selectBorderToolAction))
            mainShape.frame = CGRect(x: 0, y: 0, width: mainWidth, height: 30)
            let splitLine = NSView(frame: CGRect(x: mainWidth, y: 7, width: 1, height: 16))
            splitLine.wantsLayer = true
            splitLine.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.12).cgColor
            let chevron = hudButton("选择其他形状", glyph: .disclosure, action: #selector(selectBorderShape))
            chevron.frame = CGRect(x: mainWidth + 1, y: 0, width: chevWidth, height: 30)
            group.addSubview(mainShape)
            group.addSubview(splitLine)
            group.addSubview(chevron)
            stack.addArrangedSubview(group)
            borderGroup = group
            borderButton = mainShape
            borderPickerButton = chevron

            toolButtons[.cover] = control("实心遮盖 (B)", .cover, #selector(cover))
            toolButtons[.text] = control("文字 (T)", .text, #selector(text))
            toolButtons[.number] = control("步骤序号 (N)", .number, #selector(number))

            let swatch = hudButton("标注颜色", glyph: nil, action: #selector(selectMarkColor))
            NSLayoutConstraint.activate([swatch.widthAnchor.constraint(equalToConstant: iconSize),
                                         swatch.heightAnchor.constraint(equalToConstant: 30)])
            stack.addArrangedSubview(swatch)
            colorButton = swatch

            divider()
            let shadow = control("图片阴影", .shadow, #selector(toggleImageShadow))
            styleSelection(shadow, on: imageShadow)
            shadow.setAccessibilityValue(imageShadow ? "已开启" : "已关闭")
            shadowButton = shadow
            undoButton = control("撤销上一次标注 (⌘Z)", .undo, #selector(undo))
            redoButton = control("重做上一次标注 (⇧⌘Z)", .redo, #selector(redo))
            divider()
        }
        if !editsPin { _ = control("重新框选", .reselect, #selector(reselect)) }
        if choosesScrollRegion {
            let start = control("开始长截图 (Return)", .scroll, #selector(copyButton), text: "开始长截图", width: 104)
            stylePrimary(start)
        } else if editsPin {
            let done = control("完成编辑 (Return)", nil, #selector(saveButton), text: "完成", width: 54)
            stylePrimary(done)
        } else {
            let format = control("保存格式", .disclosure, #selector(selectFileFormat), text: formatTitle, width: compact ? 48 : 60)
            format.imagePosition = .imageTrailing
            format.fill = NSColor.white.withAlphaComponent(0.07)
            format.setAccessibilityValue(formatTitle)
            formatButton = format
            _ = control("保存到设置的目录 (⌘S)", nil, #selector(saveButton), text: "保存", width: compact ? 36 : 42)
            let pin = control("钉图 (⌘P)", nil, #selector(pinButton), text: compact ? "" : "钉图", width: compact ? iconSize : 58)
            pin.image = NSImage(systemSymbolName: "pin", accessibilityDescription: nil)
            let shelf = control("放入暂存架 (⌘J)", nil, #selector(shelfButton), text: compact ? "" : "暂存架", width: compact ? iconSize : 72)
            shelf.image = NSImage(systemSymbolName: "tray.and.arrow.down", accessibilityDescription: nil)
            let translate = control("翻译截图文字 (⌘T)", nil, #selector(translateButton), text: compact ? "" : "翻译", width: compact ? iconSize : 58)
            translate.image = NSImage(systemSymbolName: "character.bubble", accessibilityDescription: nil)
            let copy = control("复制到剪贴板 (Return)", nil, #selector(copyButton), text: "复制", width: compact ? 40 : 48)
            stylePrimary(copy)
        }
        divider()
        let dismiss = control("取消 (Esc)", .close, #selector(cancelButton))
        dismiss.contentTintColor = NSColor(srgbRed: 1.0, green: 0.62, blue: 0.59, alpha: 0.92)
        dismiss.toolTip = "取消 (Esc)"

        let bar = hud()
        bar.setAccessibilityElement(false)
        let size = NSSize(width: ceil(stack.fittingSize.width), height: 44)
        let frame = CaptureGeometry.toolbarFrame(selection: selection, visible: panel.frame.intersection(panel.screen?.visibleFrame ?? panel.frame), size: size)
        bar.frame = panel.convertFromScreen(frame)
        let content = hudContent(of: bar)
        stack.frame = content.bounds
        stack.autoresizingMask = [.width, .height]
        content.addSubview(stack)
        canvas.addSubview(bar)
        toolbar = bar
        updateToolSelection()
    }

    private func stylePrimary(_ button: CaptureHUDButton) {
        button.fill = NSColor(srgbRed: 0.95, green: 0.96, blue: 0.98, alpha: 1)
        button.contentTintColor = NSColor(srgbRed: 0.08, green: 0.09, blue: 0.11, alpha: 1)
        button.attributedTitle = NSAttributedString(string: button.title, attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor(srgbRed: 0.08, green: 0.09, blue: 0.11, alpha: 1)
        ])
    }
}
