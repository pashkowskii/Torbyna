// swiftlint:disable file_length
import Foundation

/// Writes the changes of the user into the HTML of the copy and leaves the rest byte for byte.
/// Every result is read again. Where it differs from the text, a larger part is written anew.
struct HTMLWriter: Sendable {
    typealias Patch = HTMLPage.Patch
    typealias Paragraph = FormattedText.Paragraph

    struct Result: Sendable {
        let html: String
        /// Nothing of the original document is left except its letters, links and images.
        let isWrittenAnew: Bool
        /// 0 if every change was made in its place
        var level = 0
    }

    let page: HTMLPage
    let shown: [Paragraph]
    private let letters: [[EditedLetter]]
    private(set) var embedded: [String: EmbeddedPicture]
    /// The place of the first shown paragraph in the page. The empty ones before it are not shown.
    let first: Int
    /// The pictures that only the source app could open, with their data in the tag
    private let pictureTags: [Range<Int>: String]
    /// The styles of the page also change the headings that are written anew.
    private let headings: [String: FormattedText.Style]

    /// `nil` if the page is not what the preview shows.
    init?(_ html: String, shown text: FormattedText) {
        guard let page = try? HTMLPage(html) else { return nil }
        let shown = text.paragraphs
        let first = page.paragraphs.firstIndex { !$0.isEmpty || $0.cell != nil || $0.kind == .line || $0.marker != nil } ?? 0
        guard !shown.isEmpty, page.paragraphs.count >= first + shown.count else { return nil }
        let letters = shown.map(EditedLetter.all)
        for index in shown.indices {
            let own = page.paragraphs[first + index].runs.lazy.flatMap(\.text.unicodeScalars)
            guard page.origins[first + index].count == letters[index].count, own.elementsEqual(letters[index].lazy.map(\.sign)) else {
                return nil
            }
        }
        var tags: [Range<Int>: String] = [:]
        for index in shown.indices {
            for (letter, origin) in zip(letters[index], page.origins[first + index]) {
                guard let picture = letter.picture, let key = picture.key, picture.link == nil, let data = text.embedded[key]?.data,
                    let place = origin.places.first
                else { continue }
                let tag = page.text(place)
                if tag.range(of: "data:image", options: .caseInsensitive) != nil { continue }
                tags[place] = HTMLPage.tag(tag, "src", PictureDecoder.address(data))
            }
        }
        headings = Dictionary(page.nodes.lazy.filter { $0.name.count == 2 && $0.name.first == "h" }.map { ($0.name, $0.style) }) {
            first,
            _ in first
        }
        (self.page, self.shown, self.letters, self.first, pictureTags, embedded) = (page, shown, letters, first, tags, text.embedded)
    }

    // MARK: Units

    private typealias Piece = EditedUnit.Piece
    private typealias Unit = EditedUnit

    private func units(_ text: EditedText) -> [Unit]? {
        guard var units = EditedUnit.all(text, letters, shown.map(\.cell)) else { return nil }
        for unit in units.indices {
            for piece in units[unit].pieces.indices { units[unit].pieces[piece].letters = whole(units[unit].pieces[piece].letters) }
        }
        return units
    }

    /// One tag may give several letters. It stays only with all of them.
    private func whole(_ letters: [EditedLetter]) -> [EditedLetter] {
        var result = letters
        var place = 0
        for index in result.indices {
            if let was = result[index].was, !page.origins[first + was.paragraph][was.letter].isText { result[index].was = nil }
        }
        while place < letters.count {
            guard let from = letters[place].from else {
                place += 1
                continue
            }
            let group = page.group(first + from.paragraph, from.letter)
            let end = place + group.count
            if group.count == 1 {
                place += 1
                continue
            }
            if from.letter == group.lowerBound, end <= letters.count,
                zip(letters[place..<end], group).allSatisfy({ $0.from == .init(paragraph: from.paragraph, letter: $1) })
            {
                place = end
            } else {
                (result[place].from, result[place].was) = (nil, nil)
                place += 1
            }
        }
        return result
    }

    private func isUntouched(_ unit: Unit, _ index: Int) -> Bool {
        guard unit.pieces.count == 1, let piece = unit.pieces.first, piece.content.hasSameLook(as: shown[index]),
            piece.letters.count == letters[index].count
        else { return false }
        if piece.content.marker != shown[index].marker, piece.content.markerKind != .number || !origin(index).mark.isEmpty { return false }
        return zip(piece.letters, letters[index]).allSatisfy(==)
    }

    private func origin(_ index: Int) -> ParagraphOrigin { page.paragraphs[first + index].origin }

    // MARK: Writing

    func write(_ text: EditedText) -> Result {
        if text.embedded.count > embedded.count {
            // Pictures were pasted into the text.
            var writer = self
            writer.embedded = text.embedded
            return writer.write(text)
        }
        if let (writer, text) = withTables(of: text) { return writer.writeCells(text) }
        return writeCells(text)
    }

    /// The tables of the page already have the same cells as the text.
    private func writeCells(_ text: EditedText) -> Result {
        guard let units = units(text) else { return whole(text) }
        let expected = expected(units)
        let changed = units.indices.filter { !isUntouched(units[$0], $0) }
        let base = pictureTags.map { Patch(range: $0.key, text: Array($0.value.utf8)) }
        /// How far from its paragraph every change is written anew. 0 is a change in its place.
        var level: [Int: Int] = [:]
        /// Items whose number does not follow from the one before
        var numbers: [Int: Patch] = [:]
        for _ in 0..<20 {
            var regions: [(units: Range<Int>, range: Range<Int>, html: String)] = []
            var own: [Int: [Patch]] = [:]
            var together: Set<Int> = []
            var inPlace = Set(changed.filter { level[$0, default: 0] == 0 })
            for index in changed where !together.contains(index) {
                let wanted = level[index, default: 0]
                if wanted == 0, let run = run(units, from: index, changed: inPlace), let new = movedTogether(units, run) {
                    for index in run { own[index] = [] }
                    own[index] = new
                    together.formUnion(run)
                    continue
                }
                if wanted == 0, let new = self.patches(units, index) {
                    own[index] = new
                    continue
                }
                level[index] = max(wanted, 1)
                inPlace.remove(index)
                guard let new = anew(units, index, level[index, default: 1]) else { return whole(text) }
                regions.append(new)
            }
            // A block written anew already has the changes inside it.
            regions.sort { $0.units.count > $1.units.count }
            var placed: [(unit: Int, patches: [Patch])] = []
            var covered: Set<Int> = []
            for region in regions where !region.units.allSatisfy(covered.contains) {
                covered.formUnion(region.units)
                placed.append((region.units.lowerBound, [Patch(range: region.range, text: Array(region.html.utf8))]))
            }
            for index in changed where !covered.contains(index) { placed.append((index, own[index] ?? [])) }
            // In the order of the page, also where two of them stand at the same place
            var patches = placed.sorted { $0.unit < $1.unit }.flatMap(\.patches)
            var seen: Set<Range<Int>> = []
            patches.removeAll { $0.text.isEmpty && !seen.insert($0.range).inserted }
            // A line break may belong to a paragraph written anew and to a deleted one next to it.
            let written = placed.filter { covered.contains($0.unit) }.compactMap(\.patches.first?.range)
            patches.removeAll { patch in
                patch.text.isEmpty
                    && written.contains {
                        $0 != patch.range && $0.lowerBound <= patch.range.lowerBound && $0.upperBound >= patch.range.upperBound
                    }
            }
            patches += numbers.filter { !covered.contains($0.key) }.map(\.value)
            let tags = base.filter { tag in
                !patches.contains {
                    $0.range.lowerBound <= tag.range.lowerBound && $0.range.upperBound >= tag.range.upperBound && !$0.range.isEmpty
                }
            }
            guard let html = page.applying(patches + tags) else {
                let next = changed.filter { anew(units, $0, level[$0, default: 0] + 1) != nil }
                if next.isEmpty { break }
                for index in next { level[index, default: 0] += 1 }
                continue
            }
            guard let wrong = difference(expected, html) else {
                return Result(html: withoutEmptyLinks(html, expected), isWrittenAnew: false, level: level.values.max() ?? 0)
            }
            if let new = renumbered(wrong.lowerBound, expected, html), numbers[new.unit] == nil {
                numbers[new.unit] = new.patch
                continue
            }
            // Only the changes near the wrong place are written another way.
            let near = changed.filter { index in
                let own = expected.places[index]
                return own.lowerBound <= wrong.upperBound + 1 && own.upperBound + 1 >= wrong.lowerBound
            }
            let next = (near.isEmpty ? changed : near).filter { anew(units, $0, level[$0, default: 0] + 1) != nil }
            if next.isEmpty { break }
            for index in next { level[index, default: 0] += 1 }
        }
        return whole(text)
    }

    /// A link that was changed or removed must not leave its old address behind.
    private func withoutEmptyLinks(_ html: String, _ expected: Expected) -> String {
        func links(_ html: String) -> [Substring] {
            html.matches(of: /(?i)<a\s[^<>]*>(?:<\/?(?:b|strong|i|em|u|s|span|font|code|sup|sub)(?:\s[^<>]*)?>)*<\/a>/).map(\.output).filter
            { $0.range(of: "href", options: .caseInsensitive) != nil }
        }
        let empty = links(html)
        guard !empty.isEmpty else { return html }
        let old = Set(links(String(decoding: page.bytes, as: UTF8.self)))
        let new = empty.filter { !old.contains($0) }
        guard !new.isEmpty else { return html }
        var result = ""
        var place = html.startIndex
        for link in new {
            result += html[place..<link.startIndex]
            place = link.endIndex
        }
        result += html[place...]
        return difference(expected, result) == nil ? result : html
    }

    /// The last step: a simple document with everything that the preview shows
    private func whole(_ text: EditedText) -> Result {
        let units = units(text)
        var blocks: [HTMLRenderer.Block] = []
        if let units {
            blocks = units.flatMap(\.pieces).map { .init(content: $0.content, letters: $0.letters) }
        } else {
            blocks = text.paragraphs.map { .init(content: $0.content, letters: EditedLetter.all($0.content)) }
        }
        return Result(html: "<meta charset=\"utf-8\">" + renderer.html(of: blocks), isWrittenAnew: true)
    }

    /// The same for a copy whose own page is not what the preview shows
    static func whole(_ text: EditedText) -> Result {
        let renderer = HTMLRenderer(pictureTag: { tag($0, text.embedded) })
        return Result(
            html: "<meta charset=\"utf-8\">"
                + renderer.html(of: text.paragraphs.map { .init(content: $0.content, letters: EditedLetter.all($0.content)) }),
            isWrittenAnew: true
        )
    }

    // MARK: Checking

    private struct Expected {
        struct Line {
            var kind: Paragraph.Kind, alignment: FormattedText.Alignment, level: Int, quote: Int, cell: FormattedText.Cell?,
                box: FormattedText.Box?
            /// The number of an item, or 1 for a task that is done
            var marker: Paragraph.MarkerKind, number: Int?
            var letters: [EditedLetter]
        }

        var lines: [Line] = []
        /// The lines of every unit
        var places: [Range<Int>] = []
    }

    private static func line(_ paragraph: Paragraph, _ letters: [EditedLetter]? = nil) -> Expected.Line {
        .init(
            kind: paragraph.kind,
            alignment: paragraph.alignment,
            level: paragraph.level,
            quote: paragraph.quote,
            cell: paragraph.cell,
            box: paragraph.box,
            marker: paragraph.markerKind,
            number: paragraph.marker.flatMap { $0 == "☑" ? 1 : $0 == "☐" ? 0 : ListNumber.readings($0).first?.value },
            letters: letters ?? EditedLetter.all(paragraph)
        )
    }

    /// The page as it has to be read after the changes
    private func expected(_ units: [Unit]) -> Expected {
        var result = Expected()
        for paragraph in page.paragraphs[..<first] { result.lines.append(Self.line(paragraph)) }
        for (index, unit) in units.enumerated() {
            let start = result.lines.count
            let raw = page.paragraphs[first + index]
            for piece in unit.pieces {
                var line = Self.line(piece.content, piece.letters)
                if piece.content.hasSameLook(as: shown[index]) {
                    // A large text is a heading only for the preview.
                    (line.kind, line.alignment) = (raw.kind, raw.alignment)
                }
                if piece.content.cell == shown[index].cell { line.cell = raw.cell }
                result.lines.append(line)
            }
            result.places.append(start..<result.lines.count)
        }
        for paragraph in page.paragraphs[(first + units.count)...] { result.lines.append(Self.line(paragraph)) }
        return result
    }

    /// `nil` if the page is read as it has to be. Otherwise the lines that are wrong.
    private func difference(_ expected: Expected, _ html: String) -> Range<Int>? {
        guard let read = try? HTMLReader.paragraphs(html) else { return 0..<expected.lines.count }
        let lines = expected.lines
        var tables: [Int: Int] = [:]
        var readTables: [Int: Int] = [:]
        func isRight(_ index: Int, _ other: Int) -> Bool { Self.isSame(lines[index], Self.line(read[other])) }
        // The numbers of tables change when one is deleted.
        func table(_ cell: FormattedText.Cell?, _ numbers: inout [Int: Int]) -> Int? {
            guard let cell else { return nil }
            if numbers[cell.table] == nil { numbers[cell.table] = numbers.count }
            return numbers[cell.table]
        }
        var start = 0
        while start < min(lines.count, read.count), isRight(start, start),
            table(lines[start].cell, &tables) == table(read[start].cell, &readTables)
        { start += 1 }
        if start == lines.count, start == read.count { return nil }
        var end = 0
        while end < min(lines.count, read.count) - start, isRight(lines.count - 1 - end, read.count - 1 - end) { end += 1 }
        return start..<max(lines.count - end, start)
    }

    /// Only the number of the item is wrong, so its tag gets the right one.
    private func renumbered(_ index: Int, _ expected: Expected, _ html: String) -> (unit: Int, patch: Patch)? {
        guard let read = try? HTMLReader.paragraphs(html), read.count > index, expected.lines.count > index,
            let number = expected.lines[index].number, expected.lines[index].marker == .number
        else { return nil }
        var other = Self.line(read[index])
        guard other.marker == .number, other.number != number, let unit = expected.places.firstIndex(where: { $0.lowerBound == index }),
            let own = page.own(first + unit), page.nodes[own].name == "li"
        else { return nil }
        other.number = number
        guard Self.isSame(expected.lines[index], other) else { return nil }
        return (
            unit,
            Patch(range: page.nodes[own].open, text: Array(HTMLPage.tag(page.text(page.nodes[own].open), "value", String(number)).utf8))
        )
    }

    private static func isSame(_ line: Expected.Line, _ read: Expected.Line) -> Bool {
        guard line.kind == read.kind, line.level == read.level, line.quote == read.quote, line.box == read.box,
            line.alignment == read.alignment, line.marker == read.marker, line.number == read.number,
            line.letters.count == read.letters.count
        else { return false }
        if let cell = line.cell, let other = read.cell {
            guard cell.row == other.row, cell.column == other.column, cell.rows == other.rows, cell.columns == other.columns,
                cell.isHeader == other.isHeader, isSame(cell.fill, other.fill)
            else { return false }
        } else if line.cell != nil || read.cell != nil {
            return false
        }
        return zip(line.letters, read.letters).allSatisfy { first, second in
            first.sign == second.sign && isSame(first.style, second.style, line.kind) && first.picture?.name == second.picture?.name
                && (first.picture == nil) == (second.picture == nil)
                && (first.picture?.link == nil || first.picture?.link == second.picture?.link)
        }
    }

    /// A heading is bold as a whole, and all of a code block is code.
    private static func isSame(_ first: FormattedText.Style, _ second: FormattedText.Style, _ kind: Paragraph.Kind) -> Bool {
        if first == second { return true }
        var isHeading = false
        if case .heading = kind { isHeading = true }
        return (first.isBold == second.isBold || isHeading) && (first.isCode == second.isCode || kind == .code)
            && first.isItalic == second.isItalic && first.isUnderlined == second.isUnderlined
            && first.isStruck == second.isStruck && first.baseline == second.baseline && first.link == second.link
            && first.status == second.status && isSame(first.color, second.color)
            && isSame(first.highlight, second.highlight, isGrayInCode: kind == .code)
    }

    /// Colors are written with 256 steps.
    private static func isSame(_ first: FormattedText.RGB?, _ second: FormattedText.RGB?, isGrayInCode: Bool = false) -> Bool {
        guard let first, let second else { return (first == nil) == (second == nil) || (isGrayInCode && (first ?? second)?.isGray == true) }
        return abs(first.red - second.red) < 0.006 && abs(first.green - second.green) < 0.006 && abs(first.blue - second.blue) < 0.006
    }

    // MARK: Changes in their place

    private func patches(_ units: [Unit], _ index: Int) -> [Patch]? {
        let unit = units[index]
        let raw = first + index
        guard !unit.pieces.isEmpty else {
            return page.delete(raw, Set(units.indices.filter { units[$0].pieces.isEmpty }.map { $0 + first }))
        }
        let origin = page.paragraphs[raw].origin
        if let line = origin.line {
            // Everything that stands before or after the line. Without it the others take its place.
            let own = unit.pieces.firstIndex { $0.content.hasSameLook(as: shown[index]) }
            let around = page.style(of: origin.block)
            guard let own else { return [Patch(range: line, text: Array(renderedBeside(unit.pieces[...], around).utf8))] }
            return [
                Patch(range: line.lowerBound..<line.lowerBound, text: Array(renderedBeside(unit.pieces[..<own], around).utf8)),
                Patch(range: line.upperBound..<line.upperBound, text: Array(renderedBeside(unit.pieces[(own + 1)...], around).utf8))
            ]
        }
        // Paragraphs with another look stand before or after the block, the others inside it.
        guard let start = unit.pieces.firstIndex(where: { $0.content.hasSameLook(as: shown[index]) }) else {
            return aligned(units, index) ?? moved(units, index)
        }
        var end = start + 1
        while end < unit.pieces.count, unit.pieces[end].content.hasSameLook(as: shown[index]) { end += 1 }
        let before = unit.pieces[..<start]
        let own = unit.pieces[start..<end]
        let after = unit.pieces[end...]
        guard !after.contains(where: { $0.content.hasSameLook(as: shown[index]) }) else { return nil }
        if shown[index].markerKind == .task, unit.pieces[start].content.marker != shown[index].marker { return nil }
        guard var patches = inPlace(own, index) else { return nil }
        if !before.isEmpty {
            guard let new = beside(before, units, index, isAfter: false) else { return nil }
            patches += new
        }
        if !after.isEmpty {
            guard let new = beside(after, units, index, isAfter: true) else { return nil }
            patches += new
        }
        return patches
    }

    /// A place where new letters can be written, with the tags around it
    private struct Anchor { let place: Int, node: Int, style: FormattedText.Style }

    private func inPlace(_ pieces: ArraySlice<Piece>, _ index: Int) -> [Patch]? {
        enum Item {
            case letter(EditedLetter, isHard: Bool)
            case cut(Piece)
        }
        let raw = first + index
        let origin = page.paragraphs[raw].origin
        let origins = page.origins[raw]
        let old = letters[index]
        let keeps = origins.first?.keepsSpaces ?? origin.keepsSpaces
        let pieces = Array(pieces)
        var patches: [Patch] = []

        func kept(_ letter: EditedLetter) -> Int? { letter.from.flatMap { $0.paragraph == index ? $0.letter : nil } }
        func isSoft(_ place: Int) -> Bool {
            origins[place].isText && !origins[place].keepsSpaces && page.bytes[origins[place].places[0].lowerBound] <= 32
        }

        // Which spaces would disappear
        var items: [(item: Item, kept: Int?)] = []
        for (number, piece) in pieces.enumerated() {
            if number > 0 { items.append((.cut(piece), nil)) }
            var isAfterSpace = true
            for (place, letter) in piece.letters.enumerated() {
                let own = kept(letter)
                let canCollapse = letter.sign == " " && (own.map(isSoft) ?? !keeps)
                let isHard = canCollapse && (isAfterSpace || place == piece.letters.count - 1)
                // The space between the cells of an inner table is a part of the tag.
                isAfterSpace = canCollapse ? !isHard : letter.sign == " " && own.map { !origins[$0].isText } == true
                items.append((.letter(letter, isHard: isHard), own))
                if let own, isHard {
                    patches.append(Patch(range: origins[own].places[0], text: Array("&nbsp;".utf8)))
                    for extra in origins[own].places.dropFirst() { patches.append(Patch(range: extra, text: [])) }
                }
            }
        }

        // The letters that are gone
        let stays = Set(items.compactMap(\.kept))
        var removed: Set<Range<Int>> = []
        for place in origins.indices where !stays.contains(place) {
            for range in origins[place].places where removed.insert(range).inserted { patches.append(Patch(range: range, text: [])) }
        }

        // Everything between two letters that stay
        let own = page.own(raw)
        var place = 0
        var previous: Int?
        while place <= items.count {
            var end = place
            while end < items.count, items[end].kept == nil { end += 1 }
            let next = end < items.count ? items[end].kept : nil
            if let previous, let next, next <= previous { return nil }
            defer { (place, previous) = (end + 1, next ?? previous) }
            let new = items[place..<end].map(\.item)
            guard !new.isEmpty else { continue }

            // Where the new letters fit best: in the place of a removed one, after the last one or before the next one
            let gone = origins.indices[(previous.map { $0 + 1 } ?? 0)..<(next ?? origins.count)]
            func anchor(_ letter: Int, isAfter: Bool) -> Anchor {
                Anchor(
                    place: isAfter ? origins[letter].places[0].upperBound : origins[letter].places[0].lowerBound,
                    node: origins[letter].node,
                    style: old[letter].style
                )
            }
            var style: FormattedText.Style?
            var lastCut: Int?
            for (number, item) in new.enumerated() {
                switch item {
                case .letter(let letter, _): if style == nil { style = letter.style }
                case .cut: lastCut = number
                }
            }
            let atPrevious = previous.map { anchor($0, isAfter: true) }
            let atNext = next.map { anchor($0, isAfter: false) }
            let atGone = gone.first { style != nil && old[$0].style == style && old[$0].picture == nil }.map { anchor($0, isAfter: false) }
            var main = atGone ?? atPrevious.flatMap { style == nil || $0.style == style ? $0 : nil }
            if main == nil, lastCut == nil, let atNext, atNext.style == style { main = atNext }
            let anchor =
                main ?? atPrevious ?? atNext ?? gone.first.map { anchor($0, isAfter: false) }
                ?? Anchor(place: origin.start, node: origin.inner, style: page.style(of: origin.inner))
            // What follows the last new paragraph may belong to the next letters.
            var border = new.count
            if let lastCut, let atNext,
                new[(lastCut + 1)...].allSatisfy({ if case .letter(let letter, _) = $0 { letter.style == atNext.style } else { false } })
            {
                border = lastCut
            }
            if let previous, anchor.place == atPrevious?.place {
                for extra in origins[previous].places.dropFirst() where removed.insert(extra).inserted {
                    patches.append(Patch(range: extra, text: []))
                }
            }

            for (part, anchor) in [(new[..<border], anchor), (new[border...], atNext ?? anchor)] where !part.isEmpty {
                var text = ""
                var number = part.startIndex
                while number < part.endIndex {
                    switch part[number] {
                    case .cut(let piece):
                        let isLast = piece.letters.isEmpty && piece.index == pieces.last?.index
                        let wasEmpty = pieces.first { $0.index == piece.index - 1 }?.letters.isEmpty == true
                        guard let cut = cut(raw, own, anchor.node, piece, wasEmpty: wasEmpty, isLast: isLast) else { return nil }
                        text += cut
                        number += 1
                    case .letter(let letter, _):
                        var run: [(EditedLetter, Bool)] = []
                        while number < part.endIndex, case .letter(let other, let isHard) = part[number], other.style == letter.style,
                            (other.from == nil) == (letter.from == nil), (other.picture == nil) == (letter.picture == nil)
                        {
                            run.append((other, isHard))
                            number += 1
                        }
                        let isPlain =
                            letter.from == nil && letter.picture == nil && anchor.style == letter.style && hasSameFont(letter, anchor.node)
                        if isPlain {
                            text += run.map { $1 ? "&nbsp;" : HTMLRenderer.escaped($0.sign, keepsSpaces: keeps) }.joined()
                        } else {
                            let around = page.inline(anchor.node)
                            text +=
                                page.closes(around) + copied(run, in: page.style(of: origin.block), keepsSpaces: keeps) + page.opens(around)
                        }
                    }
                }
                patches.append(Patch(range: anchor.place..<anchor.place, text: Array(text.utf8)))
            }
        }

        // An empty paragraph disappears without a line break.
        if pieces.count == 1, pieces[0].letters.isEmpty, origin.end == nil, !origins.isEmpty {
            let place = origins[0].places[0].lowerBound
            patches.append(Patch(range: place..<place, text: Array((keeps && own == nil && isPreformatted(raw) ? "\n" : "<br>").utf8)))
        }
        if let piece = pieces.first, piece.content.marker != shown[index].marker { patches += marks(piece.content, raw) }
        return patches
    }

    /// A letter that only got another style can stand between the letters there without a tag of its own.
    private func hasSameFont(_ letter: EditedLetter, _ node: Int) -> Bool {
        guard let was = letter.was else { return true }
        func written(_ node: Int) -> [Int] { page.inline(node).filter { page.text(page.nodes[$0].open).contains(" ") } }
        return written(page.origins[first + was.paragraph][was.letter].node) == written(node)
    }

    /// The number of an item that is written as a text
    private func marks(_ content: Paragraph, _ raw: Int) -> [Patch] {
        page.paragraphs[raw].origin.mark.enumerated().map {
            Patch(range: $0.element, text: $0.offset == 0 ? Array(HTMLRewriter.escaped(content.marker ?? "").utf8) : [])
        }
    }

    private func isPreformatted(_ raw: Int) -> Bool {
        let origin = page.paragraphs[raw].origin
        let before = raw > 0 && page.paragraphs[raw - 1].origin.block == origin.block ? page.paragraphs[raw - 1].origin.end : nil
        guard page.origins[raw].first?.keepsSpaces ?? origin.keepsSpaces else { return false }
        return (origin.end ?? before).map { page.bytes[$0.lowerBound] != UInt8(ascii: "<") } ?? (page.paragraphs[raw].kind == .code)
    }

    /// The end of a paragraph and the beginning of the next one like it
    /// - Parameter node: the tag where the text is cut
    private func cut(_ raw: Int, _ own: Int?, _ node: Int, _ piece: Piece, wasEmpty: Bool, isLast: Bool) -> String? {
        let origin = page.paragraphs[raw].origin
        guard let own else {
            // The lines of one block. A line break at its end is not seen.
            let line = isPreformatted(raw) ? "\n" : "<br>"
            return isLast && origin.end == nil ? line + line : line
        }
        let firstLetter = page.origins[raw].first
        let start = firstLetter?.places[0].lowerBound ?? origin.start
        let firstNode = firstLetter?.node ?? origin.inner
        guard start >= page.nodes[own].open.upperBound else { return nil }
        let inline = page.chain(node, upTo: own).prefix { !page.nodes[$0].isBlock }
        let firstInline = page.chain(firstNode, upTo: own).prefix { !page.nodes[$0].isBlock }
        var result = wasEmpty ? "<br>" : ""
        result += page.closes(page.chain(node, upTo: page.nodes[own].parent))
        result += beginning(raw, page.nodes[own].open.lowerBound..<start, piece.content)
        result += page.closes(firstInline) + page.opens(inline)
        return result + (isLast && origin.end == nil ? "<br>" : "")
    }

    /// The tags in front of the text of a paragraph for another one like it
    private func beginning(_ raw: Int, _ range: Range<Int>, _ content: Paragraph) -> String {
        // The number that is written as a text
        var html = ""
        var place = range.lowerBound
        for patch in marks(content, raw) where patch.range.lowerBound >= place && patch.range.upperBound <= range.upperBound {
            html += page.text(place..<patch.range.lowerBound) + String(decoding: patch.text, as: UTF8.self)
            place = patch.range.upperBound
        }
        html += page.text(place..<range.upperBound)
        let isDone = content.marker == "☑"
        return HTMLPage.tags(in: html) { tag, name in
            var tag = HTMLPage.tag(tag, "id", nil)
            guard content.markerKind == .task || content.markerKind == .number else { return tag }
            if name == "li" {
                tag = HTMLPage.tag(tag, "value", nil)
                if tag.contains("aria-checked") { tag = HTMLPage.tag(tag, "aria-checked", String(isDone)) }
            }
            if name == "input" { tag = HTMLPage.tag(tag, "checked", isDone ? "" : nil) }
            // The box that Google Docs draws shows the state of the other item.
            return name == "img" && tag.contains("checkbox") ? "" : tag
        }
    }

    // MARK: Paragraphs next to a block

    /// Paragraphs that do not belong to the list, the quote or the heading they came from
    private func beside(_ pieces: ArraySlice<Piece>, _ units: [Unit], _ index: Int, isAfter: Bool) -> [Patch]? {
        let raw = first + index
        guard let own = page.own(raw), page.nodes[own].paragraphs == raw..<(raw + 1), pieces.allSatisfy({ isBeside($0, index) }) else {
            return nil
        }
        let place = isAfter ? page.nodes[own].close.upperBound : page.nodes[own].open.lowerBound
        return [
            around(
                own,
                place,
                pieces,
                units,
                isFirst: { page.nodes[$0].paragraphs.lowerBound == raw && !isAfter },
                isLast: { page.nodes[$0].paragraphs.upperBound == raw + 1 && isAfter }
            )
        ]
    }

    /// Only the side to which the paragraph is moved is another one.
    private func aligned(_ units: [Unit], _ index: Int) -> [Patch]? {
        let raw = first + index
        guard units[index].pieces.count == 1, let piece = units[index].pieces.first, let own = page.own(raw),
            page.nodes[own].paragraphs == raw..<(raw + 1)
        else { return nil }
        var content = piece.content
        content.alignment = shown[index].alignment
        guard content.hasSameLook(as: shown[index]), content.markerKind != .task || content.marker == shown[index].marker,
            let patches = inPlace(units[index].pieces[...], index)
        else { return nil }
        // The nearest block decides.
        let nodes = page.chain(page.paragraphs[raw].origin.block, upTo: page.nodes[own].parent).filter { page.nodes[$0].isBlock }
        guard let node = nodes.first else { return nil }
        let value = piece.content.alignment == .center ? "center" : piece.content.alignment == .right ? "right" : "left"
        let tag = HTMLPage.tag(page.text(page.nodes[node].open), css: [(["text-align"], value)])
        return patches + [Patch(range: page.nodes[node].open, text: Array(tag.utf8))]
    }

    /// The paragraph itself does not belong there any more.
    private func moved(_ units: [Unit], _ index: Int) -> [Patch]? {
        let raw = first + index
        guard let own = page.own(raw), page.nodes[own].paragraphs == raw..<(raw + 1),
            units[index].pieces.allSatisfy({ isBeside($0, index) })
        else { return nil }
        let top = page.outermost(own, isInBox: isInBox(units[index].pieces[...], index))
        let node = page.nodes[page.nodes[top].paragraphs == raw..<(raw + 1) ? top : own]
        let start = node.open.lowerBound
        let new = around(
            own,
            start,
            units[index].pieces[...],
            units,
            isFirst: { page.nodes[$0].paragraphs.lowerBound == raw },
            isLast: { page.nodes[$0].paragraphs.upperBound == raw + 1 }
        )
        return [new, Patch(range: node.open.lowerBound..<max(node.close.upperBound, node.open.upperBound), text: [])]
    }

    /// Paragraphs that became one list, quote or code block. Each one alone would be a list of its own.
    private func run(_ units: [Unit], from index: Int, changed: Set<Int>) -> Range<Int>? {
        func parent(_ index: Int) -> Int? {
            guard changed.contains(index), !units[index].pieces.isEmpty,
                units[index].pieces.allSatisfy({ !$0.content.hasSameLook(as: shown[index]) && $0.content.cell == shown[index].cell }),
                let own = page.own(first + index), page.nodes[own].paragraphs == first + index..<first + index + 1,
                units[index].pieces.contains(where: { !isUsual($0.content) })
            else { return nil }
            return page.nodes[own].parent
        }
        guard let own = parent(index) else { return nil }
        var end = index + 1
        while end < units.count, parent(end) == own { end += 1 }
        return end > index + 1 ? index..<end : nil
    }

    private func movedTogether(_ units: [Unit], _ run: Range<Int>) -> [Patch]? {
        let raw = first + run.lowerBound..<first + run.upperBound
        let nodes = raw.compactMap(page.own)
        guard let start = nodes.first else { return nil }
        let pieces = units[run].flatMap(\.pieces)
        let top = page.outermost(start, isInBox: isInBox(pieces[...], run.lowerBound))
        let isAll = page.nodes[top].paragraphs == raw
        let new = around(
            start,
            page.nodes[start].open.lowerBound,
            pieces[...],
            units,
            isFirst: { page.nodes[$0].paragraphs.lowerBound == raw.lowerBound },
            isLast: { page.nodes[$0].paragraphs.upperBound == raw.upperBound }
        )
        return [new]
            + (isAll ? [top] : nodes).map {
                Patch(
                    range: page.nodes[$0].open.lowerBound..<max(page.nodes[$0].close.upperBound, page.nodes[$0].open.upperBound),
                    text: []
                )
            }
    }

    /// They stay in the panel they stand in.
    private func isInBox(_ pieces: ArraySlice<Piece>, _ index: Int) -> Bool {
        guard shown.indices.contains(index), let box = shown[index].box, box != .title else { return false }
        return pieces.allSatisfy { $0.content.box == box }
    }

    /// A new table may stand next to a paragraph, but not in a cell.
    private func isBeside(_ piece: Piece, _ index: Int) -> Bool { piece.content.cell == shown[index].cell || shown[index].cell == nil }

    private func isUsual(_ content: Paragraph) -> Bool {
        content.kind == .body && content.level == 0 && content.quote == 0 && content.box == nil && content.marker == nil
            && content.alignment == .natural
    }

    /// Puts paragraphs outside of the outermost block. In its middle it ends before them and goes on after them.
    private func around(
        _ own: Int,
        _ place: Int,
        _ pieces: ArraySlice<Piece>,
        _ units: [Unit],
        isFirst: (Int) -> Bool,
        isLast: (Int) -> Bool
    ) -> Patch {
        let raw = page.nodes[own].paragraphs.lowerBound
        let isInBox = isInBox(pieces, raw - first)
        let top = page.outermost(own, isInBox: isInBox)
        var html = renderedBeside(isInBox ? pieces.map(\.outOfBox)[...] : pieces, page.style(of: page.nodes[top].parent))
        if isFirst(top) { return Patch(range: page.nodes[top].open.lowerBound..<page.nodes[top].open.lowerBound, text: Array(html.utf8)) }
        if isLast(top) { return Patch(range: page.nodes[top].close.upperBound..<page.nodes[top].close.upperBound, text: Array(html.utf8)) }
        let chain = page.chain(page.nodes[own].parent, upTo: page.nodes[top].parent)
        html = page.closes(chain) + html
        for node in chain.reversed() {
            var tag = HTMLPage.tag(page.text(page.nodes[node].open), "id", nil)
            if page.nodes[node].name == "ol", let last = pieces.last?.index,
                let number = nextNumber(units, after: last, page.nodes[node].level)
            {
                tag = HTMLPage.tag(tag, "start", String(number))
            }
            html += tag
        }
        return Patch(range: place..<place, text: Array(html.utf8))
    }

    private func nextNumber(_ units: [Unit], after index: Int, _ level: Int) -> Int? {
        for piece in units.lazy.flatMap(\.pieces) where piece.index > index {
            guard piece.content.level >= level else { return nil }
            if piece.content.level == level, let marker = piece.content.marker { return ListNumber.readings(marker).first?.value }
        }
        return nil
    }

    /// - Parameter outside: what the text gets from the tags around the place
    private func renderedBeside(_ pieces: ArraySlice<Piece>, _ outside: FormattedText.Style) -> String {
        // Cells side by side are a new table. Paragraphs of only one cell stand in the table of the page.
        let cells = Dictionary(grouping: pieces.compactMap(\.content.cell), by: \.table).filter { Set($0.value).count > 1 }
        func isInNewTable(_ place: Int) -> Bool { pieces[place].content.cell.map { cells[$0.table] != nil } ?? false }
        var result = ""
        var place = pieces.startIndex
        while place < pieces.endIndex {
            guard !isUsual(pieces[place].content) || isInNewTable(place) else {
                result += renderedBeside(pieces[place], outside)
                place += 1
                continue
            }
            // The items of one list stay together.
            var end = place
            while end < pieces.endIndex, !isUsual(pieces[end].content) || isInNewTable(end) { end += 1 }
            var renderer = renderer
            renderer.base = outside
            result += renderer.html(
                of: (place..<end).map {
                    .init(content: isInNewTable($0) ? pieces[$0].content : pieces[$0].content.outOfTable, letters: pieces[$0].letters)
                }
            )
            place = end
        }
        return result
    }

    private func renderedBeside(_ piece: Piece, _ outside: FormattedText.Style) -> String {
        let content = piece.content
        let letters = piece.letters
        let hard = HTMLRenderer.hardSpaces(letters)
        let run = letters.enumerated().map { ($0.element, hard.contains($0.offset)) }
        // A usual paragraph of this document also has its font.
        guard let like = usual(piece) else { return "<p>" + (letters.isEmpty ? "<br>" : copied(run, in: outside, content)) + "</p>" }
        let origin = page.origins[like][0]
        let own = page.own(like)!
        let chain = page.chain(origin.node, upTo: page.nodes[own].parent)
        let inline = chain.prefix { !page.nodes[$0].isBlock }
        let blocks = chain.dropFirst(inline.count)
        let isNew = letters.allSatisfy { $0.from == nil && $0.style == self.letters[like - first][0].style }
        let tags = isNew ? Array(inline) : []
        return page.opens(Array(blocks)).withoutIDs + page.opens(tags).withoutIDs
            + (letters.isEmpty
                ? "<br>"
                : isNew
                    ? run.map { $1 ? "&nbsp;" : HTMLRenderer.escaped($0.sign, keepsSpaces: false) }.joined()
                    : copied(run, in: page.style(of: blocks.first ?? -1), content))
            + page.closes(tags) + page.closes(Array(blocks))
    }

    /// The nearest paragraph that is only a text
    private func usual(_ piece: Piece) -> Int? {
        let near = piece.letters.first?.from?.paragraph ?? shown.count / 2
        return shown.indices.filter { index in
            let paragraph = shown[index]
            guard paragraph.kind == .body, paragraph.level == 0, paragraph.quote == 0, paragraph.box == nil, paragraph.marker == nil,
                paragraph.alignment == .natural, paragraph.cell == piece.content.cell,
                let letter = letters[index].first, letter.style == FormattedText.Style(), letter.picture == nil,
                page.origins[first + index][0].isText, !page.origins[first + index][0].keepsSpaces
            else { return false }
            return page.own(first + index).map { ["p", "div"].contains(page.nodes[$0].name) } ?? false
        }.min { abs($0 - near) < abs($1 - near) }.map { $0 + first }
    }

    /// Letters with their own tags, to stand anywhere. `base` is the style of the block there, `content` their paragraph if it is another one now.
    /// `keepsSpaces`: the text around keeps the spaces, so they were not made hard.
    private func copied(
        _ letters: [(EditedLetter, isHard: Bool)],
        in base: FormattedText.Style,
        keepsSpaces: Bool = false,
        _ content: Paragraph? = nil
    ) -> String {
        var result = ""
        var place = 0
        var seen: Set<Range<Int>> = []
        while place < letters.count {
            let (letter, _) = letters[place]
            // The space between the cells of an inner table comes from the tag of the cell. Here it is only a space.
            let source = letter.from ?? letter.was
            let origin = source.map { page.origins[first + $0.paragraph][$0.letter] }.flatMap {
                $0.isText || ["<im", "<in", "<IM", "<IN"].contains(page.text($0.places[0]).prefix(3)) ? $0 : nil
            }
            if let origin, !origin.isText {
                // One tag may give several letters.
                if seen.insert(origin.places[0]).inserted {
                    let around = page.inline(origin.node)
                    result += page.opens(around) + (pictureTags[origin.places[0]] ?? page.text(origin.places[0])) + page.closes(around)
                }
                place += 1
                continue
            }
            if letter.picture != nil {
                result += renderer.picture(letter)
                place += 1
                continue
            }
            var end = place + 1
            while end < letters.count, letters[end].0.style == letter.style, letters[end].0.picture == nil,
                (letters[end].0.from == nil) == (letter.from == nil),
                (letters[end].0.from ?? letters[end].0.was).map({ page.origins[first + $0.paragraph][$0.letter] })?.node == origin?.node
            { end += 1 }
            // The tags of the letter itself do not have what its old block gave.
            let around = origin.map { page.inline($0.node) } ?? []
            let old = around.last.map { page.nodes[$0].parent } ?? origin?.node ?? -1
            let oldStyle = page.style(of: old)
            // The look of a status has nothing in common with the letters before it.
            let isOtherStatus = letter.style.status != source.flatMap { self.letters[$0.paragraph][$0.letter].style.status }
            let keeps = !isOtherStatus && origin?.keepsSpaces == true && (old < 0 || !page.nodes[old].keepsSpaces)
            let text = letters[place..<end].map {
                $1 && !keeps ? "&nbsp;" : HTMLRenderer.escaped($0.sign, keepsSpaces: keeps || keepsSpaces)
            }.joined()
            var tags: (open: String, close: String)
            var rest = base
            (rest.color, rest.isBold, rest.isItalic) = (oldStyle.color, oldStyle.isBold, oldStyle.isItalic)
            if isOtherStatus {
                var renderer = renderer
                renderer.base = base
                tags = renderer.tags(letter)
            } else if let origin, letter.from == nil || losesSize(source, content) {
                tags = restyled(letter, origin.node, base, losesSize(source, content))
            } else if origin != nil, rest == oldStyle {
                tags = (page.opens(around).withoutIDs, page.closes(around))
                let css =
                    HTMLRenderer.change(from: base, to: oldStyle) + (oldStyle.isBold && !base.isBold ? ["font-weight:bold"] : [])
                    + (oldStyle.isItalic && !base.isItalic ? ["font-style:italic"] : [])
                if !css.isEmpty { tags = ("<span style=\"\(css.joined(separator: ";"))\">" + tags.open, tags.close + "</span>") }
            } else {
                var renderer = renderer
                renderer.base = base
                tags = renderer.tags(letter)
            }
            if keepsSpaces, !keeps, text.contains(" ") {
                tags = ("<span style=\"white-space:pre-wrap\">" + tags.open, tags.close + "</span>")
            }
            result += tags.open + text + tags.close
            place = end
        }
        return result
    }

    /// The letters of a heading do not stay large in a usual text.
    private func losesSize(_ place: EditedLetter.Place?, _ content: Paragraph?) -> Bool {
        guard let place, let content, case .heading = shown[place.paragraph].kind else { return false }
        if case .heading = content.kind { return false }
        return true
    }

    /// What makes a style in HTML
    private static func sources(of mark: TextMark) -> (tags: Set<String>, properties: [String]) {
        switch mark {
        case .bold: (["b", "strong"], ["font-weight"])
        case .italic: (["i", "em", "cite", "var", "dfn"], ["font-style"])
        case .underlined: (["u", "ins"], ["text-decoration", "text-decoration-line"])
        case .struck: (["s", "strike", "del"], ["text-decoration", "text-decoration-line"])
        case .code: (["code", "kbd", "samp", "tt"], ["font-family"])
        case .above: (["sup"], ["vertical-align"])
        case .below: (["sub"], ["vertical-align"])
        }
    }

    /// The tags of the original with another style. Only what makes the old style is taken away, so the font and the size stay.
    private func restyled(_ letter: EditedLetter, _ node: Int, _ base: FormattedText.Style, _ losesSize: Bool) -> (
        open: String, close: String
    ) {
        let around = page.inline(node)
        let wanted = letter.style
        /// What the tags that are written so far give, and what they gave there
        var open = ""
        var close = ""
        var now = base
        var before = page.style(of: around.last.map { page.nodes[$0].parent } ?? -1)
        for node in around.reversed() {
            let name = page.nodes[node].name
            let own = page.nodes[node].style
            let outside = now
            var tag = page.text(page.nodes[node].open)
            var css: [(names: [String], value: String?)] = []
            var isGone = false
            var isInClass = false
            /// - Parameter isNew: this tag gives it, not the ones around
            func drop(_ properties: [String], _ isNew: Bool) {
                css.append((properties, nil))
                if isNew, !tag.lowercased().contains(properties[0]) { isInClass = true }
            }
            for mark in TextMark.allCases {
                let (tags, properties) = Self.sources(of: mark)
                if own[mark] != before[mark], !(own[mark] && !wanted[mark]) { now[mark] = own[mark] }
                guard own[mark], !wanted[mark] else { continue }
                if tags.contains(name) { (isGone, css) = (true, css + [(properties, nil)]) } else { drop(properties, !before[mark]) }
            }
            // One property may have both lines.
            if own.isUnderlined && wanted.isUnderlined && own.isStruck && !wanted.isStruck { now.isUnderlined = outside.isUnderlined }
            if own.isUnderlined && !wanted.isUnderlined && own.isStruck && wanted.isStruck { now.isStruck = outside.isStruck }
            if own.color == wanted.color {
                if own.color != before.color { now.color = own.color }
            } else if name == "font" {
                tag = HTMLPage.tag(tag, "color", nil)
            } else {
                drop(["color"], own.color != before.color)
            }
            if own.highlight == wanted.highlight {
                if own.highlight != before.highlight { now.highlight = own.highlight }
            } else if name == "mark" {
                isGone = true
            } else {
                drop(["background-color", "background"], own.highlight != before.highlight)
            }
            if own.link == wanted.link {
                if own.link != before.link { now.link = own.link }
            } else if name == "a" {
                (isGone, tag) = (true, HTMLPage.tag(tag, "href", nil))
            }
            if losesSize {
                css.append((["font-size", "font", "line-height"], nil))
                if name == "font" { tag = HTMLPage.tag(tag, "size", nil) }
            }
            if !css.isEmpty { tag = HTMLPage.tag(tag, css: css) }
            if isInClass {
                // The style comes from the rules of the page. What else they give has to be written here.
                tag = HTMLPage.tag(tag, "class", nil)
                let text = tag.lowercased()
                for mark in TextMark.allCases
                where !Self.sources(of: mark).tags.contains(name) && !text.contains(Self.sources(of: mark).properties[0]) {
                    now[mark] = outside[mark]
                }
                if !text.contains("color") { now.color = outside.color }
                if !text.contains("background") { now.highlight = outside.highlight }
            }
            before = own
            if isGone, let end = tag.dropFirst().firstIndex(where: { !$0.isLetter && !$0.isNumber }) { tag = "<span" + tag[end...] }
            open += tag.withoutIDs
            close = "</\(isGone ? "span" : name)>" + close
        }
        // What has to be added
        var inner = renderer
        inner.base = now
        var plain = letter
        for mark in TextMark.allCases where now[mark] { plain.style[mark] = false }
        if now.highlight == wanted.highlight { plain.style.highlight = nil }
        if now.link == wanted.link { plain.style.link = nil }
        inner.base.isBold = now.isBold && !wanted.isBold
        inner.base.isItalic = now.isItalic && !wanted.isItalic
        let tags = inner.tags(plain)
        return (open + tags.open, tags.close + close)
    }

    // MARK: Written anew

    /// - Parameter level: 1 is the paragraph or the cell, the next ones are the blocks around it.
    private func anew(_ units: [Unit], _ index: Int, _ level: Int) -> (units: Range<Int>, range: Range<Int>, html: String)? {
        let raw = first + index
        let only = index..<(index + 1)
        var candidates: [(Range<Int>, Range<Int>, () -> String)] = []
        if let own = page.own(raw), page.nodes[own].paragraphs == raw..<(raw + 1), !units[index].pieces.isEmpty,
            units[index].pieces.allSatisfy({ $0.content.hasSameLook(as: shown[index]) })
        {
            let node = page.nodes[own]
            var renderer = renderer
            renderer.base = node.style
            candidates.append(
                (
                    only, node.open.lowerBound..<max(node.close.upperBound, node.open.upperBound),
                    { [renderer] in
                        units[index].pieces.map { piece in
                            var html = beginning(raw, node.open, piece.content)
                            if !page.paragraphs[raw].origin.mark.isEmpty {
                                html += "<span style=\"mso-list:Ignore\">\(HTMLRewriter.escaped(piece.content.marker ?? ""))&nbsp;</span>"
                            }
                            if piece.content.markerKind == .task {
                                html += "<input type=\"checkbox\"\(piece.content.marker == "☑" ? " checked" : "")>"
                            }
                            return html + (piece.letters.isEmpty ? "<br>" : renderer.text(piece.letters, keepsSpaces: node.isCode))
                                + "</\(node.name)>"
                        }.joined()
                    }
                )
            )
        }
        // A text without a block of its own: from its first letter to the last one
        let place = page.paragraphs[raw].origin
        let none = LetterOrigin(places: [place.start..<place.start], node: place.inner, isText: true)
        if place.line == nil, page.own(raw) == nil, !units[index].pieces.isEmpty,
            units[index].pieces.allSatisfy({ $0.content.hasSameLook(as: shown[index]) })
        {
            let start = page.origins[raw].first ?? none
            let end = page.origins[raw].last ?? none
            let around = Set(page.chain(end.node, upTo: -1))
            let block = page.chain(start.node, upTo: -1).first(where: around.contains) ?? -1
            let isCode = page.paragraphs[raw].kind == .code
            let line = isCode && isPreformatted(raw) ? "\n" : "<br>"
            var renderer = renderer
            renderer.base = page.style(of: block)
            candidates.append(
                (
                    only, start.places[0].lowerBound..<max(end.places[0].upperBound, start.places[0].upperBound),
                    { [renderer] in
                        page.closes(page.chain(start.node, upTo: block))
                            + units[index].pieces.map { renderer.text($0.letters, keepsSpaces: isCode) }.joined(separator: line)
                            + (units[index].pieces.last?.letters.isEmpty == true && place.end == nil ? line : "")
                            + page.opens(page.chain(end.node, upTo: block))
                    }
                )
            )
        }
        // Lines without a block that became something else: together with the changed ones around them
        if place.line == nil, page.own(raw) == nil, !units[index].pieces.isEmpty, let known = lines(units, index) {
            let start =
                page.origins[first + known.lowerBound].first?.places[0].lowerBound ?? page.paragraphs[first + known.lowerBound].origin.start
            let last = first + known.upperBound - 1
            let startNode = page.origins[first + known.lowerBound].first?.node ?? page.paragraphs[first + known.lowerBound].origin.inner
            let endNode = page.origins[last].last?.node ?? page.paragraphs[last].origin.inner
            let end =
                page.paragraphs[last].origin.end?.upperBound ?? page.origins[last].last?.places.last?.upperBound
                ?? page.paragraphs[last].origin.start
            // The tags that are open there
            let after = page.chain(endNode, upTo: place.block).filter {
                page.nodes[$0].open.upperBound <= end && end <= page.nodes[$0].close.lowerBound
            }
            candidates.append(
                (
                    known, start..<max(end, start),
                    {
                        page.closes(page.chain(startNode, upTo: place.block))
                            + renderedBeside(units[known].flatMap(\.pieces)[...], page.style(of: place.block)) + page.opens(after)
                    }
                )
            )
        }
        for block in page.blocks(around: raw) {
            let node = page.nodes[block]
            let inside = node.paragraphs
            let isCell = node.name == "td" || node.name == "th"
            // The empty paragraphs at the ends of the page are not a part of the text.
            let inText = inside.clamped(to: first..<(first + units.count))
            let known = (inText.lowerBound - first)..<(inText.upperBound - first)
            // Inside of a panel only what stays in it can be written without the panel itself.
            let box = node.parent < 0 ? nil : page.nodes[node.parent].box
            let isInBox = box != nil && !isCell
            if isInBox, box == .title || !known.allSatisfy({ units[$0].pieces.allSatisfy { $0.content.box == box } }) { continue }
            let blocks = {
                known.flatMap { units[$0].pieces }.map { isInBox ? $0.outOfBox : $0 }.map {
                    HTMLRenderer.Block(content: isCell ? $0.content.outOfTable : $0.content, letters: $0.letters)
                }
            }
            if isCell {
                candidates.append(
                    (known, node.open.upperBound..<max(node.close.lowerBound, node.open.upperBound), { renderer.cell(blocks()[...]) })
                )
            } else {
                candidates.append(
                    (known, node.open.lowerBound..<max(node.close.upperBound, node.open.upperBound), { renderer.html(of: blocks()) })
                )
            }
        }
        guard level <= candidates.count else { return nil }
        let (units, range, html) = candidates[level - 1]
        return (units, range, html())
    }

    /// Changed lines of the same block that stand side by side
    private func lines(_ units: [Unit], _ index: Int) -> Range<Int>? {
        let block = page.paragraphs[first + index].origin.block
        func isPart(_ index: Int) -> Bool {
            let origin = page.paragraphs[first + index].origin
            return origin.block == block && origin.line == nil && page.own(first + index) == nil && !units[index].pieces.isEmpty
                && !isUntouched(units[index], index) && units[index].pieces.allSatisfy { isBeside($0, index) }
        }
        // In a quote or a list they would get what the block gives.
        guard isPart(index), block < 0 || page.nodes[block].level == 0 && page.nodes[block].quote == 0 && !page.nodes[block].isCode else {
            return nil
        }
        var start = index
        var end = index + 1
        while start > 0, isPart(start - 1) { start -= 1 }
        while end < units.count, isPart(end) { end += 1 }
        return start..<end
    }

    private var renderer: HTMLRenderer {
        HTMLRenderer(
            pictureTag: { letter in
                guard let place = letter.from, let origin = page.origins[first + place.paragraph][place.letter].places.first else {
                    return Self.tag(letter, embedded)
                }
                return pictureTags[origin] ?? page.text(origin)
            },
            linkTag: { letter in
                guard let place = letter.from,
                    let link = page.inline(page.origins[first + place.paragraph][place.letter].node).first(where: {
                        page.nodes[$0].name == "a"
                    })
                else { return nil }
                return page.text(page.nodes[link].open)
            },
            headings: headings,
            original: { letters, base in
                let hard = HTMLRenderer.hardSpaces(letters)
                return copied(letters.enumerated().map { ($0.element, hard.contains($0.offset)) }, in: base, .body())
            }
        )
    }

    /// A picture with its data in the page itself
    private static func tag(_ letter: EditedLetter, _ embedded: [String: EmbeddedPicture]) -> String? {
        guard let picture = letter.picture, let key = picture.key, picture.link == nil, let data = embedded[key]?.data else { return nil }
        var tag = "<img src=\"\(PictureDecoder.address(data))\""
        if let name = picture.name { tag += " alt=\"\(HTMLRewriter.escaped(name, inQuotes: true))\"" }
        if let width = picture.width { tag += " width=\"\(Int(width.rounded()))\"" }
        return tag + ">"
    }
}

extension String {
    /// Two tags of a page never have the same name.
    fileprivate var withoutIDs: String { contains("id") ? HTMLPage.tags(in: self) { tag, _ in HTMLPage.tag(tag, "id", nil) } : self }
}

extension FormattedText.Paragraph {
    fileprivate var outOfTable: FormattedText.Paragraph {
        var result = self
        result.cell = nil
        return result
    }
}

extension EditedUnit.Piece {
    fileprivate var outOfBox: Self {
        var content = content
        content.box = nil
        return Self(index: index, content: content, letters: letters)
    }
}
