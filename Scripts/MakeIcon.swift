import AppKit

@main struct MakeIcon {
    private static let icnsTags: [(file: String, tag: String)] = [
        ("icon_16x16.png", "icp4"),
        ("icon_16x16@2x.png", "ic11"),
        ("icon_32x32.png", "icp5"),
        ("icon_32x32@2x.png", "ic12"),
        ("icon_128x128.png", "ic07"),
        ("icon_128x128@2x.png", "ic13"),
        ("icon_256x256.png", "ic08"),
        ("icon_256x256@2x.png", "ic14"),
        ("icon_512x512.png", "ic09"),
        ("icon_512x512@2x.png", "ic10"),
    ]

    static func main() throws {
        if CommandLine.arguments.count == 4, CommandLine.arguments[1] == "--pack-icns" {
            try packICNS(
                iconset: URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true),
                output: URL(fileURLWithPath: CommandLine.arguments[3], isDirectory: false))
            return
        }
        guard CommandLine.arguments.count == 3, let image = NSImage(contentsOfFile: CommandLine.arguments[2]) else {
            throw NSError(domain: "QuintBar.MakeIcon", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Usage: MakeIcon <destination.iconset> <source.png>"])
        }
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for base in [16, 32, 128, 256, 512] {
            let logical = NSSize(width: base, height: base)

            for scale in [1, 2] {
                let pixels = base * scale
                guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                      let bitmap = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: space,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                else { throw CocoaError(.coderInvalidValue) }
                bitmap.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: false)
                image.draw(in: NSRect(origin: .zero, size: logical))
                NSGraphicsContext.restoreGraphicsState()

                guard let rendered = bitmap.makeImage() else { throw CocoaError(.coderInvalidValue) }
                let rep = NSBitmapImageRep(cgImage: rendered)
                rep.size = logical
                guard let data = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.coderInvalidValue) }
                let filename = "icon_\(base)x\(base)" + (scale == 2 ? "@2x.png" : ".png")
                try data.write(to: folder.appendingPathComponent(filename), options: .atomic)
            }
        }
    }

    private static func packICNS(iconset: URL, output: URL) throws {
        var chunks = Data()
        for entry in icnsTags {
            let png = try Data(contentsOf: iconset.appendingPathComponent(entry.file))
            var chunkLen = UInt32(8 + png.count).bigEndian
            chunks.append(contentsOf: entry.tag.utf8)
            withUnsafeBytes(of: &chunkLen) { chunks.append(contentsOf: $0) }
            chunks.append(png)
        }
        var out = Data()
        out.append(contentsOf: "icns".utf8)
        var totalLen = UInt32(8 + chunks.count).bigEndian
        withUnsafeBytes(of: &totalLen) { out.append(contentsOf: $0) }
        out.append(chunks)
        try out.write(to: output, options: .atomic)
    }
}
