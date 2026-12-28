import AppKit
@preconcurrency import CoreImage.CIFilterBuiltins
import TorbynaCore

/// Hides parts of a picture. The saved picture does not change.
enum BlurredImage {
    private static let context = CIContext()

    /// Every part is painted over, and blurred made-up letters are drawn on top: the real ones could be guessed even from their blurred shape.
    nonisolated static func hide(_ areas: [ImageArea], in image: CGImage) -> CGImage? {
        guard !areas.isEmpty else { return image }
        guard let canvas = canvas(image.width, image.height) else { return nil }
        let all = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        canvas.draw(image, in: all)
        for area in areas {
            guard area != .whole else {
                guard let colors = Self.canvas(4, 4) else { return nil }
                colors.interpolationQuality = .high
                colors.draw(image, in: CGRect(x: 0, y: 0, width: 4, height: 4))
                guard let colors = colors.makeImage() else { return nil }
                canvas.clear(all)
                canvas.interpolationQuality = .high
                canvas.draw(colors, in: all)
                continue
            }
            let line = CGRect(
                x: area.x * all.width,
                y: (1 - area.y - area.height) * all.height,
                width: area.width * all.width,
                height: area.height * all.height
            )
            // The found place is often a little smaller than the letters.
            let edge = max(line.height * 0.12, 1)
            let place = line.insetBy(dx: -edge, dy: -edge).integral.intersection(all)
            guard !place.isEmpty else { continue }
            let (paper, ink) = colors(of: place, in: canvas)
            canvas.setFillColor(paper)
            canvas.fill(place)
            if place.width > place.height, line.height >= 3, let letters = letters(place.size, height: line.height, ink) {
                canvas.draw(letters, in: place)
            }
        }
        return canvas.makeImage()
    }

    nonisolated private static func canvas(_ width: Int, _ height: Int) -> CGContext? {
        CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }

    /// The usual color of the edge and the color inside that differs from it most.
    nonisolated private static func colors(of place: CGRect, in canvas: CGContext) -> (paper: CGColor, ink: CGColor) {
        guard let data = canvas.data?.assumingMemoryBound(to: UInt8.self) else { return (.black, .white) }
        let left = Int(place.minX)
        let right = Int(place.maxX) - 1
        let top = canvas.height - Int(place.maxY)
        let bottom = canvas.height - Int(place.minY) - 1
        func pixel(_ x: Int, _ y: Int) -> [Int] { (0..<4).map { Int(data[y * canvas.bytesPerRow + x * 4 + $0]) } }
        func color(_ pixel: [Int]) -> CGColor {
            let parts = pixel.map { CGFloat($0) / 255 }
            let alpha = max(parts[3], 0.001)
            return CGColor(srgbRed: parts[0] / alpha, green: parts[1] / alpha, blue: parts[2] / alpha, alpha: 1)
        }
        let edge =
            (left...right).flatMap { [pixel($0, top), pixel($0, bottom)] } + (top...bottom).flatMap { [pixel(left, $0), pixel(right, $0)] }
        let paper = (0..<4).map { part in edge.map { $0[part] }.sorted()[edge.count / 2] }
        var ink = paper
        var difference = 0
        for y in stride(from: top, through: bottom, by: max(1, (bottom - top) / 24)) {
            for x in stride(from: left, through: right, by: max(1, (right - left) / 200)) {
                let pixel = pixel(x, y)
                let value = zip(pixel, paper).reduce(0) { $0 + abs($1.0 - $1.1) }
                if value > difference { (ink, difference) = (pixel, value) }
            }
        }
        return (color(paper), color(ink))
    }

    nonisolated private static func letters(_ size: CGSize, height: CGFloat, _ ink: CGColor) -> CGImage? {
        guard let canvas = canvas(Int(size.width), Int(size.height)) else { return nil }
        let font = CTFontCreateWithName("Menlo" as CFString, height * 0.75, nil)
        let count = min(Int(size.width / (height * 0.75 * 0.6)), 500)
        let text = NSAttributedString(
            string: BlurredText.letters(count),
            attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): ink
            ]
        )
        let line = CTLineCreateWithAttributedString(text)
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        canvas.textPosition = CGPoint(x: (size.width - width) / 2, y: size.height / 2 - height * 0.25)
        CTLineDraw(line, canvas)
        guard let sharp = canvas.makeImage() else { return nil }
        let filter = CIFilter.gaussianBlur()
        filter.inputImage = CIImage(cgImage: sharp)
        filter.radius = Float(height * 0.17)
        return filter.outputImage.flatMap { context.createCGImage($0, from: CGRect(origin: .zero, size: size)) }
    }
}
