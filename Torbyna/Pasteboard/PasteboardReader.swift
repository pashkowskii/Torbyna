import AppKit
import TorbynaCore

/// Turns the pasteboard into one item: files, then text, then an image.
@MainActor
enum PasteboardReader {
    /// PNG goes first: it is exact and much smaller than the TIFF that macOS adds next to it.
    private static let imageTypes: [NSPasteboard.PasteboardType] =
        [.png] + ["public.jpeg", "public.heic", "com.compuserve.gif", "org.webmproject.webp"].map { .init($0) } + [.tiff]

    static func read(_ pasteboard: NSPasteboard) -> ClipCapture.Payload? {
        // Finder also puts file names on the pasteboard as text, so files are checked first.
        let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !files.isEmpty { return .files(files) }
        let imageType = pasteboard.availableType(from: imageTypes)
        let text = pasteboard.string(forType: .string) ?? ""
        // Spreadsheets add a picture of the cells to the text. Browsers add a link to the picture.
        if !text.isEmpty, imageType == nil || !isLink(text) { return .text(text) }
        if let imageType, let data = pasteboard.data(forType: imageType) { return .image(data) }
        return text.isEmpty ? nil : .text(text)
    }

    private static func isLink(_ text: String) -> Bool {
        text.range(of: #"^\s*(https?|file|data|blob):\S+\s*$"#, options: .regularExpression) != nil
    }
}
