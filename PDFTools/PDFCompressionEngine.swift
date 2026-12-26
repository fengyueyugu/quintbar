import AppKit
import CoreGraphics
import Foundation
import PDFKit
import Quartz

enum PDFCompressionEngine {
    /// Compresses `url` into an atomic `-compressed.pdf` copy without ever modifying the original file.
    /// Streams pages inside `autoreleasepool` for bounded memory usage, enforces `/Sig` digital-signature
    /// confirmation, and clones `PDFOutline` bookmarks & link annotations back into the output copy.
    static func compressToCopy(
        url: URL,
        password: String? = nil,
        options: PDFCompressionOptions
    ) throws -> PDFCompressResult {
        if Task.isCancelled { throw PDFToolError.cancelled }
        let preflight = try PDFPreflightInspector.inspect(url: url, password: password)

        if preflight.isLocked {
            if let password, !password.isEmpty {
                throw PDFToolError.incorrectPassword(url.lastPathComponent)
            }
            throw PDFToolError.passwordRequired(url.lastPathComponent)
        }
        guard preflight.pageCount > 0 else {
            throw PDFToolError.invalidPDF(url.lastPathComponent)
        }
        if preflight.hasDigitalSignature && !options.allowSignedDocumentCopy {
            throw PDFToolError.digitalSignatureConfirmationRequired(url.lastPathComponent)
        }

        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("quintbar-pdf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workDir) }

        let stagedURL = workDir.appendingPathComponent("staged.pdf")
        var didEmbedOCR = false

        if options.embedOCRLayerForScannedPDF && !preflight.hasSelectableTextLayer {
            try buildScannedOCRCompressedPDF(
                sourceURL: url,
                password: password,
                preset: options.preset,
                stagedOutputURL: stagedURL
            )
            didEmbedOCR = true
        } else {
            try streamQuartzFilteredPDF(
                sourceURL: url,
                password: password,
                preset: options.preset,
                workDir: workDir,
                stagedOutputURL: stagedURL
            )
        }

        if Task.isCancelled { throw PDFToolError.cancelled }

        // Restore outlines (bookmarks), safe link annotations, and document metadata if present.
        try restoreMetadataOutlinesAndLinks(
            fromSourceURL: url,
            password: password,
            intoStagedURL: stagedURL
        )

        let stagedSize = (try FileManager.default.attributesOfItem(atPath: stagedURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard stagedSize > 0 else {
            throw PDFToolError.processingFailed("编码后的 PDF 输出为空。")
        }

        let verifyDoc = PDFDocument(url: stagedURL)
        guard let verifyDoc, verifyDoc.pageCount == preflight.pageCount else {
            throw PDFToolError.processingFailed("输出副本页数校验未通过。")
        }

        var outputHasText = false
        for idx in 0..<min(verifyDoc.pageCount, 5) {
            if let s = verifyDoc.page(at: idx)?.string,
               !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                outputHasText = true
                break
            }
        }
        let restoredOutlines = verifyDoc.outlineRoot.map(PDFPreflightInspector.countOutlineNodes) ?? 0

        let finalURL = try PDFOutputNaming.commitStagedFileAtomically(
            from: stagedURL,
            forSource: url,
            suffixTag: "compressed",
            targetExtension: "pdf",
            destination: options.destination
        )

        return PDFCompressResult(
            sourceURL: url.standardizedFileURL,
            outputURL: finalURL,
            sourceBytes: preflight.sourceBytes,
            outputBytes: stagedSize,
            pageCount: preflight.pageCount,
            preservedTextLayer: outputHasText,
            preservedOutlines: restoredOutlines,
            signatureInvalidatedInCopy: preflight.hasDigitalSignature,
            embeddedOCRLayer: didEmbedOCR,
            sizeIncreasedWarning: stagedSize >= preflight.sourceBytes
        )
    }

    // MARK: - Dynamic XML QuartzFilter Streaming

    private static func streamQuartzFilteredPDF(
        sourceURL: URL,
        password: String?,
        preset: PDFCompressionPreset,
        workDir: URL,
        stagedOutputURL: URL
    ) throws {
        guard let cgDoc = CGPDFDocument(sourceURL as CFURL) else {
            throw PDFToolError.invalidPDF(sourceURL.lastPathComponent)
        }
        if !cgDoc.isUnlocked, let password, !password.isEmpty {
            guard password.withCString({ cgDoc.unlockWithPassword($0) }) else {
                throw PDFToolError.incorrectPassword(sourceURL.lastPathComponent)
            }
        }

        let filterURL = workDir.appendingPathComponent("preset.qfilter")
        let filterXML = makeQuartzFilterXML(preset: preset)
        try filterXML.write(to: filterURL, atomically: true, encoding: .utf8)
        guard let quartzFilter = QuartzFilter(url: filterURL) else {
            throw PDFToolError.processingFailed("无法初始化系统 Quartz 图像压缩滤镜。")
        }

        var defaultBox = cgDoc.page(at: 1)?.getBoxRect(.mediaBox) ?? CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let pdfCtx = CGContext(stagedOutputURL as CFURL, mediaBox: &defaultBox, nil) else {
            throw PDFToolError.processingFailed("无法创建 PDF 输出图形上下文。")
        }
        _ = quartzFilter.apply(to: pdfCtx)

        let totalPages = cgDoc.numberOfPages
        for pageNumber in 1...totalPages {
            if Task.isCancelled {
                pdfCtx.closePDF()
                throw PDFToolError.cancelled
            }
            try autoreleasepool {
                guard let page = cgDoc.page(at: pageNumber) else {
                    throw PDFToolError.processingFailed("读取第 \(pageNumber) 页失败。")
                }
                var mediaBox = page.getBoxRect(.mediaBox)
                if mediaBox.width <= 0 || mediaBox.height <= 0 {
                    mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792)
                }
                let pageInfo: [CFString: Any] = [
                    kCGPDFContextMediaBox: NSValue(rect: mediaBox)
                ]
                pdfCtx.beginPDFPage(pageInfo as CFDictionary)
                // Respect original page rotation when streaming via CGPDFContext.
                let rotation = page.rotationAngle
                if rotation != 0 {
                    let transform = page.getDrawingTransform(.mediaBox, rect: mediaBox, rotate: 0, preserveAspectRatio: true)
                    pdfCtx.saveGState()
                    pdfCtx.concatenate(transform)
                    pdfCtx.drawPDFPage(page)
                    pdfCtx.restoreGState()
                } else {
                    pdfCtx.drawPDFPage(page)
                }
                pdfCtx.endPDFPage()
            }
        }
        pdfCtx.closePDF()
    }

    private static func makeQuartzFilterXML(preset: PDFCompressionPreset) -> String {
        let q = String(format: "%.2f", preset.jpegQuality)
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Domains</key>
            <dict>
                <key>Applications</key>
                <true/>
                <key>Printing</key>
                <true/>
            </dict>
            <key>FilterData</key>
            <dict>
                <key>ColorSettings</key>
                <dict>
                    <key>ImageSettings</key>
                    <dict>
                        <key>Compression Quality</key>
                        <real>\(q)</real>
                        <key>ImageCompression</key>
                        <string>ImageJPEGCompress</string>
                        <key>ImageScaleSettings</key>
                        <dict>
                            <key>ImageResolution</key>
                            <integer>\(preset.targetDPI)</integer>
                            <key>ImageScaleInterpolate</key>
                            <true/>
                            <key>ImageSizeMax</key>
                            <integer>\(preset.maxImagePixels)</integer>
                            <key>ImageSizeMin</key>
                            <integer>0</integer>
                        </dict>
                    </dict>
                </dict>
            </dict>
            <key>FilterType</key>
            <integer>1</integer>
            <key>Name</key>
            <string>QuintBar-\(preset.rawValue)</string>
        </dict>
        </plist>
        """
    }

    // MARK: - Scanned Image PDF + Optional Offline Vision OCR Layer

    private static func buildScannedOCRCompressedPDF(
        sourceURL: URL,
        password: String?,
        preset: PDFCompressionPreset,
        stagedOutputURL: URL
    ) throws {
        guard let cgDoc = CGPDFDocument(sourceURL as CFURL) else {
            throw PDFToolError.invalidPDF(sourceURL.lastPathComponent)
        }
        if !cgDoc.isUnlocked, let password, !password.isEmpty {
            guard password.withCString({ cgDoc.unlockWithPassword($0) }) else {
                throw PDFToolError.incorrectPassword(sourceURL.lastPathComponent)
            }
        }

        let outDoc = PDFDocument()
        let scale = CGFloat(preset.targetDPI) / 72.0

        for pageNumber in 1...cgDoc.numberOfPages {
            if Task.isCancelled { throw PDFToolError.cancelled }
            try autoreleasepool {
                guard let cgPage = cgDoc.page(at: pageNumber) else {
                    throw PDFToolError.processingFailed("读取第 \(pageNumber) 页失败。")
                }
                let box = cgPage.getBoxRect(.mediaBox)
                let pxW = max(64, min(preset.maxImagePixels, Int((box.width * scale).rounded())))
                let pxH = max(64, min(preset.maxImagePixels, Int((box.height * scale).rounded())))
                guard let raster = renderCGPDFPageToImage(cgPage, pixelWidth: pxW, pixelHeight: pxH) else {
                    throw PDFToolError.processingFailed("渲染扫描页 #\(pageNumber) 失败。")
                }
                let nsImg = NSImage(cgImage: raster, size: box.size)
                guard let newPage = PDFPage(image: nsImg, options: [
                    .mediaBox: NSValue(rect: box),
                    .compressionQuality: preset.jpegQuality
                ]) else {
                    throw PDFToolError.processingFailed("编码扫描页 #\(pageNumber) 失败。")
                }
                outDoc.insert(newPage, at: outDoc.pageCount)
            }
        }

        var writeOpts: [PDFDocumentWriteOption: Any] = [
            .saveTextFromOCROption: true
        ]
        if #available(macOS 13.4, *) {
            writeOpts[.saveImagesAsJPEGOption] = true
            writeOpts[.optimizeImagesForScreenOption] = true
        }
        guard outDoc.write(to: stagedOutputURL, withOptions: writeOpts) else {
            throw PDFToolError.processingFailed("写出带离线 OCR 层的 PDF 失败。")
        }
    }

    // MARK: - Bookmark Outline & Link Annotation Cloning

    private static func restoreMetadataOutlinesAndLinks(
        fromSourceURL sourceURL: URL,
        password: String?,
        intoStagedURL stagedURL: URL
    ) throws {
        guard let srcDoc = PDFDocument(url: sourceURL) else { return }
        if srcDoc.isLocked, let password, !password.isEmpty {
            _ = srcDoc.unlock(withPassword: password)
        }
        guard !srcDoc.isLocked else { return }

        let hasOutlines = (srcDoc.outlineRoot?.numberOfChildren ?? 0) > 0
        var hasLinks = false
        for i in 0..<srcDoc.pageCount {
            if let page = srcDoc.page(at: i),
               page.annotations.contains(where: { $0.type == "Link" || $0.type == "/Link" }) {
                hasLinks = true
                break
            }
        }
        let attrs = srcDoc.documentAttributes ?? [:]
        guard hasOutlines || hasLinks || !attrs.isEmpty else { return }

        guard let loadedOutDoc = PDFDocument(url: stagedURL),
              loadedOutDoc.pageCount == srcDoc.pageCount else { return }

        // PDFKit only serializes a newly attached `outlineRoot` when writing from a fresh `PDFDocument` container.
        let outDoc: PDFDocument
        if hasOutlines {
            let fresh = PDFDocument()
            for idx in 0..<loadedOutDoc.pageCount {
                if let p = loadedOutDoc.page(at: idx) {
                    fresh.insert(p, at: fresh.pageCount)
                }
            }
            outDoc = fresh
        } else {
            outDoc = loadedOutDoc
        }

        var mutated = false

        if !attrs.isEmpty {
            var filtered: [AnyHashable: Any] = outDoc.documentAttributes ?? [:]
            for key in [PDFDocumentAttribute.titleAttribute,
                        PDFDocumentAttribute.authorAttribute,
                        PDFDocumentAttribute.subjectAttribute,
                        PDFDocumentAttribute.keywordsAttribute] {
                if let val = attrs[key] {
                    filtered[key] = val
                    mutated = true
                }
            }
            outDoc.documentAttributes = filtered
        }

        if hasOutlines, let srcRoot = srcDoc.outlineRoot {
            let newRoot = PDFOutline()
            cloneOutlineChildren(from: srcRoot, to: newRoot, srcDoc: srcDoc, dstDoc: outDoc)
            if newRoot.numberOfChildren > 0 {
                outDoc.outlineRoot = newRoot
                mutated = true
            }
        }

        if hasLinks {
            for pageIdx in 0..<srcDoc.pageCount {
                guard let srcPage = srcDoc.page(at: pageIdx),
                      let dstPage = outDoc.page(at: pageIdx) else { continue }
                let existingLinks = dstPage.annotations.filter { $0.type == "Link" || $0.type == "/Link" }
                guard existingLinks.isEmpty else { continue }
                for ann in srcPage.annotations where ann.type == "Link" || ann.type == "/Link" {
                    let cloned = PDFAnnotation(bounds: ann.bounds, forType: .link, withProperties: nil)
                    if let url = ann.url {
                        cloned.url = url
                        dstPage.addAnnotation(cloned)
                        mutated = true
                    } else if let dest = ann.destination,
                              let destPage = dest.page {
                        let targetIdx = srcDoc.index(for: destPage)
                        if targetIdx != NSNotFound, let mappedPage = outDoc.page(at: targetIdx) {
                            cloned.destination = PDFDestination(page: mappedPage, at: dest.point)
                            dstPage.addAnnotation(cloned)
                            mutated = true
                        }
                    }
                }
            }
        }

        if mutated {
            let rewritten = stagedURL.deletingLastPathComponent().appendingPathComponent("staged_meta.pdf")
            if outDoc.write(to: rewritten) {
                _ = try? FileManager.default.replaceItemAt(stagedURL, withItemAt: rewritten)
            }
        }
    }

    static func cloneOutlineChildren(
        from srcParent: PDFOutline,
        to dstParent: PDFOutline,
        srcDoc: PDFDocument,
        dstDoc: PDFDocument,
        pageOffset: Int = 0
    ) {
        for idx in 0..<srcParent.numberOfChildren {
            guard let srcChild = srcParent.child(at: idx) else { continue }
            let dstChild = PDFOutline()
            dstChild.label = srcChild.label
            dstChild.isOpen = srcChild.isOpen
            if let dest = srcChild.destination, let page = dest.page {
                let srcIdx = srcDoc.index(for: page)
                if srcIdx != NSNotFound, let targetPage = dstDoc.page(at: srcIdx + pageOffset) {
                    dstChild.destination = PDFDestination(page: targetPage, at: dest.point)
                }
            } else if let action = srcChild.action as? PDFActionGoTo,
                      let page = action.destination.page {
                let srcIdx = srcDoc.index(for: page)
                if srcIdx != NSNotFound, let targetPage = dstDoc.page(at: srcIdx + pageOffset) {
                    dstChild.destination = PDFDestination(page: targetPage, at: action.destination.point)
                }
            }
            dstParent.insertChild(dstChild, at: dstParent.numberOfChildren)
            cloneOutlineChildren(from: srcChild, to: dstChild, srcDoc: srcDoc, dstDoc: dstDoc, pageOffset: pageOffset)
        }
    }

    // MARK: - Page Rasterizer for Preview & Image Export

    static func renderPagePreview(
        url: URL,
        password: String? = nil,
        zeroBasedPageIndex: Int,
        maxPixelDimension: Int = 960
    ) -> CGImage? {
        guard let cgDoc = CGPDFDocument(url as CFURL) else { return nil }
        if !cgDoc.isUnlocked, let password, !password.isEmpty {
            _ = password.withCString { cgDoc.unlockWithPassword($0) }
        }
        guard cgDoc.isUnlocked,
              let page = cgDoc.page(at: zeroBasedPageIndex + 1) else { return nil }
        var box = page.getBoxRect(.mediaBox)
        if box.width <= 0 || box.height <= 0 {
            box = CGRect(x: 0, y: 0, width: 612, height: 792)
        }
        let rotation = ((Int(page.rotationAngle) % 360) + 360) % 360
        let displayW = (rotation == 90 || rotation == 270) ? box.height : box.width
        let displayH = (rotation == 90 || rotation == 270) ? box.width : box.height
        let longest = max(displayW, displayH)
        let scale = CGFloat(maxPixelDimension) / max(1, longest)
        let pxW = max(32, Int((displayW * scale).rounded()))
        let pxH = max(32, Int((displayH * scale).rounded()))
        return renderCGPDFPageToImage(page, pixelWidth: pxW, pixelHeight: pxH)
    }

    static func renderCGPDFPageToImage(
        _ page: CGPDFPage,
        pixelWidth: Int,
        pixelHeight: Int,
        extraRotationDegrees: Int = 0
    ) -> CGImage? {
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        let targetRect = CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight)
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(targetRect)
        ctx.interpolationQuality = .high

        let transform = page.getDrawingTransform(
            .mediaBox,
            rect: targetRect,
            rotate: Int32(extraRotationDegrees),
            preserveAspectRatio: true
        )
        ctx.saveGState()
        ctx.concatenate(transform)
        ctx.drawPDFPage(page)
        ctx.restoreGState()
        return ctx.makeImage()
    }
}
