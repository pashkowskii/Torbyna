import CoreGraphics

/// Vision makes a picture smaller first, so small letters on a large screenshot get lost.
/// It is also read in parts that lie over each other, each one responsible for its own zone.
enum ImageParts {
    /// In pixels. In a part of 1400 pixels a few short lines of small letters are not found any more.
    static let side = 1_000
    static let overlap = CGSize(width: 200, height: 140)

    struct Part: Equatable {
        /// Both in pixels from the top left corner.
        let frame, zone: CGRect
        /// The size of the whole picture.
        let whole: CGSize

        /// A place in this part as a place in the whole picture. Both are from 0 to 1 and from the bottom left corner, as in Vision.
        func inWhole(_ box: CGRect) -> CGRect {
            CGRect(
                x: (frame.minX + box.minX * frame.width) / whole.width,
                y: (whole.height - frame.maxY + box.minY * frame.height) / whole.height,
                width: box.width * frame.width / whole.width,
                height: box.height * frame.height / whole.height
            )
        }

        /// The zone in the same form as `inWhole`.
        var area: CGRect {
            CGRect(
                x: zone.minX / whole.width,
                y: 1 - zone.maxY / whole.height,
                width: zone.width / whole.width,
                height: zone.height / whole.height
            )
        }

        /// Where the part begins and ends from left to right, from 0 to 1.
        var edges: ClosedRange<CGFloat> { frame.minX / whole.width...frame.maxX / whole.width }
        /// A picture is rarely square, so the same length is another part of its width.
        func width(ofHeight height: CGFloat) -> CGFloat { height * whole.height / whole.width }

        var hasLeftNeighbor: Bool { zone.minX > 0 }
        var hasRightNeighbor: Bool { zone.maxX < whole.width }
    }

    /// Row by row, from left to right.
    static func parts(width: Int, height: Int) -> [[Part]] {
        let columns = split(width, side, Int(overlap.width))
        let whole = CGSize(width: width, height: height)
        return split(height, side, Int(overlap.height)).map { row in
            columns.map { column in
                Part(
                    frame: CGRect(x: column.frame.lowerBound, y: row.frame.lowerBound, width: column.frame.count, height: row.frame.count),
                    zone: CGRect(x: column.zone.lowerBound, y: row.zone.lowerBound, width: column.zone.count, height: row.zone.count),
                    whole: whole
                )
            }
        }
    }

    /// Equal parts that cover the whole length. The zones meet in the middle of the common piece.
    private static func split(_ length: Int, _ side: Int, _ overlap: Int) -> [(frame: Range<Int>, zone: Range<Int>)] {
        guard length > side else { return [(0..<length, 0..<length)] }
        let count = (length - overlap + side - overlap - 1) / (side - overlap)
        // As short as possible: the common pieces are read twice.
        let part = (length + (count - 1) * overlap + count - 1) / count
        let starts = (0..<count).map { $0 * (length - part) / (count - 1) }
        let borders = [0] + zip(starts, starts.dropFirst()).map { ($0 + part + $1) / 2 } + [length]
        return starts.indices.map { (starts[$0]..<starts[$0] + part, borders[$0]..<borders[$0 + 1]) }
    }
}
