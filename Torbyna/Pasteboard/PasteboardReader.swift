import AppKit
import TorbynaCore

/// Turns the pasteboard into one item: files, then text, then an image.
@MainActor
enum PasteboardReader {
    /// PNG goes first: it is exact and much smaller than the TIFF that macOS adds next to it.
    private static let imageTypes: [NSPasteboard.PasteboardType] =
        [.png] + ["public.jpeg", "public.heic", "com.compuserve.gif", "org.webmproject.webp"].map { .init($0) } + [.tiff]

    private static let webData = NSPasteboard.PasteboardType("org.chromium.web-custom-data")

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

    /// Password managers mark their copies with this type, see nspasteboard.org.
    static func isConcealed(_ pasteboard: NSPasteboard) -> Bool { pasteboard.types?.contains(.init("org.nspasteboard.ConcealedType")) == true }

    /// VS Code and editors made from it put the language of the text next to it. `nil` if nobody did.
    static func editorLanguage(_ pasteboard: NSPasteboard) -> String? {
        guard let data = pasteboard.data(forType: webData), let json = webValue("vscode-editor-data", in: data) else { return nil }
        return (try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])?["mode"] as? String
    }

    /// Chromium keeps the formats of a page in one block: its size, the number of pairs, then names and values.
    /// Every string is its length and UTF-16 characters, padded to four bytes.
    static func webValue(_ name: String, in data: Data) -> String? {
        let bytes = [UInt8](data)
        var position = 4
        func number() -> Int? {
            guard position + 4 <= bytes.count else { return nil }
            defer { position += 4 }
            return (0..<4).reduce(0) { $0 | Int(bytes[position + $1]) << (8 * $1) }
        }
        func string() -> String? {
            guard let length = number(), length <= (bytes.count - position) / 2 else { return nil }
            defer { position += (length * 2 + 3) / 4 * 4 }
            return String(decoding: (0..<length).map { UInt16(bytes[position + $0 * 2]) | UInt16(bytes[position + $0 * 2 + 1]) << 8 }, as: UTF16.self)
        }
        guard let count = number() else { return nil }
        for _ in 0..<min(count, 64) {
            guard let key = string(), let value = string() else { return nil }
            if key == name { return value }
        }
        return nil
    }

    private static func isLink(_ text: String) -> Bool {
        text.range(of: #"^\s*(https?|file|data|blob):\S+\s*$"#, options: .regularExpression) != nil
    }
}
