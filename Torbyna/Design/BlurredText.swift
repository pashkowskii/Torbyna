import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI
import TorbynaCore

/// Blurred letters in place of a password. They are always the same made-up ones: a real password could be guessed even from its blurred shape.
@MainActor
enum BlurredText {
    nonisolated static func letters(_ count: Int) -> String {
        let letters = Array("maQe8wRu5nGoK3xs")
        return String((0..<count).map { letters[$0 % letters.count] })
    }

    nonisolated static let radius = 3.8
    /// Room around the letters for the soft edge.
    nonisolated static let margin = 7.0
    private static let context = CIContext()
    private static let cache = NSCache<NSString, NSImage>()

    /// The image is larger than the line of letters by `margin` on every side.
    static func image(_ count: Int, font: NSFont, color: NSColor, scale: CGFloat = 2) -> NSImage {
        let rgb = color.usingColorSpace(.sRGB) ?? .gray
        let key =
            "\(count) \(font.fontName) \(font.pointSize) \(rgb.redComponent) \(rgb.greenComponent) \(rgb.blueComponent) \(rgb.alphaComponent) \(scale)"
            as NSString
        if let image = cache.object(forKey: key) { return image }
        let text = NSAttributedString(string: letters(count), attributes: [.font: font, .foregroundColor: rgb])
        let size = NSSize(width: ceil(text.size().width) + 2 * margin, height: ceil(font.ascender - font.descender) + 2 * margin)
        let result = NSImage(size: size)
        if let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * scale),
            pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) {
            bitmap.size = size
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            text.draw(with: NSRect(x: margin, y: margin - font.descender, width: size.width, height: 0), options: [])
            NSGraphicsContext.restoreGraphicsState()
            let filter = CIFilter.gaussianBlur()
            filter.inputImage = CIImage(bitmapImageRep: bitmap)
            filter.radius = Float(radius * scale)
            let pixels = CGRect(x: 0, y: 0, width: bitmap.pixelsWide, height: bitmap.pixelsHigh)
            if let output = filter.outputImage, let blurred = context.createCGImage(output, from: pixels) {
                result.addRepresentation(NSBitmapImageRep(cgImage: blurred))
                result.representations.first?.size = size
            }
        }
        cache.setObject(result, forKey: key)
        return result
    }
}

/// The first line of an item. Passwords, tokens and keys in it are blurred, found words are marked.
struct ItemTitle: View {
    let model: PanelModel
    let item: ClipSummary

    var body: some View {
        let isMonospaced = ClipPresentation(item.type).isMonospaced
        MarkedText(
            text: item.title(model.l10n),
            secrets: model.settings.hidesSecrets && item.fileMatch == nil ? item.secrets : [],
            // The text for an item without letters is not its own.
            words: item.snippet.isEmpty && item.match == nil ? FoundWords() : model.foundWords,
            font: isMonospaced ? .monospacedSystemFont(ofSize: 12.5, weight: .regular) : .systemFont(ofSize: 13.5)
        )
        .lineLimit(1)
        // The soft edge of a blurred part does not make the row higher.
        .frame(height: 17)
    }
}

/// The line of a file that matches the search.
struct FileMatch: View {
    let model: PanelModel
    let item: ClipSummary

    var body: some View {
        MarkedText(
            text: item.fileMatch ?? "",
            secrets: model.settings.hidesSecrets ? item.secrets : [],
            words: model.foundWords,
            font: .systemFont(ofSize: 12)
        )
        .foregroundStyle(Theme.textSecondary)
        .lineLimit(1)
        .frame(height: 15)
    }
}

/// A short text with blurred parts and marked words.
struct MarkedText: View {
    let text: String
    let secrets: [NSRange]
    let words: FoundWords
    let font: NSFont
    /// The longest blurred piece. The real length stays unknown.
    private static let limit = 16

    var body: some View {
        let marks = words.ranges(in: text, outside: secrets)
        Group {
            if secrets.isEmpty, marks.isEmpty { Text(verbatim: text) } else { pieces(text as NSString, marks).textRenderer(MarkRenderer()) }
        }
        .font(Font(font))
    }

    private func pieces(_ text: NSString, _ marks: [NSRange]) -> Text {
        var result: [Text] = []
        var place = 0
        // A mark never touches a blurred part.
        let parts = (secrets.map { ($0, true) } + marks.map { ($0, false) }).sorted { $0.0.location < $1.0.location }
        for (number, (range, isSecret)) in parts.enumerated() {
            result.append(Text(verbatim: text.substring(with: NSRange(location: place, length: range.location - place))))
            if isSecret {
                result.append(Text(verbatim: BlurredText.letters(min(max(range.length, 6), Self.limit))).customAttribute(SecretMark()))
            } else {
                let word = Text(verbatim: text.substring(with: range)).foregroundStyle(Theme.text)
                result.append(word.customAttribute(WordMark(number: number)))
            }
            place = NSMaxRange(range)
        }
        return result.reduce(Text(verbatim: ""), +) + Text(verbatim: text.substring(from: place))
    }
}

private struct SecretMark: TextAttribute {}

private struct WordMark: TextAttribute {
    let number: Int
}

/// Blurs the secret parts, which have made-up letters already, so the real ones are never drawn. Found words get a background.
private struct MarkRenderer: TextRenderer {
    /// Room for the soft edge above and below. At the sides it would let a long line grow over what stands next to it.
    var displayPadding: EdgeInsets { EdgeInsets(top: BlurredText.margin, leading: 0, bottom: BlurredText.margin, trailing: 0) }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            // One word may consist of several runs.
            var words: [Int: CGRect] = [:]
            for run in line {
                guard let word = run[WordMark.self] else { continue }
                words[word.number] = run.typographicBounds.rect.union(words[word.number] ?? run.typographicBounds.rect)
            }
            for area in words.values {
                context.fill(Path(roundedRect: area.insetBy(dx: -0.5, dy: 0), cornerRadius: 3), with: .color(Theme.mark))
            }
            for run in line {
                var part = context
                if run[SecretMark.self] != nil { part.addFilter(.blur(radius: BlurredText.radius)) }
                part.draw(run)
            }
        }
    }
}

extension ClipSummary {
    /// The title for VoiceOver, with the found line of a file.
    func spokenTitle(_ l10n: L10n, hidesSecrets: Bool) -> String {
        let line = fileMatch ?? title(l10n)
        let spoken = hidesSecrets ? line.hiding(secrets, as: l10n("hidden")) : line
        return fileMatch == nil ? spoken : title(l10n) + ", " + spoken
    }
}

extension String {
    /// - Parameter ranges: in order and without overlaps.
    func hiding(_ ranges: [NSRange], as word: String) -> String {
        ranges.reversed().reduce(into: NSMutableString(string: self)) { $0.replaceCharacters(in: $1, with: word) } as String
    }
}
