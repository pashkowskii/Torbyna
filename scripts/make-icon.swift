// Draws the app icon and the menu bar icons.
// Run from the project folder: swift scripts/make-icon.swift Torbyna/Assets.xcassets
import AppKit

let assets = URL(filePath: CommandLine.arguments[1])

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

extension CGContext {
    /// Coordinates start at the top left.
    func fill(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, radius: CGFloat, _ color: CGColor) {
        addPath(
            CGPath(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerWidth: radius, cornerHeight: radius, transform: nil)
        )
        setFillColor(color)
        fillPath()
    }

    /// Core Graphics does not scale shadows together with the drawing.
    func shadow(down: CGFloat, blur: CGFloat, _ color: CGColor) {
        let scale = abs(ctm.a)
        setShadow(offset: CGSize(width: 0, height: -down * scale), blur: blur * scale, color: color)
    }

    func gradient(_ path: CGPath, _ top: UInt32, _ bottom: UInt32) {
        saveGState()
        addPath(path)
        clip()
        let box = path.boundingBox
        let colors = [color(top), color(bottom)] as CFArray
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 1])!
        drawLinearGradient(gradient, start: CGPoint(x: box.midX, y: box.minY), end: CGPoint(x: box.midX, y: box.maxY), options: [])
        restoreGState()
    }
}

// MARK: App icon, 1024 × 1024: a bag with an embroidered band and the copied things in it

let blue: UInt32 = 0x0B57D0
let red: UInt32 = 0xE0432F
let shade = color(0x03245C, 0.45)

extension CGContext {
    /// A shape with a gradient and a shadow under it.
    func solid(_ path: CGPath, _ top: UInt32, _ bottom: UInt32, down: CGFloat, blur: CGFloat, _ shadowColor: CGColor) {
        saveGState()
        shadow(down: down, blur: blur, shadowColor)
        addPath(path)
        setFillColor(color(bottom))
        fillPath()
        restoreGState()
        gradient(path, top, bottom)
    }

    func diamond(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ hex: UInt32) {
        addLines(between: [
            CGPoint(x: x, y: y - radius), CGPoint(x: x + radius, y: y), CGPoint(x: x, y: y + radius), CGPoint(x: x - radius, y: y)
        ])
        closePath()
        setFillColor(color(hex))
        fillPath()
    }

    func card(_ center: CGPoint, _ size: CGSize, degrees: CGFloat, _ hex: UInt32, hasLines: Bool) {
        saveGState()
        translateBy(x: center.x, y: center.y)
        rotate(by: degrees * .pi / 180)
        let box = CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
        solid(
            CGPath(roundedRect: box, cornerWidth: 32, cornerHeight: 32, transform: nil),
            hex,
            hex,
            down: 6,
            blur: 16,
            color(0x03245C, 0.35)
        )
        if hasLines {
            fill(box.minX + 30, box.minY + 36, size.width - 60, 18, radius: 9, color(0xFFFFFF, 0.95))
            fill(box.minX + 30, box.minY + 72, (size.width - 60) * 0.62, 18, radius: 9, color(0xFFFFFF, 0.6))
        }
        restoreGState()
    }
}

/// Wider at the bottom, and the upper edge sags a little.
func bagPath(
    top: CGFloat,
    bottom: CGFloat,
    upperHalf: CGFloat,
    lowerHalf: CGFloat,
    radius: CGFloat,
    sag: CGFloat,
    middle: CGFloat = 512,
    corner: CGFloat = 20
) -> CGPath {
    let path = CGMutablePath()
    path.move(to: CGPoint(x: middle - upperHalf + corner, y: top))
    path.addQuadCurve(to: CGPoint(x: middle + upperHalf - corner, y: top), control: CGPoint(x: middle, y: top + sag))
    path.addQuadCurve(to: CGPoint(x: middle + upperHalf, y: top + corner), control: CGPoint(x: middle + upperHalf, y: top))
    path.addLine(to: CGPoint(x: middle + lowerHalf, y: bottom - radius))
    path.addQuadCurve(to: CGPoint(x: middle + lowerHalf - radius, y: bottom), control: CGPoint(x: middle + lowerHalf, y: bottom))
    path.addLine(to: CGPoint(x: middle - lowerHalf + radius, y: bottom))
    path.addQuadCurve(to: CGPoint(x: middle - lowerHalf, y: bottom - radius), control: CGPoint(x: middle - lowerHalf, y: bottom))
    path.addLine(to: CGPoint(x: middle - upperHalf, y: top + corner))
    path.addQuadCurve(to: CGPoint(x: middle - upperHalf + corner, y: top), control: CGPoint(x: middle - upperHalf, y: top))
    path.closeSubpath()
    return path
}

func handlePath(half: CGFloat, base: CGFloat, top: CGFloat, middle: CGFloat = 512) -> CGPath {
    let path = CGMutablePath()
    path.move(to: CGPoint(x: middle - half, y: base))
    path.addCurve(
        to: CGPoint(x: middle + half, y: base),
        control1: CGPoint(x: middle - half, y: top),
        control2: CGPoint(x: middle + half, y: top)
    )
    return path
}

func drawAppIcon(_ context: CGContext, isSmall: Bool) {
    // The standard macOS shape with its margins.
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186).cgPath
    context.solid(tile, 0x4A93FF, 0x0A4BB8, down: 12, blur: 24, color(0x000000, 0.3))

    let handle = handlePath(half: isSmall ? 178 : 172, base: 480, top: isSmall ? 50 : 62)
        .copy(strokingWithWidth: isSmall ? 54 : 42, lineCap: .round, lineJoin: .round, miterLimit: 4)
    context.solid(handle, 0xE6EFFD, 0xC3D5F3, down: 6, blur: 14, color(0x03245C, 0.35))

    // At small sizes there are fewer details, and they are larger.
    if isSmall {
        context.card(CGPoint(x: 414, y: 430), CGSize(width: 196, height: 300), degrees: -8, 0xFFB02E, hasLines: false)
        context.card(CGPoint(x: 610, y: 430), CGSize(width: 196, height: 300), degrees: 8, 0x17AFA8, hasLines: false)
    } else {
        context.card(CGPoint(x: 400, y: 440), CGSize(width: 168, height: 260), degrees: -9, 0xFFB02E, hasLines: true)
        context.card(CGPoint(x: 624, y: 440), CGSize(width: 168, height: 260), degrees: 9, 0x17AFA8, hasLines: true)
        context.card(CGPoint(x: 512, y: 412), CGSize(width: 176, height: 270), degrees: 0, 0xF0563F, hasLines: true)
    }

    let bag =
        isSmall
        ? bagPath(top: 452, bottom: 836, upperHalf: 250, lowerHalf: 262, radius: 120, sag: 18)
        : bagPath(top: 470, bottom: 832, upperHalf: 232, lowerHalf: 250, radius: 120, sag: 22)
    context.solid(bag, 0xFFFFFF, 0xE1EBFA, down: 14, blur: 32, shade)

    // The band goes around the bag, so its edges cut the pattern.
    context.saveGState()
    context.addPath(bag)
    context.clip()
    if isSmall {
        for (x, hex) in [(360, blue), (512, red), (664, blue)] as [(CGFloat, UInt32)] { context.diamond(x, 646, 82, hex) }
    } else {
        for y in [560, 746] as [CGFloat] { context.fill(200, y, 624, 10, radius: 0, color(blue)) }
        for index in -2...2 {
            let x = 512 + CGFloat(index) * 124
            let hex = index.isMultiple(of: 2) ? red : blue
            context.diamond(x, 658, 62, hex)
            context.diamond(x, 658, 34, 0xFFFFFF)
            context.diamond(x, 658, 16, hex)
        }
        for x in [326, 450, 574, 698] as [CGFloat] {
            for y in [598, 718] as [CGFloat] { context.diamond(x, y, 13, 0x7FA8EA) }
        }
    }
    context.restoreGState()
}

func png(_ pixels: Int, _ draw: (CGContext) -> Void) -> Data {
    let context = CGContext(
        data: nil,
        width: pixels,
        height: pixels,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.interpolationQuality = .high
    let scale = CGFloat(pixels) / 1024
    context.translateBy(x: 0, y: CGFloat(pixels))
    context.scaleBy(x: scale, y: -scale)
    draw(context)
    return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
}

// MARK: Menu bar icon, 18 × 18

/// Black with transparency: macOS colors it to match the menu bar.
func drawMenuBarIcon(_ context: CGContext, isPaused: Bool) {
    let black = color(0x000000)
    context.setStrokeColor(black)
    context.setLineWidth(1.4)
    context.setLineCap(.round)
    // A wide handle and a card in it, otherwise the bag looks like a padlock.
    context.addPath(handlePath(half: 4.9, base: 7.6, top: -0.9, middle: 9))
    context.strokePath()
    context.fill(6.6, 4.1, 4.8, 4, radius: 1, black)
    context.addPath(bagPath(top: 7.6, bottom: 16.4, upperHalf: 6.9, lowerHalf: 7.6, radius: 3.6, sag: 0, middle: 9, corner: 0.9))
    context.strokePath()
    if isPaused {
        context.fill(6.4, 9.6, 1.8, 4.8, radius: 0.7, black)
        context.fill(9.8, 9.6, 1.8, 4.8, radius: 0.7, black)
    } else {
        for x in [5.2, 9, 12.8] as [CGFloat] { context.diamond(x, 12, 1.7, 0x000000) }
    }
}

func menuBarPNG(scale: CGFloat, isPaused: Bool) -> Data {
    let pixels = Int(18 * scale)
    // `drawAppIcon` units are 1024 per side, these are 18.
    return png(pixels) { context in
        context.scaleBy(x: 1024 / 18, y: 1024 / 18)
        drawMenuBarIcon(context, isPaused: isPaused)
    }
}

// MARK: Files

func write(_ data: Data, _ path: String) throws {
    let url = assets.appending(path: path)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url)
}

func json(_ object: Any) throws -> Data {
    try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
}

let info: [String: Any] = ["author": "xcode", "version": 1]
var images: [[String: String]] = []
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(size)@\(scale)x.png"
        try write(png(size * scale) { drawAppIcon($0, isSmall: size <= 32) }, "AppIcon.appiconset/\(name)")
        images.append(["idiom": "mac", "size": "\(size)x\(size)", "scale": "\(scale)x", "filename": name])
    }
}
try write(json(["images": images, "info": info]), "AppIcon.appiconset/Contents.json")

for (name, isPaused) in [("MenuBar", false), ("MenuBarPaused", true)] {
    var images: [[String: String]] = []
    for scale in [1, 2] {
        let file = "\(name)@\(scale)x.png"
        try write(menuBarPNG(scale: CGFloat(scale), isPaused: isPaused), "\(name).imageset/\(file)")
        images.append(["idiom": "mac", "scale": "\(scale)x", "filename": file])
    }
    let properties = ["template-rendering-intent": "template"]
    try write(json(["images": images, "info": info, "properties": properties]), "\(name).imageset/Contents.json")
}
