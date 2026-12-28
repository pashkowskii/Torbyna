import CoreText
import Foundation
import ImageIO
import Vision

/// Finds text in a picture with Apple Vision. Works on this Mac without the network.
public enum TextRecognizer {
    /// Increase it when recognition or `SecretFinder` gets better: all images are read again.
    static let version = 7
    /// Since this version only `SecretFinder` has changed, so the text of an image would be the same, see `keepImageTexts`.
    static let textVersion = 6

    private struct Line {
        /// Usually one. A line that goes over the border of two parts of the picture has a piece from each of them.
        let pieces: [Piece]
        /// Corrected, see `RecognitionFixes`. Its places are the same as in the pieces.
        let text: String
        let box: CGRect
        /// How sure Vision is, from 0 to 1.
        let confidence: Float
        /// How much of it are real words, from 0 to 1.
        let known: Double
        /// Between this line and the next one.
        var end = "\n"
        /// The places of passwords in this line.
        var areas: [CGRect] = []

        init(_ pieces: [Piece]) {
            self.pieces = pieces
            text = RecognitionFixes.fixed(pieces.map(\.string).joined(separator: " "))
            box = pieces.dropFirst().reduce(pieces[0].box) { $0.union($1.box) }
            confidence = pieces.map(\.text.confidence).min()!
            known = KnownWords.share(in: text)
        }

        /// Real words say more than the confidence of Vision, which has only three levels.
        func isSurer(than other: Line) -> Bool { known == other.known ? confidence > other.confidence : known > other.known }
    }

    /// The words of a line that belong to one part of the picture.
    private struct Piece {
        let text: VNRecognizedText
        let range: Range<String.Index>
        let part: ImageParts.Part?
        /// In the whole picture
        let box: CGRect

        var string: Substring { text.string[range] }

        /// The end of the part cuts the line.
        var isCutLeft: Bool {
            part.map { $0.hasLeftNeighbor && box.minX < $0.edges.lowerBound + 1.5 * $0.width(ofHeight: box.height) } ?? false
        }
        var isCutRight: Bool {
            part.map { $0.hasRightNeighbor && box.maxX > $0.edges.upperBound - 1.5 * $0.width(ofHeight: box.height) } ?? false
        }

        /// The words that fit, from the first one to the last one.
        func words(_ fits: (CGRect) -> Bool) -> Piece? {
            let words = text.string[range].split(whereSeparator: \.isWhitespace).compactMap { word in
                ((try? text.boundingBox(for: word.startIndex..<word.endIndex))?.boundingBox).map {
                    (range: word.startIndex..<word.endIndex, box: part?.inWhole($0) ?? $0)
                }
            }.filter { fits($0.box) }
            guard let first = words.first, let last = words.last else { return nil }
            return Piece(
                text: text,
                range: first.range.lowerBound..<last.range.upperBound,
                part: part,
                box: words.reduce(first.box) { $0.union($1.box) }
            )
        }
    }

    /// Up to this size the letters may be small, so the second reading is of the enlarged picture. It is a whole screen that is not Retina.
    private static let smallImage = 2_600_000

    /// The second reading works on at most this many pixels.
    private static let largestImage = 100_000_000.0

    /// Lines from top to bottom. An empty text means that the picture has none.
    public static func recognize(_ image: Data) throws -> RecognizedText {
        let whole = try read(VNImageRequestHandler(data: image)).map { Line([$0]) }
        guard let image = upright(image) else { return result(marked(joined(whole))) }
        return try recognize(image, whole)
    }

    static func recognize(_ image: CGImage) throws -> RecognizedText { try recognize(image, read(image)) }

    /// - Parameter whole: the reading of the picture as it is.
    private static func recognize(_ image: CGImage, _ whole: [Line]) throws -> RecognizedText {
        let lines = try lines(of: image, whole)
        guard let sheet = PhotoSheet(in: image) else { return result(lines) }
        let onSheet = try self.lines(of: sheet.image, read(sheet.image))
        let covered = lines.filter { sheet.contains($0.box) }
        func length(_ lines: [Line]) -> Float { lines.reduce(0) { $0 + Float($1.text.count) * $1.confidence } }
        // The sheet may have been found in a wrong place.
        guard length(onSheet) > length(covered), hidden(in: covered).isEmpty || !hidden(in: onSheet).isEmpty else { return result(lines) }
        let found = result(onSheet + lines.filter { !sheet.contains($0.box) })
        // A password that any of the readings noticed is hidden.
        return RecognizedText(
            text: found.text,
            secretAreas: (onSheet.flatMap(\.areas).map(sheet.inPhoto) + lines.flatMap(\.areas)).map(ImageArea.init(fromBottom:))
        )
    }

    private static func result(_ lines: [Line]) -> RecognizedText {
        RecognizedText(
            text: String(lines.map { $0.text + $0.end }.joined().dropLast()),
            secretAreas: lines.flatMap(\.areas).map(ImageArea.init(fromBottom:))
        )
    }

    /// All readings of a picture put together, with the places of passwords.
    private static func lines(of image: CGImage, _ whole: [Line]) throws -> [Line] {
        let size = CGSize(width: image.width, height: image.height)
        let enlarged = enlarged(image)
        let inParts = try read(
            enlarged ?? image,
            in: ImageParts.parts(width: image.width, height: image.height),
            scale: enlarged == nil ? 1 : 2
        )
        var lines = completed(whole, by: inParts, size: size, isEnlarged: enlarged != nil)
        lines = marked(ordered(lines, size: size))
        // A password that any of the readings noticed is hidden.
        for reading in [whole, inParts] { lines = marked(corrected(lines, by: marked(ordered(reading, size: size)))) }
        return lines
    }

    private static func read(_ image: CGImage) throws -> [Line] { try read(VNImageRequestHandler(cgImage: image)).map { Line([$0]) } }

    private static func read(_ handler: VNImageRequestHandler, part: ImageParts.Part? = nil) throws -> [Piece] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["uk-UA", "en-US"]
        request.automaticallyDetectsLanguage = true
        request.usesLanguageCorrection = true
        try handler.perform([request])
        return (request.results ?? []).compactMap { line in
            line.topCandidates(1).first.map {
                Piece(
                    text: $0,
                    range: $0.string.startIndex..<$0.string.endIndex,
                    part: part,
                    box: part?.inWhole(line.boundingBox) ?? line.boundingBox
                )
            }
        }
    }

    /// Puts the pieces of a text behind a window last, before the search for passwords: a piece may lie between "Password" and its value.
    private static func ordered(_ lines: [Line], size: CGSize) -> [Line] {
        let usual = joined(lines)
        let pieces = ImageTextOrder.pieces(
            in: lines.map { ImageTextOrder.Line(text: $0.text, box: $0.box, confidence: $0.confidence) },
            size: size
        )
        guard !pieces.isEmpty else { return usual }
        let result = joined(lines.indices.filter { !pieces.contains($0) }.map { lines[$0] }) + joined(pieces.sorted().map { lines[$0] })
        // If a value at the edge was taken for a piece, no password may become visible.
        return hidden(in: usual).isSubset(of: hidden(in: result)) ? result : usual
    }

    private static func hidden(in lines: [Line]) -> Set<String> {
        let text = lines.map { $0.text + $0.end }.joined()
        return Set(SecretFinder.ranges(in: text, isRecognized: true).map { (text as NSString).substring(with: $0) })
    }

    // MARK: The second reading, in parts

    /// - Parameter scale: how much the picture is larger than the one the parts are for.
    private static func read(_ image: CGImage, in parts: [[ImageParts.Part]], scale: CGFloat = 1) throws -> [Line] {
        var lines: [Line] = []
        for row in parts {
            var inRow: [Line] = []
            for part in row {
                let found = try autoreleasepool {
                    let frame = part.frame.applying(CGAffineTransform(scaleX: scale, y: scale))
                    return try image.cropping(to: frame).map { try read(VNImageRequestHandler(cgImage: $0), part: part) } ?? []
                }
                for piece in found {
                    // A line at the edge of a part may be cut. It is whole in the next one. With some room, because the two places differ a little.
                    let room = 0.25 * piece.box.height
                    guard piece.box.midY > part.area.minY - room, piece.box.midY < part.area.maxY + room,
                        !lines.contains(where: { covers($0.box, piece.box) })
                    else { continue }
                    add(piece, to: &inRow)
                }
            }
            lines += inRow
        }
        return lines
    }

    /// Two parts next to each other may have read the same line: both of them a half, or one of them the whole.
    private static func add(_ piece: Piece, to lines: inout [Line]) {
        let room = piece.part!.width(ofHeight: piece.box.height)
        guard !lines.contains(where: { covers($0.box, piece.box) && piece.box.maxX < $0.box.maxX + room }) else { return }
        guard
            let index = lines.firstIndex(where: { line in
                let last = line.pieces.last!
                return last.isCutRight && last.part != piece.part && isOneRow(last.box, piece.box) && last.box.maxX > piece.box.minX
            })
        else { return lines.append(Line([piece])) }
        // The words before the border come from the left part, the others from the right one.
        let border = piece.isCutLeft ? piece.part!.area.minX : piece.box.minX
        let left = lines[index].pieces.last!.words { $0.midX < border }
        // Not by the border: a word on it could be on the other side in both readings.
        let right = left.map { left in piece.words { $0.midX > left.box.maxX } } ?? piece
        lines[index] = Line(lines[index].pieces.dropLast() + [left, right].compactMap(\.self))
    }

    /// Adds the lines that only the second reading has, and takes the ones it is more sure about. The order of the first reading stays.
    private static func completed(_ lines: [Line], by others: [Line], size: CGSize, isEnlarged: Bool) -> [Line] {
        // In the whole picture Vision sees such lines worse than in a part.
        let tiny = 0.01 * max(size.width, size.height) / size.height
        let common = ImageParts.overlap.height / size.height
        // Of a picture that it could not read as a whole it has only pieces of such lines, in a random order.
        var result = lines.count * 2 < others.count ? lines.filter { $0.box.height > tiny } : lines
        for other in others {
            func isSurer(than place: Int) -> Bool { other.isSurer(than: result[place]) }
            // By the row and the width: the box of tiny letters is often too high.
            let same = result.indices.filter { place in
                let box = result[place].box
                return isOneRow(box, other.box) && box.height < 2 * other.box.height
                    && min(box.maxX, other.box.maxX) - max(box.minX, other.box.minX) > 0.6 * box.width
            }
            let crossing = result.indices.filter { place in
                let both = result[place].box.intersection(other.box)
                return !same.contains(place) && !both.isNull && both.width * both.height > 0.3 * other.box.width * other.box.height
            }
            // Over several small lines Vision may see one large sign in the whole picture. Only letters higher than the common piece are cut by the parts.
            guard
                crossing.allSatisfy({ isSurer(than: $0) || result[$0].box.height > 2 * other.box.height && result[$0].box.height < common })
            else { continue }
            var place: Int?
            if let first = same.first {
                let box = same.dropFirst().reduce(result[first].box) { $0.union(result[$1].box) }
                let sum = same.reduce(0) { $0 + result[$1].box.width }
                let isBetter =
                    other.box.height < tiny || same.count == 1 && isBetterOfEqual(other, than: result[first], isEnlarged: isEnlarged)
                    || same.allSatisfy { isSurer(than: $0) || sum < 0.7 * other.box.width && other.confidence == result[$0].confidence }
                // A half of a line never takes the place of the whole one.
                guard isBetter, other.box.width > 0.92 * box.width else { continue }
                place = first
            }
            for old in (same + crossing).sorted(by: >) {
                result.remove(at: old)
                if let current = place, old < current { place = current - 1 }
            }
            result.insert(
                other,
                at: place ?? self.place(for: other.box, in: result.map(\.box), room: 4 * other.box.height * size.height / size.width)
            )
        }
        return result
    }

    /// Vision is equally sure about both. Then the enlarged picture is read with fewer mistakes, but no quote or bracket may get lost.
    private static func isBetterOfEqual(_ other: Line, than line: Line, isEnlarged: Bool) -> Bool {
        guard other.known == line.known, other.confidence == line.confidence else { return false }
        return isEnlarged
            ? !ImageTextOrder.hasLostSign(other.text, comparedTo: line.text) : ImageTextOrder.hasLostSign(line.text, comparedTo: other.text)
    }

    /// Where a line belongs in the order of reading: after the nearest one above it, and after a column on the left.
    /// - Parameter room: for the indentation of code.
    static func place(for box: CGRect, in boxes: [CGRect], room: CGFloat = 0) -> Int {
        func isInColumn(_ other: CGRect) -> Bool { other.minX < box.maxX + room && box.minX < other.maxX + room }
        let above = boxes.indices.filter { boxes[$0].midY > box.midY && isInColumn(boxes[$0]) }.min { boxes[$0].midY < boxes[$1].midY }
        guard var place = above.map({ $0 + 1 }) else {
            return boxes.indices.filter { isInColumn(boxes[$0]) }.max { boxes[$0].midY < boxes[$1].midY } ?? boxes.endIndex
        }
        while place < boxes.endIndex, boxes[place].maxX + room <= box.minX { place += 1 }
        return place
    }

    private static func isOneRow(_ box: CGRect, _ other: CGRect) -> Bool {
        min(box.maxY, other.maxY) - max(box.minY, other.minY) > 0.5 * min(box.height, other.height)
    }

    /// The picture as it is shown. A photo may have a note how to turn it.
    private static func upright(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Double, let height = properties[kCGImagePropertyPixelHeight] as? Double
        else { return nil }
        let scale = min(1, (largestImage / max(1, width * height)).squareRoot())
        return CGImageSourceCreateThumbnailAtIndex(
            source,
            0,
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: Int(max(width, height) * scale)
            ] as CFDictionary
        )
    }

    private static func enlarged(_ image: CGImage) -> CGImage? {
        guard image.width * image.height <= smallImage,
            let context = CGContext(
                data: nil,
                width: image.width * 2,
                height: image.height * 2,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: context.width, height: context.height))
        return context.makeImage()
    }

    /// Finds the passwords in all lines together.
    private static func marked(_ lines: [Line]) -> [Line] {
        let secrets = SecretFinder.ranges(in: lines.map { $0.text + $0.end }.joined(), isRecognized: true)
        var start = 0
        return lines.map { line in
            var line = line
            let all = NSRange(location: start, length: line.text.utf16.count)
            line.areas = secrets.flatMap { places(of: NSIntersectionRange($0, all), from: start, in: line) }
            start = NSMaxRange(all) + 1
            return line
        }
    }

    private static func places(of secret: NSRange, from start: Int, in line: Line) -> [CGRect] {
        guard secret.length > 0 else { return [] }
        var start = start
        return line.pieces.compactMap { piece in
            let string = piece.text.string
            let own = NSRange(piece.range, in: string)
            let part = NSIntersectionRange(secret, NSRange(location: start, length: own.length))
            defer { start += own.length + 1 }
            guard part.length > 0 else { return nil }
            // Without an exact place the whole line is hidden.
            guard let range = Range(NSRange(location: part.location - start + own.location, length: part.length), in: string),
                let box = place(of: range, in: piece.text)
            else { return piece.box }
            return piece.part?.inWhole(box) ?? box
        }
    }

    /// The two readings make different mistakes. A line with a password that only the second one noticed takes the place of the same line of the first.
    private static func corrected(_ lines: [Line], by others: [Line]) -> [Line] {
        var result = lines
        for (index, other) in others.enumerated() where !other.areas.isEmpty {
            guard !other.areas.allSatisfy({ area in lines.contains { $0.areas.contains { covers($0, area) } } }) else { continue }
            var new = [other]
            // The name in front of the value, see `joined`.
            if index > 0, others[index - 1].areas.isEmpty, SecretFinder.separator(after: others[index - 1].text) != nil {
                new.insert(others[index - 1], at: 0)
            }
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

    /// Vision reads a form column by column. A value goes right after its name, otherwise nothing tells that it is a password.
    private static func joined(_ lines: [Line]) -> [Line] {
        var rest = lines
        var result: [Line] = []
        while !rest.isEmpty {
            var line = rest.removeFirst()
            guard let end = SecretFinder.separator(after: line.text), let index = neighbor(of: line.box, in: rest.map(\.box)) else {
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
            let other = boxes[index]
            let common = min(box.maxY, other.maxY) - max(box.minY, other.minY)
            return other.minX >= box.maxX - 0.01 && common > 0.5 * min(box.height, other.height)
        }.min { boxes[$0].minX < boxes[$1].minX }
    }

    /// Vision knows the places of whole words only, and `DB_PASSWORD=value` is one. The place of the value is calculated from the widths of the letters, with some room.
    private static func place(of range: Range<String.Index>, in text: VNRecognizedText) -> CGRect? {
        guard let box = (try? text.boundingBox(for: range))?.boundingBox else { return nil }
        let string = text.string
        let start = string[..<range.lowerBound].lastIndex(where: \.isWhitespace).map(string.index(after:)) ?? string.startIndex
        let end = string[range.upperBound...].firstIndex(where: \.isWhitespace) ?? string.endIndex
        guard start < range.lowerBound || range.upperBound < end, box.width > box.height,
            let word = (try? text.boundingBox(for: start..<end))?.boundingBox, abs(word.width - box.width) < 0.02 * word.width
        else { return box }
        let (left, right) = part(String(string[start..<range.lowerBound]), String(string[range]), String(string[range.upperBound..<end]))
        return CGRect(x: box.minX + left * box.width, y: box.minY, width: (right - left) * box.width, height: box.height)
    }

    /// Where the value begins and ends, from 0 to 1. The font is unknown, so the wider result of two different ones is taken.
    static func part(_ before: String, _ value: String, _ after: String) -> (left: Double, right: Double) {
        let results = ["Menlo", "Helvetica"].map { name in
            let font = CTFontCreateWithName(name as CFString, 20, nil)
            func width(_ text: String) -> Double {
                CTLineGetTypographicBounds(
                    CTLineCreateWithAttributedString(
                        NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
                    ),
                    nil,
                    nil,
                    nil
                )
            }
            let all = width(before + value + after)
            let room = 0.7 * all / Double((before + value + after).count)
            return (
                left: before.isEmpty ? 0 : max(0, (width(before) - room) / all),
                right: after.isEmpty ? 1 : min(1, (width(before + value) + room) / all)
            )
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
