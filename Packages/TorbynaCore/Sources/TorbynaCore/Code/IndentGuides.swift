import Foundation

/// The levels of indentation in code, for the thin vertical lines that editors show. The text itself is never changed.
public struct IndentGuides: Equatable, Sendable {
    /// A tab moves to the next multiple of this number of columns.
    static let tabWidth = 4

    /// Columns in one level.
    public let step: Int
    /// `nil` if no line is indented.
    let usesTabs: Bool?
    /// For every line the UTF-16 offset of its start and the number of levels.
    private let starts: [Int]
    private let levels: [Int]

    /// - Parameter usualStep: what the language usually takes. It decides only if the text itself is unclear.
    public init(_ text: String, usualStep: Int = 4) {
        var lines = Self.lines(text)
        step = Self.step(lines, usualStep)
        let indented = lines.filter { !$0.isBlank && $0.columns > 0 }
        usesTabs = indented.isEmpty ? nil : indented.contains(where: \.hasTab)
        Self.fillBlankLines(&lines, step: step)
        starts = lines.map(\.start)
        let step = step
        levels = lines.map { ($0.columns + step - 1) / step }
    }

    /// The number of guides in the line that contains the UTF-16 offset. The first one is at the left edge, the next ones a step apart.
    public func count(at offset: Int) -> Int {
        var low = 0
        var high = starts.count
        while low < high {
            let middle = (low + high) / 2
            if starts[middle] <= offset { low = middle + 1 } else { high = middle }
        }
        return low == 0 ? 0 : levels[low - 1]
    }

    private struct Line {
        var start: Int
        var columns = 0
        var isBlank = true
        var hasTab = false
        var closesBlock = false
    }

    /// One pass over the bytes: the text may be long, and this runs after every typed letter.
    private static func lines(_ text: String) -> [Line] {
        var lines = [Line(start: 0)]
        var line = Line(start: 0)
        var offset = 0
        var previous: UInt8 = 0
        for byte in text.utf8 {
            // A character takes one UTF-16 unit, those of four bytes take two.
            if byte & 0xC0 != 0x80 { offset += byte >= 0xF0 ? 2 : 1 }
            switch byte {
            case UInt8(ascii: "\n") where previous == UInt8(ascii: "\r"):
                // One line break of two characters.
                line.start = offset
            case UInt8(ascii: "\n"), UInt8(ascii: "\r"):
                lines[lines.count - 1] = line
                line = Line(start: offset)
                lines.append(line)
            case UInt8(ascii: " ") where line.isBlank: line.columns += 1
            case UInt8(ascii: "\t") where line.isBlank:
                line.columns += tabWidth - line.columns % tabWidth
                line.hasTab = true
            default:
                if line.isBlank { line.closesBlock = [UInt8(ascii: "}"), UInt8(ascii: ")"), UInt8(ascii: "]")].contains(byte) }
                line.isBlank = false
            }
            previous = byte
        }
        lines[lines.count - 1] = line
        return lines
    }

    /// The most frequent step to a deeper line. The first line is left out if the copy seems to start in the middle of it.
    private static func step(_ lines: [Line], _ usual: Int) -> Int {
        let indented = lines.filter { !$0.isBlank && $0.columns > 0 }
        guard !indented.contains(where: \.hasTab) else { return tabWidth }
        var counts: [Int: Int] = [:]
        var previous: Int?
        let isCut = !lines.dropFirst().contains { !$0.isBlank && $0.columns <= lines[0].columns }
        for line in lines.dropFirst(isCut ? 1 : 0) where !line.isBlank {
            // One space is an alignment, for example in a block comment.
            if let previous, (2...8).contains(line.columns - previous) { counts[line.columns - previous, default: 0] += 1 }
            previous = line.columns
        }
        if let best = counts.max(by: { ($0.value, -$0.key) < ($1.value, -$1.key) }) {
            // Continued lines often go two levels deeper. Then many lines stand between the levels of four.
            let between = indented.count { $0.columns % 4 == 2 }
            return best.key == 4 && between * 4 >= indented.count ? 2 : best.key
        }
        return [usual, 4, 2, 3].first { step in indented.allSatisfy { $0.columns.isMultiple(of: step) } } ?? usual
    }

    /// An empty line inside a block does not break its guides.
    private static func fillBlankLines(_ lines: inout [Line], step: Int) {
        var index = 0
        while index < lines.count {
            guard lines[index].isBlank else {
                index += 1
                continue
            }
            let first = index
            while index < lines.count, lines[index].isBlank { index += 1 }
            var columns = 0
            if first > 0, index < lines.count {
                let above = lines[first - 1].columns
                let below = lines[index].columns
                let isInsideBlock = below > above || below < above && lines[index].closesBlock
                columns = isInsideBlock ? min(max(above, below), min(above, below) + step) : below
            }
            for blank in first..<index { lines[blank].columns = columns }
        }
    }
}
