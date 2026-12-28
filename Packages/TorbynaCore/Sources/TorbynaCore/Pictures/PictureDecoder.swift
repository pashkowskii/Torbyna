import AppKit
import ImageIO

/// Opens pictures that came with a text or from the internet. Nothing in them is trusted: broken and enormous ones are refused.
public enum PictureDecoder {
    static let largestFile = 20_000_000
    private static let largestVector = 1_000_000
    /// A long screenshot of a page still fits.
    private static let mostPixels = 150_000_000, longestSide = 65_000

    /// The size in pixels. `nil` if it is not a picture that can be shown.
    static func size(of data: Data) -> CGSize? {
        guard !data.isEmpty, data.count <= largestFile else { return nil }
        if isVector(data) { return vector(data)?.size }
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
            let type = CGImageSourceGetType(source) as String?, type != "com.adobe.pdf",
            let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = facts[kCGImagePropertyPixelWidth] as? Int, let height = facts[kCGImagePropertyPixelHeight] as? Int,
            width > 0, height > 0, max(width, height) <= longestSide, width * height <= mostPixels
        else { return nil }
        // Photos lie on their side in the file.
        let isTurned = (facts[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        return isTurned ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    /// Documents count in points: a screenshot of a Retina screen takes half of its pixels.
    static func sizeInPoints(of data: Data) -> CGSize? {
        guard let size = size(of: data) else { return nil }
        guard !isVector(data), let source = CGImageSourceCreateWithData(data as CFData, nil),
            let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let density = facts[kCGImagePropertyDPIWidth] as? Double, (73...1_200).contains(density)
        else { return size }
        return CGSize(width: size.width * 72 / density, height: size.height * 72 / density)
    }

    /// The longer side gets at most this many pixels. An animation shows its first picture.
    public static func image(_ data: Data, maxPixelSize: Int) -> CGImage? {
        guard let size = size(of: data) else { return nil }
        guard isVector(data) else { return AttachmentStorage.thumbnail(of: data, maxPixelSize: maxPixelSize) }
        guard let picture = vector(data) else { return nil }
        let scale = min(Double(maxPixelSize) / max(size.width, size.height), 4)
        let area = CGRect(x: 0, y: 0, width: max((size.width * scale).rounded(), 1), height: max((size.height * scale).rounded(), 1))
        guard
            let canvas = CGContext(
                data: nil,
                width: Int(area.width),
                height: Int(area.height),
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: canvas, flipped: false)
        picture.draw(in: area)
        return canvas.makeImage()
    }

    /// The picture as an address for HTML. Browsers do not know all types of the system.
    static func address(_ data: Data) -> String {
        if isVector(data) { return "data:image/svg+xml;base64,\(data.base64EncodedString())" }
        let known = ["public.png": "png", "public.jpeg": "jpeg", "com.compuserve.gif": "gif", "org.webmproject.webp": "webp"]
        if let source = CGImageSourceCreateWithData(data as CFData, nil),
            let type = (CGImageSourceGetType(source) as String?).flatMap({ known[$0] })
        {
            return "data:image/\(type);base64,\(data.base64EncodedString())"
        }
        let result = NSMutableData()
        if let image = AttachmentStorage.thumbnail(of: data, maxPixelSize: 4_000),
            let target = CGImageDestinationCreateWithData(result, "public.png" as CFString, 1, nil)
        {
            CGImageDestinationAddImage(target, image, nil)
            CGImageDestinationFinalize(target)
        }
        return "data:image/png;base64,\((result as Data).base64EncodedString())"
    }

    // MARK: SVG

    /// Badges and diagrams of web pages
    static func isVector(_ data: Data) -> Bool {
        guard let first = data.prefix(64).first(where: { ![0xEF, 0xBB, 0xBF, 0x20, 0x09, 0x0A, 0x0D].contains($0) }),
            first == UInt8(ascii: "<")
        else { return false }
        return data.prefix(2_000).range(of: Data("<svg".utf8)) != nil
    }

    private static func vector(_ data: Data) -> NSImage? {
        // Declared entities can grow without an end.
        guard data.count <= largestVector, data.range(of: Data("<!ENTITY".utf8)) == nil, let image = NSImage(data: data), image.isValid
        else { return nil }
        let size = image.size
        return size.width >= 1 && size.height >= 1 && max(size.width, size.height) <= 20_000 ? image : nil
    }
}
