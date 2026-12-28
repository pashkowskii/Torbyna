import AppKit
import ImageIO
import TorbynaCore

/// Puts an item back exactly as it was copied.
@MainActor
enum PasteboardWriter {
    /// `cancelled` means that nobody waits for the content any more and the pasteboard stays as it was.
    enum Outcome { case written, fileUnavailable, failed, cancelled }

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

    static func write(_ text: String, to pasteboard: NSPasteboard) -> Outcome {
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string) ? .written : .failed
    }

    static func write(_ payload: ClipCapture.Payload, to pasteboard: NSPasteboard) async -> Outcome {
        switch payload {
        case .text(let text): return write(text, to: pasteboard)
        case .files(let urls):
            // Checked before clearing: the pasteboard stays as it was.
            guard urls.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else { return .fileUnavailable }
            pasteboard.clearContents()
            return pasteboard.writeObjects(urls as [NSURL]) ? .written : .failed
        case .image(let data): return await write([data], to: pasteboard)
        }
    }

    /// Asks other apps not to keep what was just written, as password managers do with their copies.
    static func markAsConcealed(_ pasteboard: NSPasteboard) {
        pasteboard.addTypes([.concealed], owner: nil)
        pasteboard.setData(Data(), forType: .concealed)
    }

    /// Several images, each one as a part of its own. Some apps take only the first part.
    static func write(_ images: [Data], to pasteboard: NSPasteboard) async -> Outcome {
        // The PNG copy of a large photo takes a second or more, and the panel would not answer.
        let ready = await Task.detached(priority: .userInitiated) { images.map(ReadyImage.init) }.value
        guard !Task.isCancelled else { return .cancelled }
        var items: [NSPasteboardItem] = []
        for image in ready {
            guard let image else { return .fileUnavailable }
            let item = NSPasteboardItem()
            guard item.setData(image.data, forType: .init(image.type)) else { return .failed }
            if let png = image.png { item.setData(png, forType: .png) }
            items.append(item)
        }
        guard !items.isEmpty else { return .failed }
        pasteboard.clearContents()
        return pasteboard.writeObjects(items) ? .written : .failed
    }

    private struct ReadyImage {
        let data: Data, type: String, png: Data?

        /// `nil` if it is not an image.
        init?(_ data: Data) {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil), let type = CGImageSourceGetType(source) as String? else {
                return nil
            }
            (self.data, self.type) = (data, type)
            // Many apps accept only PNG or TIFF, so other formats get a PNG copy next to the original.
            png =
                type == "public.png" || type == "public.tiff"
                ? nil : NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:])
        }
    }
}
