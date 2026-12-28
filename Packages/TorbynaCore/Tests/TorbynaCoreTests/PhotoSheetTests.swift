import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import Testing
import os

@testable import TorbynaCore

/// Made-up photos of a sheet of paper.
@Suite(.serialized, .readsImages) struct PhotoSheetTests {
    private static let tilted = PhotoSheet.Corners(
        bottomLeft: CGPoint(x: 0.08, y: 0.1),
        bottomRight: CGPoint(x: 0.92, y: 0.2),
        topRight: CGPoint(x: 0.75, y: 0.9),
        topLeft: CGPoint(x: 0.28, y: 0.8)
    )
    private static let straight = PhotoSheet.Corners(
        bottomLeft: CGPoint(x: 0.1, y: 0.1),
        bottomRight: CGPoint(x: 0.9, y: 0.1),
        topRight: CGPoint(x: 0.9, y: 0.9),
        topLeft: CGPoint(x: 0.1, y: 0.9)
    )
    private let size = CGSize(width: 1100, height: 850)

    private func isClose(_ point: CGPoint, _ other: CGPoint) -> Bool { abs(point.x - other.x) < 0.0001 && abs(point.y - other.y) < 0.0001 }

    /// The lines on a sheet of 1500 × 1100 that lies on a table.
    private func photo(_ lines: [String], _ corners: PhotoSheet.Corners) throws -> CGImage {
        let context = try #require(
            CGContext(
                data: nil,
                width: 1500,
                height: 1100,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        defer { NSGraphicsContext.current = nil }
        NSColor(white: 0.97, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: 1500, height: 1100).fill()
        for (index, line) in lines.enumerated() {
            (line as NSString).draw(
                at: NSPoint(x: 110, y: 900 - 120 * CGFloat(index)),
                withAttributes: [.font: NSFont.systemFont(ofSize: 48), .foregroundColor: NSColor.black]
            )
        }
        func place(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x * size.width, y: point.y * size.height) }
        let filter = CIFilter.perspectiveTransform()
        filter.inputImage = CIImage(cgImage: try #require(context.makeImage()))
        (filter.bottomLeft, filter.bottomRight) = (place(corners.bottomLeft), place(corners.bottomRight))
        (filter.topLeft, filter.topRight) = (place(corners.topLeft), place(corners.topRight))
        let frame = CGRect(origin: .zero, size: size)
        let table = CIImage(color: CIColor(red: 0.42, green: 0.3, blue: 0.2)).cropped(to: frame)
        let sheet = try #require(filter.outputImage)
        return try #require(CIContext().createCGImage(sheet.composited(over: table), from: frame))
    }

    @Test func placesInThePhoto() {
        let corners = Self.tilted
        #expect(
            isClose(corners.inPhoto(CGPoint(x: 0, y: 0)), corners.bottomLeft)
                && isClose(corners.inPhoto(CGPoint(x: 1, y: 0)), corners.bottomRight)
        )
        #expect(
            isClose(corners.inPhoto(CGPoint(x: 1, y: 1)), corners.topRight)
                && isClose(corners.inPhoto(CGPoint(x: 0, y: 1)), corners.topLeft)
        )
        #expect(isClose(Self.straight.inPhoto(CGPoint(x: 0.25, y: 0.5)), CGPoint(x: 0.3, y: 0.5)))
        let box = corners.inPhoto(CGRect(x: 0, y: 0, width: 1, height: 1))
        #expect(isClose(box.origin, CGPoint(x: 0.08, y: 0.1)) && isClose(CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: 0.92, y: 0.9)))
        #expect(corners.isTilted(in: size) && !Self.straight.isTilted(in: size))
        // Found on a screenshot between the ends of its lines: the top and the bottom are straight.
        let falseSheet = PhotoSheet.Corners(
            bottomLeft: CGPoint(x: 0.02, y: 0),
            bottomRight: CGPoint(x: 0.7, y: 0),
            topRight: CGPoint(x: 0.95, y: 1),
            topLeft: CGPoint(x: 0, y: 1)
        )
        #expect(!falseSheet.isTilted(in: size))
        #expect(corners.contains(CGPoint(x: 0.5, y: 0.5)) && !corners.contains(CGPoint(x: 0.1, y: 0.8)))
    }

    /// The password is found on the straight sheet, but covered in the photo.
    @Test func sheetAtAnAngle() throws {
        let lines = [
            "Протокол садового товариства", "Полагодити паркан біля брами", "Password: tulip7531x", "The meeting is in August",
            "Закупити 350 цибулин тюльпанів"
        ]
        let photo = try photo(lines, Self.tilted)
        #expect(PhotoSheet(in: photo) != nil)
        let found = try TextRecognizer.recognize(photo)
        #expect(found.text.components(separatedBy: "\n") == lines)

        let font = [NSAttributedString.Key.font: NSFont.systemFont(ofSize: 48)]
        let start = 110 + ("Password: " as NSString).size(withAttributes: font).width
        let end = 110 + (lines[2] as NSString).size(withAttributes: font).width
        for x in stride(from: start, through: end, by: 20) {
            // The middle of the letters of the third line
            let place = Self.tilted.inPhoto(CGPoint(x: x / 1500, y: (900 - 240 + 26) / 1100))
            #expect(
                found.secretAreas.contains {
                    CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height).contains(CGPoint(x: place.x, y: 1 - place.y))
                }
            )
        }
    }

    /// A window on a screenshot is a sheet with straight sides.
    @Test func straightSheetStays() throws {
        let lines = ["The garden in spring", "Троянди та тюльпани", "The end of the page"]
        let photo = try photo(lines, Self.straight)
        #expect(PhotoSheet(in: photo) == nil)
        #expect(try TextRecognizer.recognize(photo).text.components(separatedBy: "\n") == lines)
    }

    /// A dictionary that never answers must not hold up the reading.
    @Test func silentDictionary() {
        let asked = OSAllocatedUnfairLock(initialState: 0)
        let end = DispatchSemaphore(value: 0)
        let checker = WordChecker(limit: .milliseconds(100)) { word in
            asked.withLock { $0 += 1 }
            if word == "tulip" { end.wait() }
            return word != "gadren"
        }
        #expect(checker.known(["garden", "gadren"]) == ["garden"])
        #expect(checker.known(["tulip"]) == nil && checker.known(["garden"]) == nil)
        #expect(asked.withLock { $0 } == 3)
        end.signal()
    }

    /// A line of misspelled words counts as known only if macOS has no dictionary.
    @Test(.enabled(if: KnownWords.share(in: "зворін gadren") == 0)) func knownWords() {
        #expect(KnownWords.share(in: "Протокол зборів") == 1 && KnownWords.share(in: "The garden") == 1)
        #expect(KnownWords.share(in: "Протокол зворін") < 1 && KnownWords.share(in: "The gadren") < 1)
        // Numbers and short words say nothing.
        #expect(KnownWords.share(in: "12 : x7 яб") == 1 && KnownWords.share(in: "") == 1)
    }
}
