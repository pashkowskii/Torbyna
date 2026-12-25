import Foundation

/// Decides which lines of a picture are only pieces of a text behind a window, and which of two readings of a line is better.
enum ImageTextOrder {
    struct Line {
        let text: String
        /// From the bottom left corner, the whole picture is 1 × 1.
        let box: CGRect
        /// How sure Vision is, from 0 to 1.
        let confidence: Float
    }

    /// A screenshot of a window often has the beginnings or ends of the lines behind it at its edges. They mean nothing without the rest,
    /// so they go after the text of the window.
    /// - Parameter size: of the picture in pixels.
    /// - Returns: the places of such pieces in `lines`.
    static func pieces(in lines: [Line], size: CGSize) -> Set<Int> {
        let pieces = column(in: lines, size: size, start: \.minX, end: \.maxX).union(column(in: lines, size: size, start: { 1 - $0.maxX }, end: { 1 - $0.minX }))
        guard !pieces.isEmpty else { return [] }
        // What is seen of such a line through the window. A low confidence alone means little: most of such lines are right.
        let blurred = lines.indices.filter { place in
            !pieces.contains(place) && lines[place].confidence <= 0.3 && pieces.contains { isOneRow(lines[$0].box, lines[place].box) }
        }
        // There may be many pieces and only a few words in the window, but these are longer.
        let all = pieces.union(blurred), longest = pieces.map { lines[$0].text.count }.max()!
        return lines.indices.contains { !all.contains($0) && lines[$0].text.count > longest } ? all : []
    }

    /// The lines that begin at one edge of the picture, if they are a column of pieces and not the text itself.
    /// - Parameter start: the distances from the edge to the two sides of a line.
    private static func column(in lines: [Line], size: CGSize, start: (CGRect) -> CGFloat, end: (CGRect) -> CGFloat) -> Set<Int> {
        let atEdge = lines.indices.filter { start(lines[$0].box) * size.width < 0.15 * lines[$0].box.height * size.height }
        let others = Set(lines.indices).subtracting(atEdge)
        guard atEdge.count >= 3, let text = others.map({ start(lines[$0].box) }).min(), atEdge.allSatisfy({ end(lines[$0].box) < 0.25 }) else { return [] }
        // In code without margins the lines at the edge go over the indented ones.
        return atEdge.count { end(lines[$0].box) > text } * 4 < atEdge.count ? Set(atEdge) : []
    }

    private static func isOneRow(_ box: CGRect, _ other: CGRect) -> Bool {
        min(box.maxY, other.maxY) - max(box.minY, other.minY) > 0.5 * min(box.height, other.height)
    }

    /// Whether the other reading of the same line has found a quote or a bracket that this one has lost.
    static func hasLostSign(_ line: String, comparedTo other: String) -> Bool {
        let (own, new) = (signs(of: line), signs(of: other))
        return new.unpaired < own.unpaired && new.count > own.count
    }

    private static func signs(of line: String) -> (count: Int, unpaired: Int) {
        func count(_ signs: String) -> Int { line.count { signs.contains($0) } }
        let quotes = count("\"“”„"), pairs = [("(", ")"), ("[", "]"), ("{", "}"), ("«", "»")].map { (count($0), count($1)) }
        return (quotes + pairs.reduce(0) { $0 + $1.0 + $1.1 }, quotes % 2 + pairs.reduce(0) { $0 + abs($1.0 - $1.1) })
    }
}
