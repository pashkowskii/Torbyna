import CoreText
import Foundation
import ImageIO
import Vision

/// Finds text in a picture with Apple Vision. Works on this Mac without the network.
public enum TextRecognizer {
    /// Increase it when recognition or `SecretFinder` gets better: all images are read again.
    static let version = 4

    private struct Line {
        let text: VNRecognizedText
        let box: CGRect
        /// Between this line and the next one.
        var end = "\n"
        /// The places of passwords in this line.
        var areas: [CGRect] = []
    }

    /// Up to this size the letters may be small, so the picture is also read enlarged. It is a whole screen that is not Retina.
    private static let smallImage = 2_600_000

    /// Lines from top to bottom. An empty text means that the picture has none.
    public static func recognize(_ image: Data) throws -> RecognizedText {
        var lines = marked(joined(try read(VNImageRequestHandler(data: image))))
        if let enlarged = enlarged(image) {
            lines = marked(corrected(lines, by: marked(joined(try read(VNImageRequestHandler(cgImage: enlarged))))))
        }
        let text = String(lines.map { $0.text.string + $0.end }.joined().dropLast())
        return RecognizedText(text: text, secretAreas: lines.flatMap(\.areas).map(ImageArea.init(fromBottom:)))
    }

    private static func read(_ handler: VNImageRequestHandler) throws -> [Line] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["uk-UA", "en-US"]
        request.automaticallyDetectsLanguage = true
        request.usesLanguageCorrection = true
        try handler.perform([request])
        return (request.results ?? []).compactMap { line in line.topCandidates(1).first.map { Line(text: $0, box: line.boundingBox) } }
    }

    private static func enlarged(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 20_000,
              ] as CFDictionary), image.width * image.height <= smallImage,
              let context = CGContext(
                  data: nil, width: image.width * 2, height: image.height * 2, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: context.width, height: context.height))
        return context.makeImage()
    }

    /// Finds the passwords in all lines together.
    private static func marked(_ lines: [Line]) -> [Line] {
        let secrets = SecretFinder.ranges(in: lines.map { $0.text.string + $0.end }.joined(), isRecognized: true)
        var start = 0
        return lines.map { line in
            var line = line
            let string = line.text.string, all = NSRange(location: start, length: string.utf16.count)
            line.areas = secrets.compactMap { secret in
                let part = NSIntersectionRange(secret, all)
                guard part.length > 0, let range = Range(NSRange(location: part.location - start, length: part.length), in: string) else { return nil }
                // Without an exact place the whole line is hidden.
                return place(of: range, in: line.text) ?? line.box
            }
            start = NSMaxRange(all) + 1
            return line
        }
    }

    /// The two readings make different mistakes. A line with a password that only the second one noticed takes the place of the same line of the first.
    private static func corrected(_ lines: [Line], by others: [Line]) -> [Line] {
        var result = lines
        for (index, other) in others.enumerated() where !other.areas.isEmpty {
            guard !other.areas.allSatisfy({ area in lines.contains { $0.areas.contains { covers($0, area) } } }) else { continue }
            var new = [other]
            // The name in front of the value, see `joined`.
            if index > 0, others[index - 1].areas.isEmpty, SecretFinder.separator(after: others[index - 1].text.string) != nil { new.insert(others[index - 1], at: 0) }
            let same = result.indices.filter { place in new.contains { covers($0.box, result[place].box) } }
            // Lines of the first reading that are longer than the new ones stay, so that nothing gets lost.
            result.insert(contentsOf: new, at: same.first ?? result.endIndex)
            for place in same.reversed() { result.remove(at: place + new.count) }
        }
        return result
    }

    /// Whether most of the second box is inside the first one.
    static func covers(_ box: CGRect, _ other: CGRect) -> Bool {
        let common = box.intersection(other)
        return !common.isNull && common.width * common.height > 0.6 * other.width * other.height
    }

    /// Vision reads a form column by column: all the names first and then all the values.
    /// A value goes right after its name, otherwise nothing tells that it is a password.
    private static func joined(_ lines: [Line]) -> [Line] {
        var rest = lines, result: [Line] = []
        while !rest.isEmpty {
            var line = rest.removeFirst()
            guard let end = SecretFinder.separator(after: line.text.string), let index = neighbor(of: line.box, in: rest.map(\.box)) else {
                result.append(line)
                continue
            }
            line.end = end
            result += [line, rest.remove(at: index)]
        }
        return result
    }

    /// The nearest box to the right in the same row.
    static func neighbor(of box: CGRect, in boxes: [CGRect]) -> Int? {
        boxes.indices.filter { index in
            let other = boxes[index], common = min(box.maxY, other.maxY) - max(box.minY, other.minY)
            return other.minX >= box.maxX - 0.01 && common > 0.5 * min(box.height, other.height)
        }.min { boxes[$0].minX < boxes[$1].minX }
    }

    /// Vision knows the places of whole words only, and `DB_PASSWORD=value` is one word for it.
    /// The place of the value is then calculated from the widths of the letters, with some room to be safe.
    private static func place(of range: Range<String.Index>, in text: VNRecognizedText) -> CGRect? {
        guard let box = (try? text.boundingBox(for: range))?.boundingBox else { return nil }
        let string = text.string
        let start = string[..<range.lowerBound].lastIndex(where: \.isWhitespace).map(string.index(after:)) ?? string.startIndex
        let end = string[range.upperBound...].firstIndex(where: \.isWhitespace) ?? string.endIndex
        guard start < range.lowerBound || range.upperBound < end, box.width > box.height,
              let word = (try? text.boundingBox(for: start..<end))?.boundingBox, abs(word.width - box.width) < 0.02 * word.width else { return box }
        let (left, right) = part(String(string[start..<range.lowerBound]), String(string[range]), String(string[range.upperBound..<end]))
        return CGRect(x: box.minX + left * box.width, y: box.minY, width: (right - left) * box.width, height: box.height)
    }

    /// Where the value begins and ends, from 0 to 1. The font is unknown, so the wider result of two different ones is taken.
    static func part(_ before: String, _ value: String, _ after: String) -> (left: Double, right: Double) {
        let results = ["Menlo", "Helvetica"].map { name in
            let font = CTFontCreateWithName(name as CFString, 20, nil)
            func width(_ text: String) -> Double {
                CTLineGetTypographicBounds(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])), nil, nil, nil)
            }
            let all = width(before + value + after), room = 0.7 * all / Double((before + value + after).count)
            return (left: before.isEmpty ? 0 : max(0, (width(before) - room) / all), right: after.isEmpty ? 1 : min(1, (width(before + value) + room) / all))
        }
        return (results.map(\.left).min()!, results.map(\.right).max()!)
    }
}

public struct RecognizedText: Sendable {
    public let text: String
    /// The places of passwords, tokens and keys, see `SecretFinder`.
    public let secretAreas: [ImageArea]

    public init(text: String, secretAreas: [ImageArea] = []) {
        self.text = text
        self.secretAreas = secretAreas
    }
}

/// A part of a picture from its top left corner. The whole picture is 1 × 1.
public struct ImageArea: Hashable, Codable, Sendable {
    public let x, y, width, height: Double

    public static let whole = ImageArea(x: 0, y: 0, width: 1, height: 1)

    public init(x: Double, y: Double, width: Double, height: Double) {
        (self.x, self.y, self.width, self.height) = (x, y, width, height)
    }

    /// Vision counts from the bottom left corner.
    init(fromBottom box: CGRect) {
        self.init(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
    }
}

/// An image whose text has not been read yet.
public struct UnreadImage: Sendable {
    let attachmentID: String
    public let data: Data
}
