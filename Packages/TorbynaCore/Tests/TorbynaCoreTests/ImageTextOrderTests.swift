import AppKit
import Foundation
import Testing

@testable import TorbynaCore

/// Pieces of a text behind a window, and two readings of the same line. All texts are made up.
@Suite(.serialized, .readsImages) struct ImageTextOrderTests {
    private let size = CGSize(width: 1000, height: 500)

    /// Places in pixels from the top left corner, every line is 20 high.
    private func line(_ text: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, confidence: Float = 1) -> ImageTextOrder.Line {
        .init(text: text, box: CGRect(x: x / 1000, y: 1 - (y + 20) / 500, width: width / 1000, height: 0.04), confidence: confidence)
    }

    private func pieces(_ lines: [ImageTextOrder.Line]) -> [Int] { ImageTextOrder.pieces(in: lines, size: size).sorted() }

    private var window: [ImageTextOrder.Line] {
        [
            line("The garden wants to open the gate", 250, 100, 500), line("Enter the number of the meadow", 250, 140, 450),
            line("Allow", 700, 300, 60)
        ]
    }

    @Test func piecesAtBothEdges() {
        let left = [line("lip", 0, 60, 50), line("sy a", 0, 100, 60), line("ver", 0, 200, 50), line("INST", 1, 300, 55)]
        let right = [line("the r", 940, 100, 60), line("gar", 950, 200, 50), line("tuli", 945, 300, 55)]
        #expect(pieces(left + window + right) == [0, 1, 2, 3, 7, 8, 9])
        // Two short lines may be anything.
        #expect(pieces(Array(left.prefix(2)) + window).isEmpty)
        // One of them is longer because the window is transparent there.
        #expect(
            pieces(left + [line("meadow (wat", 0, 400, 260 - 20)] + left.map { line($0.text, 0, $0.box.minY * 100, 50) } + window).count
                == 9
        )
    }

    @Test func blurredLineBehindTheWindow() {
        let left = [line("lip", 0, 60, 50), line("sy a", 0, 100, 60), line("ver", 0, 400, 50)]
        // It is in the row of a piece. The same confidence in the text of the window is not a mistake.
        let blurred = line("tahe rno", 200, 400, 300, confidence: 0.3)
        let unsure = line("Sowing in April", 250, 250, 300, confidence: 0.3)
        #expect(pieces(left + window + [blurred, unsure]) == [0, 1, 2, 6])
        #expect(pieces(window + [blurred, unsure]).isEmpty)
    }

    /// The text itself begins right at the edge.
    @Test func textWithoutMarginsStays() {
        let code = [
            line("func water() {", 0, 0, 140), line("open(gate)", 40, 30, 100), line("}", 0, 60, 10), line("func grow() {", 0, 90, 130),
            line("wait(for: rain)", 40, 120, 150), line("}", 0, 150, 10)
        ]
        #expect(pieces(code).isEmpty)
        #expect(
            pieces([
                line("A long line about the garden", 0, 0, 400), line("tulip", 0, 30, 50), line("daisy", 0, 60, 50),
                line("rose", 500, 60, 50)
            ]).isEmpty
        )
        // A usual margin
        #expect(pieces([line("Tulip", 12, 0, 50), line("Daisy", 12, 30, 50), line("Rose", 12, 60, 50)] + window).isEmpty)
        // The lines at the edge are longer than the rest.
        #expect(
            pieces([line("Tulip garden", 0, 0, 120), line("Daisy meadow", 0, 30, 120), line("Rose", 0, 60, 50), line("5", 500, 0, 10)])
                .isEmpty
        )
        #expect(pieces([]).isEmpty)
    }

    /// The value touches the edge like a piece, but it must stay with its name.
    @Test func passwordAtTheEdgeIsHidden() throws {
        let context = CGContext(
            data: nil,
            width: 1000,
            height: 300,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        defer { NSGraphicsContext.current = nil }
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 1000, height: 300).fill()
        let font = NSFont.systemFont(ofSize: 26)
        for (index, row) in [("The network of the garden", "Daisy"), ("Password:", "tulip7531x"), ("Channel of the meadow", "11 or 12")]
            .enumerated()
        {
            let y = 220 - 80 * CGFloat(index)
            let width = (row.1 as NSString).size(withAttributes: [.font: font]).width
            (row.0 as NSString).draw(at: NSPoint(x: 60, y: y), withAttributes: [.font: font])
            (row.1 as NSString).draw(at: NSPoint(x: 1000 - width, y: y), withAttributes: [.font: font])
        }
        let found = try TextRecognizer.recognize(
            NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
        )
        #expect(found.text.contains("Password: tulip7531x") && found.secretAreas.count == 1)
    }

    @Test func lostSigns() {
        #expect(ImageTextOrder.hasLostSign("Enter the \"tulip number.", comparedTo: "Enter the \"tulip\" number."))
        #expect(
            ImageTextOrder.hasLostSign("water(garden", comparedTo: "water(garden)")
                && ImageTextOrder.hasLostSign("«Полити троянди", comparedTo: "«Полити троянди»")
        )
        #expect(!ImageTextOrder.hasLostSign("Enter the \"tulip\" number.", comparedTo: "Enter the \"tulip number."))
        // The other one has lost the only sign, and different quotes are the same.
        #expect(
            !ImageTextOrder.hasLostSign("func water {", comparedTo: "func water")
                && !ImageTextOrder.hasLostSign("“tulip”", comparedTo: "\"tulip\"")
        )
    }

    /// - Parameter behind: the lines behind the window, higher than it, so that only their beginnings and ends are seen.
    private func screenshot(window: [String], behind: String) -> Data {
        let context = CGContext(
            data: nil,
            width: 1000,
            height: 460,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        defer { NSGraphicsContext.current = nil }
        NSColor(white: 0.1, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: 1000, height: 460).fill()
        for row in 0..<12 {
            (behind as NSString).draw(
                at: NSPoint(x: -300 - 7 * CGFloat(row % 3), y: 420 - 36 * CGFloat(row)),
                withAttributes: [.font: NSFont(name: "Menlo", size: 22)!, .foregroundColor: NSColor(white: 0.8, alpha: 1)]
            )
        }
        NSColor(white: 0.18, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: 80, y: 20, width: 830, height: 420), xRadius: 30, yRadius: 30).fill()
        for (index, text) in window.enumerated() {
            (text as NSString).draw(
                at: NSPoint(x: 150, y: 370 - 70 * CGFloat(index)),
                withAttributes: [.font: NSFont.systemFont(ofSize: 26), .foregroundColor: NSColor.white]
            )
        }
        return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
    }

    private let behind = String(repeating: "Полийте томати і троянди зранку, а садок увечері. ", count: 4)

    @Test func windowComesFirst() throws {
        let window = ["The garden wants to open the \"meadow\" gate.", "Enter the number of the tulip", "Allow the visit"]
        let text = try TextRecognizer.recognize(screenshot(window: window, behind: behind)).text
        let lines = text.components(separatedBy: "\n")
        #expect(Array(lines.prefix(3)) == window)
        // Nothing is left out: the search still finds the pieces.
        #expect(lines.count > 12)
        #expect(RowTitle.make(imageText: text, width: 1000, height: 460, isConcealed: false).text == window[0])
    }

    @Test func passwordInTheWindowIsHidden() throws {
        // The piece in the row of "Password" is not its value.
        let found = try TextRecognizer.recognize(
            screenshot(window: ["The gate of the garden is closed", "Password", "tulip7531x"], behind: behind)
        )
        #expect(found.secretAreas.count == 1 && found.text.contains("Password\ntulip7531x"))
        #expect(
            SecretFinder.ranges(in: found.text, isRecognized: true).map { (found.text as NSString).substring(with: $0) } == ["tulip7531x"]
        )
    }
}
