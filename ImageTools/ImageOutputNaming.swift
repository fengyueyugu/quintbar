import Darwin
import Foundation

enum ImageOutputNaming {
    /// Atomically reserves a non-conflicting output copy path using `O_CREAT | O_EXCL | O_NOFOLLOW`
    /// and writes `data` into it. Guarantees the original file is never overwritten even under
    /// concurrent batch runs.
    static func writeCopyAtomically(
        _ data: Data,
        forSource sourceURL: URL,
        targetExtension: String,
        isFormatConversion: Bool,
        destination: ImageOutputDestination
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
                throw ImageToolError.outputWriteFailed("无法创建输出文件夹：\(dir.lastPathComponent)")
            }
            outputDir = dir
        }

        let stem = standardizedSource.deletingPathExtension().lastPathComponent
        let cleanStem = stem.isEmpty ? "image" : stem
        let ext = targetExtension.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).lowercased()
        let finalExt = ext.isEmpty ? "img" : ext
        let suffixTag = isFormatConversion ? "converted" : "compressed"

        for attempt in 0..<1000 {
            let fileName: String
            if attempt == 0 && (isFormatConversion || outputDir.path != standardizedSource.deletingLastPathComponent().path) {
                // e.g. converting photo.png -> photo.jpg when photo.jpg doesn't exist yet,
                // or saving to a separate output folder.
                let directCandidate = "\(cleanStem).\(finalExt)"
                let directURL = outputDir.appendingPathComponent(directCandidate).standardizedFileURL
                if directURL.path != standardizedSource.path {
                    fileName = directCandidate
                } else {
                    fileName = "\(cleanStem)-\(suffixTag).\(finalExt)"
                }
            } else if attempt == 0 {
                fileName = "\(cleanStem)-\(suffixTag).\(finalExt)"
            } else if attempt == 1 && (isFormatConversion || outputDir.path != standardizedSource.deletingLastPathComponent().path) {
                fileName = "\(cleanStem)-\(suffixTag).\(finalExt)"
            } else {
                fileName = "\(cleanStem)-\(suffixTag)-\(attempt).\(finalExt)"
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
                throw ImageToolError.outputWriteFailed(String(cString: strerror(errno)))
            }

            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            do {
                try handle.write(contentsOf: data)
                try handle.synchronize()
                try handle.close()
                return candidateURL
            } catch {
                try? handle.close()
                _ = unlink(candidateURL.path)
                throw ImageToolError.outputWriteFailed(error.localizedDescription)
            }
        }

        throw ImageToolError.outputWriteFailed("同名输出副本数量超过上限（1000），请清理或更换输出目录。")
    }
}
