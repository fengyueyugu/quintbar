import Foundation

/// A file query has unordered name fragments (literal or Chinese pinyin) and an optional file type.
/// Both the SQLite shortlist and the displayed results use these rules, including for a shared project prefix.
struct QuickFileQuery: Equatable, Sendable {
    let words: [String]
    let suffixes: [String]
    let typeName: String?
    let phrase: String

    init(_ text: String) {
        var tokens = QuickSearch.fold(text).split(whereSeparator: \.isWhitespace).map(String.init)
        if let index = tokens.lastIndex(where: { Self.fileType($0) != nil }),
           let type = Self.fileType(tokens[index]) {
            tokens.remove(at: index)
            suffixes = type.extensions.map { "." + $0 }
            typeName = type.label
        } else {
            suffixes = []
            typeName = nil
        }
        words = tokens
        phrase = tokens.joined(separator: " ")
    }

    private static func fileType(_ token: String) -> (label: String, extensions: [String])? {
        switch token {
        case "ppt", "powerpoint", "演示文稿": return ("PowerPoint", ["ppt", "pptx", "pptm"])
        case "演示", "幻灯片": return ("演示文稿", ["ppt", "pptx", "pptm", "key"])
        case "keynote", "key": return ("Keynote", ["key"])
        case "doc", "word": return ("Word", ["doc", "docx", "docm"])
        case "文档", "document": return ("文档", ["pdf", "doc", "docx", "md", "txt", "rtf", "pages"])
        case "xls", "excel": return ("Excel", ["xls", "xlsx", "xlsm", "xlsb"])
        case "表格", "sheet": return ("表格", ["xls", "xlsx", "xlsm", "xlsb", "csv", "numbers"])
        case "图片", "image": return ("图片", ["jpg", "jpeg", "png", "heic", "heif", "webp", "gif", "tiff", "bmp", "svg"])
        case "视频", "video": return ("视频", ["mp4", "mov", "mkv", "avi", "m4v", "webm"])
        case "音频", "音乐", "audio": return ("音频", ["mp3", "m4a", "wav", "flac", "aac", "ogg"])
        case "压缩", "归档", "archive": return ("压缩包", ["zip", "rar", "7z", "tar", "gz", "dmg"])
        case "代码", "code":
            return ("代码", ["swift", "py", "js", "ts", "tsx", "jsx", "go", "rs", "java", "c", "cpp", "h",
                            "html", "css", "json", "yaml", "yml", "sh"])
        case "markdown": return ("Markdown", ["md", "markdown"])
        case "jpg", "jpeg": return ("JPEG", ["jpg", "jpeg"])
        case "pptx", "pptm", "docx", "docm", "xlsx", "xlsm", "xlsb", "pdf", "txt", "md", "csv",
             "png", "heic", "heif", "gif", "webp", "svg", "zip", "rar", "7z", "mp3", "mp4", "mov", "m4a", "psd":
            return (token.uppercased(), [token])
        default:
            // A leading dot always requests an exact extension, even for types outside the shortcuts above.
            let ext = token.dropFirst()
            guard token.first == ".", !ext.isEmpty, ext.allSatisfy({ $0.isLetter || $0.isNumber }) else { return nil }
            return (token, [String(ext)])
        }
    }

    func match(filename: String) -> QuickMatch? {
        var stem = filename
        if !suffixes.isEmpty {
            let folded = QuickSearch.fold(filename)
            guard let suffix = suffixes.first(where: folded.hasSuffix) else { return nil }
            stem = String(filename.dropLast(suffix.count))
        }
        guard !words.isEmpty else { return QuickMatch(rank: 50, ranges: []) }
        let foldedStem = QuickSearch.fold(stem)
        if foldedStem == phrase {
            return QuickMatch(rank: 0, ranges: [stem.startIndex..<stem.endIndex])
        }
        if foldedStem.hasPrefix(phrase) {
            let (_, map) = QuickPinyin.foldedWithMap(stem)
            let end = min(phrase.count, map.count)
            let ranges = end > 0 ? QuickPinyin.mergeRanges(Array(map[0..<end])) : []
            return QuickMatch(rank: 10, ranges: ranges)
        }
        if let hit = QuickPinyin.match(stem, query: phrase, allowAcronym: false, allowFuzzy: false),
           words.count == 1 || hit.rank <= 18 {
            return hit
        }
        var totalRank = 0
        var ranges: [Range<String.Index>] = []
        for word in words {
            guard let hit = QuickPinyin.match(stem, query: word, allowAcronym: false, allowFuzzy: false) else {
                return nil
            }
            totalRank += hit.rank
            ranges.append(contentsOf: hit.ranges)
        }
        let average = totalRank / words.count
        let ordered = foldedStem.contains(phrase)
        return QuickMatch(rank: ordered ? min(20, average) : max(24, average + 4),
                          ranges: QuickPinyin.mergeRanges(ranges))
    }

    func rank(filename: String) -> Int? {
        match(filename: filename)?.rank
    }

    /// FTS5's trigram tokenizer cannot find one- or two-character terms. Keep those in
    /// the literal/pinyin predicates, and quote all other terms so punctuation stays searchable.
    func trigramFilter(supportsPinyin: Bool) -> String? {
        func quote(_ value: String) -> String { "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        var clauses: [String] = []
        for word in words where word.unicodeScalars.count >= 3 {
            if supportsPinyin {
                clauses.append(quote(word))
            } else if !QuickPinyin.isASCIIAlphabetic(word) {
                clauses.append(quote(word))
            }
        }
        if !suffixes.isEmpty, suffixes.allSatisfy({ $0.unicodeScalars.count >= 3 }) {
            let column = supportsPinyin ? "name : " : ""
            clauses.append("(" + suffixes.map { column + quote($0) }.joined(separator: " OR ") + ")")
        }
        return clauses.isEmpty ? nil : clauses.joined(separator: " AND ")
    }

    var trigramFilter: String? { trigramFilter(supportsPinyin: false) }
}
