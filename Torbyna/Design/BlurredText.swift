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
    /// The longest blurred piece. The real length stays unknown.
    private static let limit = 16

    var body: some View {
        let isMonospaced = ClipPresentation(item.type).isMonospaced, title = item.title(model.l10n)
        Group {
            if model.settings.hidesSecrets, !item.secrets.isEmpty {
                blurred(title as NSString, font: isMonospaced ? .monospacedSystemFont(ofSize: 13, weight: .regular) : .systemFont(ofSize: 14))
            } else {
                Text(verbatim: title)
            }
        }
        .font(isMonospaced ? Theme.code : Theme.body)
        .lineLimit(1)
        .truncationMode(.tail)
        // The soft edge of a blurred part does not make the row higher.
        .frame(height: 17)
    }

    private func blurred(_ title: NSString, font: NSFont) -> Text {
        var result = Text(verbatim: ""), place = 0
        for range in item.secrets {
            let image = BlurredText.image(min(max(range.length, 6), Self.limit), font: font, color: .black, side: 4)
            image.isTemplate = true
            result = result + Text(verbatim: title.substring(with: NSRange(location: place, length: range.location - place)))
                + Text(Image(nsImage: image)).baselineOffset(font.descender - BlurredText.margin)
            place = NSMaxRange(range)
        }
        return result + Text(verbatim: title.substring(from: place))
    }
}

extension ClipSummary {
    /// The title for VoiceOver.
    func spokenTitle(_ l10n: L10n, hidesSecrets: Bool) -> String {
        let title = title(l10n)
        guard hidesSecrets else { return title }
        return secrets.reversed().reduce(into: NSMutableString(string: title)) { $0.replaceCharacters(in: $1, with: l10n("hidden")) } as String
    }
}
