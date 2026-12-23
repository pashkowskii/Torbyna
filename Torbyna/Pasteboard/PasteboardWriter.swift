import AppKit
import ImageIO
import TorbynaCore

/// Puts an item back exactly as it was copied.
@MainActor
enum PasteboardWriter {
    enum Outcome { case written, fileUnavailable, failed }

    /// A text with everything that its source app put next to it.
    static func write(_ formats: ClipFormats, to pasteboard: NSPasteboard) -> Outcome {
        let items = formats.items.map { entries in
            let item = NSPasteboardItem()
            for entry in entries { item.setData(entry.data, forType: .init(entry.type)) }
            return item
        }
        pasteboard.clearContents()
        return pasteboard.writeObjects(items) ? .written : .failed
    }

    static func write(_ payload: ClipCapture.Payload, to pasteboard: NSPasteboard) -> Outcome {
        switch payload {
        case .text(let text):
            pasteboard.clearContents()
            return pasteboard.setString(text, forType: .string) ? .written : .failed
        case .files(let urls):
            // Checked before clearing: the pasteboard stays as it was.
            guard urls.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else { return .fileUnavailable }
            pasteboard.clearContents()
            return pasteboard.writeObjects(urls as [NSURL]) ? .written : .failed
        case .image(let data): return write([data], to: pasteboard)
        }
    }

    /// Several images, each one as a part of its own. Some apps take only the first part.
    static func write(_ images: [Data], to pasteboard: NSPasteboard) -> Outcome {
        var items: [NSPasteboardItem] = []
        for data in images {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil), let type = CGImageSourceGetType(source) as String? else {
                return .fileUnavailable
            }
            let item = NSPasteboardItem()
            guard item.setData(data, forType: .init(type)) else { return .failed }
            // Many apps accept only PNG or TIFF, so other formats get a PNG copy next to the original.
            if type != "public.png", type != "public.tiff", let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) {
                item.setData(png, forType: .png)
            }
            items.append(item)
        }
        guard !items.isEmpty else { return .failed }
        pasteboard.clearContents()
        return pasteboard.writeObjects(items) ? .written : .failed
    }
}
