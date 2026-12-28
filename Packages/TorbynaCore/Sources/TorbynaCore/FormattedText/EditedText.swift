import Foundation

/// A formatted text that the user is changing in the preview
public struct EditedText: Equatable, Sendable {
    public struct Paragraph: Equatable, Sendable {
        public var content: FormattedText.Paragraph
        /// The number of the paragraph of the original that it came from. If one was split, both halves have it.
        public var origin: Int?
        /// The numbered list that the item was put into. `nil` if it is still in the one of its origin.
        public var list: ListReference?

        public init(_ content: FormattedText.Paragraph, origin: Int?, list: ListReference? = nil) {
            (self.content, self.origin, self.list) = (content, origin, list)
        }
    }

    public var paragraphs: [Paragraph]
    /// The pictures that came with the copy and the ones pasted into the text
    public private(set) var embedded: [String: EmbeddedPicture]

    public init(_ paragraphs: [Paragraph], embedded: [String: EmbeddedPicture] = [:]) {
        (self.paragraphs, self.embedded) = (paragraphs, embedded)
    }

    public mutating func add(_ pictures: [String: EmbeddedPicture]) { embedded.merge(pictures) { first, _ in first } }

    /// The text without any changes
    public init(_ text: FormattedText) {
        self.init(text.paragraphs.enumerated().map { Paragraph($0.element, origin: $0.offset) }, embedded: text.embedded)
    }

    public static func == (first: Self, second: Self) -> Bool { first.paragraphs == second.paragraphs }

    public var formatted: FormattedText { FormattedText(paragraphs.map(\.content), embedded: embedded) }

    /// Whether the text looks the same as the original. Where its paragraphs came from does not matter.
    public func isSame(as text: FormattedText) -> Bool {
        paragraphs.count == text.paragraphs.count && zip(paragraphs, text.paragraphs).allSatisfy { $0.content.isSame(as: $1) }
    }

    /// Something that can be pasted. Images alone are not a text.
    public var hasLetters: Bool {
        paragraphs.contains { $0.content.runs.contains { $0.picture == nil && $0.text.contains { !$0.isWhitespace } } }
    }

    /// What goes next to the formatting: the signs of lists are written the way people type them.
    public var plainText: String {
        var result = ""
        for (index, paragraph) in paragraphs.enumerated() {
            let content = paragraph.content
            let next = index + 1 < paragraphs.count ? paragraphs[index + 1].content : nil
            if content.kind == .line {
                result += "---"
            } else {
                if content.cell == nil, let marker = content.marker {
                    result +=
                        String(repeating: "  ", count: max(content.level - 1, 0))
                        + (["☐": "[ ]", "☑": "[x]"][marker] ?? (ListNumber(marker) == nil && marker.count == 1 ? "-" : marker)) + " "
                }
                result += content.runs.filter { $0.picture == nil }.map(\.text).joined()
            }
            if let next {
                let isSameRow =
                    content.cell.map { cell in
                        next.cell.map { $0.table == cell.table && $0.row == cell.row && $0.column != cell.column } ?? false
                    } ?? false
                result += isSameRow ? "\t" : "\n"
            }
        }
        return result
    }

    // MARK: Numbers

    /// Counts the numbers of lists again. An item belongs to the list it was put into, or to the one of the item it came from.
    /// - Returns: the places of the paragraphs that got another number.
    @discardableResult
    public mutating func countAgain(_ lists: NumberedLists) -> [Int] {
        var last: [Int: (number: Int, level: Int)] = [:]
        var seen: Set<Int> = []
        var changed: [Int] = []
        for index in paragraphs.indices {
            guard let marker = paragraphs[index].content.marker else { continue }
            let level = paragraphs[index].content.level
            // Under another item the numbers begin again.
            for (id, list) in last where list.level > level { last[id] = nil }
            guard let list = paragraphs[index].list ?? paragraphs[index].origin.flatMap(lists.list), ListNumber(marker) != nil else {
                continue
            }
            let number = (last[list.id]?.number ?? (seen.contains(list.id) ? 0 : list.start - 1)) + 1
            let new = list.sign.text(number)
            last[list.id] = (number, level)
            seen.insert(list.id)
            if new != marker {
                paragraphs[index].content.marker = new
                changed.append(index)
            }
        }
        return changed
    }
}

/// A numbered list of the edited text. The ones of the original have the number of their first paragraph, the new ones are under zero.
public struct ListReference: Hashable, Codable, Sendable {
    let id: Int, start: Int, sign: ListNumber

    /// The item still has to find its list.
    static let unknown = ListReference(id: .max, start: 1, sign: ListNumber(.decimal, end: "."))
}

/// The sign of an item of a numbered list: `1.`, `b)`, `iv.`
struct ListNumber: Hashable, Codable, Sendable {
    enum Kind: String, CaseIterable, Codable { case decimal, lowerRoman, upperRoman, lowerLetter, upperLetter }

    let kind: Kind, end: String

    init(_ kind: Kind, end: String) { (self.kind, self.end) = (kind, end) }

    /// `nil` for dots, checkboxes and everything else that is not counted.
    init?(_ marker: String) {
        guard let first = Self.readings(marker).first else { return nil }
        self = first.sign
    }

    /// `i.` may be a Roman number or a letter.
    static func readings(_ marker: String) -> [(sign: ListNumber, value: Int)] {
        let digits = marker.prefix { $0.isASCII && ($0.isLetter || $0.isNumber) }
        let end = String(marker.dropFirst(digits.count))
        guard !digits.isEmpty, digits.count <= 12, end.count <= 1, end.isEmpty || end == "." || end == ")" else { return [] }
        if digits.allSatisfy(\.isNumber) { return Int(digits).map { [(ListNumber(.decimal, end: end), $0)] } ?? [] }
        guard digits.allSatisfy(\.isLetter), !end.isEmpty else { return [] }
        let text = String(digits)
        let lower = text.lowercased()
        guard text == lower || text == text.uppercased() else { return [] }
        let isUpper = text != lower
        var result: [(ListNumber, Int)] = []
        if let value = roman(lower) { result.append((ListNumber(isUpper ? .upperRoman : .lowerRoman, end: end), value)) }
        if lower.count <= 2 {
            let value = lower.utf8.reduce(0) { $0 * 26 + Int($1) - 96 }
            result.append((ListNumber(isUpper ? .upperLetter : .lowerLetter, end: end), value))
        }
        return result
    }

    private static func roman(_ text: String) -> Int? {
        let values: [Character: Int] = ["i": 1, "v": 5, "x": 10, "l": 50, "c": 100, "d": 500, "m": 1_000]
        var result = 0
        var last = Int.max
        for sign in text {
            guard let value = values[sign] else { return nil }
            result += value > last ? value - 2 * last : value
            last = value
        }
        return HTMLReader.number(result, "i") == text ? result : nil
    }

    /// The value of `type` in HTML
    var htmlType: String {
        switch kind {
        case .decimal: "1"
        case .lowerRoman: "i"
        case .upperRoman: "I"
        case .lowerLetter: "a"
        case .upperLetter: "A"
        }
    }

    func text(_ number: Int) -> String { HTMLReader.number(number, htmlType) + end }
    func value(of marker: String) -> Int? { Self.readings(marker).first { $0.sign.kind == kind }?.value }
}

/// Which numbered list every paragraph of the original belongs to
public struct NumberedLists: Sendable {
    private var lists: [Int: ListReference] = [:]

    func list(of paragraph: Int) -> ListReference? { lists[paragraph] }

    public init(_ text: FormattedText) {
        /// The open list of every level with the readings that still fit it
        var open: [Int: (items: [Int], last: [(sign: ListNumber, value: Int)])] = [:]
        func close(_ level: Int) {
            guard let list = open.removeValue(forKey: level), let last = list.last.first, let id = list.items.first else { return }
            for item in list.items { lists[item] = ListReference(id: id, start: last.value - list.items.count + 1, sign: last.sign) }
        }
        for (index, paragraph) in text.paragraphs.enumerated() {
            // A paragraph on the left ends the lists that are deeper.
            for level in open.keys
            where level > paragraph.level || (level == paragraph.level && paragraph.marker == nil && paragraph.level == 0) { close(level) }
            guard let marker = paragraph.marker else { continue }
            let level = paragraph.level
            let readings = ListNumber.readings(marker)
            guard !readings.isEmpty else {
                close(level)
                continue
            }
            if let list = open[level] {
                let fitting = readings.filter { reading in list.last.contains { $0.sign == reading.sign && $0.value + 1 == reading.value } }
                if !fitting.isEmpty {
                    open[level] = (list.items + [index], fitting)
                    continue
                }
                close(level)
            }
            open[level] = ([index], readings)
        }
        for level in Array(open.keys) { close(level) }
    }
}

extension FormattedText.Paragraph {
    /// Everything about a paragraph except its text
    public init(like other: FormattedText.Paragraph, runs: [FormattedText.Run] = []) {
        self = other
        self.runs = []
        for run in runs where !run.text.isEmpty { append(run) }
        origin = .init()
        part = nil
    }

    /// What a new paragraph after a heading or a list is
    public static func body(in cell: FormattedText.Cell? = nil, _ box: FormattedText.Box? = nil) -> FormattedText.Paragraph {
        var result = FormattedText.Paragraph()
        (result.cell, result.box) = (cell, box == .title ? .inside : box)
        return result
    }

    public func withMarker(_ marker: String?) -> FormattedText.Paragraph {
        var result = self
        result.marker = marker
        return result
    }

    /// The space after a paragraph follows from its neighbors, so it is not compared.
    func isSame(as other: FormattedText.Paragraph) -> Bool {
        hasSameLook(as: other) && marker == other.marker && joinedRuns == other.joinedRuns
    }

    /// Neighbors may still be apart because of their size in the source.
    private var joinedRuns: [FormattedText.Run] {
        var result = FormattedText.Paragraph()
        for run in runs { result.append(run) }
        return result.runs
    }

    /// - Returns: whether the block around the text is the same. The number of an item does not matter.
    func hasSameLook(as other: FormattedText.Paragraph) -> Bool {
        kind == other.kind && level == other.level && quote == other.quote && box == other.box && alignment == other.alignment
            && cell == other.cell && markerKind == other.markerKind
    }

    enum MarkerKind { case none, dot, task, number, other }
    var markerKind: MarkerKind {
        switch marker {
        case nil: .none
        case "☐", "☑": .task
        case let marker? where ListNumber(marker) != nil: .number
        case "•", "◦", "▪": .dot
        default: .other
        }
    }
}

extension FormattedText.Run {
    public init(_ text: String, style: FormattedText.Style, picture: FormattedText.Picture? = nil) {
        (self.text, self.style, self.picture) = (text, style, picture)
    }
}
