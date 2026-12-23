import AppKit
import CoreImage.CIFilterBuiltins
import TorbynaCore
import SwiftUI

/// Blurred letters in place of a password. They are always the same made-up ones: a real password could be guessed even from its blurred shape.
@MainActor
enum BlurredText {
    nonisolated static func letters(_ count: Int) -> String {
        let letters = Array("maQe8wRu5nGoK3xs")
        return String((0..<count).map { letters[$0 % letters.count] })
    }

    private static let radius = 3.8
    /// Room around the letters for the soft edge.
    static let margin = 7.0
    private static let context = CIContext()
    private static let cache = NSCache<NSString, NSImage>()

    /// The image is larger than the line of letters by `margin` above and below, and by `side` on the left and on the right.
    static func image(_ count: Int, font: NSFont, color: NSColor, side: CGFloat = margin, scale: CGFloat = 2) -> NSImage {
        let rgb = color.usingColorSpace(.sRGB) ?? .gray
        let key = "\(count) \(font.fontName) \(font.pointSize) \(side) \(rgb.redComponent) \(rgb.greenComponent) \(rgb.blueComponent) \(rgb.alphaComponent) \(scale)" as NSString
        if let image = cache.object(forKey: key) { return image }
        let text = NSAttributedString(string: letters(count), attributes: [.font: font, .foregroundColor: rgb])
        let size = NSSize(width: ceil(text.size().width) + 2 * side, height: ceil(font.ascender - font.descender) + 2 * margin)
        let result = NSImage(size: size)
        if let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) {
            bitmap.size = size
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            text.draw(with: NSRect(x: side, y: margin - font.descender, width: size.width, height: 0), options: [])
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

/// The first line of an item. Passwords, tokens and keys in it are blurred.
struct ItemTitle: View {
    let model: PanelModel
    let item: ClipSummary

    var body: some View {
        let isMonospaced = ClipPresentation(item.type).isMonospaced
        SecretLine(
            text: item.title(model.l10n), secrets: model.settings.hidesSecrets && item.fileMatch == nil ? item.secrets : [],
            font: isMonospaced ? .monospacedSystemFont(ofSize: 13, weight: .regular) : .systemFont(ofSize: 14)
        )
        // The soft edge of a blurred part does not make the row higher.
        .frame(height: 17)
    }
}

/// The line of a file that matches the search.
struct FileMatch: View {
    let model: PanelModel
    let item: ClipSummary

    var body: some View {
        SecretLine(text: item.fileMatch ?? "", secrets: model.settings.hidesSecrets ? item.secrets : [], font: .systemFont(ofSize: 12))
            .foregroundStyle(Theme.textSecondary)
            .frame(height: 15)
    }
}

/// One line of text with blurred parts.
private struct SecretLine: View {
    let text: String
    let secrets: [NSRange]
    let font: NSFont
    /// The longest blurred piece. The real length stays unknown.
    private static let limit = 16

    var body: some View {
        Group {
            if secrets.isEmpty {
                Text(verbatim: text)
            } else {
                // The blurred images make the line higher, so usual text sets the place of the letters.
                Text(verbatim: " ").frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .leadingFirstTextBaseline) { blurred(text as NSString) }
            }
        }
        .font(Font(font))
        .lineLimit(1)
        .truncationMode(.tail)
    }

    private func blurred(_ text: NSString) -> Text {
        var result = Text(verbatim: ""), place = 0
        for range in secrets {
            let image = BlurredText.image(min(max(range.length, 6), Self.limit), font: font, color: .black, side: 4)
            image.isTemplate = true
            result = result + Text(verbatim: text.substring(with: NSRange(location: place, length: range.location - place)))
                + Text(Image(nsImage: image)).baselineOffset(font.descender - BlurredText.margin)
            place = NSMaxRange(range)
        }
        return result + Text(verbatim: text.substring(from: place))
    }
}

extension ClipSummary {
    /// The title for VoiceOver, with the found line of a file.
    func spokenTitle(_ l10n: L10n, hidesSecrets: Bool) -> String {
        let line = fileMatch ?? title(l10n)
        let spoken = !hidesSecrets ? line : secrets.reversed().reduce(into: NSMutableString(string: line)) { $0.replaceCharacters(in: $1, with: l10n("hidden")) } as String
        return fileMatch == nil ? spoken : title(l10n) + ", " + spoken
    }
}
