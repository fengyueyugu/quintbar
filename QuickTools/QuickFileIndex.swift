import Foundation
import SQLite3

struct QuickToolError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct QuickFileHit: Equatable, Sendable {
    let url: URL
    let modifiedAt: TimeInterval
}

/// A build owns its private database until the store publishes it. Readers never observe a half-built index.
struct QuickFileIndex: Sendable {
    static let schemaVersion = 2
    static let excludedDirectoryNames: Set<String> = [
        "node_modules", "DerivedData", "Pods", "Carthage", "__pycache__"
    ]

    struct Summary: Codable, Equatable, Sendable {
        let folders: [String]
        let count: Int
        let skipped: Int
        let date: Date
        let usesTrigrams: Bool
        var schemaVersion: Int? = QuickFileIndex.schemaVersion
    }

    let url: URL

    // Foundation can shorten /private/var to /var while an enumerator returns /private/var.
    // Resolve both boundaries and candidates with the same filesystem spelling.
    static func physicalPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(validatingUTF8: resolved)
    }

    static func normalizedFolders(_ urls: [URL]) -> [String] {
        var paths: [String] = []
        for path in Set(urls.filter(\.isFileURL).map { physicalPath($0.path) ?? $0.path }).sorted() {
            guard !paths.contains(where: { contains(path, in: $0) }) else { continue }
            paths.append(path)
        }
        return paths
    }

    static func contains(_ path: String, in folder: String) -> Bool {
        path == folder || path.hasPrefix(folder == "/" ? "/" : folder + "/")
    }

    static func currentFile(_ url: URL, folders: [String]) -> Bool {
        guard url.isFileURL, folders.contains(where: { contains(url.path, in: $0) }),
              physicalPath(url.path) == url.path else { return false }
        return true
    }

    /// Skip caches, build-dependency monsters, and `~/Library` when enumerating the entire home directory.
    /// Explicitly chosen folders inside `~/Library` (such as iCloud Drive) remain indexable.
    static func shouldSkipDirectory(path: String, name: String, root: String, home: String, cache: String?) -> Bool {
        if let cache, path == cache { return true }
        if root == home && name == "Library" && path == home + "/Library" { return true }
        return excludedDirectoryNames.contains(name)
    }

    static func shouldIgnoreEventPath(_ rawPath: String, folders: [String], home: String, cache: String?) -> Bool {
        let path = rawPath.hasSuffix("/") && rawPath.count > 1 ? String(rawPath.dropLast()) : rawPath
        if let cache, contains(path, in: cache) { return true }
        let watchesHomeRoot = folders.contains(home)
        if watchesHomeRoot, contains(path, in: home + "/Library") {
            let explicitLibrary = folders.contains { $0 != home && contains($0, in: home + "/Library") }
            if !explicitLibrary { return true }
        }
        guard let matchedRoot = folders.first(where: { contains(path, in: $0) }) else { return false }
        let relative = path == matchedRoot ? "" : String(path.dropFirst(matchedRoot == "/" ? 1 : matchedRoot.count + 1))
        for component in relative.split(separator: "/") {
            if component.hasPrefix(".") { return true }
            if excludedDirectoryNames.contains(String(component)) { return true }
        }
        return false
    }

    func build(folders: [String], progress: (Int) -> Void = { _ in }) throws -> Summary {
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        let db = try QuickDatabase(url, writing: true)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        try db.execute("PRAGMA journal_mode=OFF; PRAGMA synchronous=OFF; PRAGMA temp_store=MEMORY")
        try db.execute("""
            CREATE TABLE files(
                name TEXT NOT NULL,
                path TEXT NOT NULL,
                pinyin TEXT NOT NULL DEFAULT '',
                initials TEXT NOT NULL DEFAULT '',
                mtime INTEGER NOT NULL DEFAULT 0
            );
            CREATE TABLE metadata(info TEXT);
            BEGIN
            """)
        let insert = try db.prepare("INSERT INTO files(name, path, pinyin, initials, mtime) VALUES (?, ?, ?, ?, ?)")
        defer { sqlite3_finalize(insert) }

        let keys: [URLResourceKey] = [
            .isRegularFileKey, .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .contentModificationDateKey
        ]
        let keySet = Set(keys)
        let cache = Self.physicalPath(url.deletingLastPathComponent().path)
        let home = Self.physicalPath(fm.homeDirectoryForCurrentUser.path) ?? fm.homeDirectoryForCurrentUser.path
        var count = 0, skipped = 0
        for path in folders {
            try Task.checkCancellation()
            let folder = URL(fileURLWithPath: path, isDirectory: true)
            guard Self.physicalPath(path) == path,
                  let enumerator = fm.enumerator(at: folder, includingPropertiesForKeys: keys,
                      options: [.skipsHiddenFiles, .skipsPackageDescendants],
                      errorHandler: { _, _ in skipped += 1; return !Task.isCancelled }) else {
                skipped += 1
                continue
            }
            for case let file as URL in enumerator {
                try Task.checkCancellation()
                let fileName = file.lastPathComponent
                if let cache, file.path == cache {
                    enumerator.skipDescendants()
                    continue
                }
                guard let values = try? file.resourceValues(forKeys: keySet) else { skipped += 1; continue }
                if values.isSymbolicLink == true { continue }
                if values.isDirectory == true && values.isPackage != true {
                    if Self.shouldSkipDirectory(path: file.path, name: fileName, root: path, home: home, cache: cache) {
                        enumerator.skipDescendants()
                    }
                    continue
                }
                guard values.isRegularFile == true || (values.isPackage == true && file.pathExtension.lowercased() != "app")
                else { continue }
                let (py, ini) = QuickPinyin.fileIndexKeys(for: fileName)
                let mtime = Int64(values.contentModificationDate?.timeIntervalSince1970 ?? 0)
                sqlite3_reset(insert)
                try db.bind(QuickSearch.fold(fileName), to: insert, at: 1)
                try db.bind(file.path, to: insert, at: 2)
                try db.bind(py, to: insert, at: 3)
                try db.bind(ini, to: insert, at: 4)
                try db.check(sqlite3_bind_int64(insert, 5, mtime))
                try db.check(sqlite3_step(insert), expected: SQLITE_DONE)
                count += 1
                if count.isMultiple(of: 2_000) { progress(count) }
            }
        }
        try Task.checkCancellation()
        // FTS5 trigram accelerates both literal and pinyin substring lookups across large home directories.
        let usesTrigrams = (try? db.execute(
            "CREATE VIRTUAL TABLE terms USING fts5(name, pinyin, initials, content='files', tokenize='trigram')"
        )) != nil
        if usesTrigrams { try db.execute("INSERT INTO terms(terms) VALUES('rebuild')") }
        let summary = Summary(folders: folders, count: count, skipped: skipped, date: Date(),
                              usesTrigrams: usesTrigrams, schemaVersion: Self.schemaVersion)
        let info = try db.prepare("INSERT INTO metadata VALUES (?)")
        defer { sqlite3_finalize(info) }
        try db.bind(String(decoding: try JSONEncoder().encode(summary), as: UTF8.self), to: info, at: 1)
        try db.check(sqlite3_step(info), expected: SQLITE_DONE)
        try db.execute("COMMIT")
        return summary
    }

    func summary() throws -> Summary {
        try readSummary(QuickDatabase(url))
    }

    private func readSummary(_ db: QuickDatabase) throws -> Summary {
        let statement = try db.prepare("SELECT info FROM metadata")
        defer { sqlite3_finalize(statement) }
        try db.check(sqlite3_step(statement), expected: SQLITE_ROW)
        guard let value = sqlite3_column_text(statement, 0) else { throw QuickToolError("文件索引不可用，请重建。") }
        return try JSONDecoder().decode(Summary.self, from: Data(String(cString: value).utf8))
    }

    func search(_ input: String, folders: [String]) throws -> [URL] {
        try searchHits(input, folders: folders).map(\.url)
    }

    func searchHits(_ input: String, folders: [String]) throws -> [QuickFileHit] {
        try Task.checkCancellation()
        let db = try QuickDatabase(url)
        let summary = try readSummary(db)
        guard !folders.isEmpty, folders == summary.folders else { return [] }
        guard input.utf8.count <= 1024, !input.utf8.contains(0) else { return [] }
        let query = QuickFileQuery(input)
        let hasV2 = (summary.schemaVersion ?? 1) >= 2
        let (sql, parameters) = Self.statement(for: query, useFTS: summary.usesTrigrams, hasV2: hasV2)
        let statement = try db.prepare(sql)
        defer { sqlite3_finalize(statement) }
        for (offset, value) in parameters.enumerated() {
            try db.bind(value, to: statement, at: Int32(offset + 1))
        }
        var candidates: [(rank: Int, hit: QuickFileHit)] = []
        let isEmptyQuery = query.words.isEmpty && query.suffixes.isEmpty
        while candidates.count < (isEmptyQuery ? QuickSearch.limit : 480) {
            let status = sqlite3_step(statement)
            if status == SQLITE_DONE { break }
            try db.check(status, expected: SQLITE_ROW)
            try Task.checkCancellation()
            guard let pathPtr = sqlite3_column_text(statement, 0) else { continue }
            let path = String(cString: pathPtr)
            let mtime = hasV2 ? TimeInterval(sqlite3_column_int64(statement, 1)) : 0
            let file = URL(fileURLWithPath: path, isDirectory: false)
            guard Self.currentFile(file, folders: folders) else { continue }
            if isEmptyQuery {
                candidates.append((50, QuickFileHit(url: file, modifiedAt: mtime)))
            } else if let rank = query.rank(filename: file.lastPathComponent) {
                candidates.append((rank, QuickFileHit(url: file, modifiedAt: mtime)))
            }
        }
        guard !isEmptyQuery else { return candidates.map(\.hit) }
        candidates.sort {
            if $0.rank != $1.rank { return $0.rank < $1.rank }
            if $0.hit.modifiedAt != $1.hit.modifiedAt { return $0.hit.modifiedAt > $1.hit.modifiedAt }
            let lName = $0.hit.url.lastPathComponent
            let rName = $1.hit.url.lastPathComponent
            if lName.count != rName.count { return lName.count < rName.count }
            return lName.localizedStandardCompare(rName) == .orderedAscending
        }
        return Array(candidates.prefix(QuickSearch.limit).map(\.hit))
    }

    // Apply every condition before LIMIT. A rare "xx ppt" hit must survive even when
    // hundreds of unrelated documents match just "xx" or just the extension.
    private static func statement(for query: QuickFileQuery, useFTS: Bool, hasV2: Bool) -> (String, [String]) {
        if query.words.isEmpty && query.suffixes.isEmpty {
            if hasV2 {
                return ("SELECT path, mtime FROM files ORDER BY mtime DESC, length(name), name, path LIMIT 160", [])
            }
            return ("SELECT path FROM files LIMIT 160", [])
        }
        var parameters: [String] = []
        func bind(_ value: String) -> String {
            parameters.append(value)
            return "?\(parameters.count)"
        }
        var filter = ""
        if useFTS, let match = query.trigramFilter(supportsPinyin: hasV2) {
            filter = "WHERE rowid IN (SELECT rowid FROM terms WHERE terms MATCH \(bind(match)))"
        }
        // Remove a matched extension before checking fragments: the 'x' in .pptx isn't part of the title.
        let suffixCases = query.suffixes.map { suffix in
            let parameter = bind(suffix)
            return "WHEN substr(name, -length(\(parameter))) = \(parameter) THEN substr(name, 1, length(name) - length(\(parameter)))"
        }
        let stem = suffixCases.isEmpty ? "name" : "CASE " + suffixCases.joined(separator: " ") + " END"
        var conditions = ["base IS NOT NULL"]
        for word in query.words {
            if hasV2 && QuickPinyin.isASCIIAlphabetic(word) {
                let literalParam = bind(word)
                let pinyinParam = bind(word)
                let initialParam = bind(word)
                conditions.append(
                    "(instr(base, \(literalParam)) > 0 OR (pinyin != '' AND (instr(pinyin, \(pinyinParam)) > 0 OR instr(initials, \(initialParam)) > 0)))"
                )
            } else {
                conditions.append("instr(base, \(bind(word))) > 0")
            }
        }
        let phrase = bind(query.phrase)
        if hasV2 {
            let pyPhrase = bind(query.phrase)
            let iniPhrase = bind(query.phrase)
            let sql = """
                WITH candidates AS (SELECT path, name, pinyin, initials, mtime, \(stem) AS base FROM files \(filter))
                SELECT path, mtime FROM candidates WHERE \(conditions.joined(separator: " AND "))
                ORDER BY CASE WHEN base = \(phrase) THEN 0
                              WHEN instr(base, \(phrase)) = 1 THEN 1
                              WHEN instr(base, \(phrase)) > 0 THEN 2
                              WHEN pinyin != '' AND (instr(pinyin, \(pyPhrase)) = 1 OR instr(initials, \(iniPhrase)) = 1) THEN 3
                              ELSE 4 END,
                         mtime DESC, length(name), name, path LIMIT 480
                """
            return (sql, parameters)
        }
        let sql = """
            WITH candidates AS (SELECT path, name, \(stem) AS base FROM files \(filter))
            SELECT path FROM candidates WHERE \(conditions.joined(separator: " AND "))
            ORDER BY CASE WHEN base = \(phrase) THEN 0 WHEN instr(base, \(phrase)) = 1 THEN 1
                          WHEN instr(base, \(phrase)) > 0 THEN 2 ELSE 3 END,
                     length(name), name, path LIMIT 480
            """
        return (sql, parameters)
    }
}

private final class QuickDatabase {
    private let handle: OpaquePointer

    init(_ url: URL, writing: Bool = false) throws {
        var db: OpaquePointer?
        let flags = writing ? SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE : SQLITE_OPEN_READONLY
        guard sqlite3_open_v2(url.path, &db, flags, nil) == SQLITE_OK, let db else {
            sqlite3_close(db)
            throw QuickToolError("无法打开文件索引，请检查缓存目录或重建索引。")
        }
        handle = db
        sqlite3_progress_handler(db, 1000, { _ in Task.isCancelled ? 1 : 0 }, nil)
    }

    deinit { sqlite3_close(handle) }

    func check(_ result: Int32, expected: Int32 = SQLITE_OK) throws {
        guard result != expected else { return }
        try Task.checkCancellation()
        throw QuickToolError("文件索引操作失败（\(String(cString: sqlite3_errmsg(handle)))）。")
    }

    func execute(_ sql: String) throws {
        try check(sqlite3_exec(handle, sql, nil, nil, nil))
    }

    func prepare(_ sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        try check(sqlite3_prepare_v2(handle, sql, -1, &statement, nil))
        guard let statement else { throw QuickToolError("文件索引不可用，请重建。") }
        return statement
    }

    func bind(_ value: String, to statement: OpaquePointer, at index: Int32) throws {
        // SQLITE_TRANSIENT makes the statement own the bytes after the Swift string leaves scope.
        try check(sqlite3_bind_text(statement, index, value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)))
    }
}
