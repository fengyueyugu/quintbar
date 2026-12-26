import CoreGraphics
import Darwin
import Foundation
import ImageIO
import NaturalLanguage
import Vision

enum ImageParagraphClusterer {
    static let maxAllowedImageBytes: Int64 = 128 * 1024 * 1024

    static func loadValidatedCGImage(from url: URL) throws -> CGImage {
        var st = stat()
        guard lstat(url.path, &st) == 0 else {
            throw ImageTranslationError.unreadableImage(url.lastPathComponent)
        }
        guard (st.st_mode & S_IFMT) == S_IFREG else {
            throw ImageTranslationError.nonRegularFile(url.lastPathComponent)
        }
        let size = Int64(st.st_size)
        guard size > 0, size <= maxAllowedImageBytes else {
            throw ImageTranslationError.unreadableImage("文件大小异常或超过 128 MiB 上限。")
        }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw ImageTranslationError.unreadableImage(url.lastPathComponent)
        }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 3200
        ]
        if let oriented = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) {
            return oriented
        }
        if let raw = CGImageSourceCreateImageAtIndex(src, 0, nil) {
            return raw
        }
        throw ImageTranslationError.unreadableImage(url.lastPathComponent)
    }

    static func recognizeAndCluster(_ cgImage: CGImage) async throws -> [ImageTextBlock] {
        try Task.checkCancellation()
        guard cgImage.width > 0, cgImage.height > 0 else {
            throw ImageTranslationError.unreadableImage("图像尺寸无效。")
        }

        let fragments: [RecognizedLineFragment] = try await Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = true

            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            try handler.perform([request])
            try Task.checkCancellation()

            let observations = request.results ?? []
            return observations.compactMap { obs in
                guard let top = obs.topCandidates(1).first else { return nil }
                let trimmed = top.string.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, top.confidence >= 0.22 else { return nil }
                return RecognizedLineFragment(
                    text: trimmed,
                    boundingBox: obs.boundingBox,
                    confidence: top.confidence
                )
            }
        }.value

        try Task.checkCancellation()
        return cluster(fragments: fragments)
    }

    /// Merges geometrically adjacent lines belonging to the same visual paragraph while keeping
    /// multi-column layouts, isolated UI buttons, and pure numeric/symbol noise strictly separated.
    static func cluster(fragments: [RecognizedLineFragment]) -> [ImageTextBlock] {
        let meaningful = fragments.filter { isTranslatableText($0.text) }
        guard !meaningful.isEmpty else { return [] }

        // Sort top-to-bottom (Vision maxY descending), then left-to-right (minX ascending).
        let sorted = meaningful.sorted { lhs, rhs in
            let rowTol = max(lhs.boundingBox.height, rhs.boundingBox.height) * 0.45
            if abs(lhs.boundingBox.midY - rhs.boundingBox.midY) <= max(0.006, rowTol) {
                return lhs.boundingBox.minX < rhs.boundingBox.minX
            }
            return lhs.boundingBox.midY > rhs.boundingBox.midY
        }

        struct MutableCluster {
            var lines: [RecognizedLineFragment]
            var unionBox: CGRect

            var lastLine: RecognizedLineFragment { lines[lines.count - 1] }
            var averageLineHeight: CGFloat {
                lines.reduce(0) { $0 + $1.boundingBox.height } / CGFloat(max(1, lines.count))
            }
        }

        var clusters: [MutableCluster] = []

        for frag in sorted {
            var mergedIndex: Int?
            let fh = max(0.001, frag.boundingBox.height)

            for idx in clusters.indices.reversed() {
                let candidate = clusters[idx]
                let prev = candidate.lastLine
                let ph = max(0.001, prev.boundingBox.height)

                // 1. Font height similarity check (`[0.68, 1.47]`)
                let heightRatio = fh / ph
                guard heightRatio >= 0.68 && heightRatio <= 1.47 else { continue }

                // 2. Vertical gap from bottom of `prev` (`prev.minY`) to top of `frag` (`frag.maxY`)
                // In bottom-left coordinates, a line immediately below `prev` has `frag.maxY <= prev.minY + overlap`
                let verticalGap = prev.boundingBox.minY - frag.boundingBox.maxY
                let maxAllowedGap = max(ph, fh) * 0.68
                let minAllowedOverlap = -min(ph, fh) * 0.35
                guard verticalGap <= maxAllowedGap && verticalGap >= minAllowedOverlap else { continue }

                // 3. Horizontal column alignment check (must share column overlap & not jump across wide gap)
                let overlapMinX = max(candidate.unionBox.minX, frag.boundingBox.minX)
                let overlapMaxX = min(candidate.unionBox.maxX, frag.boundingBox.maxX)
                let horizontalOverlap = overlapMaxX - overlapMinX
                let minWidth = max(0.001, min(candidate.unionBox.width, frag.boundingBox.width))
                let overlapRatio = horizontalOverlap / minWidth
                let leftEdgeDelta = abs(candidate.unionBox.minX - frag.boundingBox.minX)

                if overlapRatio >= 0.25 || leftEdgeDelta <= max(ph, fh) * 1.6 {
                    mergedIndex = idx
                    break
                }
            }

            if let idx = mergedIndex {
                clusters[idx].lines.append(frag)
                clusters[idx].unionBox = clusters[idx].unionBox.union(frag.boundingBox)
            } else {
                clusters.append(MutableCluster(lines: [frag], unionBox: frag.boundingBox))
            }
        }

        return clusters.map { cluster in
            let joined = joinClusterLines(cluster.lines.map(\.text))
            let lang = detectDominantLanguageCode(for: joined)
            return ImageTextBlock(
                sourceText: joined,
                boundingBox: clampNormalizedBox(cluster.unionBox),
                estimatedLineCount: cluster.lines.count,
                detectedLanguageCode: lang
            )
        }
    }

    static func isTranslatableText(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        // Require at least one letter or CJK/Kana/Hangul ideograph (skip pure numbers, timestamps, "$19.99", "100%").
        return trimmed.unicodeScalars.contains { scalar in
            CharacterSet.letters.contains(scalar)
        }
    }

    static func detectDominantLanguageCode(for text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let dominant = recognizer.dominantLanguage, dominant != .undetermined else {
            return nil
        }
        return dominant.rawValue
    }

    static func isAlreadyInTargetLanguage(_ block: ImageTextBlock, target: ImageTranslationTargetLanguage) -> Bool {
        guard let detected = block.detectedLanguageCode?.lowercased() else { return false }
        switch target {
        case .simplifiedChinese:
            return detected == "zh-hans" || (detected == "zh" && !containsLatinOrKanaOrHangul(block.sourceText))
        case .traditionalChinese:
            return detected == "zh-hant"
        case .english:
            return detected == "en"
        case .japanese:
            return detected == "ja"
        }
    }

    private static func containsLatinOrKanaOrHangul(_ text: String) -> Bool {
        for s in text.unicodeScalars {
            let v = s.value
            if (0x0041...0x005A).contains(v) || (0x0061...0x007A).contains(v) { return true }
            if (0x3040...0x30FF).contains(v) || (0xAC00...0xD7AF).contains(v) { return true }
        }
        return false
    }

    private static func joinClusterLines(_ lines: [String]) -> String {
        guard var acc = lines.first else { return "" }
        for next in lines.dropFirst() {
            if acc.hasSuffix("-"), acc.count >= 2,
               let beforeHyphen = acc.dropLast().last, beforeHyphen.isASCII && beforeHyphen.isLetter,
               let nextFirst = next.first, nextFirst.isASCII && nextFirst.isLowercase {
                acc.removeLast()
                acc += next
            } else if endsWithCJK(acc) && startsWithCJK(next) {
                acc += next
            } else {
                acc += " " + next
            }
        }
        return acc
    }

    private static func endsWithCJK(_ s: String) -> Bool {
        guard let last = s.unicodeScalars.last else { return false }
        return isCJKScalar(last.value)
    }

    private static func startsWithCJK(_ s: String) -> Bool {
        guard let first = s.unicodeScalars.first else { return false }
        return isCJKScalar(first.value)
    }

    private static func isCJKScalar(_ v: UInt32) -> Bool {
        (0x4E00...0x9FFF).contains(v) || (0x3040...0x30FF).contains(v) || (0x3400...0x4DBF).contains(v)
    }

    private static func clampNormalizedBox(_ rect: CGRect) -> CGRect {
        let minX = min(max(rect.minX, 0), 0.995)
        let minY = min(max(rect.minY, 0), 0.995)
        let maxX = min(max(rect.maxX, minX + 0.005), 1.0)
        let maxY = min(max(rect.maxY, minY + 0.005), 1.0)
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}
