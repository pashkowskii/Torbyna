import AppKit

/// Makes the changes of the user in the RTF of the copy, never from scratch: programs that prefer RTF would get a poorer text than in HTML. If something is not certain, there is no RTF.
struct RTFWriter: Sendable {
    /// Everything the system knows about a letter. Spaces are not here: HTML and RTF may have different ones.
    private typealias Look = String

    private let data: Data, isPacked: Bool
    /// The file itself, also if it is in a package with pictures
    private let file: Data
    private let shown: [FormattedText.Paragraph], letters: [[EditedLetter]]
    private let all: [RTFPlaces.Letter], marks: [(letters: Range<Int>, group: Range<Int>)]
    /// The number in `all` for every letter of the text. `nil` for spaces that are not the same in both.
    private var places: [[Int?]]
    /// The end of every paragraph and the sign of a list before it
    private var ends: [Int?], signs: [Int?]
    private let looks: [Int: Look], breaks: Int
    /// Whether the system shows the signs of lists as text
    private let showsMarks: Bool
    /// How well the paragraphs of the file and of the text can be compared
    private enum Likeness { case exact, withoutSpaces, none }
    private let likeness: Likeness

    init?(_ data: Data, isPacked: Bool, shown text: FormattedText) {
        guard let file = isPacked ? Self.file(of: data) : data, file.count <= 3_000_000, let found = RTFPlaces(file),
            let system = Self.read(data, isPacked)
        else { return nil }
        let all = found.letters
        let marks = found.marks
        let inMarks = Set(marks.flatMap(\.letters))
        let shown = text.paragraphs
        let letters = shown.map(EditedLetter.all)
        func isSeen(_ index: Int) -> Bool { !all[index].isPicture && Self.isSeen(all[index].sign) }

        // The letters of the text are the letters of the file, one by one.
        let seen = all.indices.filter { isSeen($0) && !inMarks.contains($0) }
        var places = letters.map { [Int?](repeating: nil, count: $0.count) }
        var next = 0
        for paragraph in shown.indices {
            // Some programs write the sign of an item as a usual text.
            if let marker = shown[paragraph].marker,
                !marks.contains(where: {
                    next < seen.count && $0.letters.upperBound <= seen[next] && (next == 0 || $0.letters.lowerBound > seen[next - 1])
                })
            {
                let signs = Array(marker.unicodeScalars)
                let first = letters[paragraph].first { $0.picture == nil && Self.isSeen($0.sign) }?.sign
                if next + signs.count < seen.count, zip(seen[next...], signs).allSatisfy({ all[$0].sign == $1 }),
                    all[seen[next]].sign != first || all[seen[next + signs.count]].sign == first
                {
                    next += signs.count
                }
            }
            for (letter, value) in letters[paragraph].enumerated() where value.picture == nil && Self.isSeen(value.sign) {
                guard next < seen.count, all[seen[next]].sign == value.sign else { return nil }
                places[paragraph][letter] = seen[next]
                next += 1
            }
        }
        guard next == seen.count else { return nil }

        // Spaces between the same letters are the same if there are as many of them.
        for paragraph in shown.indices {
            var start = 0
            while start < letters[paragraph].count {
                guard places[paragraph][start] == nil else {
                    start += 1
                    continue
                }
                var end = start + 1
                while end < letters[paragraph].count, places[paragraph][end] == nil { end += 1 }
                defer { start = end }
                guard letters[paragraph][start..<end].allSatisfy({ $0.picture == nil }) else { continue }
                var there: [Int] = []
                if start > 0, let before = places[paragraph][start - 1] {
                    let limit = end < letters[paragraph].count ? places[paragraph][end] ?? all.count : all.count
                    there = Array((before + 1)..<limit).prefix { !Self.isEnd(all[$0].sign) }
                } else if end < letters[paragraph].count, let after = places[paragraph][end] {
                    there = Array(
                        (0..<after).reversed().prefix { !Self.isEnd(all[$0].sign) && !inMarks.contains($0) && !isSeen($0) }.reversed()
                    )
                }
                if there.count == end - start, !there.contains(where: inMarks.contains) {
                    for (letter, place) in zip(start..<end, there) { places[paragraph][letter] = place }
                }
            }
        }

        // The ends of paragraphs. Empty ones have only an end.
        var ends = [Int?](repeating: nil, count: shown.count)
        var signs = ends
        var last = -1
        var waiting: [Int] = []
        for paragraph in 0...shown.count {
            let first = paragraph < shown.count ? places[paragraph].lazy.compactMap { $0 }.first : all.count
            guard let first else {
                waiting.append(paragraph)
                continue
            }
            guard first > last else { return nil }
            let between = ((last + 1)..<first).filter { Self.isEnd(all[$0].sign) && all[$0].sign != "\u{8}" }
            if between.count == waiting.count || (paragraph == shown.count && between.count > waiting.count) {
                for (index, end) in zip(waiting, between) { ends[index] = end }
            }
            guard paragraph < shown.count else { break }
            (last, waiting) = (places[paragraph].lazy.compactMap { $0 }.last ?? first, [paragraph])
            let line = between.last ?? -1
            signs[paragraph] = marks.firstIndex { $0.letters.lowerBound > line && $0.letters.upperBound <= first && !$0.letters.isEmpty }
        }

        // The system reads the same letters.
        let theirs = Self.looks(system)
        let with = all.indices.filter(isSeen)
        guard theirs.count == seen.count || theirs.count == with.count else { return nil }
        showsMarks = theirs.count != seen.count
        let own = showsMarks ? with : seen
        guard zip(own, theirs).allSatisfy({ all[$0].sign == $1.sign }) else { return nil }
        looks = Dictionary(uniqueKeysWithValues: zip(own, theirs.map(\.look)))
        breaks = system.string.unicodeScalars.lazy.filter { $0 == "\n" }.count
        let lines = RTFReader.paragraphs(system)
        likeness = [.exact, .withoutSpaces].first { Self.lines(lines, $0) == Self.lines(shown, $0) } ?? .none
        (self.data, self.isPacked, self.file, self.shown, self.letters, self.all, self.marks, self.places, self.ends, self.signs) = (
            data, isPacked, file, shown, letters, all, marks, places, ends, signs
        )
    }

    // MARK: Writing

    private enum New {
        case text([Unicode.Scalar], like: Int?)
        case end(mark: Int?)
    }

    /// `nil` if the change cannot be made for certain.
    func write(_ text: EditedText) -> Data? {
        guard let units = EditedUnit.all(text, letters, shown.map(\.cell)), likeness != .none || units.allSatisfy({ $0.pieces.count == 1 })
        else { return nil }
        var removed: Set<Int> = []
        var before: [Int: [New]] = [:]
        var after: [Int: [New]] = [:]
        var goneMarks: Set<Int> = []

        for (index, unit) in units.enumerated() {
            guard !unit.pieces.isEmpty else {
                // A joined paragraph has lost the end before it, a deleted one its own end.
                let owner = units[..<index].lastIndex { !$0.pieces.isEmpty }
                let isJoined = owner.map { units[$0].pieces.contains { $0.letters.contains { $0.from?.paragraph == index } } } ?? false
                let place = isJoined ? index - 1 : ends[index] == nil && index == units.count - 1 ? index - 1 : index
                guard place >= 0, let end = ends[place], ["\n", "\u{2028}"].contains(all[end].sign), removed.insert(end).inserted else {
                    return nil
                }
                if let sign = signs[index] { goneMarks.insert(sign) }
                continue
            }
            for piece in unit.pieces {
                guard piece.content.hasSameLook(as: shown[index]), piece.content.marker == shown[index].marker else { return nil }
            }
        }

        // The old letters that are left keep their order, so only the new ones have to be put between them.
        var stays: Set<EditedLetter.Place> = []
        for letter in units.lazy.flatMap(\.pieces).flatMap(\.letters) { if let from = letter.from { stays.insert(from) } }
        for paragraph in letters.indices {
            for letter in letters[paragraph].indices where !stays.contains(.init(paragraph: paragraph, letter: letter)) {
                guard let place = places[paragraph][letter] else { return nil }
                removed.insert(place)
            }
        }
        for (index, unit) in units.enumerated() where !unit.pieces.isEmpty {
            var items: [(from: EditedLetter.Place?, letter: EditedLetter?)] = []
            for (number, piece) in unit.pieces.enumerated() {
                if number > 0 { items.append((nil, nil)) }
                items += piece.letters.map { ($0.from, $0) }
            }
            var place = 0
            while place < items.count {
                guard items[place].from == nil else {
                    place += 1
                    continue
                }
                var end = place
                while end < items.count, items[end].from == nil { end += 1 }
                defer { place = end }
                let new = items[place..<end].map(\.letter)
                let previous = place > 0 ? items[place - 1].from : nil
                let next = end < items.count ? items[end].from : nil
                let style = new.lazy.compactMap { $0 }.first?.style
                guard new.allSatisfy({ $0 == nil || ($0?.style == style && $0?.picture == nil) }) else { return nil }
                func oldStyle(of place: EditedLetter.Place) -> FormattedText.Style { letters[place.paragraph][place.letter].style }
                // A replaced letter has the right style more often than its neighbors.
                let firstGone = previous?.paragraph == index ? previous!.letter + 1 : 0
                let nextLeft = next?.paragraph == index ? next!.letter : letters[index].count
                let gone = firstGone..<nextLeft
                let old = gone.first {
                    places[index][$0] != nil && letters[index][$0].picture == nil && (style == nil || letters[index][$0].style == style)
                }
                func text(like: Int?) -> [New] {
                    var result: [New] = []
                    var run: [Unicode.Scalar] = []
                    for letter in new {
                        if let letter {
                            run.append(letter.sign)
                            continue
                        }
                        if !run.isEmpty { result.append(.text(run, like: like)) }
                        run = []
                        result.append(.end(mark: signs[index]))
                    }
                    return run.isEmpty ? result : result + [.text(run, like: like)]
                }
                if let old, let at = places[index][old] {
                    before[at, default: []] += text(like: at)
                } else if let previous, let at = places[previous.paragraph][previous.letter],
                    style == nil || oldStyle(of: previous) == style
                {
                    after[at, default: []] += text(like: at)
                } else if let next, let at = places[next.paragraph][next.letter], style == nil || oldStyle(of: next) == style {
                    before[at, default: []] += text(like: at)
                } else if letters[index].isEmpty, let at = ends[index], style == nil || style == FormattedText.Style() {
                    before[at, default: []] += text(like: nil)
                } else {
                    return nil
                }
            }
        }
        return written(text, removed, before, after, goneMarks)
    }

    private func written(_ text: EditedText, _ removed: Set<Int>, _ before: [Int: [New]], _ after: [Int: [New]], _ goneMarks: Set<Int>)
        -> Data?
    {
        let bytes = [UInt8](file)
        func rtf(_ new: [New]) -> String {
            new.map { item in
                switch item {
                case .text(let signs, _): RTFPlaces.escaped(signs)
                case .end(let mark): "\\par " + (mark.map { String(decoding: bytes[marks[$0].group], as: UTF8.self) } ?? "")
                }
            }.joined()
        }
        var patches: [(range: Range<Int>, text: String)] = goneMarks.map { (marks[$0].group, "") }
        let inGone = Set(goneMarks.flatMap { marks[$0].letters })
        // What the file has to have after the changes
        var signs: [Unicode.Scalar] = []
        var looks: [(Unicode.Scalar, Look?)] = []
        var count = breaks
        func add(_ new: [New]) {
            for item in new {
                switch item {
                case .text(let new, let like):
                    signs += new
                    looks += new.filter(Self.isSeen).map { ($0, like.flatMap { self.looks[$0] }) }
                case .end(let mark):
                    signs.append("\n")
                    count += 1
                    guard let mark else { continue }
                    signs += marks[mark].letters.map { all[$0].sign }
                    if showsMarks { looks += marks[mark].letters.filter { Self.isSeen(all[$0].sign) }.map { (all[$0].sign, nil) } }
                }
            }
        }
        for index in all.indices where !inGone.contains(index) {
            if let new = before[index] {
                add(new)
                patches.append((all[index].place.lowerBound..<all[index].place.lowerBound, rtf(new)))
            }
            if removed.contains(index) {
                patches.append((all[index].place, ""))
                if all[index].sign == "\n" { count -= 1 }
            } else {
                signs.append(all[index].sign)
                if let look = self.looks[index] { looks.append((all[index].sign, look)) }
            }
            if let new = after[index] {
                add(new)
                patches.append((all[index].place.upperBound..<all[index].place.upperBound, rtf(new)))
            }
        }
        let file = RTFPlaces.applying(patches, to: file)
        guard let again = RTFPlaces(file), again.letters.map(\.sign) == signs, let result = isPacked ? Self.packed(data, file) : file,
            let system = Self.read(result, isPacked)
        else { return nil }
        let theirs = Self.looks(system)
        guard theirs.count == looks.count, zip(theirs, looks).allSatisfy({ $0.sign == $1.0 && ($1.1 == nil || $0.look == $1.1) }),
            system.string.unicodeScalars.lazy.filter({ $0 == "\n" }).count == count
        else { return nil }
        guard
            likeness == .none || Self.lines(RTFReader.paragraphs(system), likeness) == Self.lines(text.paragraphs.map(\.content), likeness)
        else { return nil }
        return result
    }

    // MARK: The system

    private static func isEnd(_ sign: Unicode.Scalar) -> Bool { ["\n", "\u{2028}", "\u{7}", "\u{8}", "\u{C}"].contains(sign) }
    private static func isSeen(_ sign: Unicode.Scalar) -> Bool {
        sign.value > 32 && !sign.properties.isWhitespace && sign != "\u{AD}" && sign != "\u{FFFC}"
    }

    private static func read(_ data: Data, _ isPacked: Bool) -> NSAttributedString? {
        autoreleasepool { RTFReader.open(data, isPacked: isPacked) }
    }

    private static func looks(_ text: NSAttributedString) -> [(sign: Unicode.Scalar, look: Look)] {
        var result: [(sign: Unicode.Scalar, look: Look)] = []
        let string = text.string as NSString
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, range, _ in
            let font = attributes[.font] as? NSFont
            let paragraph = attributes[.paragraphStyle] as? NSParagraphStyle
            let cell = paragraph?.textBlocks.last as? NSTextTableBlock
            func color(_ key: NSAttributedString.Key) -> String {
                (attributes[key] as? NSColor)?.usingColorSpace(.sRGB).map { "\($0.redComponent) \($0.greenComponent) \($0.blueComponent)" }
                    ?? ""
            }
            let look = [
                font.map { "\($0.fontName) \($0.pointSize)" } ?? "", color(.foregroundColor), color(.backgroundColor),
                "\(attributes[.underlineStyle] ?? 0) \(attributes[.strikethroughStyle] ?? 0) \(attributes[.superscript] ?? 0)",
                attributes[.link].map { "\($0)" } ?? "",
                paragraph.map {
                    "\($0.alignment.rawValue) \($0.headIndent) \($0.firstLineHeadIndent) \($0.paragraphSpacing) \($0.lineSpacing) \($0.textLists.count)"
                } ?? "",
                cell.map { "\($0.startingRow) \($0.startingColumn)" } ?? ""
            ].joined(separator: "|")
            for sign in string.substring(with: range).unicodeScalars where isSeen(sign) { result.append((sign, look)) }
        }
        return result
    }

    /// The text of every paragraph, without the empty ones at the ends
    private static func lines(_ paragraphs: [FormattedText.Paragraph], _ likeness: Likeness) -> [String] {
        let all = paragraphs.map { paragraph in
            let text = paragraph.runs.lazy.filter { $0.picture == nil }.flatMap(\.text.unicodeScalars).filter {
                $0 != "\u{FFFC}" && (likeness == .exact || !$0.properties.isWhitespace)
            }
            return (paragraph.markerKind == .dot ? "•" : paragraph.marker ?? "") + "\t" + String(String.UnicodeScalarView(text))
        }
        func isBlank(_ line: String) -> Bool { line.allSatisfy(\.isWhitespace) }
        return Array(all.drop(while: isBlank).reversed().drop(while: isBlank).reversed())
    }

    // MARK: Packages

    private static let name = "TXT.rtf"

    static func file(of data: Data) -> Data? { FileWrapper(serializedRepresentation: data)?.fileWrappers?[name]?.regularFileContents }

    /// The same package with another text. The pictures stay.
    static func packed(_ data: Data, _ file: Data) -> Data? {
        guard let package = FileWrapper(serializedRepresentation: data), let old = package.fileWrappers?[name] else { return nil }
        package.removeFileWrapper(old)
        let new = FileWrapper(regularFileWithContents: file)
        new.preferredFilename = name
        package.addFileWrapper(new)
        return package.serializedRepresentation
    }
}
