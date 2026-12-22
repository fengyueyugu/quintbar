import Foundation
import SQLite3

struct QuickToolError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// A build owns its private database until the store publishes it. Readers never observe a half-built index.
struct QuickFileIndex: Sendable {
    struct Summary: Codable, Equatable, Sendable {
        let folders: [String]
        let count: Int
        let skipped: Int
        let date: Date
        let usesTrigrams: Bool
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

    func build(folders: [String], progress: (Int) -> Void = { _ in }) throws -> Summary {
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        let db = try QuickDatabase(url, writing: true)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        try db.execute("PRAGMA journal_mode=OFF; PRAGMA synchronous=OFF; PRAGMA temp_store=MEMORY")
        try db.execute("CREATE TABLE files(name TEXT NOT NULL, path TEXT NOT NULL); CREATE TABLE metadata(info TEXT); BEGIN")
        let insert = try db.prepare("INSERT INTO files(name, path) VALUES (?, ?)")
        defer { sqlite3_finalize(insert) }

        let keys: [URLResourceKey] = [.isRegularFileKey, .isPackageKey, .isSymbolicLinkKey]
        let cache = Self.physicalPath(url.deletingLastPathComponent().path)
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
                if file.path == cache { enumerator.skipDescendants(); continue }
                guard let values = try? file.resourceValues(forKeys: Set(keys)) else { skipped += 1; continue }
                guard values.isSymbolicLink != true,
                      values.isRegularFile == true || (values.isPackage == true && file.pathExtension.lowercased() != "app")
                else { continue }
                sqlite3_reset(insert)
                try db.bind(QuickSearch.fold(file.lastPathComponent), to: insert, at: 1)
                try db.bind(file.path, to: insert, at: 2)
                try db.check(sqlite3_step(insert), expected: SQLITE_DONE)
                count += 1
                if count.isMultiple(of: 2_000) { progress(count) }
            }
        }
        try Task.checkCancellation()
        // FTS narrows substring matches. On SQLite builds without trigram support, use the same literal query.
        let usesTrigrams = (try? db.execute("CREATE VIRTUAL TABLE terms USING fts5(name, content='files', tokenize='trigram')")) != nil
        if usesTrigrams { try db.execute("INSERT INTO terms(terms) VALUES('rebuild')") }
        let summary = Summary(folders: folders, count: count, skipped: skipped, date: Date(), usesTrigrams: usesTrigrams)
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
        try Task.checkCancellation()
        let db = try QuickDatabase(url)
        let summary = try readSummary(db)
        guard !folders.isEmpty, folders == summary.folders else { return [] }
        guard input.utf8.count <= 1024, !input.utf8.contains(0) else { return [] }
        let query = QuickFileQuery(input)
        let (sql, parameters) = Self.statement(for: query, useFTS: summary.usesTrigrams)
        let statement = try db.prepare(sql)
        defer { sqlite3_finalize(statement) }
        for (offset, value) in parameters.enumerated() {
            try db.bind(value, to: statement, at: Int32(offset + 1))
        }
        var urls: [URL] = []
        while urls.count < QuickSearch.limit {
            let status = sqlite3_step(statement)
            if status == SQLITE_DONE { break }
            try db.check(status, expected: SQLITE_ROW)
            try Task.checkCancellation()
            guard let path = sqlite3_column_text(statement, 0) else { continue }
            let file = URL(fileURLWithPath: String(cString: path), isDirectory: false)
            if Self.currentFile(file, folders: folders) { urls.append(file) }
        }
        return urls
    }

    // Apply every condition before LIMIT. A rare "xx ppt" hit must survive even when
    // hundreds of unrelated documents match just "xx" or just the extension.
    private static func statement(for query: QuickFileQuery, useFTS: Bool) -> (String, [String]) {
        if query.words.isEmpty && query.suffixes.isEmpty { return ("SELECT path FROM files LIMIT 160", []) }
        var parameters: [String] = []
        func bind(_ value: String) -> String {
            parameters.append(value)
            return "?\(parameters.count)"
        }
        var filter = ""
        if useFTS, let match = query.trigramFilter {
            filter = "WHERE rowid IN (SELECT rowid FROM terms WHERE terms MATCH \(bind(match)))"
        }
        // Use the existing folded file names, so an upgrade can search a previous index immediately.
        // Remove a matched extension before checking fragments: the 'x' in .pptx isn't part of the title.
        let suffixCases = query.suffixes.map { suffix in
            let parameter = bind(suffix)
            return "WHEN substr(name, -length(\(parameter))) = \(parameter) THEN substr(name, 1, length(name) - length(\(parameter)))"
        }
        let stem = suffixCases.isEmpty ? "name" : "CASE " + suffixCases.joined(separator: " ") + " END"
        var conditions = ["base IS NOT NULL"]
        for word in query.words { conditions.append("instr(base, \(bind(word))) > 0") }
        let phrase = bind(query.phrase)
        let sql = """
            WITH candidates AS (SELECT path, name, \(stem) AS base FROM files \(filter))
            SELECT path FROM candidates WHERE \(conditions.joined(separator: " AND "))
            ORDER BY CASE WHEN base = \(phrase) THEN 0 WHEN instr(base, \(phrase)) = 1 THEN 1
                          WHEN instr(base, \(phrase)) > 0 THEN 2 ELSE 3 END,
                     length(name), name, path LIMIT 160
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
