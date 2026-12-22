#if DEBUG
import AppKit
import TorbynaCore

/// Made-up data for the saved debug history and the named test pasteboard.
@MainActor
enum DebugData {
    /// Fills a new database once, through the same path as real copies: types are detected by the classifier.
    static func fill(_ repository: DatabaseClipRepository, folder: URL) async {
        for item in SampleHistory.items() {
            guard let text = item.text else { continue }
            let capture = ClipCapture(.text(text), sourceName: item.sourceName, date: item.lastCopiedAt)
            guard let id = try? await repository.add(capture, limits: .unlimited) else { continue }
            if let pinnedAt = item.pinnedAt { try? await repository.setPinned(true, id: id, at: pinnedAt) }
        }
        let file = sampleFile(in: folder)
        _ = try? await repository.add(ClipCapture(.image(sampleImage()), sourceName: "Browser", date: Date() - 150), limits: .unlimited)
        _ = try? await repository.add(ClipCapture(.files([file]), sourceName: "Finder", date: Date() - 200), limits: .unlimited)
    }

    static func copyText(to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        pasteboard.setString("Test copy at \(Date().formatted(date: .omitted, time: .standard))", forType: .string)
    }

    static func copyImage(to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        pasteboard.setData(sampleImage(hue: .random(in: 0...1)), forType: .png)
    }

    static func copyFile(to pasteboard: NSPasteboard, folder: URL) {
        pasteboard.clearContents()
        pasteboard.writeObjects([sampleFile(in: folder) as NSURL])
    }

    private static func sampleFile(in folder: URL) -> URL {
        let file = folder.appending(path: "Sample report.txt")
        if !FileManager.default.fileExists(atPath: file.path) { try? Data("Made-up report\n".utf8).write(to: file) }
        return file
    }

    static func sampleImage(hue: CGFloat = 0.6) -> Data {
        let size = NSSize(width: 720, height: 450)
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let colors = [NSColor(hue: hue, saturation: 0.6, brightness: 0.9, alpha: 1), NSColor(hue: hue, saturation: 0.8, brightness: 0.4, alpha: 1)]
        NSGradient(colors: colors)?.draw(in: NSRect(origin: .zero, size: size), angle: 45)
        NSColor.white.setFill()
        NSBezierPath(ovalIn: NSRect(x: 260, y: 125, width: 200, height: 200)).fill()
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.representation(using: .png, properties: [:])!
    }
}
#endif
