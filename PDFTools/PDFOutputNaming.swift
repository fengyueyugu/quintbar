import Darwin
import Foundation

enum PDFOutputNaming {
    private static let streamChunkSize = 64 * 1024

    /// Atomically reserves a non-conflicting output copy path using `O_CREAT | O_EXCL | O_NOFOLLOW`
    /// and streams `stagedFileURL` into it with bounded 64 KiB memory chunks.
    /// Guarantees original PDF files are NEVER overwritten even under concurrent batch execution.
    static func commitStagedFileAtomically(
        from stagedFileURL: URL,
        forSource sourceURL: URL,
        suffixTag: String,
        targetExtension: String = "pdf",
        destination: PDFOutputDestination
    ) throws -> URL {
        let reader: FileHandle
        do {
            reader = try FileHandle(forReadingFrom: stagedFileURL)
        } catch {
            throw PDFToolError.outputWriteFailed("无法读取暂存成品：\(error.localizedDescription)")
        }
        defer { try? reader.close() }

        return try reserveAndWriteAtomically(
            forSource: sourceURL,
            suffixTag: suffixTag,
            targetExtension: targetExtension,
            destination: destination
        ) { writer in
            while true {
                let chunk = try reader.read(upToCount: Self.streamChunkSize) ?? Data()
                if chunk.isEmpty { break }
                try writer.write(contentsOf: chunk)
            }
        }
    }

    static func writeDataAtomically(
        _ data: Data,
        forSource sourceURL: URL,
        suffixTag: String,
        targetExtension: String,
        destination: PDFOutputDestination
    ) throws -> URL {
        try reserveAndWriteAtomically(
            forSource: sourceURL,
            suffixTag: suffixTag,
            targetExtension: targetExtension,
            destination: destination
        ) { writer in
            try writer.write(contentsOf: data)
        }
    }

    private static func reserveAndWriteAtomically(
        forSource sourceURL: URL,
        suffixTag: String,
        targetExtension: String,
        destination: PDFOutputDestination,
        body: (FileHandle) throws -> Void
    ) throws -> URL {
        let standardizedSource = sourceURL.standardizedFileURL
        let outputDir: URL
        switch destination {
        case .sameDirectoryCopy:
            outputDir = standardizedSource.deletingLastPathComponent()
        case .customDirectory(let path):
            let dir = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            } catch {
                throw PDFToolError.outputWriteFailed("无法创建输出文件夹：\(dir.lastPathComponent)")
            }
            outputDir = dir
        }

        let rawStem = standardizedSource.deletingPathExtension().lastPathComponent
        let cleanStem = rawStem.isEmpty ? "document" : rawStem
        let cleanExt = targetExtension.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).lowercased()
        let finalExt = cleanExt.isEmpty ? "pdf" : cleanExt
        let cleanSuffix = suffixTag.trimmingCharacters(in: CharacterSet(charactersIn: "-_ "))

        for attempt in 0..<1000 {
            let fileName: String
            if cleanSuffix.isEmpty {
                fileName = attempt == 0
                    ? "\(cleanStem).\(finalExt)"
                    : "\(cleanStem)-\(attempt).\(finalExt)"
            } else {
                fileName = attempt == 0
                    ? "\(cleanStem)-\(cleanSuffix).\(finalExt)"
                    : "\(cleanStem)-\(cleanSuffix)-\(attempt).\(finalExt)"
            }

            let candidateURL = outputDir.appendingPathComponent(fileName).standardizedFileURL
            if candidateURL.path == standardizedSource.path {
                continue
            }

            let fd = open(candidateURL.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)
            if fd < 0 {
                if errno == EEXIST {
                    continue
                }
                throw PDFToolError.outputWriteFailed(String(cString: strerror(errno)))
            }

            let writer = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            do {
                try body(writer)
                try writer.synchronize()
                try writer.close()
                return candidateURL
            } catch {
                try? writer.close()
                _ = unlink(candidateURL.path)
                throw PDFToolError.outputWriteFailed(error.localizedDescription)
            }
        }

        throw PDFToolError.outputWriteFailed("同名输出副本数量超过上限（1000），请清理或更换输出目录。")
    }
}
