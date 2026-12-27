import AppKit
import ImageIO
import ScreenCaptureKit
import SwiftUI

MainActor.assumeIsolated {
    let suite = "local.quintbar.screenshot-tests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let tool = ScreenshotTool(prefs: defaults)
    precondition(!tool.hideWorkbench)
    tool.hideWorkbench = true
    tool.mode = .window
    tool.format = "jpg"
    tool.delay = 5
    tool.shadow = false
    tool.clipboard = true
    let restored = ScreenshotTool(prefs: defaults)
    precondition(restored.hideWorkbench)
    precondition(restored.mode == .window && restored.format == "jpg" && restored.delay == 5 && restored.clipboard)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("QuintBar 截图 " + UUID().uuidString)
    try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    tool.directory = folder
    let resolved = try! tool.verifiedDirectory()
    precondition(resolved.standardizedFileURL.path == folder.standardizedFileURL.path)
    var openCount = 0
    let recordOpen: ScreenshotTool.OpenURLs = { urls, app, configuration, _ in
        openCount += 1
        precondition(urls.count == 1 && urls[0].standardizedFileURL.path == folder.standardizedFileURL.path)
        precondition(Bundle(url: app)?.bundleIdentifier == "com.apple.finder" && configuration.activates)
    }
    tool.openDirectory(using: recordOpen)
    precondition(openCount == 1)
    try! FileManager.default.removeItem(at: folder)
    tool.openDirectory(using: recordOpen)
    precondition(tool.status.contains("不可用") && openCount == 1)
    try! Data().write(to: folder)
    tool.openDirectory(using: recordOpen)
    precondition(tool.status.contains("不可用") && openCount == 1)
    try! FileManager.default.removeItem(at: folder)
    try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    tool.openDirectory(using: recordOpen)
    precondition(openCount == 2 && tool.status.isEmpty)
    print("Open screenshot directory: verified real Finder bundle, exact selected folder, deletion, regular file replacement and recovery")
    let url = URL(fileURLWithPath: "/tmp/a b.png")
    for mode in CaptureMode.allCases {
        let options = CaptureOptions(mode: mode, format: "png", delay: 3, sound: false, shadow: false, cursor: true)
        let args = options.arguments(to: url)
        precondition(args.last == url.path && args.contains("-x"))
        switch mode {
        case .window: precondition(args.contains("-w") && args.contains("-o") && !args.contains("-C"))
        case .area, .scroll: precondition(args.contains("-s") && !args.contains("-m"))
        case .display: precondition(args.contains("-m") && args.contains("-C") && !args.contains("-i"))
        }
    }
    if CGPreflightScreenCaptureAccess() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let rect = NSRect(x: 20, y: 20, width: 168, height: 96)
        let target = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        target.backgroundColor = .systemTeal
        target.isReleasedWhenClosed = false
        target.orderBack(nil)
        target.displayIfNeeded()
        defer { target.orderOut(nil) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("fixture.png")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-o", "-l", String(target.windowNumber), file.path]
        try! process.run()
        process.waitUntilExit()
        precondition(process.terminationStatus == 0, "Could not capture controlled fixture window")
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let boardResult = try! CaptureOutput.deliver(file, folder: folder, board: board)
        precondition(boardResult == nil && NSImage(pasteboard: board) != nil)
        let saved = try! CaptureOutput.deliver(file, folder: folder, board: nil)!
        precondition(NSImage(contentsOf: saved) != nil && !FileManager.default.fileExists(atPath: file.path))
        print("Actual capture of fixture window, file delivery and private pasteboard passed")
    } else {
        print("Fixture-window capture skipped: test process lacks screen recording approval")
    }
    print("Capture modes, output arguments and persisted settings passed")
}

private func bitmap(width: Int, height: Int, color: CGColor) -> CGImage {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(color)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return context.makeImage()!
}

private func pixel(_ image: CGImage, x: Int, bottomY: Int) -> [UInt8] {
    let region = CGRect(x: x, y: image.height - bottomY - 1, width: 1, height: 1)
    let part = image.cropping(to: region)!
    var value = [UInt8](repeating: 0, count: 4)
    value.withUnsafeMutableBytes { bytes in
        let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(part, in: CGRect(x: 0,y: 0,width: 1,height: 1))
    }
    return value
}

private func isRed(_ p: [UInt8]) -> Bool { p[0] > 185 && p[1] < 100 && p[2] < 95 && p[3] == 255 }

private func checkCompressedRecall() throws {
    let base = bitmap(width: 1920, height: 1080, color: CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1))
    let size = CGSize(width: 960, height: 540)
    let box = CaptureMark(tool: .rectangle, start: CGPoint(x: 20, y: 20), end: CGPoint(x: 100, y: 100))
    let covered = CaptureMark(tool: .text, start: CGPoint(x: 302, y: 300), end: CGPoint(x: 302, y: 300), caption: "sample")
    let cover = CaptureMark(tool: .cover, start: CGPoint(x: 200, y: 200), end: CGPoint(x: 500, y: 400))
    let document = try CaptureEditDocument(image: base, size: size, marks: [box, covered, cover])
    let output = try document.rendered()
    let bytes = try CaptureRaster.encode(output, format: "png")
    let snapshot = CaptureResult(encodedPNG: bytes, image: output, mode: .area, format: "png",
                                 file: nil, displayID: nil, editDocument: document)
    let latest = try snapshot.compactForRecall()
    guard let compact = try latest.compressingBaseForRecall(), let doc = compact.editDocument else {
        fatalError("large edited screenshot was not compacted")
    }
    precondition(compact.id == snapshot.id && compact.revision == snapshot.revision && compact.encodedPNG == bytes)
    precondition(doc.image !== document.image && doc.size == size && doc.marks == document.marks)
    precondition(doc.marks[1].isSealed && !doc.marks[0].isSealed)
    let redacted = pixel(doc.image, x: 600, bottomY: 600)
    precondition(redacted == [0, 0, 0, 255], "recalled base must not contain previously covered pixels")
    let rendered = try doc.rendered()
    for (x, y) in [(40, 80), (600, 600), (900, 0)] {
        precondition(pixel(rendered, x: x, bottomY: y) == pixel(output, x: x, bottomY: y))
    }
    let tooLarge = try document.compressedBase(limit: 1)
    precondition(tooLarge == nil, "keep original on over-budget compression")
    let shadow = try CaptureEditDocument(image: base, size: size, shadow: true)
    let compactShadow = try shadow.compressedBase(limit: 8 * 1024 * 1024)
    precondition(compactShadow?.shadow == true && compactShadow?.size == size)
    print("Lossless recall preserves covered pixels, editable geometry, shadow, revision and exported PNG")
}

try checkCompressedRecall()

private func checkMarkup() throws {
    let leftScreen = CGRect(x: -120, y: -15, width: 120, height: 100)
    let rightScreen = CGRect(x: 0, y: 15, width: 160, height: 110)
    let selection = CGRect(x: -60, y: 25, width: 180, height: 40)
    let left = leftScreen.intersection(selection), right = rightScreen.intersection(selection)
    precondition(CaptureGeometry.sourceRect(left, screen: leftScreen) == CGRect(x: 60, y: 20, width: 60, height: 40))
    precondition(CaptureGeometry.sourceRect(right, screen: rightScreen) == CGRect(x: 0, y: 60, width: 120, height: 40))
    let white = bitmap(width: 60, height: 40, color: CGColor(gray: 1, alpha: 1))
    let blue = bitmap(width: 240, height: 80, color: CGColor(srgbRed: 0, green: 0.3, blue: 0.8, alpha: 1))
    let joined = try CaptureRaster.compose(tiles: [.init(rect: left, scale: 1, image: white),
                                                        .init(rect: right, scale: 2, image: blue)], in: selection)
    precondition(joined.width == 360 && joined.height == 80)
    precondition(pixel(joined, x: 55, bottomY: 30)[0] > 245 && pixel(joined, x: 280, bottomY: 30)[2] > 175)

    let box = CaptureMark(tool: .rectangle, start: .init(x: 7, y: 6), end: .init(x: 26, y: 16))
    let arrow = CaptureMark(tool: .arrow, start: .init(x: 72, y: 12), end: .init(x: 123, y: 12))
    let cover = CaptureMark(tool: .cover, start: .init(x: 135, y: 3), end: .init(x: 158, y: 24))
    let result = try CaptureRaster.render(image: joined, size: selection.size, marks: [box, arrow, cover])
    precondition(!isRed(pixel(joined, x: 40, bottomY: 12)))
    precondition(isRed(pixel(result, x: 40, bottomY: 12)) && isRed(pixel(result, x: 190, bottomY: 24)))
    precondition(!isRed(pixel(result, x: 40, bottomY: 65)) && !isRed(pixel(result, x: 190, bottomY: 55)))
    let margin = CaptureImageShadow.padding(at: 2)
    let withShadow = try CaptureImageShadow.adding(to: result, scale: 2)
    precondition(withShadow.width == result.width + 2 * margin && withShadow.height == result.height + 2 * margin)
    precondition(pixel(withShadow, x: margin + 282, bottomY: margin + 20) == [0, 0, 0, 255])
    let shade = pixel(withShadow, x: withShadow.width / 2, bottomY: margin - 8)
    precondition(shade[3] > 0 && shade[3] < 255 && pixel(withShadow, x: 0, bottomY: 0)[3] == 0)
    let tear = CaptureStepBadge.outline(in: CGRect(x: 0, y: 0, width: 28, height: 32))
    precondition(tear.contains(CGPoint(x: 14, y: 24)) && !tear.contains(CGPoint(x: 2, y: 2)))
    let sticker = CaptureMark(tool: .text, start: CGPoint(x: 295, y: 95), end: CGPoint(x: 295, y: 95),
                              caption: "文字贴近截图右边")
    let sheet = CGRect(x: 0, y: 0, width: 300, height: 200)
    let beforeMove = sticker.editableBounds(in: sheet)!
    let visibleAnchor = sticker.editableAnchor(in: sheet)!
    let dragged = sticker.translated(x: visibleAnchor.x - sticker.start.x - 24, y: visibleAnchor.y - sticker.start.y)
    precondition(abs(dragged.editableBounds(in: sheet)!.minX - (beforeMove.minX - 24)) < 0.01)
    let shapesBounds = CGRect(x: 0, y: 0, width: 180, height: 90)
    let ellipse = CaptureMark(tool: .ellipse, start: CGPoint(x: 18, y: 20), end: CGPoint(x: 76, y: 60))
    precondition(ellipse.hitTest(CGPoint(x: 47, y: 60), in: shapesBounds, tolerance: 6))
    precondition(!ellipse.hitTest(CGPoint(x: 47, y: 40), in: shapesBounds, tolerance: 6))
    precondition(!ellipse.hitTest(CGPoint(x: 18, y: 60), in: shapesBounds, tolerance: 6))
    precondition(arrow.hitTest(CGPoint(x: 94, y: 14), in: shapesBounds, tolerance: 6))
    precondition(!arrow.hitTest(CGPoint(x: 94, y: 22), in: shapesBounds, tolerance: 6))

    let concealed = CaptureMark(tool: .text, start: CGPoint(x: 137, y: 14),
                                end: CGPoint(x: 137, y: 14), caption: "私密")
    let outer = CaptureMark(tool: .rectangle, start: CGPoint(x: 129, y: 0), end: CGPoint(x: 169, y: 30))
    let inside = CaptureMark(tool: .arrow, start: CGPoint(x: 134, y: 10), end: CGPoint(x: 144, y: 10))
    let sealed = try CaptureEditDocument(image: joined, size: selection.size, marks: [box, outer, inside, concealed, cover])
    precondition(sealed.marks.map(\.isSealed) == [false, false, true, true, true])
    precondition(sealed.marks[4].covers(CGPoint(x: 141, y: 10)) &&
                 !sealed.marks[4].hitTest(CGPoint(x: 141, y: 10), in: shapesBounds, tolerance: 6))
    precondition(pixel(sealed.image, x: 282, bottomY: 20) == [0, 0, 0, 255])
    let reopened = try CaptureEditDocument(image: sealed.image, size: sealed.size, marks: Array(sealed.marks.dropFirst()))
    let reopenedImage = try reopened.rendered()
    precondition(pixel(reopenedImage, x: 282, bottomY: 20) == [0, 0, 0, 255])
    for color in CaptureBackgroundColor.allCases {
        let style = CaptureBackgroundStyle(padding: 24, cornerRadius: 0, shadow: false, palette: color)
        let layout = try CaptureBackgroundLayout(source: result, style: style)
        let rendered = try layout.compose(result, style: style)
        let rgb = color.rgb
        let outside = pixel(rendered, x: 3, bottomY: 3)
        precondition(abs(Int(outside[0]) - rgb.0) <= 1 && abs(Int(outside[1]) - rgb.1) <= 1
                        && abs(Int(outside[2]) - rgb.2) <= 1 && outside[3] == 255)
    }
    let screen = CGRect(x: -900, y: -400, width: 700, height: 500)
    let size = CGSize(width: 285, height: 40)
    let normal = CGRect(x: -770, y: -280, width: 350, height: 100)
    let bar = CaptureGeometry.toolbarFrame(selection: normal, visible: screen, size: size)
    precondition(screen.contains(bar) && bar.maxY < normal.minY)
    let low = CGRect(x: -899, y: -399, width: 110, height: 60)
    let inverted = CaptureGeometry.toolbarFrame(selection: low, visible: screen, size: size)
    precondition(screen.contains(inverted) && inverted.minY > low.maxY)

    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    for format in ["png", "jpg", "tiff"] {
        let file = try CaptureOutput.deliverEdited(result, format: format, folder: folder, board: nil)!
        let encoded = CGImageSourceCreateWithURL(file as CFURL, nil)!
        let decoded = CGImageSourceCreateImageAtIndex(encoded, 0, nil)!
        precondition(file.pathExtension == format && decoded.width == 360 && decoded.height == 80)
        let covered = pixel(decoded, x: 282, bottomY: 20)
        precondition(covered[0] < 8 && covered[1] < 8 && covered[2] < 8 && covered[3] == 255, "redaction not baked into " + format)
        precondition(isRed(pixel(decoded, x: 40, bottomY: 12)) && isRed(pixel(decoded, x: 190, bottomY: 24)))
    }
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let saved = try CaptureOutput.deliverEdited(result, format: "jpg", folder: folder, board: board)
    let png = board.data(forType: .png)!
    let pasted = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithData(png as CFData, nil)!, 0, nil)!
    precondition(saved == nil && NSImage(pasteboard: board) != nil && isRed(pixel(pasted, x: 190, bottomY: 24)))
    let document = NSTextView(frame: NSRect(x: 0, y: 0, width: 280, height: 100))
    document.isRichText = true
    document.importsGraphics = true
    precondition(document.readSelection(from: board), "AppKit rich-text paste rejected the copied image")
    let text = document.attributedString()
    precondition(text.length > 0 && text.attribute(.attachment, at: 0, effectiveRange: nil) != nil,
                 "Pasting did not create an image attachment in the blank rich-text document")
    print("Mixed-scale negative-origin composition, bottom-up Retina markup, toolbar bounds, PNG/JPEG/TIFF and pasteboard pixels passed")

    let label = CaptureMark(tool: .text, start: CGPoint(x: 30, y: 18), end: CGPoint(x: 30, y: 18), caption: "连接失败")
    let numbered = CaptureMark(tool: .number, start: CGPoint(x: 94, y: 20), end: CGPoint(x: 94, y: 20), caption: "1")
    let annotated = try CaptureRaster.render(image: result, size: selection.size, marks: [label, numbered])
    let darkRed = pixel(annotated, x: 65, bottomY: 24)
    precondition(darkRed[0] > 120 && darkRed[1] < 55 && darkRed[2] < 65)
    var style = CaptureBackgroundStyle(padding: 24, cornerRadius: 0, shadow: false)
    let layout = try CaptureBackgroundLayout(source: annotated, style: style)
    precondition(layout.width == 408 && layout.height == 128 && layout.content.origin == CGPoint(x: 24, y: 24))
    let dressed = try layout.compose(annotated, style: style)
    precondition(pixel(dressed, x: 24 + 282, bottomY: 24 + 20) == [0, 0, 0, 255])
    precondition(pixel(dressed, x: 2, bottomY: 2)[0] > 220 && pixel(dressed, x: 2, bottomY: 2)[3] == 255)
    style.widescreen = true
    let wideLayout = try CaptureBackgroundLayout(source: annotated, style: style)
    precondition(wideLayout.width * 9 == wideLayout.height * 16 && wideLayout.content.width == CGFloat(annotated.width))
    let preview = try wideLayout.compose(annotated, style: style, maxSide: 100)
    precondition(preview.width == 100 && preview.height == 56)
    let clear = bitmap(width: 32, height: 32, color: CGColor(gray: 0, alpha: 0))
    let jpg = try CaptureRaster.encode(clear, format: "jpg")
    let jpgSource = CGImageSourceCreateWithData(jpg as CFData, nil)!
    let flattened = CGImageSourceCreateImageAtIndex(jpgSource, 0, nil)!
    precondition(pixel(flattened, x: 10, bottomY: 10)[0] > 245, "JPEG transparency did not flatten on white")

    let resultA = CaptureResult(image: annotated, mode: .area, format: "png", file: nil, displayID: nil)
    let scratch = try CaptureDragFile(result: resultA)
    let fileMode = try FileManager.default.attributesOfItem(atPath: scratch.url.path)[.posixPermissions] as? NSNumber
    precondition(fileMode?.intValue == 0o600)
    let attached = try CaptureOutput.readImage(scratch.url)
    precondition(pixel(attached, x: 282, bottomY: 20) == [0, 0, 0, 255])
    scratch.finish(accepted: false)
    precondition(!FileManager.default.fileExists(atPath: scratch.url.deletingLastPathComponent().path))
    let savedImage = try CaptureOutput.save(annotated, format: "png", folder: folder)
    let resultWithFile = resultA.saving(to: savedImage)
    precondition(resultWithFile.id == resultA.id && resultWithFile.availableFile == savedImage)
    let savedDrag = try CaptureDragFile(result: resultWithFile)
    precondition(savedDrag.url != savedImage)
    precondition(FileManager.default.fileExists(atPath: savedImage.path))
    try Data("replaced".utf8).write(to: savedImage, options: .atomic)
    let locked = try CaptureOutput.readImage(savedDrag.url)
    precondition(pixel(locked, x: 282, bottomY: 20) == [0, 0, 0, 255])
    savedDrag.finish(accepted: false)
    let replacement = try CaptureDragFile(result: resultWithFile)
    precondition(resultWithFile.availableFile == nil && replacement.url != savedImage)
    replacement.finish(accepted: false)
    print("Text and counter rendered, background preserves the cover and dimensions, JPEG alpha is white, and drag output is protected")
}
try checkMarkup()

private func checkSnapTargets() {
    let primary = CGRect(x: 0, y: 0, width: 1200, height: 800)
    let left = CGRect(x: -900, y: -100, width: 900, height: 600)
    let above = CGRect(x: 0, y: 800, width: 900, height: 600)
    let outer = CGRect(x: 60, y: 70, width: 940, height: 650)
    let dialog = CGRect(x: 240, y: 360, width: 480, height: 220)
    let behind = dialog.insetBy(dx: 60, dy: 40)
    let split = CGRect(x: -220, y: 120, width: 260, height: 300)
    let targets = CaptureSnapTargets(screens: [left, primary, above], windows: [dialog, outer, behind, split])
    precondition(targets.target(at: .init(x: 420, y: 430)) == .init(rect: dialog, isScreen: false))
    precondition(targets.target(at: .init(x: 720, y: 430))?.rect == outer)
    precondition(targets.target(at: .init(x: 1100, y: 430)) == .init(rect: primary, isScreen: true))
    precondition(targets.target(at: .init(x: -120, y: 240))?.rect == split.intersection(left))
    precondition(targets.target(at: .init(x: 0, y: 240))?.rect == split.intersection(primary))
    precondition(targets.target(at: .init(x: -800, y: -20))?.rect == left)
    precondition(targets.target(at: .init(x: 50, y: 800))?.rect == primary)
    precondition(targets.target(at: .init(x: 50, y: 1400))?.rect == above)
    precondition(targets.target(at: .init(x: -500, y: 650)) == nil)
    let fallback = CaptureSnapTargets(screens: [primary], windows: [])
    precondition(fallback.target(at: .init(x: 80, y: 40)) == .init(rect: primary, isScreen: true))

    func candidate(_ quartz: CGRect, pid: pid_t = 77, level: Int = 0, alpha: Double = 1, onScreen: Bool = true) -> CGRect? {
        CaptureSnapTargets.windowRect([
            kCGWindowOwnerPID as String: pid, kCGWindowLayer as String: level, kCGWindowAlpha as String: alpha,
            kCGWindowIsOnscreen as String: onScreen, kCGWindowBounds as String: quartz.dictionaryRepresentation
        ], primaryTop: primary.maxY, excluding: 99)
    }
    let quartz = CGRect(x: -550, y: 480, width: 310, height: 270)
    precondition(candidate(quartz) == CGRect(x: -550, y: 50, width: 310, height: 270))
    precondition(candidate(CGRect(x: 120, y: -450, width: 310, height: 250), level: NSWindow.Level.modalPanel.rawValue)
                    == CGRect(x: 120, y: 1000, width: 310, height: 250))
    precondition(candidate(quartz, pid: 99) == nil && candidate(quartz, alpha: 0) == nil)
    let own: [String: Any] = [kCGWindowOwnerPID as String: pid_t(99), kCGWindowNumber as String: CGWindowID(240),
        kCGWindowLayer as String: 0, kCGWindowBounds as String: quartz.dictionaryRepresentation]
    precondition(CaptureSnapTargets.windowRect(own, primaryTop: primary.maxY, excluding: 99, including: [240]) == candidate(quartz))
    precondition(CaptureSnapTargets.windowRect(own, primaryTop: primary.maxY, excluding: 99, including: [241]) == nil)
    precondition(candidate(quartz, onScreen: false) == nil && candidate(quartz, level: -1) == nil)
    precondition(candidate(quartz, level: NSWindow.Level.statusBar.rawValue) == nil)
    precondition(candidate(CGRect(x: 0, y: 0, width: 2, height: 900)) == nil)
    func panel(_ frame: CGRect, _ level: NSWindow.Level, owner: pid_t = 77) -> CaptureSnapTargets.Window? {
        CaptureSnapTargets.window([
            kCGWindowOwnerPID as String: owner, kCGWindowNumber as String: CGWindowID(91),
            kCGWindowLayer as String: level.rawValue, kCGWindowBounds as String: frame.dictionaryRepresentation
        ], primaryTop: primary.maxY, screens: [left, primary, above], excluding: 99)
    }
    let drop = CGRect(x: 240, y: 27, width: 280, height: 360)
    let child = CGRect(x: 512, y: 175, width: 173, height: 115)
    let menu = panel(drop, .popUpMenu)!, submenu = panel(child, .popUpMenu)!
    do {
        precondition(menu.isMenu && submenu.isMenu)
        let list = CaptureSnapTargets(screens: [primary], windows: [submenu.rect, menu.rect, outer],
                                      menus: [submenu.rect, menu.rect])
        precondition(list.target(at: .init(x: 265, y: 792))?.rect == menu.rect)
        precondition(list.target(at: .init(x: 700, y: 792))?.isScreen == true)
        precondition(list.target(at: .init(x: 515, y: 550))?.rect == submenu.rect)
        precondition(list.target(at: .init(x: 311, y: 550))?.rect == menu.rect)
        precondition(list.target(at: .init(x: 207, y: 550))?.rect == outer)
        precondition(panel(drop, .statusBar)?.isMenu == true)
        precondition(panel(drop, .popUpMenu, owner: 99)?.ownID == 91)
        precondition(panel(drop, .normal, owner: 99) == nil)
        precondition(panel(drop, .screenSaver) == nil)
        precondition(panel(CGRect(x: 800, y: 0, width: 82, height: 30), .statusBar) == nil)
        precondition(panel(CGRect(x: 0, y: 0, width: 1200, height: 30), .mainMenu) == nil)
        precondition(panel(drop.offsetBy(dx: 0, dy: -600), .statusBar)?.isMenu == true)
        let scene = CaptureScene(windows: list.windows, menus: [submenu.rect, menu.rect])
        let region = scene.menuRegion(on: primary)!
        precondition(region.contains(submenu.rect) && region.contains(menu.rect) && primary.contains(region))
        precondition(scene.menuRegion(on: above) == nil && scene.menuRegion(on: left) == nil)
    }
    print("Snapshot z-order, dialog → window → display, filtering, global coordinates and display clipping passed")
}
checkSnapTargets()

@MainActor private func checkMenuPixels() async throws {
    let blue = CGColor(srgbRed: 0.05, green: 0.16, blue: 0.92, alpha: 1)
    let red = CGColor(srgbRed: 0.95, green: 0.12, blue: 0.10, alpha: 1)
    let area = CGRect(x: -160, y: 40, width: 140, height: 120)
    let menu = area.insetBy(dx: 24, dy: 20)
    let frozen = bitmap(width: 280, height: 240, color: blue)
    let scene = CaptureScene(windows: [menu], menus: [menu], tiles: [.init(rect: area, scale: 2, image: frozen)])
    var requested: [CGRect] = []
    func live(_ rect: CGRect) async throws -> CGImage {
        requested.append(rect)
        return bitmap(width: Int(rect.width * 2), height: Int(rect.height * 2), color: red)
    }
    let exact = try await scene.capture(menu, live: live)
    precondition(requested.isEmpty && exact.width == 184 && exact.height == 160)
    precondition(pixel(exact, x: 92, bottomY: 20)[2] > 200)
    let larger = area.insetBy(dx: -35, dy: -28)
    let expanded = try await scene.capture(larger, live: live)
    precondition(requested == [larger] && expanded.width == 420 && expanded.height == 352)
    precondition(isRed(pixel(expanded, x: 12, bottomY: 22)))
    precondition(pixel(expanded, x: 175, bottomY: 125)[2] > 200)
    let outside = menu.offsetBy(dx: 310, dy: 420)
    let other = try await scene.capture(outside, live: live)
    precondition(requested == [larger, outside] && isRed(pixel(other, x: 20, bottomY: 20)))
    print("Menu snapshot: click after dismissal, expanded selection, negative origin, Retina and unaffected live regions passed")

    // Full-screen WYSIWYG freeze must serve both single-display and cross-display crops without live capture.
    let leftFrame = CGRect(x: -100, y: 0, width: 100, height: 80)
    let rightFrame = CGRect(x: 0, y: 0, width: 100, height: 80)
    let frozenScene = CaptureScene(
        windows: [leftFrame, rightFrame],
        menus: [],
        tiles: [
            .init(rect: leftFrame, scale: 2, image: bitmap(width: 200, height: 160, color: blue)),
            .init(rect: rightFrame, scale: 2, image: bitmap(width: 200, height: 160, color: red))
        ],
        frozenFullScreen: true
    )
    var frozenLiveCalls = 0
    let frozenLive: (CGRect) async throws -> CGImage = { rect in
        frozenLiveCalls += 1
        return bitmap(width: Int(rect.width), height: Int(rect.height), color: CGColor(gray: 0, alpha: 1))
    }
    let singleCrop = try await frozenScene.capture(CGRect(x: 10, y: 10, width: 40, height: 30), live: frozenLive)
    precondition(frozenLiveCalls == 0 && singleCrop.width == 80 && singleCrop.height == 60 && isRed(pixel(singleCrop, x: 20, bottomY: 20)))
    let crossCrop = try await frozenScene.capture(CGRect(x: -30, y: 10, width: 60, height: 30), live: frozenLive)
    precondition(frozenLiveCalls == 0 && crossCrop.width == 120 && crossCrop.height == 60)
    precondition(pixel(crossCrop, x: 20, bottomY: 20)[2] > 200 && isRed(pixel(crossCrop, x: 100, bottomY: 20)))
    print("Full-screen WYSIWYG freeze: single-display and cross-display crops bypass live capture")
}

private func checkRepeatedAndScrollingCapture() throws {
    let left = CaptureDisplay(id: 4, frame: CGRect(x: -300, y: -40, width: 300, height: 290), scale: 1)
    let right = CaptureDisplay(id: 9, frame: CGRect(x: 0, y: 0, width: 320, height: 300), scale: 2)
    let rect = CGRect(x: -40, y: 12, width: 100, height: 40)
    let region = CaptureRegion(rect: rect, displays: [left, right])
    precondition(region.rect(for: [left, right]) == rect && region.rect(for: [right]) == nil)
    let rescaled = CaptureDisplay(id: right.id, frame: right.frame, scale: 1)
    precondition(region.rect(for: [left, rescaled]) == nil)
    precondition(CaptureDisplay.containingMost(of: rect, in: [left, right]) == right.id)
    let frames = [left.frame, right.frame]
    precondition(CaptureGeometry.nudge(rect, by: CGVector(dx: 1, dy: -1), resizing: false, within: frames)
                    == rect.offsetBy(dx: 1, dy: -1))
    precondition(CaptureGeometry.nudge(rect, by: CGVector(dx: 4, dy: 0), resizing: true, within: frames)?.width == 104)
    precondition(CaptureGeometry.nudge(rect, by: CGVector(dx: -101, dy: 0), resizing: true, within: frames) == nil)
    let clipped = CaptureGeometry.resize(rect, corner: .topLeft, by: CGVector(dx: 250, dy: -250), within: frames)
    precondition(clipped.width == 3 && clipped.height == 3 && clipped.maxX == rect.maxX && clipped.minY == rect.minY)
    let tiny = CGRect(x: 0, y: 0, width: 16, height: 16)
    precondition(CaptureGeometry.corner(at: CGPoint(x: 8, y: 8), in: tiny) == nil)
    precondition(CaptureGeometry.corner(at: CGPoint(x: -5, y: 17), in: tiny) == .topLeft)

    let frozen = bitmap(width: 40, height: 40, color: CGColor(srgbRed: 0.9, green: 0.1, blue: 0.1, alpha: 1))
    let fresh = bitmap(width: 60, height: 60, color: CGColor(srgbRed: 0.1, green: 0.2, blue: 0.9, alpha: 1))
    let original = CGRect(x: 11, y: 12, width: 20, height: 20)
    let expanded = CGRect(x: 6, y: 7, width: 30, height: 30)
    let resized = try CaptureRaster.reframe(frozen, from: original, to: expanded, adding: fresh)
    precondition(pixel(resized, x: 3, bottomY: 3)[2] > 200 && pixel(resized, x: 14, bottomY: 14)[0] > 200,
                 "Expansion should keep the frozen overlap and use new pixels around it")
    let cropped = try CaptureRaster.reframe(resized, from: expanded, to: original, adding: nil)
    precondition(cropped.width == frozen.width && cropped.height == frozen.height
                    && pixel(cropped, x: 6, bottomY: 6) == pixel(frozen, x: 6, bottomY: 6))
    let p3 = CGColorSpace(name: CGColorSpace.displayP3)!
    let canvas = try CaptureRaster.context(width: 40, height: 40, colorSpace: p3)
    canvas.setFillColor(CGColor(colorSpace: p3, components: [0.9, 0.15, 0.1, 1])!)
    canvas.fill(CGRect(x: 0, y: 20, width: 40, height: 20))
    canvas.setFillColor(CGColor(colorSpace: p3, components: [0.1, 0.2, 0.9, 1])!)
    canvas.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
    let wideColor = canvas.makeImage()!
    let upperHalf = CGRect(x: original.minX, y: original.midY, width: original.width, height: original.height / 2)
    let upperCrop = try CaptureRaster.reframe(wideColor, from: original, to: upperHalf, adding: nil)
    let wideExpanded = try CaptureRaster.reframe(wideColor, from: original, to: expanded, adding: fresh)
    precondition(upperCrop.colorSpace?.name == p3.name && wideExpanded.colorSpace?.name == p3.name)
    precondition(pixel(upperCrop, x: 4, bottomY: 4)[0] > 200)

    let first = try scrollingFixture(offset: 0)
    var capture = try VerticalCapture(first)
    let unchanged = try capture.append(first)
    precondition(unchanged == .unchanged)
    let next = try scrollingFixture(offset: 54)
    let matched = try capture.append(next)
    precondition(matched == .added(54), "Expected 54-pixel overlap shift, got \(matched)")
    let mismatched = try capture.append(scrollingFixture(offset: 27, salt: 3))
    precondition(mismatched == .uncertain)
    let last = try scrollingFixture(offset: 108)
    let lastMatch = try capture.append(last)
    precondition(lastMatch == .added(54))
    let backwards = try capture.append(next)
    precondition(backwards == .uncertain)
    let stitched = try capture.image()
    precondition(capture.count == 3 && stitched.height == 268 && stitched.width == 152)
    precondition(pixel(stitched, x: 52, bottomY: 267) == pixel(first, x: 52, bottomY: 159))
    for y in [3, 32, 53] {
        precondition(pixel(stitched, x: 52, bottomY: y) == pixel(last, x: 52, bottomY: y))
    }
    var stationary = try VerticalCapture(scrollingFixture(offset: 0, gradient: true))
    let flicker = try stationary.append(scrollingFixture(offset: 0, gradient: true, flicker: true))
    precondition(flicker == .uncertain && stationary.count == 1)
    print("Mixed-display nudge, layout-validated repeat, and vertical stitching with a fixed header and ambiguous frame rejection passed")
}

private func scrollingFixture(offset: Int, salt: Int = 0, gradient: Bool = false, flicker: Bool = false) throws -> CGImage {
    let width = 152, height = 160
    let context = try CaptureRaster.context(width: width, height: height)
    for row in 0..<height {
        let position = row + offset
        let value = gradient ? row + 35 : row < 12 ? 22
            : (position * position + 13 * position + 47 * salt * position) % 197 + 38
        context.setFillColor(CGColor(gray: CGFloat(value) / 255, alpha: 1))
        context.fill(CGRect(x: 0, y: height - row - 1, width: width, height: 1))
    }
    if flicker {
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 45, y: 2, width: 20, height: 4))
    }
    return context.makeImage()!
}

try checkRepeatedAndScrollingCapture()

@MainActor private final class CaptureFixtureView: NSView {
    override func draw(_ dirty: NSRect) {
        NSColor.white.setFill(); bounds.fill()
        NSColor(srgbRed: 0.93, green: 0.1, blue: 0.08, alpha: 1).setFill()
        NSRect(x: 0, y: bounds.midY, width: bounds.width/2, height: bounds.height/2).fill()
        NSColor(srgbRed: 0.05, green: 0.75, blue: 0.12, alpha: 1).setFill()
        NSRect(x: bounds.midX, y: 0, width: bounds.width/2, height: bounds.height/2).fill()
    }
}

@MainActor private func verifyActualRegion() async throws {
    guard CGPreflightScreenCaptureAccess(), let screen = NSScreen.main else {
        print("SC region fixture unavailable: capture permission or screen missing")
        return
    }
    let rect = NSRect(x: screen.visibleFrame.midX.rounded() - 80, y: screen.visibleFrame.midY.rounded() - 50,
                      width: 160, height: 100)
    let window = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: false)
    window.setFrame(rect, display: false)
    window.isReleasedWhenClosed = false
    window.isOpaque = true
    window.ignoresMouseEvents = true
    window.contentView = CaptureFixtureView(frame: NSRect(origin: .zero, size: rect.size))
    window.orderBack(nil)
    window.displayIfNeeded()
    defer { window.orderOut(nil); window.close() }
    try await Task.sleep(nanoseconds: 150_000_000)
    let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    guard let fixture = content.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }),
          let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
          let display = content.displays.first(where: { $0.displayID == id.uint32Value }) else {
        throw AreaCaptureError.displayChanged
    }
    // Include only the fixture: this check cannot capture the user's windows.
    let filter = SCContentFilter(display: display, including: [fixture])
    let crop = rect.insetBy(dx: 20, dy: 15)
    let tile = try await CaptureRaster.captureTile(crop, on: screen, filter: filter)
    let w = tile.image.width, h = tile.image.height
    precondition(w == Int(crop.width * screen.backingScaleFactor) && h == Int(crop.height * screen.backingScaleFactor))
    let red = pixel(tile.image, x: w/4, bottomY: 3*h/4), green = pixel(tile.image, x: 3*w/4, bottomY: h/4)
    precondition(isRed(red) && green[1] > 150 && green[0] < 90 && green[2] < 90,
                 "SC source crop mismatch; upper-left \(red), lower-right \(green)")
    print("Real ScreenCaptureKit partial-window crop and Retina orientation passed (\(w) × \(h) pixels)")
}

/// The red/green host and its blue sheet belong to this very process.
/// A solid magenta HUD above both must never be part of the returned pixels.
@MainActor private func checkSelfCapture() async throws {
    guard CGPreflightScreenCaptureAccess(), let screen = NSScreen.main,
          let primaryTop = NSScreen.screens.first?.frame.maxY else { throw AreaCaptureError.permission }
    let bounds = NSRect(x: floor(screen.visibleFrame.midX - 220), y: floor(screen.visibleFrame.midY - 140),
                        width: 440, height: 280)
    let host = NSWindow(contentRect: bounds, styleMask: [.titled], backing: .buffered, defer: false)
    host.level = .floating
    host.isReleasedWhenClosed = false
    host.contentView = CaptureFixtureView(frame: NSRect(origin: .zero, size: bounds.size))
    host.orderFrontRegardless()
    host.displayIfNeeded()
    defer { host.orderOut(nil); host.close() }
    try await Task.sleep(for: .milliseconds(150))
    let ids = CaptureSnapTargets.workbenchIDs(host)
    precondition(ids == [CGWindowID(host.windowNumber)])
    let windows = await CaptureSnapTargets.visibleWindows(primaryTop: primaryTop, including: ids)
    precondition(windows.contains(host.frame.integral), "host excluded from window snap")
    let overlay = NSPanel(contentRect: bounds, styleMask: [.borderless, .nonactivatingPanel],
                          backing: .buffered, defer: false)
    overlay.isReleasedWhenClosed = false
    overlay.level = .screenSaver
    overlay.backgroundColor = .magenta
    overlay.isOpaque = true
    overlay.ignoresMouseEvents = true
    overlay.orderFrontRegardless()
    defer { overlay.orderOut(nil); overlay.close() }
    try await Task.sleep(for: .milliseconds(120))
    let crop = bounds.insetBy(dx: 30, dy: 20)
    let image = try await CaptureRaster.capture(crop, excludingApp: getpid(), including: ids)
    let top = pixel(image, x: image.width / 4, bottomY: 3 * image.height / 4)
    let bottom = pixel(image, x: 3 * image.width / 4, bottomY: image.height / 4)
    precondition(isRed(top) && bottom[1] > 150 && bottom[0] < 90 && bottom[2] < 90,
                 "Own window pixels lost or HUD leaked: \(top), \(bottom)")
    let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 224, height: 118),
                         styleMask: [.titled], backing: .buffered, defer: false)
    sheet.isReleasedWhenClosed = false
    sheet.backgroundColor = .blue
    let colored = NSView(frame: sheet.contentLayoutRect)
    colored.wantsLayer = true
    colored.layer?.backgroundColor = NSColor.blue.cgColor
    sheet.contentView = colored
    host.beginSheet(sheet, completionHandler: nil)
    defer { host.endSheet(sheet); sheet.orderOut(nil) }
    try await Task.sleep(for: .milliseconds(460))
    let all = CaptureSnapTargets.workbenchIDs(host)
    precondition(all == ids.union([CGWindowID(sheet.windowNumber)]), "workbench sheet lost")
    let sheets = await CaptureSnapTargets.visibleWindows(primaryTop: primaryTop, including: all)
    let targets = CaptureSnapTargets(screens: [screen.frame], windows: sheets)
    precondition(targets.target(at: .init(x: sheet.frame.midX, y: sheet.frame.midY))?.rect == sheet.frame.integral,
                 "Sheet not first in snap order")
    let dialog = try await CaptureRaster.capture(sheet.frame.insetBy(dx: 40, dy: 40), excludingApp: getpid(), including: all)
    let blue = pixel(dialog, x: dialog.width / 2, bottomY: dialog.height / 2)
    precondition(blue[2] > 170 && blue[0] < 90 && blue[1] < 100, "Sheet missing or overlay leaked")
    print("Own workbench and sheet: front-to-back snap and actual pixels passed with opaque HUD excluded")
    overlay.orderOut(nil)
    let suite = "local.quintbar.capture.self." + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally(); prefs.removePersistentDomain(forName: suite) }
    let tool = ScreenshotTool(prefs: prefs, pasteboard: { board })
    tool.showsResultCard = false
    tool.sound = false
    var keeps: [Bool] = []
    tool.onBeginScreenOperation = { keep in keeps.append(keep); return keep ? host : nil }
    defer { tool.cancel() }
    func findCopy(in root: NSView) -> NSButton? {
        if let b = root as? NSButton, b.accessibilityLabel() == "复制到剪贴板 (Return)" { return b }
        return root.subviews.lazy.compactMap { findCopy(in: $0) }.first
    }
    func copySheet(repeatLast: Bool) async throws {
        if repeatLast { tool.repeatArea() } else { tool.captureArea() }
        let point = CGPoint(x: sheet.frame.midX, y: sheet.frame.midY)
        var canvas: NSView?
        for _ in 0..<150 {
            canvas = NSApp.windows.first { $0.isVisible && $0.level == .screenSaver && $0.frame.contains(point) }?.contentView
            if canvas != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        guard let canvas, let picker = canvas.window, host.isVisible, sheet.isVisible else { throw AreaCaptureError.image }
        if !repeatLast {
            for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(with: kind, location: picker.convertPoint(fromScreen: point), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: picker.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: kind == .leftMouseUp ? 0 : 1)!
                if kind == .leftMouseDown { canvas.mouseDown(with: event) } else { canvas.mouseUp(with: event) }
            }
        }
        for _ in 0..<300 where findCopy(in: canvas)?.isEnabled != true {
            try await Task.sleep(for: .milliseconds(10))
        }
        guard let copy = findCopy(in: canvas), copy.isEnabled else { throw AreaCaptureError.image }
        copy.performClick(nil)
        for _ in 0..<300 where tool.busy { try await Task.sleep(for: .milliseconds(10)) }
        guard !tool.busy, tool.lastRegion?.rect == sheet.frame.integral, host.isVisible, sheet.isVisible,
              let data = board.data(forType: .png), let png = NSBitmapImageRep(data: data)?.cgImage else {
            throw AreaCaptureError.image
        }
        let sample = pixel(png, x: png.width / 2, bottomY: png.height / 2)
        precondition(sample[2] > 170 && sample[0] < 90 && sample[1] < 100, "Copied the wrong layer")
    }
    try await copySheet(repeatLast: false)
    try await copySheet(repeatLast: true)
    tool.hideWorkbench = true
    tool.delay = 5
    tool.captureArea()
    tool.cancel()
    for _ in 0..<100 where tool.busy { try await Task.sleep(for: .milliseconds(10)) }
    precondition(keeps == [true, true, false] && !tool.busy, "Capture visibility option did not reach host")
    print("ScreenshotTool → select its own sheet → copy PNG → repeat selection and opt-out passed")
}

@MainActor private func checkSnapScreens() async throws {
    let screens = NSScreen.screens
    guard let first = screens.first else { throw AreaCaptureError.displayChanged }
    let editor = AreaCaptureEditor(windowFrames: { _ in [] }, snapshot: { _ in
        preconditionFailure("Previewing or cancelling must not capture pixels")
    }, deliver: { _, _, _ in preconditionFailure("Cancelled capture delivered an image") })
    let running = Task { try await editor.run() }
    for _ in 0..<100 where editor.snapPreview == nil { try await Task.sleep(for: .milliseconds(5)) }
    precondition(editor.snapPreview?.isScreen == true && editor.selection.isEmpty)
    for screen in screens {
        editor.hoverSelection(at: CGPoint(x: screen.frame.midX, y: screen.frame.midY))
        precondition(editor.snapPreview?.rect == screen.frame)
    }
    if let last = screens.last, last != first {
        let a = CGPoint(x: first.frame.midX, y: first.frame.midY)
        let b = CGPoint(x: last.frame.midX, y: last.frame.midY + 25)
        editor.beginDrag(a)
        editor.drag(b)
        precondition(editor.snapPreview == nil && editor.selection == CaptureGeometry.rect(between: a, and: b).integral)
    }
    editor.escape()
    do { try await running.value; preconditionFailure("Esc must cancel selection") }
    catch is CancellationError {}
    precondition(editor.snapPreview == nil)

    // Region-only callers must still require a real drag before taking action.
    let rect = CGRect(x: first.visibleFrame.midX - 120, y: first.visibleFrame.midY - 60, width: 240, height: 120).integral
    var picked: CGRect?
    let picker = AreaCaptureEditor(surfaces: { [(first, rect)] },
        windowFrames: { _ in preconditionFailure("Region pickers must not enumerate windows") },
        onSelectRegion: { picked = $0 }, deliver: { _, _, _ in preconditionFailure("Unexpected delivery") })
    let picking = Task { try await picker.run() }
    for _ in 0..<100 where !NSApp.windows.contains(where: { $0.isVisible && $0.frame == rect }) {
        try await Task.sleep(for: .milliseconds(5))
    }
    let a = CGPoint(x: rect.minX + 15, y: rect.minY + 12), b = CGPoint(x: rect.maxX - 15, y: rect.maxY - 12)
    picker.beginDrag(a); picker.endDrag(a)
    precondition(picked == nil && picker.phase == .selecting && picker.snapPreview == nil)
    picker.beginDrag(a); picker.endDrag(b)
    precondition(picked == CaptureGeometry.rect(between: a, and: b))
    try await picking.value
    print("Initial screen highlight, display switching, Esc cleanup and drag-only region selection passed")
}

@MainActor private func checkEditorWindow() async throws {
    guard let screen = NSScreen.main else { throw AreaCaptureError.displayChanged }
    let rect = NSRect(x: floor(screen.visibleFrame.midX - 270), y: floor(screen.visibleFrame.midY - 130), width: 540, height: 260)
    let start = CGPoint(x: rect.minX + 55, y: rect.minY + 80)
    let end = CGPoint(x: rect.maxX - 50, y: rect.maxY - 20)
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    var action: CaptureDestination?
    var copied = false
    let outer = rect.insetBy(dx: 30, dy: 25), dialog = rect.insetBy(dx: 140, dy: 80)
    var queries = 0
    var captures: [CGRect] = []
    let editor = AreaCaptureEditor(surfaces: { [(screen, rect)] }, windowFrames: { _ in
        queries += 1
        return queries == 1 ? [dialog, outer] : [outer]
    }, snapshot: { selection in
        captures.append(selection)
        return bitmap(width: Int(selection.width*2), height: Int(selection.height*2), color: CGColor(gray: 1, alpha: 1))
    }, deliver: { image, _, selected in
        action = selected
        copied = true
        _ = try CaptureOutput.deliverEdited(image, format: "png", folder: FileManager.default.temporaryDirectory, board: board)
    })
    func button(_ label: String, in root: NSView) -> NSButton? {
        if let b = root as? NSButton, b.accessibilityLabel() == label { return b }
        return root.subviews.lazy.compactMap { button(label, in: $0) }.first
    }
    let running = Task { try await editor.run() }
    try await Task.sleep(nanoseconds: 120_000_000)
    guard let panel = NSApp.windows.first(where: { $0.isVisible && $0.level == .screenSaver && $0.frame == rect }),
          let canvas = panel.contentView else { throw AreaCaptureError.image }
    func send(_ kind: NSEvent.EventType, _ point: CGPoint, clickCount: Int = 1) {
        let event = NSEvent.mouseEvent(with: kind, location: panel.convertPoint(fromScreen: point), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
                eventNumber: 1, clickCount: clickCount, pressure: kind == .leftMouseUp ? 0 : 1)!
        switch kind {
        case .mouseMoved: canvas.mouseMoved(with: event)
        case .leftMouseDown: canvas.mouseDown(with: event)
        case .leftMouseDragged: canvas.mouseDragged(with: event)
        default: canvas.mouseUp(with: event)
        }
    }
    func drag(_ a: CGPoint, _ b: CGPoint, clickCount: Int = 1) {
        send(.leftMouseDown, a, clickCount: clickCount)
        send(.leftMouseDragged, b, clickCount: clickCount)
        send(.leftMouseUp, b, clickCount: clickCount)
    }
    func waitForPhase(_ phase: AreaCaptureEditor.Phase) async throws {
        for _ in 0..<100 {
            if editor.phase == phase { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw AreaCaptureError.image
    }
    let center = CGPoint(x: dialog.midX, y: dialog.midY)
    let desktop = CGPoint(x: rect.minX + 10, y: rect.midY)
    send(.mouseMoved, center)
    precondition(editor.snapPreview?.rect == dialog && !editor.showsCorners && editor.selection.isEmpty)
    for index in 0..<500 {
        send(.mouseMoved, CGPoint(x: center.x + CGFloat(index % 80), y: center.y))
    }
    send(.mouseMoved, start)
    precondition(editor.snapPreview?.rect == outer)
    send(.mouseMoved, desktop)
    precondition(editor.snapPreview == .init(rect: rect, isScreen: true) && captures.isEmpty && queries == 1)
    // A coalesced mouse move can land just inside the dialog and drift out on release.
    let lip = CGPoint(x: dialog.maxX - 1, y: center.y)
    send(.leftMouseDown, lip)
    send(.mouseMoved, desktop)
    precondition(editor.snapPreview?.rect == dialog && editor.selection.isEmpty)
    send(.leftMouseUp, CGPoint(x: lip.x + 2, y: lip.y))
    try await waitForPhase(.editing)
    send(.mouseMoved, desktop)
    precondition(captures == [dialog] && editor.selection == dialog && editor.snapPreview == nil && editor.showsCorners)
    button("重新框选", in: canvas)!.performClick(nil)
    try await waitForPhase(.selecting)
    send(.mouseMoved, center)
    precondition(queries == 2 && editor.snapPreview?.rect == outer)
    send(.leftMouseDown, center)
    send(.leftMouseDragged, desktop)
    precondition(editor.snapPreview == nil)
    send(.leftMouseUp, center)
    precondition(editor.phase == .selecting && editor.snapPreview?.rect == outer && captures == [dialog])
    send(.leftMouseDown, desktop)
    send(.leftMouseUp, desktop)
    try await waitForPhase(.editing)
    precondition(captures == [dialog, rect] && editor.selection == rect)
    button("重新框选", in: canvas)!.performClick(nil)
    try await waitForPhase(.selecting)
    drag(start,end)
    try await waitForPhase(.editing)
    precondition(editor.image != nil && editor.selection == CaptureGeometry.rect(between: start, and: end))
    precondition(captures == [dialog, rect, editor.selection] && queries == 3)
    print("Hover without capture, click drift, screen click, fresh reselect, drag reversal and free selection passed")
    let initialRect = editor.selection
    for corner in CaptureGeometry.Corner.allCases {
        let handle = corner.point(in: initialRect)
        let x: CGFloat = corner.isLeft ? -12 : 12
        let y: CGFloat = corner.isTop ? 10 : -10
        let start = CGPoint(x: handle.x + (x < 0 ? -4 : 4), y: handle.y)
        precondition(editor.corner(at: start) == corner)
        drag(start, CGPoint(x: start.x + x, y: start.y + y))
        try await Task.sleep(for: .milliseconds(65))
        precondition(editor.selection.width == initialRect.width + 12 && editor.selection.height == initialRect.height + 10)
        precondition(editor.image?.width == Int((initialRect.width + 12) * 2))
        let end = corner.point(in: editor.selection)
        drag(end, handle)
        try await Task.sleep(for: .milliseconds(65))
        precondition(editor.selection == initialRect && editor.imageRegion == initialRect)
    }
    func arrowKey(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
        let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                   windowNumber: panel.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
                                   isARepeat: false, keyCode: code)!
        canvas.keyDown(with: key)
    }
    arrowKey(124)
    precondition(editor.selection == initialRect.offsetBy(dx: 1, dy: 0))
    arrowKey(123)
    arrowKey(124, .option)
    precondition(editor.selection.width == initialRect.width + 1)
    arrowKey(123, .option)
    try await Task.sleep(for: .milliseconds(160))
    precondition(editor.selection == initialRect && editor.image?.width == Int(initialRect.width * 2))
    let border = button("边框形状", in: canvas)!
    let shapePicker = button("选择其他形状", in: canvas)!
    let translateToolbarBtn = button("翻译截图文字 (⌘T)", in: canvas)!
    precondition(translateToolbarBtn.image != nil, "Translate button must be present in area capture toolbar")
    let rightClickEvent = NSEvent.mouseEvent(
        with: .rightMouseDown,
        location: panel.convertPoint(fromScreen: CGPoint(x: initialRect.midX, y: initialRect.midY)),
        modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: panel.windowNumber,
        context: nil,
        eventNumber: 2,
        clickCount: 1,
        pressure: 1
    )!
    let editingContextMenu = canvas.menu(for: rightClickEvent)
    precondition(editingContextMenu?.items.contains(where: { $0.title == "翻译图片…" }) == true,
                 "Area capture editing preview right-click menu must include 翻译图片…")
    let firstCopy = button("复制到剪贴板 (Return)", in: canvas)!
    let firstCancel = button("取消 (Esc)", in: canvas)!
    let toolbarRect = panel.convertToScreen(canvas.convert(firstCopy.bounds, from: firstCopy))
    let cancelRect = panel.convertToScreen(canvas.convert(firstCancel.bounds, from: firstCancel))
    precondition(toolbarRect.maxY < editor.selection.minY && rect.contains(toolbarRect),
                 "Toolbar copy button \(toolbarRect) outside \(rect) or overlapping \(editor.selection)")
    precondition(cancelRect.minX > toolbarRect.maxX, "Cancel button must sit on the far right of the toolbar")
    // Clicking the main shape button selects rectangle directly without opening the picker.
    border.performClick(nil)
    precondition(editor.tool == .rectangle && button("圆形", in: canvas) == nil)
    drag(CGPoint(x: start.x+12, y: start.y+15), CGPoint(x:start.x+115, y:start.y+58))
    precondition(editor.marks.count == 1 && editor.marks[0].color == .crimson && button("撤销上一次标注 (⌘Z)", in: canvas)!.isEnabled)
    // Switching color with nothing selected affects only future marks, not existing ones.
    button("标注颜色", in: canvas)!.performClick(nil)
    button("钴蓝", in: canvas)!.performClick(nil)
    precondition(editor.markColor == .cobalt && editor.marks[0].color == .crimson)
    // Selecting an existing mark and switching color recolors only that mark (undoable).
    let box = editor.marks[0]
    let boxEdge = CGPoint(x: start.x + 66, y: start.y + 15)
    drag(boxEdge, boxEdge)
    precondition(editor.selectedMark == 0)
    button("标注颜色", in: canvas)!.performClick(nil)
    button("翠青", in: canvas)!.performClick(nil)
    precondition(editor.marks[0].color == .teal)
    button("撤销上一次标注 (⌘Z)", in: canvas)!.performClick(nil)
    precondition(editor.marks[0].color == .crimson)
    button("标注颜色", in: canvas)!.performClick(nil)
    button("绯红", in: canvas)!.performClick(nil)
    precondition(editor.markColor == .crimson)
    drag(boxEdge, CGPoint(x: boxEdge.x + 14, y: boxEdge.y + 11))
    precondition(editor.marks == [box.translated(x: 14, y: 11)])
    button("撤销上一次标注 (⌘Z)", in: canvas)!.performClick(nil)
    precondition(editor.marks == [box])
    let marker = editor.marks[0].start
    let lower = CaptureGeometry.Corner.bottomLeft.point(in: initialRect)
    drag(lower, CGPoint(x: lower.x - 8, y: lower.y - 6))
    try await Task.sleep(for: .milliseconds(65))
    precondition(editor.marks.first?.start == CGPoint(x: marker.x + 8, y: marker.y + 6))
    let widened = CaptureGeometry.Corner.bottomLeft.point(in: editor.selection)
    drag(widened, lower)
    try await Task.sleep(for: .milliseconds(65))
    precondition(editor.marks.first?.start == marker && editor.selection == initialRect)
    let arrow = button("画箭头 (A)", in: canvas)!
    let undo = button("撤销上一次标注 (⌘Z)", in: canvas)!
    let redo = button("重做上一次标注 (⇧⌘Z)", in: canvas)!
    let copy = button("复制到剪贴板 (Return)", in: canvas)!
    undo.performClick(nil)
    precondition(editor.marks.isEmpty && !undo.isEnabled)
    redo.performClick(nil)
    precondition(editor.marks == [box] && redo.isEnabled)
    redo.performClick(nil)
    precondition(editor.marks == [box.translated(x: 14, y: 11)] && !redo.isEnabled)
    undo.performClick(nil)
    undo.performClick(nil)
    shapePicker.performClick(nil)
    precondition(button("圆形", in: canvas)?.image?.size == CGSize(width: 18, height: 18))
    arrowKey(125)
    arrowKey(36)
    precondition(editor.tool == .circle)
    let roundStart = CGPoint(x: start.x + 125, y: start.y + 72)
    drag(roundStart, CGPoint(x: roundStart.x + 63, y: roundStart.y + 38))
    let circle = editor.marks[0]
    precondition(circle.tool == .circle && circle.end.x - circle.start.x == circle.end.y - circle.start.y)
    let circleEdge = CGPoint(x: roundStart.x + 31.5, y: roundStart.y)
    drag(circleEdge, CGPoint(x: circleEdge.x + 10, y: circleEdge.y + 7))
    let movedCircle = circle.translated(x: 10, y: 7)
    precondition(editor.marks == [movedCircle])
    arrowKey(51)
    precondition(editor.marks.isEmpty)
    undo.performClick(nil)
    precondition(editor.marks == [movedCircle])
    redo.performClick(nil)
    precondition(editor.marks.isEmpty)
    shapePicker.performClick(nil)
    button("椭圆", in: canvas)!.performClick(nil)
    drag(roundStart, CGPoint(x: roundStart.x + 70, y: roundStart.y + 30))
    let oval = editor.marks[0]
    precondition(oval.tool == .ellipse && oval.end.x - oval.start.x == 70 && oval.end.y - oval.start.y == 30)
    drag(CGPoint(x: roundStart.x + 35, y: roundStart.y), CGPoint(x: roundStart.x + 35, y: roundStart.y))
    button("删除标注 (Delete)", in: canvas)!.performClick(nil)
    precondition(editor.marks.isEmpty)
    arrow.performClick(nil)
    drag(CGPoint(x:start.x+20, y:start.y+8), CGPoint(x:start.x+110, y:start.y+8))
    let initialArrow = editor.marks[0]
    let middle = CGPoint(x: start.x + 65, y: start.y + 8)
    drag(middle, CGPoint(x: middle.x + 12, y: middle.y + 21))
    precondition(editor.marks == [initialArrow.translated(x: 12, y: 21)])
    undo.performClick(nil)
    precondition(editor.marks == [initialArrow])
    let numbering = button("步骤序号 (N)", in: canvas)!
    precondition(numbering.title.isEmpty && numbering.image != nil)
    numbering.performClick(nil)
    precondition(editor.placementHint == "序号 1 · 点按画面放置")
    drag(CGPoint(x:start.x+130, y:start.y+52), CGPoint(x:start.x+130, y:start.y+52))
    drag(CGPoint(x:start.x+162, y:start.y+70), CGPoint(x:start.x+162, y:start.y+70))
    precondition(editor.marks.filter { $0.tool == .number }.map(\.caption) == ["1", "2"])
    let firstNumber = CGPoint(x: start.x + 130, y: start.y + 52)
    drag(firstNumber, CGPoint(x: firstNumber.x - 20, y: firstNumber.y + 8))
    precondition(editor.marks.filter { $0.tool == .number }.map(\.start) == [CGPoint(x: 110, y: 60), CGPoint(x: 162, y: 70)])
    undo.performClick(nil)
    precondition(editor.marks.filter { $0.tool == .number }.first?.start == CGPoint(x: 130, y: 52))
    redo.performClick(nil)
    precondition(editor.marks.filter { $0.tool == .number }.first?.start == CGPoint(x: 110, y: 60))
    undo.performClick(nil)
    undo.performClick(nil)
    drag(CGPoint(x:start.x+168, y:start.y+73), CGPoint(x:start.x+168, y:start.y+73))
    precondition(editor.marks.filter { $0.tool == .number }.map(\.caption) == ["1", "2"] && !redo.isEnabled)
    precondition(editor.placementHint == "序号 3 · 点按画面放置")
    drag(firstNumber, firstNumber)
    arrowKey(51)
    precondition(editor.marks.filter { $0.tool == .number }.map(\.caption) == ["2"] && editor.nextNumber == 3)
    undo.performClick(nil)
    let textTool = button("文字 (T)", in: canvas)!
    precondition(textTool.title.isEmpty && textTool.image != nil)
    textTool.performClick(nil)
    precondition(editor.placementHint == "文字 · 点按画面输入")
    drag(CGPoint(x:start.x+192, y:start.y+30), CGPoint(x:start.x+192, y:start.y+30))
    guard let field = canvas.subviews.compactMap({ $0 as? NSTextField }).first,
          let fieldEditor = field.currentEditor() as? NSTextView else {
        throw NSError(domain: "AnnotationTest", code: 1, userInfo: [NSLocalizedDescriptionKey: "Text creation failed to focus the inline field"])
    }
    fieldEditor.setMarkedText("zhong", selectedRange: NSRange(location: 5, length: 0),
                              replacementRange: NSRange(location: NSNotFound, length: 0))
    precondition(fieldEditor.hasMarkedText() && editor.editingText)
    let returnKey = #selector(NSResponder.insertNewline(_:))
    let whileComposing = field.delegate?.control?(field, textView: fieldEditor, doCommandBy: returnKey)
    precondition(whileComposing == false && !copied)
    button("画箭头 (A)", in: canvas)!.performClick(nil)
    precondition(editor.editingText && editor.tool == .text && editor.marks.last?.tool == .number)
    fieldEditor.unmarkText()
    fieldEditor.string = "中文 ABC"
    let confirmed = field.delegate?.control?(field, textView: fieldEditor, doCommandBy: returnKey)
    precondition(confirmed == true && editor.marks.last?.caption == "中文 ABC" && !copied)
    let originalText = editor.marks.last!
    let textAnchor = CGPoint(x: start.x + originalText.start.x + 8, y: start.y + originalText.start.y)
    let movedText = CGPoint(x: textAnchor.x + 24, y: textAnchor.y + 10)
    drag(textAnchor, movedText)
    precondition(editor.marks.last?.start == CGPoint(x: originalText.start.x + 24, y: originalText.start.y + 10))
    drag(movedText, movedText, clickCount: 2)
    guard let reopened = canvas.subviews.compactMap({ $0 as? NSTextField }).first,
          let reopenedEditor = reopened.currentEditor() as? NSTextView else {
        throw NSError(domain: "AnnotationTest", code: 2,
                      userInfo: [NSLocalizedDescriptionKey: "Double-click did not focus the existing text field (selected \(String(describing: editor.selectedMark)), editing \(String(describing: editor.editingMark)))"])
    }
    precondition(reopenedEditor.string == "中文 ABC")
    reopenedEditor.string = "修订 ABC"
    precondition(reopened.delegate?.control?(reopened, textView: reopenedEditor, doCommandBy: returnKey) == true)
    precondition(editor.marks.last?.caption == "修订 ABC")
    let delete = button("删除标注 (Delete)", in: canvas)!
    precondition(!delete.isHidden)
    delete.performClick(nil)
    precondition(editor.marks.last?.tool == .number)
    undo.performClick(nil)
    precondition(editor.marks.last?.caption == "修订 ABC")
    undo.performClick(nil)
    precondition(editor.marks.last?.caption == "中文 ABC")
    redo.performClick(nil)
    precondition(editor.marks.last?.caption == "修订 ABC")
    button("图片阴影", in: canvas)!.performClick(nil)
    let padding = CaptureImageShadow.padding(at: 2)
    precondition(editor.imageShadow && Int(editor.exportSize.width) == Int(initialRect.width) * 2 + padding * 2)
    copy.performClick(nil)
    try await running.value
    let png = board.data(forType: .png)!
    let image = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithData(png as CFData, nil)!, 0, nil)!
    precondition(action == .clipboard && isRed(pixel(image, x: padding + 128, bottomY: padding + 16)))
    precondition(image.width == Int(initialRect.width) * 2 + padding * 2)
    precondition(!panel.isVisible)
    print("Native shape picker, circle/ellipse drawing, edge hit testing, annotation history, Chinese composition and shadow export passed")
}

@MainActor private func checkResultWindows() async throws {
    guard CGPreflightScreenCaptureAccess(), NSScreen.main != nil else {
        print("Capture result window integration skipped: screen recording permission or display missing")
        return
    }
    let suite = "local.quintbar.capture-integration." + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    defer { prefs.removePersistentDomain(forName: suite) }
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    var long = false
    var lastRect: CGRect?
    var frameIndex = 0
    let tool = ScreenshotTool(prefs: prefs, pasteboard: { board }, snapshot: { rect in
        lastRect = rect
        frameIndex += 1
        if long { return try scrollingFixture(offset: frameIndex == 1 ? 0 : 54) }
        return bitmap(width: Int(rect.width * 2), height: Int(rect.height * 2),
                      color: CGColor(srgbRed: CGFloat(frameIndex) / 10, green: 0.5, blue: 0.8, alpha: 1))
    })
    tool.directory = folder

    func wait(_ message: String, _ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw NSError(domain: "CaptureIntegration", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
    func find(_ label: String, in view: NSView) -> NSButton? {
        if let button = view as? NSButton, button.title == label || button.accessibilityLabel() == label { return button }
        return view.subviews.lazy.compactMap { find(label, in: $0) }.first
    }
    func activeWindow(_ title: String) -> NSWindow? {
        NSApp.windows.first { $0.title == title && $0.isVisible }
    }
    func draw(in canvas: NSView, from start: CGPoint, to end: CGPoint) {
        func event(_ type: NSEvent.EventType, at point: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                               windowNumber: canvas.window!.windowNumber, context: nil, eventNumber: 1,
                               clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!
        }
        canvas.mouseDown(with: event(.leftMouseDown, at: start))
        if start != end { canvas.mouseDragged(with: event(.leftMouseDragged, at: end)) }
        canvas.mouseUp(with: event(.leftMouseUp, at: end))
    }
    func selectArea() async throws -> NSView {
        try await wait("Area selector unavailable") { NSApp.windows.contains { $0.level == .screenSaver && $0.isVisible } }
        let panel = NSApp.windows.first { $0.level == .screenSaver && $0.isVisible }!
        let canvas = panel.contentView!
        draw(in: canvas, from: CGPoint(x: 90, y: 155), to: CGPoint(x: 270, y: 275))
        return canvas
    }
    func press(_ label: String, in view: NSView) async throws {
        try await wait("Button missing: \(label)") { find(label, in: view)?.isEnabled == true }
        find(label, in: view)!.performClick(nil)
    }

    tool.captureArea()
    let first = try await selectArea()
    try await press("保存格式", in: first)
    try await press("JPEG", in: first)
    try await press("保存到设置的目录 (⌘S)", in: first)
    try await wait("First capture did not complete") { !tool.busy }
    let firstID = tool.recent?.id
    let firstFile = tool.recent!.availableFile!
    precondition(firstFile.pathExtension == "jpg" && tool.format == "png")
    let savedSource = CGImageSourceCreateWithURL(firstFile as CFURL, nil)!
    precondition((CGImageSourceGetType(savedSource) as String?) == "public.jpeg")
    let moved = folder.appendingPathComponent("moved.jpg")
    try FileManager.default.moveItem(at: firstFile, to: moved)
    let firstCard = activeWindow("截图结果")!.contentView!
    try await press("Finder", in: firstCard)
    precondition(find("保存", in: firstCard) != nil && tool.recent?.availableFile == nil)
    let children = try FileManager.default.contentsOfDirectory(atPath: folder.path)
    precondition(children == [moved.lastPathComponent])
    tool.captureArea()
    let second = try await selectArea()
    try await press("边框形状", in: second)
    draw(in: second, from: CGPoint(x: 107, y: 210), to: CGPoint(x: 154, y: 247))
    try await press("复制到剪贴板 (Return)", in: second)
    try await wait("Second capture did not complete") { !tool.busy }
    precondition(tool.recent?.id != firstID && tool.recent?.file == nil && board.data(forType: .png) != nil)
    let originalMarks = tool.recent?.editDocument?.marks
    precondition(originalMarks?.map(\.tool) == [.rectangle])
    let originallyCopied = board.data(forType: .png)
    let secondID = tool.recent?.id
    var translatedCaptures: [(Int, Int, String)] = []
    tool.onTranslateImage = { image, title in
        translatedCaptures.append((image.width, image.height, title))
    }
    let card = activeWindow("截图结果")!
    precondition(!card.canBecomeKey && !card.canBecomeMain)
    precondition(find("翻译", in: card.contentView!) != nil, "Capture result card must show bottom 翻译 button")
    let cardRightClick = NSEvent.mouseEvent(with: .rightMouseDown, location: CGPoint(x: 32, y: 72), modifierFlags: [],
                                            timestamp: 0, windowNumber: card.windowNumber, context: nil,
                                            eventNumber: 3, clickCount: 1, pressure: 1)!
    let cardMenu = card.contentView!.menu(for: cardRightClick)
    precondition(cardMenu?.items.contains(where: { $0.title == "翻译图片…" }) == true,
                 "Capture result card right-click menu must include 翻译图片…")
    try await press("钉图", in: card.contentView!)
    let pin = activeWindow("截图参考")!
    let originalFrame = pin.frame
    precondition(tool.pinnedCount == 1 && !pin.canBecomeKey && !pin.styleMask.contains(.titled))
    precondition(pin.contentView is CapturePinView)
    let pinView = pin.contentView!
    let pinRightClick = NSEvent.mouseEvent(with: .rightMouseDown, location: CGPoint(x: 20, y: 20), modifierFlags: [],
                                           timestamp: 0, windowNumber: pin.windowNumber, context: nil,
                                           eventNumber: 4, clickCount: 1, pressure: 1)!
    let pinMenu = pinView.menu(for: pinRightClick)
    guard let pinTranslateIdx = pinMenu?.items.firstIndex(where: { $0.title == "翻译图片…" }) else {
        throw NSError(domain: "CaptureIntegration", code: 91,
                      userInfo: [NSLocalizedDescriptionKey: "Pinned screenshot right-click menu missing 翻译图片…"])
    }
    pinMenu?.performActionForItem(at: pinTranslateIdx)
    precondition(translatedCaptures.count == 1, "Pinned screenshot 翻译图片… menu item must trigger onTranslateImage")
    func pinEvent(_ type: NSEvent.EventType, _ point: CGPoint, clickCount: Int = 1) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                           timestamp: 0, windowNumber: pin.windowNumber, context: nil, eventNumber: 1, clickCount: clickCount, pressure: 1)!
    }
    let pinGrip = CGPoint(x: pinView.bounds.maxX - 7, y: 7)
    pinView.mouseDown(with: pinEvent(.leftMouseDown, pinGrip))
    pinView.mouseDragged(with: pinEvent(.leftMouseDragged, CGPoint(x: pinGrip.x - 28, y: pinGrip.y + 18)))
    pinView.mouseUp(with: pinEvent(.leftMouseUp, pinGrip))
    let reducedPin = pin.frame
    precondition(reducedPin.width < originalFrame.width && abs(reducedPin.maxY - originalFrame.maxY) < 2)
    let leftGrip = CGPoint(x: 7, y: 7)
    pinView.mouseDown(with: pinEvent(.leftMouseDown, leftGrip))
    pinView.mouseDragged(with: pinEvent(.leftMouseDragged, CGPoint(x: -30, y: -22)))
    pinView.mouseUp(with: pinEvent(.leftMouseUp, leftGrip))
    let resizedPin = pin.frame
    precondition(resizedPin.width > reducedPin.width && abs(resizedPin.maxX - reducedPin.maxX) < 2)
    precondition(abs(resizedPin.width / resizedPin.height - originalFrame.width / originalFrame.height) < 0.04)
    let selected = tool.lastRegion?.rect
    let beforeRepeat = frameIndex
    tool.repeatArea()
    let pendingBoard = board.changeCount
    try await wait("Repeat did not acquire the previously selected rectangle") { frameIndex > beforeRepeat }
    precondition(lastRect == selected && !pin.isVisible && activeWindow("截图结果") == nil)
    tool.cancel()
    try await wait("Cancellation did not restore windows") { !tool.busy }
    precondition(pin.isVisible && pin.frame == resizedPin && tool.recent?.id == secondID && board.changeCount == pendingBoard)

    try await press("背景…", in: activeWindow("截图结果")!.contentView!)
    let backgroundDuringPinEdit = activeWindow("截图背景")!
    let backgroundHost = backgroundDuringPinEdit.contentView as! NSHostingView<CaptureBackgroundView>
    let originalBackground = backgroundHost.rootView.source.image
    precondition(pixel(originalBackground, x: 80, bottomY: 36) != [0, 0, 0, 255])
    let pinCenter = CGPoint(x: pinView.bounds.midX, y: pinView.bounds.midY)
    pinView.mouseMoved(with: pinEvent(.mouseMoved, pinCenter))
    precondition(find("编辑钉图", in: pinView)?.isHiddenOrHasHiddenAncestor == false)
    try await press("编辑钉图", in: pinView)
    try await wait("Pinned screenshot editor did not open") { activeWindow("编辑钉图") != nil }
    precondition(tool.busy && !pin.isVisible && !backgroundDuringPinEdit.isVisible && frameIndex == beforeRepeat + 1)
    let pinEditor = activeWindow("编辑钉图")!.contentView!
    try await press("文字 (T)", in: pinEditor)
    let center = CGPoint(x: pinEditor.bounds.midX, y: pinEditor.bounds.midY)
    draw(in: pinEditor, from: center, to: center)
    guard let label = pinEditor.subviews.compactMap({ $0 as? NSTextField }).first,
          let labelEditor = label.currentEditor() as? NSTextView else {
        throw NSError(domain: "CaptureIntegration", code: 2, userInfo: [NSLocalizedDescriptionKey: "Pin text field did not receive focus"])
    }
    labelEditor.string = "钉图补充"
    precondition(label.delegate?.control?(label, textView: labelEditor, doCommandBy: #selector(NSResponder.insertNewline(_:))) == true)
    try await press("实心遮盖 (B)", in: pinEditor)
    draw(in: pinEditor, from: CGPoint(x: center.x - 125, y: center.y - 90),
         to: CGPoint(x: center.x - 66, y: center.y - 56))
    try await press("完成编辑 (Return)", in: pinEditor)
    try await wait("Editing did not restore the original pin") { !tool.busy && pin.isVisible }
    let edited = tool.recent!
    precondition(edited.id == secondID && edited.isEdited && Array(edited.editDocument!.marks.dropLast(2)) == originalMarks)
    precondition(edited.editDocument?.marks.contains(where: { $0.caption == "钉图补充" }) == true && edited.file == nil)
    precondition(pin.frame == resizedPin && pin.contentView === pinView && tool.pinnedCount == 1)
    precondition(board.changeCount == pendingBoard && board.data(forType: .png) == originallyCopied)
    precondition(activeWindow("截图背景") === backgroundDuringPinEdit
                 && backgroundHost.rootView.source.id == edited.id
                 && backgroundHost.rootView.source.image.width == edited.image.width
                 && backgroundHost.rootView.source.image.height == edited.image.height)
    precondition(pixel(backgroundHost.rootView.source.image, x: 80, bottomY: 36) == [0, 0, 0, 255])
    backgroundDuringPinEdit.close()
    try await wait("Closing background did not return to the edited result") {
        !tool.ownsBackgroundFocus && activeWindow("截图结果") != nil
    }

    pinView.mouseDown(with: pinEvent(.leftMouseDown, pinCenter, clickCount: 2))
    try await wait("Double-click did not reopen the pin editor") { activeWindow("编辑钉图") != nil }
    let reopenedEditor = activeWindow("编辑钉图")!.contentView!
    try await press("图片阴影", in: reopenedEditor)
    try await press("取消 (Esc)", in: reopenedEditor)
    try await wait("Cancel did not restore the edited pin") { !tool.busy && pin.isVisible }
    precondition(tool.recent?.editDocument?.shadow == false && pin.frame == resizedPin)
    pinView.mouseMoved(with: pinEvent(.mouseMoved, pinCenter))
    try await press("复制钉图", in: pinView)
    let updatedPNG = try CaptureRaster.encode(edited.image, format: "png")
    precondition(updatedPNG != originallyCopied && board.data(forType: .png) == updatedPNG)

    let beforeBackground = activeWindow("截图结果")!
    try await press("背景…", in: beforeBackground.contentView!)
    let background = activeWindow("截图背景")!
    precondition(background.canBecomeKey && !background.canBecomeMain && background.styleMask.contains(.nonactivatingPanel))
    precondition(tool.ownsBackgroundFocus && !beforeBackground.isVisible)
    background.close()
    try await wait("Closing background did not restore the same result card") {
        activeWindow("截图结果") === beforeBackground && !tool.ownsBackgroundFocus
    }
    tool.closePins()
    precondition(tool.pinnedCount == 0 && !pin.isVisible)

    let unchanged = board.changeCount
    var staged: CaptureResult?
    var started = 0
    tool.onBeginScreenOperation = { keep in precondition(keep); started += 1; return nil }
    tool.onStageCaptureToShelf = { result, _ in staged = result }
    tool.isOnShelf = { result in staged?.revision == result.revision }
    tool.captureArea()
    let shelfCanvas = try await selectArea()
    try await press("暂存架", in: shelfCanvas)
    try await wait("Direct staging did not complete") { !tool.busy }
    precondition(staged != nil && staged?.revision == tool.recent?.revision)
    precondition(board.changeCount == unchanged && tool.recent?.file == nil)
    tool.captureArea()
    let direct = try await selectArea()
    try await press("钉图", in: direct)
    try await wait("Direct pin did not complete") { !tool.busy && tool.pinnedCount == 1 }
    precondition(board.changeCount == unchanged && tool.recent?.file == nil && started == 2)
    staged = tool.recent
    tool.closePins(asking: true)
    precondition(tool.pinnedCount == 0)
    tool.captureArea()
    let translateCanvas = try await selectArea()
    let beforeDirectTranslate = translatedCaptures.count
    try await press("翻译截图文字 (⌘T)", in: translateCanvas)
    try await wait("Direct translate did not complete") { !tool.busy }
    precondition(translatedCaptures.count == beforeDirectTranslate + 1,
                 "Area capture bottom toolbar 翻译 must invoke onTranslateImage")
    precondition(activeWindow("截图结果") == nil,
                 "Direct translate from area capture toolbar must not leave duplicate result card open")
    precondition(board.changeCount == unchanged, "Direct translate must not overwrite pasteboard")
    print("Direct pin, direct shelf, direct translate, unchanged pasteboard and no duplicate close prompt passed")

    long = true
    frameIndex = 0
    tool.directory = folder.appendingPathComponent("invalid directory", isDirectory: true)
    tool.captureScrollingArea()
    let picker = try await selectArea()
    try await press("开始长截图 (Return)", in: picker)
    try await wait("Scrolling session did not show") { activeWindow("滚动长截图") != nil }
    let scrolling = activeWindow("滚动长截图")!.contentView!
    precondition(find("翻译", in: scrolling) != nil, "Scrolling capture panel must show bottom 翻译 button")
    try await press("采集下一段", in: scrolling)
    try await wait("Second segment was not captured") { frameIndex == 2 }
    let beforeFailedSave = board.changeCount
    try await press("保存", in: scrolling)
    precondition(tool.busy && activeWindow("滚动长截图") != nil && board.changeCount == beforeFailedSave)
    try await press("复制", in: scrolling)
    try await wait("Scrolling capture did not finish") { !tool.busy }
    precondition(tool.recent?.mode == .scroll && tool.recent?.image.height == 214 && tool.recent?.image.width == 152)
    tool.showsResultCard = false
    print("ScreenshotTool save/copy, Quick Access, in-place pin editing and cancellation, latest pin copy, background and scrolling passed")
}

Task { @MainActor in
    do {
        try await checkMenuPixels()
        try await verifyActualRegion()
        if CommandLine.arguments.contains("--self-capture") { try await checkSelfCapture() }
        if CommandLine.arguments.contains("--editor-window") {
            try await checkSnapScreens()
            try await checkEditorWindow()
            try await checkResultWindows()
        }
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("Capture integration check failed: \(error)\n".utf8))
        exit(1)
    }
}
NSApplication.shared.run()
