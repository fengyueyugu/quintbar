import Foundation

/// A file query has unordered name fragments and an optional file type. Both the SQLite
/// shortlist and the displayed results use these rules, including for a shared project prefix.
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
        case "doc", "word": return ("Word", ["doc", "docx", "docm"])
        case "xls", "excel": return ("Excel", ["xls", "xlsx", "xlsm", "xlsb"])
        case "图片", "image": return ("图片", ["jpg", "jpeg", "png", "heic", "webp", "gif", "tiff", "bmp"])
        case "jpg", "jpeg": return ("JPEG", ["jpg", "jpeg"])
        case "pptx", "pptm", "docx", "docm", "xlsx", "xlsm", "xlsb", "pdf", "txt", "md", "csv",
             "png", "heic", "gif", "webp", "zip", "rar", "7z", "mp3", "mp4", "mov", "m4a", "psd":
            return (token.uppercased(), [token])
        default:
            // A leading dot always requests an exact extension, even for types outside the shortcuts above.
            let ext = token.dropFirst()
            guard token.first == ".", !ext.isEmpty, ext.allSatisfy({ $0.isLetter || $0.isNumber }) else { return nil }
            return (token, [String(ext)])
        }
    }

    func rank(filename: String) -> Int? {
        var name = QuickSearch.fold(filename)
        if !suffixes.isEmpty {
            guard let suffix = suffixes.first(where: name.hasSuffix) else { return nil }
            name.removeLast(suffix.count)
        }
        guard words.allSatisfy(name.contains) else { return nil }
        if words.isEmpty { return 50 }
        if name == phrase { return 0 }
        if name.hasPrefix(phrase) { return 10 }
        if name.contains(phrase) { return 20 }
        return 30
    }

    /// FTS5's trigram tokenizer cannot find one- or two-character terms. Keep those in
    /// the literal predicates, and quote all other terms so punctuation stays searchable.
    var trigramFilter: String? {
        func quote(_ value: String) -> String { "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        var clauses = words.filter { $0.unicodeScalars.count >= 3 }.map(quote)
        if !suffixes.isEmpty, suffixes.allSatisfy({ $0.unicodeScalars.count >= 3 }) {
            clauses.append("(" + suffixes.map(quote).joined(separator: " OR ") + ")")
        }
        return clauses.isEmpty ? nil : clauses.joined(separator: " AND ")
    }
}
