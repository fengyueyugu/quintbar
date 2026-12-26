import AppKit
import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

enum PDFPageRangeParser {
    /// Parses a 1-indexed page range expression such as `"1-3, 5, 8-10"` into ordered 0-indexed page numbers.
    /// Empty or whitespace-only input returns all pages `0..<pageCount`.
    static func parse(_ raw: String, pageCount: Int) throws -> [Int] {
        guard pageCount > 0 else { throw PDFToolError.emptyPageSelection }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return Array(0..<pageCount)
        }

        let normalized = trimmed
            .replacingOccurrences(of: "，", with: ",")
            .replacingOccurrences(of: "；", with: ",")
            .replacingOccurrences(of: ";", with: ",")
            .replacingOccurrences(of: "～", with: "-")
            .replacingOccurrences(of: "~", with: "-")
            .replacingOccurrences(of: "—", with: "-")
            .replacingOccurrences(of: "–", with: "-")

        let tokens = normalized
            .split(separator: ",", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        guard !tokens.isEmpty else {
            throw PDFToolError.invalidPageRange("请输入有效页码（如 1-3, 5）。")
        }

        var result: [Int] = []
        var seen = Set<Int>()

        for token in tokens {
            let parts = token.split(separator: "-", omittingEmptySubsequences: false).map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            if parts.count == 1 {
                guard let page = Int(parts[0]) else {
                    throw PDFToolError.invalidPageRange("无法解析页码「\(token)」。")
                }
                guard (1...pageCount).contains(page) else {
                    throw PDFToolError.invalidPageRange("页码 \(page) 超出文档总页数（1–\(pageCount)）。")
                }
                if seen.insert(page - 1).inserted {
                    result.append(page - 1)
                }
            } else if parts.count == 2 {
                guard let start = Int(parts[0]), let end = Int(parts[1]) else {
                    throw PDFToolError.invalidPageRange("无法解析页码区间「\(token)」。")
                }
                guard start >= 1, end >= start, end <= pageCount else {
                    throw PDFToolError.invalidPageRange("区间「\(token)」无效（需满足 1 ≤ 起始 ≤ 结束 ≤ \(pageCount)）。")
                }
                for p in start...end where seen.insert(p - 1).inserted {
                    result.append(p - 1)
                }
            } else {
                throw PDFToolError.invalidPageRange("区间格式「\(token)」不正确，示例：1-3, 5。")
            }
        }

        guard !result.isEmpty else {
            throw PDFToolError.emptyPageSelection
        }
        return result
    }
}

enum PDFPageWorkshop {
    /// Merges 2 or more unlocked PDF documents in queue order into a new `-merged.pdf` copy,
    /// adding a top-level chapter bookmark for each source file while preserving sub-outlines.
    static func mergeToCopy(
        inputs: [(url: URL, password: String?)],
        destination: PDFOutputDestination
    ) throws -> PDFWorkshopResult {
        guard inputs.count >= 2 else {
            throw PDFToolError.insufficientFilesForMerge
        }

        let mergedDoc = PDFDocument()
        let rootOutline = PDFOutline()
        var currentOffset = 0
        var hadEncryptedSource = false

        for entry in inputs {
            if Task.isCancelled { throw PDFToolError.cancelled }
            _ = try PDFPreflightInspector.validateRegularPDFFile(entry.url)
            guard let srcDoc = PDFDocument(url: entry.url) else {
                throw PDFToolError.invalidPDF(entry.url.lastPathComponent)
            }
            if srcDoc.isEncrypted {
                hadEncryptedSource = true
            }
            if srcDoc.isLocked {
                if let pw = entry.password, !pw.isEmpty {
                    guard srcDoc.unlock(withPassword: pw) else {
                        throw PDFToolError.incorrectPassword(entry.url.lastPathComponent)
                    }
                } else {
                    throw PDFToolError.passwordRequired(entry.url.lastPathComponent)
                }
            }
            guard srcDoc.pageCount > 0 else { continue }

            for idx in 0..<srcDoc.pageCount {
                if let page = srcDoc.page(at: idx),
                   let copiedPage = page.copy() as? PDFPage {
                    mergedDoc.insert(copiedPage, at: mergedDoc.pageCount)
                }
            }

            if let firstMergedPage = mergedDoc.page(at: currentOffset) {
                let chapter = PDFOutline()
                chapter.label = entry.url.deletingPathExtension().lastPathComponent
                let box = firstMergedPage.bounds(for: .mediaBox)
                chapter.destination = PDFDestination(page: firstMergedPage, at: CGPoint(x: 0, y: box.maxY))
                chapter.isOpen = false
                if let srcRoot = srcDoc.outlineRoot, srcRoot.numberOfChildren > 0 {
                    PDFCompressionEngine.cloneOutlineChildren(
                        from: srcRoot,
                        to: chapter,
                        srcDoc: srcDoc,
                        dstDoc: mergedDoc,
                        pageOffset: currentOffset
                    )
                }
                rootOutline.insertChild(chapter, at: rootOutline.numberOfChildren)
            }
            currentOffset = mergedDoc.pageCount
        }

        guard mergedDoc.pageCount > 0 else {
            throw PDFToolError.emptyPageSelection
        }
        if rootOutline.numberOfChildren > 0 {
            mergedDoc.outlineRoot = rootOutline
        }

        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("quintbar-pdf-merge-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: workDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        defer { try? FileManager.default.removeItem(at: workDir) }

        let stagedURL = workDir.appendingPathComponent("merged.pdf")
        guard mergedDoc.write(to: stagedURL) else {
            throw PDFToolError.processingFailed("写出合并后的 PDF 失败。")
        }

        let outURL = try PDFOutputNaming.commitStagedFileAtomically(
            from: stagedURL,
            forSource: inputs[0].url,
            suffixTag: "merged",
            targetExtension: "pdf",
            destination: destination
        )

        let pwNote = hadEncryptedSource ? "（注：多文件合并副本未设置打开密码）" : ""
        return PDFWorkshopResult(
            outputURLs: [outURL],
            totalOutputPages: mergedDoc.pageCount,
            summary: "已合并 \(inputs.count) 份文档（共 \(mergedDoc.pageCount) 页）→ \(outURL.lastPathComponent)\(pwNote)"
        )
    }

    /// Extracts a subset of pages and/or applies non-destructive rotations & page deletions into a new PDF copy.
    static func extractOrEditPagesToCopy(
        url: URL,
        password: String? = nil,
        rangeExpression: String = "",
        extraRotations: [Int: Int] = [:],
        deletedZeroBasedPages: Set<Int> = [],
        preserveEncryption: Bool = true,
        destination: PDFOutputDestination
    ) throws -> PDFWorkshopResult {
        _ = try PDFPreflightInspector.validateRegularPDFFile(url)
        guard let srcDoc = PDFDocument(url: url) else {
            throw PDFToolError.invalidPDF(url.lastPathComponent)
        }
        let wasEncrypted = srcDoc.isEncrypted
        if srcDoc.isLocked {
            if let password, !password.isEmpty {
                guard srcDoc.unlock(withPassword: password) else {
                    throw PDFToolError.incorrectPassword(url.lastPathComponent)
                }
            } else {
                throw PDFToolError.passwordRequired(url.lastPathComponent)
            }
        }
        let total = srcDoc.pageCount
        guard total > 0 else { throw PDFToolError.invalidPDF(url.lastPathComponent) }

        let parsedRange = try PDFPageRangeParser.parse(rangeExpression, pageCount: total)
        let keptIndices = parsedRange.filter { !deletedZeroBasedPages.contains($0) }
        guard !keptIndices.isEmpty else {
            throw PDFToolError.emptyPageSelection
        }

        let outDoc = PDFDocument()
        for srcIdx in keptIndices {
            if Task.isCancelled { throw PDFToolError.cancelled }
            guard let page = srcDoc.page(at: srcIdx),
                  let cloned = page.copy() as? PDFPage else { continue }
            if let delta = extraRotations[srcIdx], delta != 0 {
                let normalized = (((cloned.rotation + delta) % 360) + 360) % 360
                cloned.rotation = (normalized / 90) * 90
            }
            outDoc.insert(cloned, at: outDoc.pageCount)
        }

        guard outDoc.pageCount > 0 else {
            throw PDFToolError.emptyPageSelection
        }

        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("quintbar-pdf-edit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: workDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        defer { try? FileManager.default.removeItem(at: workDir) }

        let stagedURL = workDir.appendingPathComponent("edited.pdf")
        var writeOpts: [PDFDocumentWriteOption: Any] = [:]
        var didReencrypt = false
        if wasEncrypted, preserveEncryption, let pw = password, !pw.isEmpty {
            writeOpts[.userPasswordOption] = pw
            writeOpts[.ownerPasswordOption] = pw
            didReencrypt = true
        }
        guard outDoc.write(to: stagedURL, withOptions: writeOpts) else {
            throw PDFToolError.processingFailed("写出提取/编辑后的 PDF 失败。")
        }

        let isRangeExtract = !rangeExpression.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let suffix = isRangeExtract ? "extracted" : "edited"
        let outURL = try PDFOutputNaming.commitStagedFileAtomically(
            from: stagedURL,
            forSource: url,
            suffixTag: suffix,
            targetExtension: "pdf",
            destination: destination
        )

        let lockNote = didReencrypt ? "（已保留原密码加密）" : ""
        return PDFWorkshopResult(
            outputURLs: [outURL],
            totalOutputPages: outDoc.pageCount,
            summary: "已输出 \(outDoc.pageCount) 页副本 → \(outURL.lastPathComponent)\(lockNote)"
        )
    }

    /// Exports selected PDF pages as high-resolution PNG or JPEG image copies.
    static func exportPagesAsImages(
        url: URL,
        password: String? = nil,
        rangeExpression: String = "",
        extraRotations: [Int: Int] = [:],
        deletedZeroBasedPages: Set<Int> = [],
        format: PDFExportImageFormat = .png,
        dpi: Int = 144,
        destination: PDFOutputDestination
    ) throws -> PDFWorkshopResult {
        _ = try PDFPreflightInspector.validateRegularPDFFile(url)
        guard let cgDoc = CGPDFDocument(url as CFURL) else {
            throw PDFToolError.invalidPDF(url.lastPathComponent)
        }
        if !cgDoc.isUnlocked {
            if let password, !password.isEmpty {
                guard password.withCString({ cgDoc.unlockWithPassword($0) }) else {
                    throw PDFToolError.incorrectPassword(url.lastPathComponent)
                }
            } else {
                throw PDFToolError.passwordRequired(url.lastPathComponent)
            }
        }
        let total = cgDoc.numberOfPages
        guard total > 0 else { throw PDFToolError.invalidPDF(url.lastPathComponent) }

        let parsedRange = try PDFPageRangeParser.parse(rangeExpression, pageCount: total)
        let keptIndices = parsedRange.filter { !deletedZeroBasedPages.contains($0) }
        guard !keptIndices.isEmpty else {
            throw PDFToolError.emptyPageSelection
        }

        let clampedDPI = min(max(dpi, 72), 300)
        let scale = CGFloat(clampedDPI) / 72.0
        var writtenURLs: [URL] = []

        for zeroIdx in keptIndices {
            if Task.isCancelled { throw PDFToolError.cancelled }
            try autoreleasepool {
                guard let cgPage = cgDoc.page(at: zeroIdx + 1) else {
                    throw PDFToolError.processingFailed("读取第 \(zeroIdx + 1) 页失败。")
                }
                var box = cgPage.getBoxRect(.mediaBox)
                if box.width <= 0 || box.height <= 0 {
                    box = CGRect(x: 0, y: 0, width: 612, height: 792)
                }
                let extraRot = extraRotations[zeroIdx] ?? 0
                let totalRot = (((Int(cgPage.rotationAngle) + extraRot) % 360) + 360) % 360
                let displayW = (totalRot == 90 || totalRot == 270) ? box.height : box.width
                let displayH = (totalRot == 90 || totalRot == 270) ? box.width : box.height
                let pxW = max(64, min(4096, Int((displayW * scale).rounded())))
                let pxH = max(64, min(4096, Int((displayH * scale).rounded())))

                guard let cgImg = PDFCompressionEngine.renderCGPDFPageToImage(
                    cgPage,
                    pixelWidth: pxW,
                    pixelHeight: pxH,
                    extraRotationDegrees: extraRot
                ) else {
                    throw PDFToolError.processingFailed("渲染第 \(zeroIdx + 1) 页为图像失败。")
                }

                let data = NSMutableData()
                guard let dest = CGImageDestinationCreateWithData(
                    data as CFMutableData,
                    format.utTypeIdentifier as CFString,
                    1,
                    nil
                ) else {
                    throw PDFToolError.processingFailed("当前系统不支持导出 \(format.title) 图像。")
                }
                var props: [CFString: Any] = [:]
                if format == .jpeg {
                    props[kCGImageDestinationLossyCompressionQuality] = 0.88
                }
                CGImageDestinationAddImage(dest, cgImg, props as CFDictionary)
                guard CGImageDestinationFinalize(dest) else {
                    throw PDFToolError.processingFailed("编码第 \(zeroIdx + 1) 页图像失败。")
                }

                let pageTag = String(format: "page-%02d", zeroIdx + 1)
                let outURL = try PDFOutputNaming.writeDataAtomically(
                    data as Data,
                    forSource: url,
                    suffixTag: pageTag,
                    targetExtension: format.fileExtension,
                    destination: destination
                )
                writtenURLs.append(outURL)
            }
        }

        return PDFWorkshopResult(
            outputURLs: writtenURLs,
            totalOutputPages: writtenURLs.count,
            summary: "已导出 \(writtenURLs.count) 张 \(format.title) 页面图像（\(clampedDPI) DPI）"
        )
    }
}
