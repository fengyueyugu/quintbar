import AppKit
import CoreGraphics
import CryptoKit
import Darwin
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

private var passedChecks = 0

private func expect(_ condition: @autoclosure () throws -> Bool, _ message: String, file: StaticString = #file, line: UInt = #line) rethrows {
    if !(try condition()) {
        fputs("FAIL [\(file):\(line)] \(message)\n", stderr)
        exit(1)
    }
    passedChecks += 1
}

private func sha256File(_ url: URL) throws -> String {
    let data = try Data(contentsOf: url)
    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

private func writeSyntheticJPEGWithGPSAndOrientation(to url: URL, width: Int, height: Int, orientation: Int) throws {
    let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: space,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    ) else {
        fatalError("Failed to create CGContext")
    }
    // Paint smooth gradient + pattern so lossy compression shrinks size predictably
    for y in stride(from: 0, to: height, by: 16) {
        let ratio = CGFloat(y) / CGFloat(max(1, height))
        ctx.setFillColor(CGColor(red: ratio, green: 0.4, blue: 1.0 - ratio, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: y, width: width, height: 16))
    }
    guard let image = ctx.makeImage(),
          let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
        fatalError("Failed to create JPEG destination")
    }
    let gps: [CFString: Any] = [
        kCGImagePropertyGPSLatitude: 31.2304,
        kCGImagePropertyGPSLatitudeRef: "N",
        kCGImagePropertyGPSLongitude: 121.4737,
        kCGImagePropertyGPSLongitudeRef: "E"
    ]
    let iptc: [CFString: Any] = [
        kCGImagePropertyIPTCCity: "Shanghai",
        kCGImagePropertyIPTCCountryPrimaryLocationName: "China",
        kCGImagePropertyIPTCObjectName: "KeepNonLocationTitle"
    ]
    let props: [CFString: Any] = [
        kCGImagePropertyOrientation: orientation,
        kCGImagePropertyGPSDictionary: gps,
        kCGImagePropertyIPTCDictionary: iptc,
        kCGImageDestinationLossyCompressionQuality: 1.0
    ]
    CGImageDestinationAddImage(dest, image, props as CFDictionary)
    guard CGImageDestinationFinalize(dest) else {
        fatalError("Failed to finalize synthetic JPEG")
    }
}

private func writeSyntheticTransparentPNG(to url: URL, width: Int, height: Int) throws {
    let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        fatalError("Failed to create RGBA CGContext")
    }
    // Fully transparent background (0,0,0,0) with a red center square
    ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
    ctx.setFillColor(CGColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 1.0))
    ctx.fill(CGRect(x: width / 4, y: height / 4, width: width / 2, height: height / 2))
    guard let image = ctx.makeImage(),
          let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        fatalError("Failed to create PNG destination")
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else {
        fatalError("Failed to finalize transparent PNG")
    }
}

private func writeSyntheticAnimatedGIF(to url: URL) throws {
    let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, 2, nil) else {
        fatalError("Failed to create GIF destination")
    }
    for idx in 0..<2 {
        guard let ctx = CGContext(
            data: nil,
            width: 32,
            height: 32,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { fatalError("Context error") }
        ctx.setFillColor(CGColor(red: idx == 0 ? 1 : 0, green: 0.5, blue: idx == 1 ? 1 : 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
    }
    guard CGImageDestinationFinalize(dest) else {
        fatalError("Failed to finalize GIF")
    }
}

private func testDynamicFormatMatrixAndGPSSanitization() throws {
    let formats = ImageOutputFormat.availableOutputFormats()
    expect(formats.contains(.keepOriginal), "Dynamic format list must include .keepOriginal")
    expect(formats.contains(.jpeg) && formats.contains(.png), "macOS ImageIO must support JPEG and PNG encoding")

    // Verify dynamic filtering hides formats missing from destination set
    let restricted = ImageOutputFormat.availableOutputFormats(destinationTypes: [UTType.png.identifier])
    expect(restricted == [.keepOriginal, .png], "Dynamic format filter must strictly reflect actual encoder availability")

    let root = FileManager.default.temporaryDirectory.appendingPathComponent("qb-imagetools-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    // Input: 800x400 raw pixels tagged with EXIF Orientation 6 (90° CW -> upright 400x800) and GPS coordinates
    let sourceJPG = root.appendingPathComponent("vacation.jpg")
    try writeSyntheticJPEGWithGPSAndOrientation(to: sourceJPG, width: 800, height: 400, orientation: 6)
    let originalHash = try sha256File(sourceJPG)

    var options = ImageJobOptions()
    options.outputFormat = .keepOriginal
    options.quality = 0.65
    options.maxLongEdge = 400 // should downscale upright 400x800 -> 200x400
    options.stripGPS = true

    let estimate = try ImageProcessor.estimate(url: sourceJPG, options: options)
    expect(estimate.hadGPSStripped, "Estimate must detect and strip GPS dictionary")
    expect(estimate.outputWidth == 200 && estimate.outputHeight == 400,
           "Expected upright oriented downscale 200x400, got \(estimate.outputWidth)x\(estimate.outputHeight)")

    let result = try ImageProcessor.processToCopy(url: sourceJPG, options: options)
    expect(result.outputURL.path != sourceJPG.path, "Output must be a separate copy, never overwriting source")
    expect(result.outputURL.lastPathComponent == "vacation-compressed.jpg", "Expected -compressed copy suffix")
    try expect(try sha256File(sourceJPG) == originalHash, "Original image bytes must remain 100% untouched")
    expect(result.outputBytes < result.sourceBytes, "Downscaled quality=0.65 JPEG must be smaller than quality=1.0 800x400 source")

    // Inspect output EXIF/GPS to prove `{GPS}` is completely absent and Orientation is reset to 1
    guard let outSrc = CGImageSourceCreateWithURL(result.outputURL as CFURL, nil),
          let outProps = CGImageSourceCopyPropertiesAtIndex(outSrc, 0, nil) as? [CFString: Any] else {
        expect(false, "Output copy must be readable by ImageIO")
        return
    }
    expect(outProps[kCGImagePropertyGPSDictionary] == nil, "Output copy must have zero GPS metadata")
    if let outIPTC = outProps[kCGImagePropertyIPTCDictionary] as? [CFString: Any] {
        expect(outIPTC[kCGImagePropertyIPTCCity] == nil && outIPTC[kCGImagePropertyIPTCCountryPrimaryLocationName] == nil,
               "IPTC location tags (City/Country) must also be stripped when stripGPS is true")
    }
    expect((outProps[kCGImagePropertyOrientation] as? Int ?? 1) == 1, "Output Orientation must be normalized to 1")
    expect((outProps[kCGImagePropertyPixelWidth] as? Int) == 200 && (outProps[kCGImagePropertyPixelHeight] as? Int) == 400,
           "Output pixel dimensions must match 200x400")

    // Second run in same folder must auto-number without overwriting first copy
    let secondResult = try ImageProcessor.processToCopy(url: sourceJPG, options: options)
    expect(secondResult.outputURL.lastPathComponent == "vacation-compressed-1.jpg",
           "Collision must auto-number to vacation-compressed-1.jpg, got \(secondResult.outputURL.lastPathComponent)")
}

private func testTransparentMatteAnimatedProtectionAndSymlinkRejection() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("qb-imagetools-edge-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    // 1. Transparent PNG -> JPEG with white matte background
    let alphaPNG = root.appendingPathComponent("logo.png")
    try writeSyntheticTransparentPNG(to: alphaPNG, width: 120, height: 120)

    var toJPEG = ImageJobOptions()
    toJPEG.outputFormat = .jpeg
    toJPEG.quality = 0.90
    toJPEG.matteColor = .white

    let converted = try ImageProcessor.processToCopy(url: alphaPNG, options: toJPEG)
    expect(converted.hadAlphaFlattened, "PNG with alpha -> JPEG must report alpha flattening")
    expect(converted.outputURL.lastPathComponent == "logo.jpg", "First conversion to new extension should produce logo.jpg")

    // Sample corner pixel (2, 2) of output JPEG to confirm white matte (not black!)
    if let src = CGImageSourceCreateWithURL(converted.outputURL as CFURL, nil),
       let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) {
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var pixel = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.draw(cg, in: CGRect(x: -2, y: -2, width: cg.width, height: cg.height))
        expect(pixel[0] > 240 && pixel[1] > 240 && pixel[2] > 240,
               "Transparent background converted with white matte must render white, got RGB(\(pixel[0]),\(pixel[1]),\(pixel[2]))")
    } else {
        expect(false, "Failed to read converted JPEG")
    }

    // 2. Multi-frame animated GIF must be protected by default, and allowed only when explicitly opted-in
    let animGIF = root.appendingPathComponent("anim.gif")
    try writeSyntheticAnimatedGIF(to: animGIF)
    var rejectedAnim = false
    do {
        _ = try ImageProcessor.processToCopy(url: animGIF, options: toJPEG)
    } catch ImageToolError.animatedImageProtected(let count) {
        rejectedAnim = (count == 2)
    }
    expect(rejectedAnim, "Multi-frame GIF must be protected against silent static flattening by default")

    var allowFirstFrame = toJPEG
    allowFirstFrame.allowAnimatedFirstFrameFallback = true
    let extractedFrame = try ImageProcessor.processToCopy(url: animGIF, options: allowFirstFrame)
    expect(FileManager.default.fileExists(atPath: extractedFrame.outputURL.path), "Opt-in first-frame extraction must succeed")

    // 3. Symlink rejection (`lstat` guard)
    let symlinkURL = root.appendingPathComponent("link.png")
    try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: alphaPNG)
    var rejectedSymlink = false
    do {
        _ = try ImageProcessor.processToCopy(url: symlinkURL, options: toJPEG)
    } catch ImageToolError.nonRegularFile {
        rejectedSymlink = true
    }
    expect(rejectedSymlink, "Symbolic link input must be rejected by lstat guard")
}

@MainActor
private func testBatchControllerDebouncePartialFailureAndUI() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("qb-imagetools-ctrl-\(UUID().uuidString)")
    let outFolder = root.appendingPathComponent("exports")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let suiteName = "test.quintbar.imagetools.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let imgA = root.appendingPathComponent("a.jpg")
    let imgB = root.appendingPathComponent("b.png")
    let corruptC = root.appendingPathComponent("corrupt.jpg")
    try writeSyntheticJPEGWithGPSAndOrientation(to: imgA, width: 500, height: 300, orientation: 1)
    try writeSyntheticTransparentPNG(to: imgB, width: 200, height: 200)
    try Data("NOT_A_VALID_IMAGE_PAYLOAD".utf8).write(to: corruptC)

    let controller = ImageToolsController(defaults: defaults, debounceMilliseconds: 20)
    expect(controller.options.stripGPS == true, "GPS stripping must default to true")

    // Enqueue folder directly -> discovers a.jpg, b.png, corrupt.jpg
    let added = controller.enqueue(urls: [root])
    expect(added == 3 && controller.items.count == 3, "Folder enqueue must discover 3 regular image files")

    // Wait briefly for debounced estimate on first item
    try? await Task.sleep(nanoseconds: 150_000_000)
    expect(controller.currentEstimate != nil, "Debounced estimate must populate currentEstimate")

    controller.options.outputFormat = .jpeg
    controller.options.quality = 0.75
    controller.options.destination = .customDirectory(outFolder.path)

    // Run bounded-concurrency batch: 2 valid images must succeed while 1 corrupted image fails cleanly without aborting batch
    await controller.runBatchNow()
    expect(!controller.isRunningBatch, "Batch must finish running state")
    expect(controller.completedOutputURLs.count == 2, "2 valid images must produce output copies")

    let failedItems = controller.items.filter {
        if case .failed = $0.state { return true }
        return false
    }
    expect(failedItems.count == 1 && failedItems[0].fileName == "corrupt.jpg",
           "Corrupted image must be isolated as a single item failure")

    // Offscreen SwiftUI mounting check
    let host = NSHostingView(rootView: ImageToolsView(controller: controller))
    host.frame = NSRect(x: 0, y: 0, width: 840, height: 720)
    host.layoutSubtreeIfNeeded()
    expect(host.fittingSize.height > 150, "ImageToolsView must lay out cleanly")
}

do {
    try testDynamicFormatMatrixAndGPSSanitization()
    try testTransparentMatteAnimatedProtectionAndSymlinkRejection()
    let sem = DispatchSemaphore(value: 0)
    var asyncFailure: Error?
    Task { @MainActor in
        _ = NSApplication.shared
        do {
            try await testBatchControllerDebouncePartialFailureAndUI()
        } catch {
            asyncFailure = error
        }
        sem.signal()
    }
    while sem.wait(timeout: .now() + 0.02) == .timedOut {
        RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    }
    if let asyncFailure { throw asyncFailure }
    print("ImageTools T2.1+T2.2 checks passed: \(passedChecks) assertions, 0 failures")
} catch {
    fputs("FAIL unexpected error: \(error)\n", stderr)
    exit(1)
}
