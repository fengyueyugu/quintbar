import AppKit
import CoreGraphics
import CryptoKit
import Foundation
import PDFKit
import SwiftUI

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

private func createHighEntropyPhotoPDF(
    at url: URL,
    pageCount: Int = 2,
    includeLinkAndOutline: Bool = true,
    ownerPassword: String? = nil,
    userPassword: String? = nil
) throws {
    let w = 1600, h = 1200
    var pixels = [UInt8](repeating: 255, count: w * h * 4)
    var seed: UInt64 = 0x13579BDF2468ACE0
    for i in 0..<(w * h) {
        seed = seed &* 6364136223846793005 &+ 1
        let base = UInt8(((i % w) * 180) / w)
        let noise = UInt8((seed >> 56) & 0x3F)
        pixels[i * 4] = base &+ noise
        pixels[i * 4 + 1] = UInt8(clamping: Int(base) / 2 + Int(noise))
        pixels[i * 4 + 2] = 130 &+ (noise / 2)
    }
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let imgCtx = CGContext(
        data: &pixels,
        width: w,
        height: h,
        bitsPerComponent: 8,
        bytesPerRow: w * 4,
        space: space,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    )!
    let photo = imgCtx.makeImage()!

    var mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792)
    let ctx = CGContext(url as CFURL, mediaBox: &mediaBox, nil)!
    for p in 1...pageCount {
        ctx.beginPDFPage(nil)
        ctx.draw(photo, in: CGRect(x: 36, y: 260, width: 540, height: 405))
        let line = NSAttributedString(
            string: "Page \(p) Selectable Vector Text Layer 2026",
            attributes: [.font: NSFont.systemFont(ofSize: 16, weight: .semibold)]
        )
        let ct = CTLineCreateWithAttributedString(line)
        ctx.textPosition = CGPoint(x: 36, y: 710)
        CTLineDraw(ct, ctx)
        ctx.endPDFPage()
    }
    ctx.closePDF()

    guard includeLinkAndOutline || ownerPassword != nil || userPassword != nil else { return }
    let loaded = PDFDocument(url: url)!
    let doc = PDFDocument()
    for idx in 0..<loaded.pageCount {
        if let p = loaded.page(at: idx) {
            doc.insert(p, at: doc.pageCount)
        }
    }
    if includeLinkAndOutline, let p0 = doc.page(at: 0) {
        let link = PDFAnnotation(bounds: CGRect(x: 36, y: 700, width: 220, height: 22), forType: .link, withProperties: nil)
        link.url = URL(string: "https://example.org/quintbar")
        p0.addAnnotation(link)

        let root = PDFOutline()
        let ch1 = PDFOutline()
        ch1.label = "Chapter 1"
        ch1.destination = PDFDestination(page: p0, at: CGPoint(x: 0, y: 760))
        root.insertChild(ch1, at: 0)
        if pageCount >= 2, let p1 = doc.page(at: 1) {
            let ch2 = PDFOutline()
            ch2.label = "Chapter 2"
            ch2.destination = PDFDestination(page: p1, at: CGPoint(x: 0, y: 760))
            root.insertChild(ch2, at: 1)
        }
        doc.outlineRoot = root
    }

    var opts: [PDFDocumentWriteOption: Any] = [:]
    if let ownerPassword { opts[.ownerPasswordOption] = ownerPassword }
    if let userPassword { opts[.userPasswordOption] = userPassword }
    expect(doc.write(to: url, withOptions: opts), "Must write synthetic PDF fixture")
}

/// Injects a synthetic `/AcroForm << /SigFlags 3 >>` dictionary into raw PDF trailer/catalog to verify `/Sig` preflight detection.
private func createMockSignedPDF(at url: URL) throws {
    let rawPDF = """
    %PDF-1.4
    1 0 obj << /Type /Catalog /Pages 2 0 R /AcroForm << /SigFlags 3 /Fields [4 0 R] >> >> endobj
    2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj
    3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] /Annots [4 0 R] >> endobj
    4 0 obj << /Type /Annot /Subtype /Widget /FT /Sig /Rect [10 10 100 50] /T (Sig1) >> endobj
    xref
    0 5
    0000000000 65535 f 
    0000000009 00000 n 
    0000000098 00000 n 
    0000000155 00000 n 
    0000000238 00000 n 
    trailer << /Size 5 /Root 1 0 R >>
    startxref
    327
    %%EOF
    """
    try Data(rawPDF.utf8).write(to: url)
}

private func testPreflightThreeTierCompressionOutlinesSignatureAndPasswords() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("qb-pdftools-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    // 1. Symlink rejection (`lstat`)
    let srcPDF = root.appendingPathComponent("report.pdf")
    try createHighEntropyPhotoPDF(at: srcPDF, pageCount: 2, includeLinkAndOutline: true)
    let originalHash = try sha256File(srcPDF)

    let symURL = root.appendingPathComponent("symlink.pdf")
    try FileManager.default.createSymbolicLink(at: symURL, withDestinationURL: srcPDF)
    var rejectedSymlink = false
    do {
        _ = try PDFPreflightInspector.inspect(url: symURL)
    } catch PDFToolError.nonRegularFile {
        rejectedSymlink = true
    }
    expect(rejectedSymlink, "Symlink PDF must be rejected by lstat guard")

    // 2. Preflight inspection on rich 2-page PDF
    let preflight = try PDFPreflightInspector.inspect(url: srcPDF)
    expect(preflight.pageCount == 2, "Expected 2 pages")
    expect(preflight.hasSelectableTextLayer, "Expected selectable vector text layer detected")
    expect(preflight.outlineCount == 2, "Expected 2 outline bookmarks detected")
    expect(!preflight.hasDigitalSignature && !preflight.isLocked, "Unsigned unlocked fixture")

    // 3. Three-tier monotonic compression ladder + preserved text layer, outlines, and link annotations!
    var hiOpts = PDFCompressionOptions(preset: .highFidelity)
    let hiRes = try PDFCompressionEngine.compressToCopy(url: srcPDF, options: hiOpts)
    expect(hiRes.outputURL.lastPathComponent == "report-compressed.pdf", "Expected -compressed.pdf copy")
    try expect(try sha256File(srcPDF) == originalHash, "Original PDF bytes must remain 100% untouched")

    hiOpts.preset = .balanced
    let balRes = try PDFCompressionEngine.compressToCopy(url: srcPDF, options: hiOpts)
    expect(balRes.outputURL.lastPathComponent == "report-compressed-1.pdf", "Collision must auto-number -1")

    hiOpts.preset = .maximumSavings
    let smRes = try PDFCompressionEngine.compressToCopy(url: srcPDF, options: hiOpts)

    expect(hiRes.outputBytes < hiRes.sourceBytes / 2,
           "High-fidelity preset must shrink 5MB raw photo PDF by >50%, got \(hiRes.outputBytes) vs \(hiRes.sourceBytes)")
    expect(hiRes.outputBytes > balRes.outputBytes && balRes.outputBytes > smRes.outputBytes,
           "Expected monotonic ladder High(\(hiRes.outputBytes)) > Balanced(\(balRes.outputBytes)) > Small(\(smRes.outputBytes))")

    let verifyDoc = PDFDocument(url: balRes.outputURL)!
    expect(verifyDoc.pageCount == 2, "Compressed copy must preserve 2 pages")
    expect((verifyDoc.string ?? "").contains("Selectable Vector Text Layer 2026"),
           "Compressed copy must preserve selectable vector text layer")
    expect(balRes.preservedOutlines == 2 && verifyDoc.outlineRoot?.numberOfChildren == 2,
           "Compressed copy must clone and preserve PDFOutline bookmark tree!")
    let linkCount = verifyDoc.page(at: 0)?.annotations.filter { $0.type == "Link" || $0.type == "/Link" }.count ?? 0
    expect(linkCount == 1, "Compressed copy must preserve clickable hyperlink annotation!")

    // 4. Digital signature (`/Sig`) detection & mandatory explicit opt-in guard
    let signedPDF = root.appendingPathComponent("contract-signed.pdf")
    try createMockSignedPDF(at: signedPDF)
    let sigReport = try PDFPreflightInspector.inspect(url: signedPDF)
    expect(sigReport.hasDigitalSignature, "Preflight must detect /Sig digital signature")

    var blockedUnsignedAck = false
    do {
        _ = try PDFCompressionEngine.compressToCopy(url: signedPDF, options: PDFCompressionOptions())
    } catch PDFToolError.digitalSignatureConfirmationRequired {
        blockedUnsignedAck = true
    }
    expect(blockedUnsignedAck, "Must block silent compression of digitally signed PDF without user confirmation")

    var ackOpts = PDFCompressionOptions()
    ackOpts.allowSignedDocumentCopy = true
    let ackRes = try PDFCompressionEngine.compressToCopy(url: signedPDF, options: ackOpts)
    expect(ackRes.signatureInvalidatedInCopy && FileManager.default.fileExists(atPath: ackRes.outputURL.path),
           "Explicitly acknowledged signed PDF must output separate copy while leaving original intact")

    // 5. Encrypted PDF password lock & unlock verification
    let lockedPDF = root.appendingPathComponent("secret.pdf")
    try createHighEntropyPhotoPDF(at: lockedPDF, pageCount: 1, includeLinkAndOutline: false, ownerPassword: "owner-pw", userPassword: "user-123")
    let lockedReport = try PDFPreflightInspector.inspect(url: lockedPDF)
    expect(lockedReport.isEncrypted && lockedReport.isLocked, "Encrypted PDF without password must report isLocked=true")

    var rejectedWrongPW = false
    do {
        _ = try PDFCompressionEngine.compressToCopy(url: lockedPDF, password: "wrong", options: PDFCompressionOptions())
    } catch PDFToolError.incorrectPassword {
        rejectedWrongPW = true
    }
    expect(rejectedWrongPW, "Wrong password must throw .incorrectPassword")

    let unlockedRes = try PDFCompressionEngine.compressToCopy(url: lockedPDF, password: "user-123", options: PDFCompressionOptions())
    expect(unlockedRes.pageCount == 1 && unlockedRes.outputBytes < unlockedRes.sourceBytes,
           "Correct password must unlock and compress encrypted PDF copy")
    expect(unlockedRes.preservedEncryption,
           "Encrypted PDF compression must preserve encryption on output copy by default")
    let reencryptedDoc = PDFDocument(url: unlockedRes.outputURL)!
    expect(reencryptedDoc.isEncrypted && reencryptedDoc.isLocked,
           "Compressed output of encrypted PDF must remain locked on disk without password")
    expect(reencryptedDoc.unlock(withPassword: "user-123"),
           "Compressed output of encrypted PDF must unlock with original password")

    // 6. `/Rotate 90` landscape PDF page dimension preservation (must NOT shrink into portrait letterbox)
    let rotatedSrc = root.appendingPathComponent("landscape-rot90.pdf")
    try createHighEntropyPhotoPDF(at: rotatedSrc, pageCount: 1, includeLinkAndOutline: false)
    let rotDoc = PDFDocument(url: rotatedSrc)!
    rotDoc.page(at: 0)?.rotation = 90
    expect(rotDoc.write(to: rotatedSrc), "Must save /Rotate 90 fixture")

    let rotRes = try PDFCompressionEngine.compressToCopy(url: rotatedSrc, options: PDFCompressionOptions(preset: .balanced))
    let rotOutDoc = PDFDocument(url: rotRes.outputURL)!
    let outBounds = rotOutDoc.page(at: 0)!.bounds(for: .mediaBox)
    expect(abs(outBounds.width - 792) < 2 && abs(outBounds.height - 612) < 2,
           "90-degree rotated 612x792 page must keep 792x612 landscape dimensions after compression, got \(outBounds.size)")
}

private func testWorkshopRangeParserMergeSplitRotateAndExportImages() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("qb-pdf-workshop-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    // 1. Page range parser validation
    let parsed = try PDFPageRangeParser.parse("1-2, 4，2-3", pageCount: 5)
    expect(parsed == [0, 1, 3, 2], "Range parser must preserve first-seen order without duplicates, got \(parsed)")

    var caughtOutOfBounds = false
    do {
        _ = try PDFPageRangeParser.parse("1-6", pageCount: 5)
    } catch PDFToolError.invalidPageRange {
        caughtOutOfBounds = true
    }
    expect(caughtOutOfBounds, "Out-of-bounds range must throw .invalidPageRange")

    // 2. Merge two PDFs -> 3 pages + 2 chapter outlines
    let pdfA = root.appendingPathComponent("partA.pdf")
    let pdfB = root.appendingPathComponent("partB.pdf")
    try createHighEntropyPhotoPDF(at: pdfA, pageCount: 2, includeLinkAndOutline: true)
    try createHighEntropyPhotoPDF(at: pdfB, pageCount: 1, includeLinkAndOutline: false)
    let hashA = try sha256File(pdfA)

    let merged = try PDFPageWorkshop.mergeToCopy(
        inputs: [(pdfA, nil), (pdfB, nil)],
        destination: .sameDirectoryCopy
    )
    expect(merged.totalOutputPages == 3 && merged.outputURLs.count == 1, "Merged PDF must have 3 pages")
    let mergedDoc = PDFDocument(url: merged.outputURLs[0])!
    expect(mergedDoc.outlineRoot?.numberOfChildren == 2, "Merged PDF must create chapter outlines for each source file")

    // 3. Extract + Rotate + Delete page into copy while keeping source byte-identical
    let edited = try PDFPageWorkshop.extractOrEditPagesToCopy(
        url: pdfA,
        rangeExpression: "1-2",
        extraRotations: [1: 90],
        deletedZeroBasedPages: [0],
        destination: .sameDirectoryCopy
    )
    expect(edited.totalOutputPages == 1, "Deleting page 1 from 2-page range must yield 1 page")
    let editedDoc = PDFDocument(url: edited.outputURLs[0])!
    expect(editedDoc.page(at: 0)?.rotation == 90, "Remaining page must carry 90-degree rotation")
    try expect(try sha256File(pdfA) == hashA, "Source PDF must remain 100% untouched after page workshop edits")

    // 4. Export pages as PNG images
    let exported = try PDFPageWorkshop.exportPagesAsImages(
        url: pdfA,
        rangeExpression: "2",
        format: .png,
        dpi: 144,
        destination: .sameDirectoryCopy
    )
    expect(exported.outputURLs.count == 1 && exported.outputURLs[0].pathExtension == "png",
           "Expected 1 exported PNG image")
}

@MainActor
private func testControllerBatchAndOffscreenSwiftUIMount() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("qb-pdf-ctrl-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let suite = "test.quintbar.pdftools.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    let goodPDF = root.appendingPathComponent("deck.pdf")
    let badPDF = root.appendingPathComponent("corrupt.pdf")
    try createHighEntropyPhotoPDF(at: goodPDF, pageCount: 2)
    try Data("NOT_A_PDF".utf8).write(to: badPDF)

    let controller = PDFToolsController(defaults: defaults)
    let added = controller.enqueue(urls: [root])
    expect(added == 1 && controller.items.count == 1, "Preflight must enqueue valid PDF and reject corrupt file cleanly")

    await controller.runCompressionBatchNowForTesting()
    expect(!controller.isBusy && controller.completedOutputURLs.count == 1, "Controller batch must produce 1 compressed output")

    let host = NSHostingView(rootView: PDFToolsView(controller: controller))
    host.frame = NSRect(x: 0, y: 0, width: 860, height: 720)
    host.layoutSubtreeIfNeeded()
    expect(host.fittingSize.height > 150, "PDFToolsView compress mode must lay out cleanly")

    controller.mode = .workshop
    host.layoutSubtreeIfNeeded()
    expect(host.fittingSize.height > 150, "PDFToolsView workshop mode must lay out cleanly")
}

do {
    try testPreflightThreeTierCompressionOutlinesSignatureAndPasswords()
    try testWorkshopRangeParserMergeSplitRotateAndExportImages()
    let sem = DispatchSemaphore(value: 0)
    var asyncErr: Error?
    Task { @MainActor in
        _ = NSApplication.shared
        do {
            try await testControllerBatchAndOffscreenSwiftUIMount()
        } catch {
            asyncErr = error
        }
        sem.signal()
    }
    while sem.wait(timeout: .now() + 0.02) == .timedOut {
        RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    }
    if let asyncErr { throw asyncErr }
    print("PDFTools T1.1–T1.3 checks passed: \(passedChecks) assertions, 0 failures")
} catch {
    fputs("FAIL unexpected error: \(error)\n", stderr)
    exit(1)
}
