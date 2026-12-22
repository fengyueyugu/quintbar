// This optional smoke test uses a short-lived, synthetic card in a second process.
// The selected rectangle lies entirely within that card; normal user windows are never requested for export.
import AppKit
import ImageIO
import ScreenCaptureKit

private let rect = CGRect(x: NSScreen.main!.visibleFrame.midX.rounded() - 250,
                          y: NSScreen.main!.visibleFrame.midY.rounded() - 130, width: 500, height: 260)
private let menuCard = CGRect(x: NSScreen.screens[0].frame.midX.rounded() - 270,
                              y: NSScreen.screens[0].frame.maxY - 410, width: 540, height: 360)

private final class Card: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.setFill(); bounds.fill()
        NSColor(srgbRed: 0.09, green: 0.27, blue: 0.30, alpha: 1).setFill()
        NSRect(x: 0, y: bounds.midY, width: bounds.width, height: bounds.height/2).fill()
        ("样本订单" as NSString).draw(at: .init(x: 55, y: 183), withAttributes: [
            .foregroundColor: NSColor.white, .font: NSFont.systemFont(ofSize: 20, weight: .semibold)
        ])
        ("本地验收专用" as NSString).draw(at: .init(x: 55, y: 156), withAttributes: [
            .foregroundColor: NSColor(white: 0.9, alpha: 1), .font: NSFont.systemFont(ofSize: 12)
        ])
        ("订单编号" as NSString).draw(at: .init(x: 65, y: 95), withAttributes: [
            .foregroundColor: NSColor.black, .font: NSFont.systemFont(ofSize: 14)
        ])
        ("QUINTBAR-DEMO-0421" as NSString).draw(at: .init(x: 148, y: 95), withAttributes: [
            .foregroundColor: NSColor.black, .font: NSFont.monospacedSystemFont(ofSize: 14, weight: .medium)
        ])
    }
}

@MainActor private func checkMixedDisplays() async throws {
    let screens = NSScreen.screens
    var pair: (NSScreen, NSScreen, CGRect)?
    for left in screens {
        for right in screens where right.backingScaleFactor != left.backingScaleFactor {
            let overlap = left.visibleFrame.intersection(
                right.visibleFrame.offsetBy(dx: left.visibleFrame.maxX - right.visibleFrame.minX - 1, dy: 0)
            )
            if abs(left.frame.maxX - right.frame.minX) < 1, !overlap.isNull, overlap.height >= 85 {
                let rect = CGRect(x: left.frame.maxX - 40, y: overlap.midY.rounded() - 30, width: 80, height: 60)
                pair = (left, right, rect)
                break
            }
        }
        if pair != nil { break }
    }
    guard let (left, right, area) = pair else { throw AreaCaptureError.displayChanged }
    let colors = [NSColor(srgbRed: 0.82, green: 0.12, blue: 0.16, alpha: 1),
                  NSColor(srgbRed: 0.15, green: 0.23, blue: 0.82, alpha: 1)]
    let windows = [left, right].enumerated().map { index, screen in
        let frame = screen.frame.intersection(area)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false, screen: screen)
        panel.setFrame(frame, display: false)
        panel.backgroundColor = colors[index]
        panel.isOpaque = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue - 1)
        panel.orderFrontRegardless()
        panel.displayIfNeeded()
        return panel
    }
    defer { windows.forEach { $0.close() } }
    try await Task.sleep(for: .milliseconds(160))
    let share = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    var tiles: [CaptureTile] = []
    for (index, screen) in [left, right].enumerated() {
        guard let display = share.displays.first(where: { $0.displayID == CaptureDisplay.id(of: screen) }),
              let window = share.windows.first(where: { $0.windowID == CGWindowID(windows[index].windowNumber) }) else {
            throw AreaCaptureError.displayChanged
        }
        let filter = SCContentFilter(display: display, including: [window])
        tiles.append(try await CaptureRaster.captureTile(area.intersection(screen.frame), on: screen, filter: filter))
    }
    let image = try CaptureRaster.compose(tiles: tiles, in: area)
    let scale = max(left.backingScaleFactor, right.backingScaleFactor)
    guard image.width == Int(area.width * scale), image.height == Int(area.height * scale) else { throw AreaCaptureError.image }
    let rep = NSBitmapImageRep(cgImage: image)
    guard let red = rep.colorAt(x: image.width / 4, y: image.height / 2)?.usingColorSpace(.sRGB),
          let blue = rep.colorAt(x: image.width * 3 / 4, y: image.height / 2)?.usingColorSpace(.sRGB),
          red.redComponent > 0.7, red.blueComponent < 0.3,
          blue.blueComponent > 0.7, blue.redComponent < 0.3 else { throw AreaCaptureError.image }
    print("Actual adjacent \(left.backingScaleFactor)× and \(right.backingScaleFactor)× screens: \(image.width) × \(image.height), both fixture pixels aligned.")
}

if CommandLine.arguments.contains("--menu-card") {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let card = NSPanel(contentRect: menuCard, styleMask: [.borderless, .nonactivatingPanel],
                       backing: .buffered, defer: false)
    card.setFrame(menuCard, display: false)
    card.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)
    card.hidesOnDeactivate = false
    card.backgroundColor = .systemTeal
    card.isOpaque = true
    card.orderFrontRegardless()
    card.displayIfNeeded()
    let menu = NSMenu(title: "本地验收")
    menu.minimumWidth = 244
    menu.autoenablesItems = false
    for title in ["显示工作台", "键盘管理", "快捷键设置", "开始截图", "屏幕取字", "暂存架"] {
        menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
    }
    let ready = Timer(timeInterval: 0.25, repeats: false) { _ in FileHandle.standardOutput.write(Data([1])) }
    let dismiss = Timer(timeInterval: 1.8, repeats: false) { _ in menu.cancelTracking() }
    RunLoop.main.add(ready, forMode: .common)
    RunLoop.main.add(dismiss, forMode: .common)
    menu.popUp(positioning: nil, at: CGPoint(x: menuCard.minX + 124, y: menuCard.maxY - 92), in: nil)
    FileHandle.standardOutput.write(Data([2]))
    FileHandle.standardInput.readabilityHandler = { _ in DispatchQueue.main.async { app.terminate(nil) } }
    app.run()
    exit(0)
}

@MainActor private func checkDismissedMenu(pid: pid_t, ready: Pipe) async throws {
    let screen = NSScreen.screens[0]
    let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                          kCGNullWindowID) as? [[String: Any]] ?? []
    let entries = rows.filter { $0[kCGWindowOwnerPID as String] as? pid_t == pid }
    guard let row = entries.first(where: { $0[kCGWindowLayer as String] as? Int == NSWindow.Level.popUpMenu.rawValue }),
          let menu = CaptureSnapTargets.window(row, primaryTop: screen.frame.maxY, screens: [screen.frame], excluding: getpid()),
          menu.isMenu else { throw AreaCaptureError.image }
    var scene = CaptureScene(windows: [menu.rect, menuCard], menus: [menu.rect])
    guard let crop = scene.menuRegion(on: screen.frame), menuCard.contains(crop),
          entries.contains(where: { $0[kCGWindowLayer as String] as? Int == NSWindow.Level.popUpMenu.rawValue - 1 })
    else { throw AreaCaptureError.image }
    try await scene.freezeMenus(displays: CaptureDisplay.current, including: [])
    guard ready.fileHandleForReading.readData(ofLength: 1) == Data([2]) else { throw AreaCaptureError.image }
    try await Task.sleep(for: .milliseconds(180))
    var output: CGImage?
    let editor = AreaCaptureEditor(surfaces: { [(screen, menuCard)] }, scene: scene,
        snapshot: { _ in preconditionFailure("A dismissed menu must not be sampled live") },
        deliver: { image, _, _ in output = image })
    let runner = Task { try await editor.run() }
    defer { editor.cancel() }
    try await Task.sleep(for: .milliseconds(150))
    let point = CGPoint(x: menu.rect.midX, y: menu.rect.midY)
    guard let canvas = NSApp.windows.first(where: { $0.isVisible && $0.level == .screenSaver && $0.frame == menuCard })?.contentView,
          let veil = canvas.layer?.sublayers?.compactMap({ $0 as? CAShapeLayer }).first else {
        throw AreaCaptureError.image
    }
    editor.hoverSelection(at: point)
    CATransaction.flush()
    for _ in 0..<50 where veil.animation(forKey: "path") != nil {
        try await Task.sleep(for: .milliseconds(10))
    }
    try await Task.sleep(for: .milliseconds(220))
    guard editor.snapPreview?.rect == menu.rect else { throw AreaCaptureError.image }
    // Read only the fixture's solid backing and our picker. With the native
    // menu gone, its text must now be supplied by the canvas itself.
    let share = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    guard let display = share.displays.first(where: { $0.displayID == CaptureDisplay.id(of: screen) }) else {
        throw AreaCaptureError.displayChanged
    }
    let fixtures = share.windows.filter {
        $0.owningApplication?.processID == pid ||
            ($0.owningApplication?.processID == getpid() && $0.windowLayer == NSWindow.Level.screenSaver.rawValue)
    }
    guard fixtures.count == 2 else { throw AreaCaptureError.image }
    let preview = try await CaptureRaster.captureTile(menuCard, on: screen,
        filter: SCContentFilter(display: display, including: fixtures))
    editor.beginDrag(point)
    editor.endDrag(point)
    for _ in 0..<150 where editor.phase == .fetching { try await Task.sleep(for: .milliseconds(10)) }
    guard editor.phase == .editing else { throw AreaCaptureError.image }
    editor.complete(.clipboard)
    try await runner.value
    guard let image = output, image.width == Int(menu.rect.width * screen.backingScaleFactor),
          image.height == Int(menu.rect.height * screen.backingScaleFactor) else { throw AreaCaptureError.image }
    let rep = NSBitmapImageRep(cgImage: image)
    let shown = NSBitmapImageRep(cgImage: preview.image)
    let dx = Int((menu.rect.minX - menuCard.minX) * preview.scale)
    let dy = Int((menuCard.maxY - menu.rect.maxY) * preview.scale)
    let border = shown.colorAt(x: dx + 1, y: dy + image.height / 2)?.usingColorSpace(.sRGB)
    guard let border, border.redComponent > 0.4, border.greenComponent > 0.8 else {
        throw AreaCaptureError.image
    }
    var samples = 0, mismatches = 0
    var light: CGFloat = 0, dark: CGFloat = 1
    for y in stride(from: 24, to: image.height - 24, by: 2) {
        for x in stride(from: 24, to: image.width - 24, by: 2) {
            if let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.genericGray),
               let sample = shown.colorAt(x: dx + x, y: dy + y)?.usingColorSpace(.genericGray) {
                light = max(light, color.whiteComponent)
                dark = min(dark, color.whiteComponent)
                samples += 1
                if abs(color.whiteComponent - sample.whiteComponent) > 0.10 { mismatches += 1 }
            }
        }
    }
    precondition(light - dark > 0.35, "Only the solid background was captured")
    precondition(samples > 0 && mismatches * 100 < samples, "Visible menu and exported pixels disagree")
    if let flag = CommandLine.arguments.firstIndex(of: "--proof"), CommandLine.arguments.indices.contains(flag + 1) {
        let file = URL(fileURLWithPath: CommandLine.arguments[flag + 1])
        try CaptureRaster.encode(image, format: "png").write(to: file)
        try CaptureRaster.encode(preview.image, format: "png").write(to: file.deletingPathExtension().appendingPathExtension("preview.png"))
    }
    print("Native NSMenu: cached before dismissal, snapped and exported afterward (\(image.width) × \(image.height)), \(mismatches)/\(samples) preview mismatches.")
}

if CommandLine.arguments.contains("--card") {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    let w = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    w.setFrame(rect, display: false)
    w.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue - 1)
    w.isOpaque = true; w.isReleasedWhenClosed = false; w.ignoresMouseEvents = true
    w.contentView = Card(frame: NSRect(origin: .zero, size: rect.size))
    w.orderFrontRegardless(); w.displayIfNeeded()
    FileHandle.standardInput.readabilityHandler = { _ in DispatchQueue.main.async { app.terminate(nil) } }
    FileHandle.standardOutput.write(Data([1]))
    app.run()
    exit(0)
}

guard CGPreflightScreenCaptureAccess() else {
    print("No screen recording permission for this test process; live workflow check skipped")
    exit(0)
}
let app = NSApplication.shared
let prior = NSWorkspace.shared.frontmostApplication
app.setActivationPolicy(.accessory)
Task { @MainActor in
    let child = Process(), control = Pipe(), ready = Pipe()
    do {
        if CommandLine.arguments.contains("--mixed-displays") {
            try await checkMixedDisplays()
            exit(0)
        }
        child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        let menu = CommandLine.arguments.contains("--menu")
        child.arguments = [menu ? "--menu-card" : "--card"]; child.standardInput = control; child.standardOutput = ready
        try child.run()
        guard ready.fileHandleForReading.readData(ofLength: 1) == Data([1]) else { throw AreaCaptureError.image }
        if menu {
            try await checkDismissedMenu(pid: child.processIdentifier, ready: ready)
            try control.fileHandleForWriting.close()
            child.waitUntilExit()
            if NSApp.isActive { prior?.activate() }
            exit(0)
        }
        var result: CGImage?
        let editor = AreaCaptureEditor(surfaces: { [(NSScreen.main!, rect)] }, deliver: { image, _, destination in
            guard destination == .clipboard else { throw AreaCaptureError.image }
            result = image
        })
        let runner = Task { try await editor.run() }
        try await Task.sleep(nanoseconds: 160_000_000)
        let start = CGPoint(x: rect.minX + 35, y: rect.minY + 62)
        let end = CGPoint(x: rect.maxX - 35, y: rect.maxY - 30)
        editor.beginDrag(start); editor.endDrag(end)
        let expires = ProcessInfo.processInfo.systemUptime + 7
        while editor.phase == .fetching && ProcessInfo.processInfo.systemUptime < expires {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        guard editor.phase == .editing else { editor.cancel(); try await runner.value; throw AreaCaptureError.image }
        editor.setTool(.rectangle)
        editor.beginDrag(.init(x: start.x+20, y: start.y+25))
        editor.endDrag(.init(x: start.x+100, y: start.y+60))
        if let flag = CommandLine.arguments.firstIndex(of: "--proof"), CommandLine.arguments.indices.contains(flag+1) {
            editor.setTool(.arrow)
            editor.beginDrag(.init(x: start.x+360, y: start.y+100))
            editor.endDrag(.init(x: start.x+282, y: start.y+48))
            editor.setTool(.cover)
            editor.beginDrag(.init(x: start.x+112, y: start.y+25))
            editor.endDrag(.init(x: start.x+270, y:start.y+60))
            try await Task.sleep(nanoseconds: 180_000_000)
            let share = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let screen = NSScreen.main,
                  let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
                  let display = share.displays.first(where: { $0.displayID == number.uint32Value }) else { throw AreaCaptureError.displayChanged }
            let fixtures = share.windows.filter {
                $0.owningApplication?.processID == child.processIdentifier ||
                ($0.owningApplication?.processID == getpid() && $0.windowLayer == Int(NSWindow.Level.screenSaver.rawValue))
            }
            guard fixtures.count >= 2 else { throw AreaCaptureError.image }
            let shot = try await CaptureRaster.captureTile(rect, on: screen, filter: SCContentFilter(display: display, including: fixtures))
            try CaptureRaster.encode(shot.image, format: "png").write(to: URL(fileURLWithPath:CommandLine.arguments[flag+1]))
        }
        editor.complete(.clipboard)
        try await runner.value
        guard let result else { throw AreaCaptureError.image }
        let rep = NSBitmapImageRep(cgImage: result)
        func color(_ x: CGFloat, _ y: CGFloat) -> NSColor {
            let scale = CGFloat(result.width)/(end.x-start.x)
            return rep.colorAt(x:Int(x*scale), y:result.height-1-Int(y*scale))!.usingColorSpace(.sRGB)!
        }
        let top = color(310, 122), bottom = color(100, 48), markup = color(80,25)
        precondition(top.greenComponent > 0.22 && top.greenComponent < 0.35 && top.redComponent < 0.3 &&
                     bottom.redComponent > 0.92 && markup.redComponent > 0.75 && markup.greenComponent < 0.3,
                     "Unexpected region colors: \(top) / \(bottom) / \(markup)")
        try control.fileHandleForWriting.close()
        child.waitUntilExit()
        if NSApp.isActive { prior?.activate() }
        print("Actual two-process selection: QuintBar overlay excluded, crop pixels and annotation confirmed (\(result.width) × \(result.height)).")
        exit(0)
    } catch {
        try? control.fileHandleForWriting.close()
        if child.isRunning { child.terminate() }
        if NSApp.isActive { prior?.activate() }
        FileHandle.standardError.write(Data("Live area capture failed: \(error)\n".utf8))
        exit(1)
    }
}
app.run()
