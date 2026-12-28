import AppKit
import TorbynaCore

/// What ⌘V or dropping puts into the text of the preview
enum PastedContent: Equatable {
    case plain(String)
    case styled(FormattedText)
    /// It cannot be shown with its styles, or a picture was asked for without them.
    case refused

    /// How long ⌘V waits for the styles of a slow app. Then the text comes without them.
    static let limit = Duration.seconds(1)

    /// Something that was copied as an address and nothing else
    @MainActor static func address(in pasteboard: NSPasteboard) -> String? {
        guard case .text(let text)? = PasteboardReader.read(pasteboard) else { return nil }
        return LinkAddress.pasted(text)
    }

    /// `nil` if there is nothing to paste.
    /// - Parameter isPlain: only letters
    @MainActor static func read(_ pasteboard: NSPasteboard, isPlain: Bool, limit: Duration = limit) -> PastedContent? {
        guard let first = PasteboardReader.read(pasteboard) else { return nil }
        switch first {
        case .files(let urls):
            let names = urls.map(\.lastPathComponent)
            if isPlain { return .plain(names.joined(separator: "\n")) }
            let texts = zip(urls, names).map { url, name in FormattedText.picture(at: url) ?? .plain(name) }
            return texts.contains { !$0.pictures.isEmpty } ? .styled(.lines(texts)) : .plain(names.joined(separator: "\n"))
        case .image:
            guard !isPlain else { return .refused }
            // Several pictures come as several items.
            let images = PasteboardReader.readAll(pasteboard).compactMap {
                if case .image(let data) = $0 { FormattedText.picture(light(data), name: nil) } else { nil }
            }
            return images.isEmpty ? .refused : .styled(.lines(images))
        case .text(let text):
            let own = text.replacing("\u{FFFC}", with: "")
            guard !isPlain, let formats = FormatReader.readNow(pasteboard, limit: limit) else { return own.isEmpty ? nil : .plain(own) }
            switch FormattedText.read(formats, text: text) {
            case .plain: return own.isEmpty ? nil : .plain(own)
            case .tooLarge: return .refused
            case .formatted(let formatted): return .styled(formatted)
            }
        }
    }

    /// Screenshots are often in TIFF, which is many times larger.
    private static func light(_ data: Data) -> Data {
        guard let image = NSBitmapImageRep(data: data), data.starts(with: [0x4D, 0x4D]) || data.starts(with: [0x49, 0x49]) else {
            return data
        }
        return image.representation(using: .png, properties: [:]) ?? data
    }
}
