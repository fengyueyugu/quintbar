import Foundation

struct QuickMatch: Equatable, Sendable {
    let rank: Int
    let ranges: [Range<String.Index>]
}

/// Zero-dependency offline Chinese Pinyin matcher with polyphone corrections, ü/v tolerance,
/// initials (jianpin), mixed syllable-prefix matching, English word-initials, and bounded fuzzy matching.
enum QuickPinyin {
    private final class EntryBox: NSObject {
        let entry: Entry
        init(_ entry: Entry) { self.entry = entry }
    }

    struct Unit: Sendable {
        let range: Range<String.Index>
        let rawFolded: String
        let isHan: Bool
        /// Normalized ASCII lowercase readings (primary first, alternates following).
        let readings: [String]
        /// Distinct first characters across `readings`.
        let initials: [Character]
    }

    struct Entry: Sendable {
        let units: [Unit]
        let hasHan: Bool
        let primaryFull: String
        let primaryInitials: String
        let fullForms: [String]
        let initialForms: [String]
    }

    private static let cache: NSCache<NSString, EntryBox> = {
        let cache = NSCache<NSString, EntryBox>()
        cache.countLimit = 1024
        return cache
    }()

    /// High-frequency phrases where macOS `kCFStringTransformMandarinLatin` picks the wrong reading.
    private static let phraseOverrides: [(phrase: String, syllables: [String])] = [
        ("重新", ["chong", "xin"]),
        ("重启", ["chong", "qi"]),
        ("音乐", ["yin", "yue"]),
        ("银行", ["yin", "hang"]),
        ("调高", ["tiao", "gao"]),
        ("调低", ["tiao", "di"]),
        ("调整", ["tiao", "zheng"]),
        ("调音", ["tiao", "yin"]),
        ("长度", ["chang", "du"]),
        ("长期", ["chang", "qi"]),
        ("长按", ["chang", "an"]),
        ("长图", ["chang", "tu"]),
        ("长截", ["chang", "jie"]),
        ("分辨率", ["fen", "bian", "lv"]),
        ("概率", ["gai", "lv"]),
        ("效率", ["xiao", "lv"]),
        ("速率", ["su", "lv"]),
        ("比率", ["bi", "lv"]),
        ("频率", ["pin", "lv"]),
        ("刷新率", ["shua", "xin", "lv"]),
        ("下载", ["xia", "zai"]),
        ("加载", ["jia", "zai"]),
        ("卸载", ["xie", "zai"]),
        ("屏幕", ["ping", "mu"]),
        ("压缩", ["ya", "suo"]),
        ("解压", ["jie", "ya"]),
        ("旅游", ["lv", "you"]),
        ("绿色", ["lv", "se"]),
        ("攻略", ["gong", "lve"]),
        ("截图", ["jie", "tu"])
    ]

    /// Context-free alternate readings for common polyphones in macOS apps, commands and filenames.
    private static let polyphones: [Character: [String]] = [
        "重": ["chong", "zhong"],
        "调": ["tiao", "diao"],
        "行": ["hang", "xing"],
        "乐": ["yue", "le"],
        "长": ["chang", "zhang"],
        "藏": ["cang", "zang"],
        "解": ["jie", "xie"],
        "降": ["jiang", "xiang"],
        "弹": ["tan", "dan"],
        "查": ["cha", "zha"],
        "校": ["xiao", "jiao"],
        "传": ["chuan", "zhuan"],
        "省": ["sheng", "xing"],
        "率": ["lv", "lu", "shuai"],
        "秘": ["mi", "bi"],
        "单": ["dan", "shan"],
        "薄": ["bo", "bao"],
        "差": ["cha", "chai"],
        "都": ["dou", "du"],
        "还": ["hai", "huan"],
        "角": ["jiao", "jue"],
        "觉": ["jue", "jiao"],
        "系": ["xi", "ji"],
        "盛": ["sheng", "cheng"],
        "朝": ["chao", "zhao"],
        "便": ["bian", "pian"],
        "参": ["can", "shen"],
        "曾": ["ceng", "zeng"],
        "称": ["cheng", "chen"],
        "得": ["de", "dei"],
        "度": ["du", "duo"],
        "给": ["gei", "ji"],
        "会": ["hui", "kuai"],
        "卡": ["ka", "qia"],
        "落": ["luo", "la"],
        "没": ["mei", "mo"],
        "模": ["mo", "mu"],
        "强": ["qiang", "jiang"],
        "奇": ["qi", "ji"],
        "圈": ["quan", "juan"],
        "似": ["si", "shi"],
        "宿": ["su", "xiu"],
        "择": ["ze", "zhai"],
        "着": ["zhe", "zhao"],
        "柏": ["bai", "bo"],
        "绿": ["lv", "lu"],
        "旅": ["lv", "lu"],
        "女": ["nv", "nu"],
        "略": ["lve", "lue"],
        "虑": ["lv", "lu"],
        "履": ["lv", "lu"],
        "律": ["lv", "lu"],
        "滤": ["lv", "lu"]
    ]

    static func isHan(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3400...0x4DBF,
             0x4E00...0x9FFF,
             0xF900...0xFAFF,
             0x20000...0x2CEAF,
             0x2CEB0...0x2EBEF,
             0x30000...0x3134F:
            return true
        default:
            return false
        }
    }

    static func containsHan(_ text: String) -> Bool {
        text.unicodeScalars.contains(where: isHan)
    }

    static func isASCIIAlphabetic(_ text: String) -> Bool {
        !text.isEmpty && text.unicodeScalars.allSatisfy {
            ($0.value >= 0x41 && $0.value <= 0x5A) || ($0.value >= 0x61 && $0.value <= 0x7A)
        }
    }

    /// Returns folded text along with the original `Range<String.Index>` for every character in `folded`.
    static func foldedWithMap(_ text: String) -> (folded: String, map: [Range<String.Index>]) {
        var folded = ""
        var map: [Range<String.Index>] = []
        folded.reserveCapacity(text.count)
        map.reserveCapacity(text.count)
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(after: index)
            let range = index..<next
            let piece = QuickSearch.fold(String(text[range]))
            for ch in piece {
                folded.append(ch)
                map.append(range)
            }
            index = next
        }
        return (folded, map)
    }

    /// Compact pinyin keys persisted in SQLite for filenames containing Chinese characters.
    /// Drops a pure-ASCII final extension (e.g. `.pptx`) so extension letters don't trigger pinyin false hits.
    static func fileIndexKeys(for filename: String) -> (pinyin: String, initials: String) {
        let stem = stemForIndex(filename)
        guard containsHan(stem) else { return ("", "") }
        let entry = buildEntry(stem)
        guard entry.hasHan else { return ("", "") }
        return (entry.fullForms.joined(separator: " "), entry.initialForms.joined(separator: " "))
    }

    private static func stemForIndex(_ filename: String) -> String {
        guard let dot = filename.lastIndex(of: "."), dot != filename.startIndex else { return filename }
        let ext = filename[filename.index(after: dot)...]
        guard !ext.isEmpty, ext.count <= 8, ext.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else {
            return filename
        }
        return String(filename[..<dot])
    }

    static func entry(for text: String) -> Entry {
        let key = text as NSString
        if let cached = cache.object(forKey: key) { return cached.entry }
        let built = buildEntry(text)
        cache.setObject(EntryBox(built), forKey: key)
        return built
    }

    private static func buildEntry(_ text: String) -> Entry {
        let hasHan = containsHan(text)
        let chars = Array(text)
        var indices: [String.Index] = []
        indices.reserveCapacity(chars.count + 1)
        var cursor = text.startIndex
        while cursor < text.endIndex {
            indices.append(cursor)
            cursor = text.index(after: cursor)
        }
        indices.append(text.endIndex)

        var overrides: [Int: String] = [:]
        if hasHan {
            for (phrase, syllables) in phraseOverrides {
                let pattern = Array(phrase)
                guard pattern.count == syllables.count, pattern.count <= chars.count else { continue }
                var start = 0
                while start + pattern.count <= chars.count {
                    var matched = true
                    for offset in 0..<pattern.count where chars[start + offset] != pattern[offset] {
                        matched = false
                        break
                    }
                    if matched {
                        for offset in 0..<pattern.count {
                            overrides[start + offset] = syllables[offset]
                        }
                        start += pattern.count
                    } else {
                        start += 1
                    }
                }
            }
        }

        var units: [Unit] = []
        units.reserveCapacity(chars.count)
        for i in 0..<chars.count {
            let ch = chars[i]
            let range = indices[i]..<indices[i + 1]
            let raw = QuickSearch.fold(String(ch))
            if hasHan, ch.unicodeScalars.contains(where: isHan) {
                var readings = mandarinReadings(for: ch, preferred: overrides[i])
                if readings.isEmpty { readings = [raw] }
                var seen = Set<Character>()
                let initials = readings.compactMap { $0.first }.filter { seen.insert($0).inserted }
                units.append(Unit(range: range, rawFolded: raw, isHan: true, readings: readings, initials: initials))
            } else {
                let clean = raw.filter { $0.isLetter || $0.isNumber }
                let readings = clean.isEmpty ? [] : [clean]
                let initials = clean.first.map { [$0] } ?? []
                units.append(Unit(range: range, rawFolded: raw, isHan: false, readings: readings, initials: initials))
            }
        }

        var fullVariants: [String] = []
        var initialVariants: [String] = []
        if hasHan {
            let primaryWords = units.compactMap { $0.readings.first }
            let primaryFull = primaryWords.joined()
            let primaryInit = String(units.compactMap { $0.initials.first })
            fullVariants.append(primaryFull)
            initialVariants.append(primaryInit)

            // Generate bounded alternate variants so polyphones and ü/v spellings stay indexed cleanly.
            var alts: [String] = []
            var altInits: [String] = []
            for (idx, unit) in units.enumerated() where unit.readings.count > 1 {
                for alt in unit.readings.dropFirst() {
                    if alts.count >= 4 { break }
                    var full = ""
                    var ini = ""
                    for (j, other) in units.enumerated() {
                        guard let reading = (j == idx ? alt : other.readings.first) else { continue }
                        full.append(reading)
                        if let first = reading.first { ini.append(first) }
                    }
                    if !full.isEmpty, full != primaryFull, !alts.contains(full) {
                        alts.append(full)
                    }
                    if !ini.isEmpty, ini != primaryInit, !altInits.contains(ini) {
                        altInits.append(ini)
                    }
                }
            }
            // Also include an all-secondary variant when multiple ü/polyphone characters occur (e.g. "lvyougonglve").
            let allSecond = units.compactMap { $0.readings.count > 1 ? $0.readings[1] : $0.readings.first }.joined()
            if !allSecond.isEmpty, allSecond != primaryFull, !alts.contains(allSecond), alts.count < 4 {
                alts.append(allSecond)
            }
            fullVariants.append(contentsOf: alts)
            initialVariants.append(contentsOf: altInits)
        }
        return Entry(
            units: units,
            hasHan: hasHan,
            primaryFull: fullVariants.first ?? "",
            primaryInitials: initialVariants.first ?? "",
            fullForms: fullVariants,
            initialForms: initialVariants
        )
    }

    private static func mandarinReadings(for character: Character, preferred: String?) -> [String] {
        let mutable = NSMutableString(string: String(character))
        CFStringTransform(mutable, nil, kCFStringTransformMandarinLatin, false)
        let toned = (mutable as String).lowercased()
        let hasUmlaut = toned.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x00FC, 0x01D6, 0x01D8, 0x01DA, 0x01DC: true
            default: false
            }
        }
        CFStringTransform(mutable, nil, kCFStringTransformStripDiacritics, false)
        let base = QuickSearch.fold(mutable as String).filter { $0.isLetter && $0.isASCII }

        var result: [String] = []
        func append(_ value: String?) {
            guard let value, !value.isEmpty, !result.contains(value) else { return }
            result.append(value)
        }
        append(preferred)
        if hasUmlaut, base.contains("u") {
            append(base.replacingOccurrences(of: "u", with: "v"))
        }
        append(base)
        if let alternates = polyphones[character] {
            for item in alternates { append(item) }
        }
        return result
    }

    /// Smart match against a single display name or alias, supporting literal, pinyin, initials,
    /// mixed syllable-prefix, and optional English acronym / bounded fuzzy subsequence matches.
    static func match(_ text: String, query rawQuery: String, allowAcronym: Bool = true, allowFuzzy: Bool = true) -> QuickMatch? {
        let needle = QuickSearch.fold(rawQuery)
        guard !needle.isEmpty else { return QuickMatch(rank: 50, ranges: []) }
        let (folded, map) = foldedWithMap(text)
        guard !folded.isEmpty else { return nil }

        // 1. Exact literal match
        if folded == needle {
            return QuickMatch(rank: 0, ranges: mergeRanges(map))
        }
        // 2. Literal prefix match
        if folded.hasPrefix(needle) {
            return QuickMatch(rank: 10, ranges: sliceRanges(map, startOffset: 0, count: needle.count))
        }
        // 3. Word-boundary literal match (e.g. "monitor" in "Activity Monitor")
        if let boundaryRange = findWordBoundaryLiteral(in: folded, needle: needle, map: map) {
            return QuickMatch(rank: 20, ranges: boundaryRange)
        }
        // 4. Check Pinyin when target has Han characters and query uses ASCII letters/digits
        let queryASCII = isASCIIAlphabetic(needle) || needle.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
        let hasHan = containsHan(text)
        var bestPinyin: QuickMatch?
        if hasHan && queryASCII && !needle.isEmpty {
            bestPinyin = matchPinyin(entry(for: text), needle: needle)
            if let bestPinyin, bestPinyin.rank <= 22 {
                return bestPinyin
            }
        }
        // 5. Literal substring match
        if let sub = folded.range(of: needle) {
            let start = folded.distance(from: folded.startIndex, to: sub.lowerBound)
            let ranges = sliceRanges(map, startOffset: start, count: needle.count)
            let candidate = QuickMatch(rank: 28, ranges: ranges)
            if let bestPinyin, bestPinyin.rank < candidate.rank { return bestPinyin }
            return candidate
        }
        // 6. Pinyin fallback (mixed prefix, syllable-boundary substring, initials substring)
        if let bestPinyin { return bestPinyin }
        // 7. English word-initials / acronym match (e.g. "AM" -> "Activity Monitor", "vsc" -> "Visual Studio Code")
        if allowAcronym, needle.count >= 2, let acronym = matchAcronym(in: folded, needle: needle, map: map) {
            return acronym
        }
        // 8. Bounded fuzzy subsequence match for typos / skipped letters (query >= 3 chars)
        if allowFuzzy, needle.count >= 3, let fuzzy = matchFuzzy(in: folded, needle: needle, map: map) {
            return fuzzy
        }
        return nil
    }

    /// Multi-word matcher: all whitespace-separated query words must match independently.
    /// Single-word queries delegate directly to `match(_:query:)`.
    static func matchQuery(_ text: String, query: String, allowAcronym: Bool = true, allowFuzzy: Bool = true) -> QuickMatch? {
        let folded = QuickSearch.fold(query)
        let words = folded.split(whereSeparator: \.isWhitespace).map(String.init)
        guard words.count > 1 else { return match(text, query: folded, allowAcronym: allowAcronym, allowFuzzy: allowFuzzy) }
        if let full = match(text, query: folded, allowAcronym: allowAcronym, allowFuzzy: allowFuzzy), full.rank <= 10 { return full }
        var totalRank = 0
        var allRanges: [Range<String.Index>] = []
        for word in words {
            guard let hit = match(text, query: word, allowAcronym: allowAcronym, allowFuzzy: allowFuzzy) else { return nil }
            totalRank += hit.rank
            allRanges.append(contentsOf: hit.ranges)
        }
        let average = totalRank / words.count
        return QuickMatch(rank: min(44, average + 2), ranges: mergeRanges(allRanges))
    }

    private static func findWordBoundaryLiteral(in folded: String, needle: String, map: [Range<String.Index>]) -> [Range<String.Index>]? {
        guard !needle.isEmpty else { return nil }
        let chars = Array(folded)
        let pattern = Array(needle)
        guard pattern.count < chars.count else { return nil }
        for start in 1...(chars.count - pattern.count) {
            let prev = chars[start - 1]
            let isBoundary = !prev.isLetter && !prev.isNumber
            guard isBoundary else { continue }
            var ok = true
            for offset in 0..<pattern.count where chars[start + offset] != pattern[offset] {
                ok = false
                break
            }
            if ok {
                return sliceRanges(map, startOffset: start, count: pattern.count)
            }
        }
        return nil
    }

    private static func matchAcronym(in folded: String, needle: String, map: [Range<String.Index>]) -> QuickMatch? {
        let chars = Array(folded)
        var acronymChars: [Character] = []
        var acronymPositions: [Int] = []
        var inWord = false
        for i in 0..<chars.count {
            let isAlnum = chars[i].isLetter || chars[i].isNumber
            if isAlnum && !inWord {
                acronymChars.append(chars[i])
                acronymPositions.append(i)
            }
            inWord = isAlnum
        }
        let acronym = String(acronymChars)
        guard let range = acronym.range(of: needle) else { return nil }
        let start = acronym.distance(from: acronym.startIndex, to: range.lowerBound)
        let end = start + needle.count
        let matched = acronymPositions[start..<end].map { map[$0] }
        let rank = start == 0 ? (acronym.count == needle.count ? 15 : 36) : 39
        return QuickMatch(rank: rank, ranges: mergeRanges(matched))
    }

    private static func matchFuzzy(in folded: String, needle: String, map: [Range<String.Index>]) -> QuickMatch? {
        let chars = Array(folded)
        let pattern = Array(needle)
        guard pattern.count >= 3, pattern.count <= chars.count, chars.count <= 96 else { return nil }
        var matchedIndices: [Int] = []
        matchedIndices.reserveCapacity(pattern.count)
        var pi = 0
        for ci in 0..<chars.count where pi < pattern.count {
            if chars[ci] == pattern[pi] {
                matchedIndices.append(ci)
                pi += 1
            }
        }
        guard pi == pattern.count, let first = matchedIndices.first, let last = matchedIndices.last else { return nil }
        let span = last - first + 1
        // Reject loose matches spread across unrelated words (e.g. random letters across a long path).
        let maxSpan = max(pattern.count + 4, pattern.count * 2)
        guard span <= maxSpan else { return nil }
        // Require at least one adjacent pair or word-boundary anchor to suppress noisy fuzzy hits.
        var adjacentPairs = 0
        let hasBoundaryStart = first == 0 || (!chars[first - 1].isLetter && !chars[first - 1].isNumber)
        for idx in 1..<matchedIndices.count {
            if matchedIndices[idx] == matchedIndices[idx - 1] + 1 { adjacentPairs += 1 }
        }
        guard adjacentPairs >= 1 || hasBoundaryStart else { return nil }
        let penalty = min(6, max(0, span - pattern.count))
        let ranges = mergeRanges(matchedIndices.map { map[$0] })
        return QuickMatch(rank: 42 + penalty, ranges: ranges)
    }

    /// Matches `needle` starting on any syllable/unit boundary inside `entry.units`.
    /// Distinguishes full pinyin, initials (jianpin), and mixed syllable-prefix/initial sequences.
    private static func matchPinyin(_ entry: Entry, needle: String) -> QuickMatch? {
        let units = entry.units.filter { !$0.readings.isEmpty }
        guard !units.isEmpty, !needle.isEmpty else { return nil }
        let needleChars = Array(needle)
        let qLen = needleChars.count
        var best: QuickMatch?

        func consider(_ rank: Int, start: Int, endExclusive: Int) {
            if let current = best, current.rank <= rank { return }
            let ranges = mergeRanges(units[start..<endExclusive].map(\.range))
            best = QuickMatch(rank: rank, ranges: ranges)
        }

        // Fast exact/prefix checks for pure full-pinyin and pure initials starting at unit 0 or any unit.
        for start in 0..<units.count {
            // Try matching `needle` from `start` using pure initials (e.g. "jtb", "ysfp", "tcqb").
            if start + qLen <= units.count {
                var allInit = true
                for offset in 0..<qLen {
                    if !units[start + offset].initials.contains(needleChars[offset]) {
                        allInit = false
                        break
                    }
                }
                if allInit {
                    let isFullExact = (start == 0 && qLen == units.count)
                    let rank = isFullExact ? 14 : (start == 0 ? 22 : 34)
                    consider(rank, start: start, endExclusive: start + qLen)
                    if rank == 14 { return best }
                }
            }

            // Try matching `needle` using full syllable sequence (allowing prefix on the last syllable).
            if let end = matchSyllableChain(units, start: start, needle: needleChars, mode: .full) {
                let coversAll = (start == 0 && end.unitEnd == units.count && end.exactLast)
                let rank = coversAll ? 12 : (start == 0 ? 18 : 32)
                consider(rank, start: start, endExclusive: end.unitEnd)
                if rank == 12 { return best }
            }

            // Try mixed matching: each unit consumes either its initial OR a prefix/full reading (e.g. "jiantb", "yusfp").
            // Require >= 2 chars so single letters don't produce noisy mixed hits.
            if qLen >= 2, (best == nil || best!.rank > 26) {
                if let unitEnd = matchMixed(units, start: start, needle: needleChars) {
                    let rank = start == 0 ? 26 : 35
                    consider(rank, start: start, endExclusive: unitEnd)
                }
            }
        }
        return best
    }

    private enum ChainMode { case full }

    private static func matchSyllableChain(_ units: [Unit], start: Int, needle: [Character], mode: ChainMode) -> (unitEnd: Int, exactLast: Bool)? {
        // Memoized DFS over (unitIndex, queryOffset) bounded by small title length.
        var failed = Set<Int>()
        let n = needle.count
        let rowStride = n + 1

        func dfs(_ u: Int, _ q: Int) -> (Int, Bool)? {
            if q == n { return (u, true) }
            guard u < units.count else { return nil }
            let key = u * rowStride + q
            if failed.contains(key) { return nil }
            let remaining = n - q
            for reading in units[u].readings {
                let rChars = Array(reading)
                if rChars.count <= remaining {
                    var ok = true
                    for i in 0..<rChars.count where needle[q + i] != rChars[i] {
                        ok = false
                        break
                    }
                    if ok {
                        if q + rChars.count == n { return (u + 1, true) }
                        if let res = dfs(u + 1, q + rChars.count) { return res }
                    }
                } else {
                    // Remaining query is a strict prefix of this final syllable (e.g. "chongq" matching "chong" + "qi").
                    var ok = true
                    for i in 0..<remaining where needle[q + i] != rChars[i] {
                        ok = false
                        break
                    }
                    if ok { return (u + 1, false) }
                }
            }
            failed.insert(key)
            return nil
        }

        return dfs(start, 0)
    }

    private static func matchMixed(_ units: [Unit], start: Int, needle: [Character]) -> Int? {
        var failed = Set<Int>()
        let n = needle.count
        let rowStride = n + 1

        func dfs(_ u: Int, _ q: Int, _ matchedMulti: Bool) -> Int? {
            if q == n { return matchedMulti ? u : nil }
            guard u < units.count else { return nil }
            let key = (u * rowStride + q) * 2 + (matchedMulti ? 1 : 0)
            if failed.contains(key) { return nil }
            let remaining = n - q
            for reading in units[u].readings {
                let rChars = Array(reading)
                let limit = min(rChars.count, remaining)
                var prefixLen = 0
                while prefixLen < limit && needle[q + prefixLen] == rChars[prefixLen] {
                    prefixLen += 1
                }
                guard prefixLen > 0 else { continue }
                // Try longest prefix first (e.g. "jiantb" -> "jian" + "t" + "b"), then shorter syllable prefixes.
                for take in stride(from: prefixLen, through: 1, by: -1) {
                    // Only allow taking a full reading, a 1-char initial, or >= 2-char prefix ending at the end of the query
                    // or on a Han unit (so "yusfp" -> "yus" + "f" + "p" works naturally).
                    if take == 1 || take == rChars.count || q + take == n || units[u].isHan {
                        if let end = dfs(u + 1, q + take, matchedMulti || take > 1) {
                            return end
                        }
                    }
                }
            }
            failed.insert(key)
            return nil
        }

        return dfs(start, 0, false)
    }

    static func mergeRanges(_ ranges: [Range<String.Index>]) -> [Range<String.Index>] {
        guard ranges.count > 1 else { return ranges }
        let sorted = ranges.sorted {
            if $0.lowerBound != $1.lowerBound { return $0.lowerBound < $1.lowerBound }
            return $0.upperBound < $1.upperBound
        }
        var merged: [Range<String.Index>] = [sorted[0]]
        for range in sorted.dropFirst() {
            if range.lowerBound <= merged[merged.count - 1].upperBound {
                let last = merged.removeLast()
                merged.append(last.lowerBound..<max(last.upperBound, range.upperBound))
            } else {
                merged.append(range)
            }
        }
        return merged
    }

    private static func sliceRanges(_ map: [Range<String.Index>], startOffset: Int, count: Int) -> [Range<String.Index>] {
        guard startOffset >= 0, count > 0, startOffset + count <= map.count else { return [] }
        return mergeRanges(Array(map[startOffset..<(startOffset + count)]))
    }
}
