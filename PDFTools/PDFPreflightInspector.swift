import CoreGraphics
import Darwin
import Foundation
import PDFKit

enum PDFPreflightInspector {
    /// Hard safety ceiling (1 GiB) to guard against malformed/infinite device streams.
    static let maxAllowedFileBytes: Int64 = 1024 * 1024 * 1024

    static func validateRegularPDFFile(_ url: URL) throws -> Int64 {
        let path = url.path
        var st = stat()
        guard lstat(path, &st) == 0 else {
            throw PDFToolError.unreadableOrTooLarge(url.lastPathComponent)
        }
        guard (st.st_mode & S_IFMT) == S_IFREG else {
            throw PDFToolError.nonRegularFile(url.lastPathComponent)
        }
        let size = Int64(st.st_size)
        guard size > 0 else {
            throw PDFToolError.unreadableOrTooLarge("「\(url.lastPathComponent)」为空文件（0 字节）。")
        }
        guard size <= maxAllowedFileBytes else {
            throw PDFToolError.unreadableOrTooLarge("「\(url.lastPathComponent)」超过 1 GiB 安全处理上限。")
        }
        return size
    }

    static func isLikelyPDFFile(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "pdf"
    }

    static func inspect(url: URL, password: String? = nil) throws -> PDFPreflightReport {
        let bytes = try validateRegularPDFFile(url)
        guard let cgDoc = CGPDFDocument(url as CFURL) else {
            throw PDFToolError.invalidPDF(url.lastPathComponent)
        }

        let isEncrypted = cgDoc.isEncrypted
        var unlocked = cgDoc.isUnlocked
        if !unlocked, let password, !password.isEmpty {
            unlocked = password.withCString { cgDoc.unlockWithPassword($0) }
        }

        if !unlocked {
            return PDFPreflightReport(
                sourceBytes: bytes,
                pageCount: 0,
                isEncrypted: isEncrypted,
                isLocked: true,
                hasDigitalSignature: false,
                hasInteractiveForms: false,
                hasSelectableTextLayer: false,
                outlineCount: 0
            )
        }

        let pageCount = cgDoc.numberOfPages
        var hasSig = false
        var hasForms = false

        if let catalog = cgDoc.catalog {
            var acroForm: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(catalog, "AcroForm", &acroForm), let acroForm {
                var sigFlags: CGPDFInteger = 0
                if CGPDFDictionaryGetInteger(acroForm, "SigFlags", &sigFlags), (sigFlags & 1) != 0 {
                    hasSig = true
                }
                var fields: CGPDFArrayRef?
                if CGPDFDictionaryGetArray(acroForm, "Fields", &fields), let fields {
                    let count = CGPDFArrayGetCount(fields)
                    if count > 0 {
                        hasForms = true
                        if scanFieldArrayForSignature(fields, depth: 0) {
                            hasSig = true
                        }
                    }
                }
            }
        }

        // Also scan page annotations for Widget `/FT /Sig` dictionaries (up to 1000 pages, or head+tail 50 pages on giant books).
        if !hasSig && pageCount > 0 {
            let pageIndicesToScan: [Int] = {
                if pageCount <= 1000 {
                    return Array(1...pageCount)
                }
                return Array(1...50) + Array((pageCount - 49)...pageCount)
            }()
            for pageIdx in pageIndicesToScan {
                guard let cgPage = cgDoc.page(at: pageIdx),
                      let pageDict = cgPage.dictionary else { continue }
                var annots: CGPDFArrayRef?
                guard CGPDFDictionaryGetArray(pageDict, "Annots", &annots), let annots else { continue }
                let count = CGPDFArrayGetCount(annots)
                for i in 0..<count {
                    var annotDict: CGPDFDictionaryRef?
                    guard CGPDFArrayGetDictionary(annots, i, &annotDict), let annotDict else { continue }
                    if dictionaryHasSignatureFieldType(annotDict) {
                        hasSig = true
                        break
                    }
                }
                if hasSig { break }
            }
        }

        var hasText = false
        var outlineCount = 0
        if let pdfDoc = PDFDocument(url: url) {
            if pdfDoc.isLocked, let password, !password.isEmpty {
                _ = pdfDoc.unlock(withPassword: password)
            }
            if !pdfDoc.isLocked {
                if let root = pdfDoc.outlineRoot {
                    outlineCount = countOutlineNodes(root)
                }
                let textSamplePages = min(pdfDoc.pageCount, 5)
                for idx in 0..<textSamplePages {
                    if let raw = pdfDoc.page(at: idx)?.string,
                       !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        hasText = true
                        break
                    }
                }
            }
        }

        return PDFPreflightReport(
            sourceBytes: bytes,
            pageCount: pageCount,
            isEncrypted: isEncrypted,
            isLocked: false,
            hasDigitalSignature: hasSig,
            hasInteractiveForms: hasForms,
            hasSelectableTextLayer: hasText,
            outlineCount: outlineCount
        )
    }

    private static func scanFieldArrayForSignature(_ array: CGPDFArrayRef, depth: Int) -> Bool {
        guard depth <= 4 else { return false }
        let count = CGPDFArrayGetCount(array)
        for idx in 0..<count {
            var fieldDict: CGPDFDictionaryRef?
            guard CGPDFArrayGetDictionary(array, idx, &fieldDict), let fieldDict else { continue }
            if dictionaryHasSignatureFieldType(fieldDict) {
                return true
            }
            var kids: CGPDFArrayRef?
            if CGPDFDictionaryGetArray(fieldDict, "Kids", &kids), let kids {
                if scanFieldArrayForSignature(kids, depth: depth + 1) {
                    return true
                }
            }
        }
        return false
    }

    private static func dictionaryHasSignatureFieldType(_ dict: CGPDFDictionaryRef) -> Bool {
        var ftName: UnsafePointer<CChar>?
        if CGPDFDictionaryGetName(dict, "FT", &ftName), let ftName {
            if String(cString: ftName) == "Sig" {
                return true
            }
        }
        var sigDict: CGPDFDictionaryRef?
        if CGPDFDictionaryGetDictionary(dict, "V", &sigDict), let sigDict {
            var typeName: UnsafePointer<CChar>?
            if CGPDFDictionaryGetName(sigDict, "Type", &typeName), let typeName,
               String(cString: typeName) == "Sig" {
                return true
            }
        }
        return false
    }

    static func countOutlineNodes(_ root: PDFOutline) -> Int {
        var total = 0
        for idx in 0..<root.numberOfChildren {
            if let child = root.child(at: idx) {
                total += 1 + countOutlineNodes(child)
            }
        }
        return total
    }
}
