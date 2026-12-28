import Foundation

/// A copied text the way its author made it: headings, lists, tables, links and styles. Nothing in it is run, and its formats never change.
public struct FormattedText: Equatable, Sendable {
    public struct RGB: Hashable, Codable, Sendable {
        /// From 0 to 1
        public let red, green, blue: Double

        public init(_ red: Double, _ green: Double, _ blue: Double) { (self.red, self.green, self.blue) = (red, green, blue) }

        /// Black, white and grays. The panel has its own ones, which fit both themes.
        var isGray: Bool { isGray(0.16) || (max(red, green, blue) < 0.45 && isGray(0.25)) }
        /// Marks and cells often have very pale colors.
        var isGrayBack: Bool { isGray(0.05) }

        private func isGray(_ limit: Double) -> Bool { max(red, green, blue) - min(red, green, blue) < limit }
    }

    public struct Style: Hashable, Codable, Sendable {
        public var isBold = false, isItalic = false, isUnderlined = false, isStruck = false, isCode = false
        /// 1 is above the line, -1 is under it.
        public var baseline = 0
        public var color: RGB?, highlight: RGB?
        public var link: String?
        /// A colored label. It has no other style.
        public var status: Status?

        public init() {}
    }

    public struct Picture: Hashable, Codable, Sendable {
        /// The site that has the picture. `nil` if the picture is not on the internet.
        public let host: String?
        public let name: String?
        /// The same picture has the same key in every copy. `nil` if only its place is known.
        public internal(set) var key: String?
        /// Set if the picture is not in the copy itself.
        var link: URL?
        /// The size in its document
        public internal(set) var width: Double?, height: Double?

        public init(host: String?, name: String?) { (self.host, self.name) = (host, name) }
    }

    public struct Run: Hashable, Codable, Sendable {
        /// The size and the places in the source are needed only while it is read.
        private enum CodingKeys: CodingKey { case text, style, picture }

        /// A picture has the sign U+FFFC here.
        public internal(set) var text: String
        public internal(set) var style: Style
        public internal(set) var picture: Picture?
        /// In the units of the source. It matters only next to the other sizes of the same text.
        var size: Double?
        /// Only in a text that is read for writing back, see `HTMLPage`.
        var origins = LetterOrigins()
    }

    public struct Cell: Hashable, Codable, Sendable {
        /// The number of the table in the text
        public internal(set) var table: Int
        public internal(set) var row, column: Int
        public internal(set) var rows = 1, columns = 1
        public internal(set) var isHeader = false
        public internal(set) var fill: RGB?
    }

    public enum Alignment: Hashable, Codable, Sendable { case natural, center, right }

    public struct Paragraph: Hashable, Codable, Sendable {
        private enum CodingKeys: CodingKey { case runs, kind, marker, level, quote, alignment, cell, hasGap, part, box }

        public enum Kind: Hashable, Codable, Sendable {
            case body
            case heading(Int)
            case code, line
        }

        public internal(set) var runs: [Run] = []
        public internal(set) var kind = Kind.body
        /// A dot, a number or a checkbox before the item of a list
        public internal(set) var marker: String?
        /// How deep the paragraph is in lists
        public internal(set) var level = 0
        /// How many quotes it is in
        public internal(set) var quote = 0
        public internal(set) var alignment = Alignment.natural
        public internal(set) var cell: Cell?
        /// There is some space before the next paragraph.
        public internal(set) var hasGap = false
        /// The number of the part of a `JoinedText` that begins here
        var part: Int?
        /// A panel or a folding block around it
        public internal(set) var box: Box?
        var origin = ParagraphOrigin()

        var isEmpty: Bool { runs.allSatisfy { $0.picture == nil && $0.text.allSatisfy(\.isWhitespace) } }
    }

    public let paragraphs: [Paragraph]
    /// All paragraphs with their markers, as they are shown. Each ends with a new line.
    public let string: String
    /// The same length as `string`, but the cells of a row are separated by tabs, like in a plain copy.
    public let plainString: String
    /// The pictures that came with the copy, by `Picture.key`
    public let embedded: [String: EmbeddedPicture]

    init(_ paragraphs: [Paragraph], embedded: [String: EmbeddedPicture] = [:]) {
        self.paragraphs = paragraphs
        self.embedded = embedded
        var string = ""
        var plain = ""
        for (index, paragraph) in paragraphs.enumerated() {
            let text = (paragraph.marker.map { $0 + "\t" } ?? "") + paragraph.runs.map(\.text).joined()
            let next = index + 1 < paragraphs.count ? paragraphs[index + 1].cell : nil
            let isSameRow =
                paragraph.cell.map { cell in next.map { $0.table == cell.table && $0.row == cell.row && $0.column != cell.column } ?? false
                } ?? false
            string += text + "\n"
            plain += text + (isSameRow ? "\t" : "\n")
        }
        (self.string, self.plainString) = (string, plain)
    }

    /// The keys in the paragraphs already tell about the pictures.
    public static func == (first: FormattedText, second: FormattedText) -> Bool { first.paragraphs == second.paragraphs }

    /// Every picture that can be shown, once
    public var pictures: [Picture] {
        var keys: Set<String> = []
        return paragraphs.lazy.flatMap(\.runs).compactMap(\.picture).filter { $0.key.map { keys.insert($0).inserted } ?? false }
    }

    /// Where the parts of a `JoinedText` begin in `string`
    public var parts: [(number: Int, start: Int)] {
        var result: [(number: Int, start: Int)] = []
        var start = 0
        for paragraph in paragraphs {
            if let part = paragraph.part { result.append((part, start)) }
            start += paragraph.runs.reduce((paragraph.marker?.utf16.count ?? -1) + 1) { $0 + $1.text.utf16.count } + 1
        }
        return result
    }

    /// A page or a letter with code in it, not a piece of code from an editor: it has words outside the code and something that only a document has.
    public var isDocument: Bool {
        var words = 0
        var hasParts = false
        for paragraph in paragraphs {
            if paragraph.kind == .code {
                hasParts = true
                continue
            }
            if paragraph.kind != .body || paragraph.marker != nil || paragraph.quote > 0 || paragraph.cell != nil || paragraph.box != nil {
                hasParts = true
            }
            for run in paragraph.runs {
                if run.style.isCode || run.style.link != nil { hasParts = true }
                if !run.style.isCode { words += run.text.unicodeScalars.lazy.filter(\.properties.isAlphabetic).count }
            }
        }
        return hasParts && words >= 20
    }

    /// Passwords are looked for in the cells of a row together, and the ones known from the plain text are hidden here too.
    public func secrets(knownIn text: String, at known: [NSRange], isConcealed: Bool) -> [NSRange] {
        var found = SecretFinder.ranges(in: plainString, isConcealed: isConcealed)
        guard !isConcealed else { return found }
        let own = string as NSString
        let original = text as NSString
        for value in Set(known.filter { NSMaxRange($0) <= original.length }.map(original.substring)) where !value.isEmpty {
            var start = 0
            while start < own.length {
                let place = own.range(of: value, options: .literal, range: NSRange(location: start, length: own.length - start))
                guard place.length > 0 else { break }
                found.append(place)
                start = NSMaxRange(place)
            }
        }
        return Self.merged(found)
    }

    private static func merged(_ ranges: [NSRange]) -> [NSRange] {
        ranges.sorted { $0.location < $1.location }.reduce(into: []) { result, range in
            if let last = result.last, range.location <= NSMaxRange(last) {
                result[result.count - 1] = NSUnionRange(last, range)
            } else {
                result.append(range)
            }
        }
    }
}

// MARK: Reading

extension FormattedText {
    public enum Reading: Equatable, Sendable {
        case formatted(FormattedText)
        /// There is nothing to show besides the plain text.
        case plain
        /// Showing it would stop the panel for a noticeable time.
        case tooLarge
    }

    public static let empty = FormattedText([])
    /// A longer text is shown and edited as a plain one.
    public static let mostLetters = limits.letters
    static let limits = (letters: 60_000, paragraphs: 3_000, cells: 1_000, columns: 40)
    struct TooLarge: Error {}

    /// - Parameter text: the plain text of the same copy
    public static func read(_ formats: ClipFormats, text: String) -> Reading {
        read(formats, text: text, archives: { WebArchive.find(formats) })
    }

    static func read(_ formats: ClipFormats, text: String, archives: @escaping () -> [Data]) -> Reading {
        guard text.utf8.count <= limits.letters * 4 else { return .tooLarge }
        let letters = text.unicodeScalars.lazy.filter { !$0.properties.isWhitespace }.count
        var isTooLarge = false
        var withoutPictures: FormattedText?
        for read in [html, rtf] {
            do {
                var all: [Paragraph] = []
                let pictures = PictureCollector(archives: archives)
                for entries in formats.items {
                    guard let part = try read(entries, pictures) else { continue }
                    all += part.shiftingTables(by: (all.compactMap { $0.cell?.table }.max() ?? -1) + 1)
                }
                try check(all)
                let result = FormattedText(polished(all), embedded: pictures.embedded)
                // Some apps put only a part of the text or something else there. Then the plain text is the right one.
                let shown = result.string.unicodeScalars.lazy.filter { !$0.properties.isWhitespace }.count
                guard result.isStyled, shown * 10 >= letters * 7 else { continue }
                if let withoutPictures {
                    // Notes leaves the pictures out of its HTML.
                    return .formatted(
                        result.embedded.values.contains { max($0.size.width, $0.size.height) > 24 } ? result : withoutPictures
                    )
                }
                let hasPictures = result.paragraphs.contains { $0.runs.contains { $0.picture != nil } }
                guard !hasPictures, formats.items.contains(where: { packedData($0) != nil }) else { return .formatted(result) }
                withoutPictures = result
            } catch {
                isTooLarge = isTooLarge || error is TooLarge
            }
        }
        return withoutPictures.map(Reading.formatted) ?? (isTooLarge ? .tooLarge : .plain)
    }

    private static func html(_ entries: [ClipFormats.Entry], _ pictures: PictureCollector) throws -> [Paragraph]? {
        guard let data = htmlData(entries) else { return nil }
        var paragraphs = try HTMLReader.paragraphs(HTMLReader.text(of: data), pictures)
        findPictures(of: &paragraphs, in: entries, pictures)
        return paragraphs
    }

    /// Word and Notes name files on the disk of the author. The same pictures are in the RTF in the same order.
    private static func findPictures(of paragraphs: inout [Paragraph], in entries: [ClipFormats.Entry], _ pictures: PictureCollector) {
        var all: [(paragraph: Int, run: Int)] = []
        for (place, paragraph) in paragraphs.enumerated() {
            for (run, value) in paragraph.runs.enumerated() where value.picture != nil { all.append((place, run)) }
        }
        let lost = all.filter { paragraphs[$0.paragraph].runs[$0.run].picture?.key == nil }
        guard !lost.isEmpty else { return }
        let found = packedData(entries).map(RTFReader.pictures) ?? plainData(entries).map(RTFPictures.read) ?? []
        guard found.count == lost.count || found.count == all.count else { return }
        for (place, data) in zip(found.count == lost.count ? lost : all, found)
        where paragraphs[place.paragraph].runs[place.run].picture?.key == nil {
            paragraphs[place.paragraph].runs[place.run].picture?.key = pictures.add(data, inPoints: true)
        }
    }

    static func htmlData(_ entries: [ClipFormats.Entry]) -> Data? {
        entries.first { ["public.html", "Apple HTML pasteboard type"].contains($0.type) }?.data
    }

    private static func rtf(_ entries: [ClipFormats.Entry], _ pictures: PictureCollector) throws -> [Paragraph]? {
        try rtfData(entries).flatMap { try RTFReader.paragraphs($0, isPacked: $1, pictures) }
    }

    /// Only the packed one has pictures.
    static func rtfData(_ entries: [ClipFormats.Entry]) -> (Data, isPacked: Bool)? {
        let plain = plainData(entries).map { ($0, false) }
        guard let packed = packedData(entries), plain == nil || packed.count <= RTFReader.largestPacked else { return plain }
        return (packed, true)
    }

    private static func plainData(_ entries: [ClipFormats.Entry]) -> Data? {
        entries.first { ["public.rtf", "NeXT Rich Text Format v1.0 pasteboard type"].contains($0.type) }?.data
    }
    private static func packedData(_ entries: [ClipFormats.Entry]) -> Data? {
        entries.first { ["com.apple.flat-rtfd", "NeXT RTFD pasteboard type"].contains($0.type) }?.data
    }

    static func check(_ paragraphs: [Paragraph]) throws {
        guard paragraphs.count <= limits.paragraphs, paragraphs.lazy.compactMap(\.cell).count <= limits.cells else { throw TooLarge() }
        guard paragraphs.reduce(0, { $0 + $1.runs.reduce(0) { $0 + $1.text.utf16.count } }) <= limits.letters else { throw TooLarge() }
    }

    /// Something that the plain text does not show
    private var isStyled: Bool {
        paragraphs.contains { paragraph in
            paragraph.kind != .body || paragraph.marker != nil || paragraph.quote > 0 || paragraph.cell != nil || paragraph.box != nil
                || paragraph.runs.contains { $0.picture != nil || $0.style != Style() }
        } && paragraphs.contains { !$0.isEmpty }
    }

    /// A large text is a heading, a table of one cell is not a table, and there are no empty lines at the ends.
    private static func polished(_ source: [Paragraph]) -> [Paragraph] {
        var paragraphs = source
        var sizes: [Double: Int] = [:]
        for run in source.lazy.flatMap(\.runs) { if let size = run.size, run.picture == nil { sizes[size, default: 0] += run.text.count } }
        // The smaller one of two equally frequent sizes is the usual text.
        let usual = sizes.max { ($0.value, -$0.key) < ($1.value, -$1.key) }?.key
        var places: [Int: Set<[Int]>] = [:]
        for cell in source.lazy.compactMap(\.cell) { places[cell.table, default: []].insert([cell.row, cell.column]) }
        for index in paragraphs.indices {
            if let cell = paragraphs[index].cell, places[cell.table]?.count == 1 { paragraphs[index].cell = nil }
            if paragraphs[index].kind == .body, paragraphs[index].marker == nil, paragraphs[index].cell == nil, let usual, usual > 0 {
                let runs = paragraphs[index].runs.filter { !$0.text.allSatisfy(\.isWhitespace) }
                if let smallest = runs.map({ $0.size ?? usual }).min(), runs.reduce(0, { $0 + $1.text.count }) <= 200 {
                    let isBold = runs.allSatisfy(\.style.isBold)
                    let ratio = smallest / usual
                    if ratio >= 1.6 {
                        paragraphs[index].kind = .heading(1)
                    } else if ratio >= 1.3 {
                        paragraphs[index].kind = .heading(2)
                    } else if ratio >= 1.12, isBold {
                        paragraphs[index].kind = .heading(3)
                    }
                }
            }
            for place in paragraphs[index].runs.indices { paragraphs[index].runs[place].size = nil }
        }
        func isBlank(_ paragraph: Paragraph) -> Bool {
            paragraph.isEmpty && paragraph.cell == nil && paragraph.kind != .line && paragraph.marker == nil
        }
        while let last = paragraphs.last, isBlank(last) { paragraphs.removeLast() }
        let dropped = paragraphs.prefix(while: isBlank)
        paragraphs.removeFirst(dropped.count)
        if let part = dropped.compactMap(\.part).last, paragraphs.first?.part == nil, !paragraphs.isEmpty { paragraphs[0].part = part }
        return paragraphs
    }
}

extension [FormattedText.Paragraph] {
    fileprivate func shiftingTables(by count: Int) -> [Element] {
        map { paragraph in
            var paragraph = paragraph
            paragraph.cell?.table += count
            return paragraph
        }
    }
}

extension FormattedText.Paragraph {
    /// Neighbors with the same look become one piece.
    mutating func append(_ run: FormattedText.Run) {
        if let last = runs.last, last.picture == nil, run.picture == nil, last.style == run.style, last.size == run.size {
            runs[runs.count - 1].text += run.text
            if !run.origins.all.isEmpty { runs[runs.count - 1].origins.all += run.origins.all }
        } else {
            runs.append(run)
        }
    }
}
