import AppKit
import Foundation
import Testing

@testable import TorbynaCore

/// Made-up screenshots that Vision does not read whole.
@Suite(.serialized, .readsImages) struct ImagePartsTests {
    private struct Word { let text: String, x, y: CGFloat }

    private func picture(_ width: Int, _ height: Int, _ words: [Word], font: NSFont = .systemFont(ofSize: 13)) -> Data {
        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        defer { NSGraphicsContext.current = nil }
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        // `y` is the top of the line, counted from the top.
        for word in words {
            (word.text as NSString).draw(
                at: NSPoint(x: word.x, y: CGFloat(height) - word.y - font.pointSize * 1.2),
                withAttributes: [.font: font, .foregroundColor: NSColor.black]
            )
        }
        return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
    }

    @Test(arguments: [(700, 450), (1000, 1000), (1001, 900), (2880, 1800), (1200, 12_000), (5120, 1440), (2561, 3999)])
    func partsCoverThePicture(width: Int, height: Int) {
        let rows = ImageParts.parts(width: width, height: height)
        let parts = rows.flatMap(\.self)
        #expect(parts.allSatisfy { $0.frame.width <= 1_000 && $0.frame.height <= 1_000 && $0.frame.contains($0.zone) })
        #expect(parts.allSatisfy { CGRect(x: 0, y: 0, width: width, height: height).contains($0.frame) })
        // The zones have no gaps and no common places.
        #expect(parts.reduce(0) { $0 + $1.zone.width * $1.zone.height } == CGFloat(width * height))
        for (left, right) in zip(rows[0], rows[0].dropFirst()) {
            #expect(left.zone.maxX == right.zone.minX && left.frame.maxX - right.frame.minX >= 198)
        }
        for (above, below) in zip(rows, rows.dropFirst()) {
            #expect(above[0].zone.maxY == below[0].zone.minY && above[0].frame.maxY - below[0].frame.minY >= 138)
        }
        #expect(parts.count == 1 || width > 1_000 || height > 1_000)
    }

    @Test func placeInTheWholePicture() {
        let part = ImageParts.Part(
            frame: CGRect(x: 100, y: 200, width: 200, height: 100),
            zone: CGRect(x: 100, y: 200, width: 200, height: 100),
            whole: CGSize(width: 400, height: 400)
        )
        #expect(
            part.inWhole(CGRect(x: 0, y: 0, width: 1, height: 1)) == CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.25)
                && part.area == part.inWhole(CGRect(x: 0, y: 0, width: 1, height: 1))
        )
        #expect(part.inWhole(CGRect(x: 0.5, y: 0.5, width: 0.25, height: 0.5)) == CGRect(x: 0.5, y: 0.375, width: 0.125, height: 0.125))
    }

    /// Vision found nothing at all in such pictures.
    @Test func longAndWidePictures() throws {
        let rows = (0..<40).map { "Tulip meadow \($0 + 10) garden" }
        let long = try TextRecognizer.recognize(
            picture(1000, 8000, rows.enumerated().map { Word(text: $1, x: 40, y: 30 + 197 * CGFloat($0)) })
        )
        #expect(long.text.split(separator: "\n").map(String.init) == rows)
        let wide = try TextRecognizer.recognize(
            picture(2400, 600, rows.prefix(4).enumerated().map { Word(text: $1, x: 40, y: 30 + 150 * CGFloat($0)) })
        )
        #expect(wide.text.split(separator: "\n").map(String.init) == Array(rows.prefix(4)))
    }

    /// One line lies in three parts. No word is lost, cut or read twice, and the password in it is covered.
    @Test func lineOverTheBorders() throws {
        let words = ["garden", "tulip", "meadow", "daisy", "forest", "river", "stone", "cloud", "autumn", "winter"]
        let font = NSFont.systemFont(ofSize: 26)
        var line = ""
        var width: CGFloat = 0
        var index = 0
        while width < 3300 {
            line += words[index % words.count] + " "
            index += 1
            width = (line as NSString).size(withAttributes: [.font: font]).width
        }
        line.removeLast()
        let found = try TextRecognizer.recognize(
            picture(3500, 900, [Word(text: line, x: 40, y: 100), Word(text: "The next line", x: 40, y: 200)], font: font)
        )
        #expect(found.text == line + "\nThe next line" && found.secretAreas.isEmpty)
    }

    /// A password anywhere: next to the edges and in the common pieces of the parts.
    @Test func passwordsEverywhere() throws {
        let font = NSFont(name: "Menlo", size: 13)!
        let start = ("DB_PASSWORD=" as NSString).size(withAttributes: [.font: font]).width
        let end = ("DB_PASSWORD=tulip7531x" as NSString).size(withAttributes: [.font: font]).width
        let places = (0..<14).map { CGPoint(x: 30 + 155 * CGFloat($0), y: 40 + 165 * CGFloat($0)) }
        let found = try TextRecognizer.recognize(
            picture(
                2400,
                2400,
                places.flatMap {
                    [Word(text: "DB_PASSWORD=tulip7531x", x: $0.x, y: $0.y), Word(text: "LOG_LEVEL=info", x: $0.x, y: $0.y + 22)]
                },
                font: font
            )
        )
        #expect(found.secretAreas.count == places.count)
        for place in places {
            #expect(
                found.secretAreas.contains {
                    $0.x * 2400 <= place.x + start + 3 && ($0.x + $0.width) * 2400 >= place.x + end - 3 && $0.y * 2400 < place.y + 9
                        && ($0.y + $0.height) * 2400 > place.y + 9
                }
            )
        }
    }

    /// The lines of code begin in different parts, but stay in their order after the sidebar.
    @Test func orderOfASidebarAndCode() throws {
        let code = ["func water {", "    let garden = 5", "        open(garden)", "    close(garden)"]
        let files = ["Tulip file", "Daisy file", "Meadow file"]
        let words =
            files.enumerated().map { Word(text: $1, x: 40, y: 100 + 40 * CGFloat($0)) }
            + code.enumerated().map {
                Word(
                    text: $1.trimmingCharacters(in: .whitespaces),
                    x: 1100 + 25 * CGFloat($1.prefix { $0 == " " }.count),
                    y: 100 + 40 * CGFloat($0)
                )
            }
        let text = try TextRecognizer.recognize(picture(2880, 1000, words, font: .systemFont(ofSize: 13))).text
        #expect(text.split(separator: "\n").map(String.init) == files + code.map { $0.trimmingCharacters(in: .whitespaces) })
    }

    @Test func placeOfAMissingLine() {
        func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat = 0.3) -> CGRect { CGRect(x: x, y: y, width: width, height: 0.02) }
        let title = box(0, 0.9, 1)
        let left = [box(0, 0.8), box(0, 0.7), box(0, 0.6)]
        let right = [box(0.5, 0.8), box(0.5, 0.6)]
        let boxes = [title] + left + right
        #expect(TextRecognizer.place(for: box(0.55, 0.7), in: boxes) == 5 && TextRecognizer.place(for: box(0, 0.65), in: boxes) == 3)
        // The first line of the right column goes after the whole left one.
        #expect(TextRecognizer.place(for: box(0.5, 0.85), in: [title] + left) == 4)
        // An indented line that ends before the next one begins
        #expect(
            TextRecognizer.place(for: box(0.33, 0.65), in: left, room: 0.05) == 2
                && TextRecognizer.place(for: box(0.33, 0.65), in: left) == 3
        )
        #expect(
            TextRecognizer.place(for: box(0, 0.95), in: boxes) == 0 && TextRecognizer.place(for: box(0.9, 0.5, 0.05), in: left) == 3
                && TextRecognizer.place(for: title, in: []) == 0
        )
    }

    /// Letters that are higher than the common piece of the parts, and a picture without any text.
    @Test func hugeLettersAndNoText() throws {
        #expect(
            try TextRecognizer.recognize(picture(2800, 2800, [Word(text: "TULIP", x: 150, y: 1100)], font: .boldSystemFont(ofSize: 700)))
                .text == "TULIP"
        )
        #expect(try TextRecognizer.recognize(pngData(width: 3000, height: 2000)).text.isEmpty)
    }
}
