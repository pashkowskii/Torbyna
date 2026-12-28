import Foundation

/// A letter of the edited text and the letter of the original that it still is
struct EditedLetter: Hashable, Sendable {
    struct Place: Hashable, Sendable { let paragraph: Int, letter: Int }

    var sign: Unicode.Scalar
    var style: FormattedText.Style
    var picture: FormattedText.Picture?
    var from: Place?
    /// The letter of the original that it was before its style was changed
    var was: Place?

    static func == (first: Self, second: Self) -> Bool {
        first.sign == second.sign && first.style == second.style && first.picture == second.picture
    }
    func hash(into hasher: inout Hasher) {
        hasher.combine(sign)
        hasher.combine(style)
    }

    static func all(_ paragraph: FormattedText.Paragraph) -> [EditedLetter] {
        paragraph.runs.flatMap { run in run.text.unicodeScalars.map { EditedLetter(sign: $0, style: run.style, picture: run.picture) } }
    }
}

/// The HTML of a copy whose letters, paragraphs and tags know their places in it
struct HTMLPage: Sendable {
    /// A change of the bytes. Changes never overlap.
    struct Patch: Sendable { let range: Range<Int>, text: [UInt8] }

    let bytes: [UInt8]
    let paragraphs: [FormattedText.Paragraph], nodes: [HTMLNode]
    /// For every paragraph
    let origins: [[LetterOrigin]]

    init(_ html: String) throws {
        bytes = Array(html.utf8)
        (paragraphs, nodes) = try HTMLReader.traced(html)
        origins = paragraphs.map { $0.runs.flatMap(\.origins.all) }
    }

    /// `nil` if two changes want the same place.
    func applying(_ patches: [Patch]) -> String? {
        var result: [UInt8] = []
        var place = 0
        result.reserveCapacity(bytes.count + 1_000)
        let sorted = patches.enumerated().sorted {
            ($0.element.range.lowerBound, $0.element.range.upperBound, $0.offset) < (
                $1.element.range.lowerBound, $1.element.range.upperBound, $1.offset
            )
        }
        for (_, patch) in sorted {
            guard patch.range.lowerBound >= place else { return nil }
            result += bytes[place..<patch.range.lowerBound]
            result += patch.text
            place = patch.range.upperBound
        }
        result += bytes[place...]
        return String(decoding: result, as: UTF8.self)
    }

    // MARK: Tags

    func text(_ range: Range<Int>) -> String { String(decoding: bytes[range], as: UTF8.self) }

    /// From the tag up to the given one, without it
    func chain(_ node: Int, upTo top: Int) -> [Int] {
        var result: [Int] = []
        var node = node
        while node >= 0, node != top {
            result.append(node)
            node = nodes[node].parent
        }
        return result
    }

    /// The tags around a letter inside its block
    func inline(_ node: Int) -> [Int] { Array(chain(node, upTo: -1).prefix { !nodes[$0].isBlock && !Self.fixed.contains(nodes[$0].name) }) }
    func closes(_ chain: some Sequence<Int>) -> String { chain.map { "</\(nodes[$0].name)>" }.joined() }
    func opens(_ chain: some BidirectionalCollection<Int>) -> String { chain.reversed().map { text(nodes[$0].open) }.joined() }

    /// These belong to the page or to a table and are never repeated.
    private static let fixed: Set<String> = ["td", "th", "body", "html", "table", "tr", "thead", "tbody", "tfoot", "caption"]

    /// The block that has only this paragraph, or the item that begins with it
    func own(_ index: Int) -> Int? {
        let block = paragraphs[index].origin.block
        let only = index..<(index + 1)
        guard block >= 0, !Self.fixed.contains(nodes[block].name) else { return nil }
        if nodes[block].name == "li" { return nodes[block].paragraphs.lowerBound == index ? block : nil }
        guard nodes[block].paragraphs == only, !isBox(block) else { return nil }
        // An item may have its text in a paragraph or in several blocks.
        var top = block
        var place = nodes[block].parent
        while place >= 0, nodes[place].isBlock || nodes[place].name == "span" {
            if nodes[place].name == "li", nodes[place].paragraphs.lowerBound == index { return place }
            if nodes[place].name == "div", nodes[place].paragraphs == only, !isBox(place) {
                top = place
            } else if nodes[place].isBlock {
                break
            }
            place = nodes[place].parent
        }
        return top
    }

    /// The outermost list, quote or code block around this tag, or the tag itself. A new body paragraph may stand next to it.
    /// - Parameter isInBox: the paragraph stays in the panel around it.
    func outermost(_ node: Int, isInBox: Bool = false) -> Int {
        var top = node
        while !isPlain(nodes[top].parent, isInBox: isInBox) { top = nodes[top].parent }
        return top
    }

    /// The tag that makes a panel or a folding block
    func isBox(_ node: Int) -> Bool {
        nodes[node].box != nil && nodes[node].box != (nodes[node].parent < 0 ? nil : nodes[nodes[node].parent].box)
    }

    private func isPlain(_ node: Int, isInBox: Bool = false) -> Bool {
        node < 0 || (nodes[node].box == nil || isInBox) && (nodes[node].level == 0 && nodes[node].quote == 0 && !nodes[node].isCode)
            || ["td", "th"].contains(nodes[node].name)
    }

    /// The tags whose content can be written anew, from the nearest one
    func blocks(around index: Int) -> [Int] {
        chain(paragraphs[index].origin.block, upTo: -1).filter { node in
            guard nodes[node].isBlock, !nodes[node].paragraphs.isEmpty else { return false }
            let name = nodes[node].name
            return name == "td" || name == "th"
                || (!Self.fixed.contains(name) || name == "table") && isPlain(nodes[node].parent, isInBox: true)
        }
    }

    /// Letters that come from one tag or one sign of the page
    func group(_ paragraph: Int, _ letter: Int) -> Range<Int> {
        let all = origins[paragraph]
        let place = all[letter].places[0]
        var start = letter
        var end = letter + 1
        while start > 0, all[start - 1].places[0] == place { start -= 1 }
        while end < all.count, all[end].places[0] == place { end += 1 }
        return start..<end
    }

    /// What letters get from the block they stand in
    func style(of block: Int) -> FormattedText.Style { block < 0 ? .init() : nodes[block].style }

    // MARK: Deleting

    /// - Parameter gone: all deleted paragraphs. A list or a table goes when all of it is deleted.
    func delete(_ index: Int, _ gone: Set<Int>) -> [Patch] {
        let origin = paragraphs[index].origin
        var top: Int?
        var place = origin.block
        while place >= 0 {
            if nodes[place].isBlock {
                guard !nodes[place].paragraphs.isEmpty, nodes[place].paragraphs.allSatisfy(gone.contains),
                    !["body", "html"].contains(nodes[place].name)
                else { break }
                if !Self.fixed.contains(nodes[place].name) || nodes[place].name == "table" { top = place }
            }
            place = nodes[place].parent
        }
        if let top {
            return [Patch(range: nodes[top].open.lowerBound..<max(nodes[top].close.upperBound, nodes[top].open.upperBound), text: [])]
        }
        if let line = origin.line { return [Patch(range: line, text: [])] }
        var seen: Set<Range<Int>> = []
        var patches: [Patch] = []
        for place in origins[index].flatMap(\.places) where seen.insert(place).inserted { patches.append(Patch(range: place, text: [])) }
        if let end = origin.end {
            patches.append(Patch(range: end, text: []))
        } else if index > 0, !gone.contains(index - 1), !origins[index - 1].isEmpty, let end = paragraphs[index - 1].origin.end,
            paragraphs[index - 1].origin.block == origin.block
        {
            patches.append(Patch(range: end, text: []))
        }
        return patches
    }

    // MARK: Changing a tag

    /// Sets or removes an attribute. Everything else in the tag stays.
    static func tag(_ tag: String, _ name: String, _ value: String?) -> String {
        var tag = tag
        for old in attributes(tag).reversed() where old.name == name {
            // One space goes too, unless it keeps the words around apart.
            let before = tag.index(before: old.range.lowerBound)
            let isApart = tag[old.range.upperBound...].first.map { $0.isWhitespace || $0 == "/" || $0 == ">" } ?? true
            tag.removeSubrange((isApart && tag[before].isWhitespace ? before : old.range.lowerBound)..<old.range.upperBound)
        }
        guard let value, let end = tag.lastIndex(of: ">") else { return tag }
        let place = end > tag.startIndex && tag[tag.index(before: end)] == "/" ? tag.index(before: end) : end
        tag.insert(contentsOf: " \(name)=\"\(HTMLRewriter.escaped(value, inQuotes: true))\"", at: place)
        return tag
    }

    /// Changes the styles that are written into the tag. The others stay as they are written.
    /// - Parameter value: `nil` takes the property away.
    static func tag(_ tag: String, css changes: [(names: [String], value: String?)]) -> String {
        let new = changes.compactMap { change in change.value.map { "\(change.names[0]):\($0)" } }.joined(separator: ";")
        guard let place = attributes(tag).first(where: { $0.name == "style" })?.quoted else {
            return new.isEmpty ? tag : self.tag(tag, "style", new)
        }
        let old = tag[place]
        let names = Set(changes.flatMap(\.names))
        // An address in it may have the same signs.
        guard !old.lowercased().contains("url("), !old.contains("&") || !new.contains("&") else { return tag }
        // `&quot;` has the same sign that separates the properties.
        let parts = old.replacing("&quot;", with: "\u{1}").replacing("&#39;", with: "\u{2}").split(separator: ";").filter { part in
            !names.contains(part.prefix { $0 != ":" }.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        }
        let kept = parts.joined(separator: ";").replacing("\u{1}", with: "&quot;").replacing("\u{2}", with: "&#39;")
        let all = [kept.trimmingCharacters(in: .whitespacesAndNewlines), new].filter { !$0.isEmpty }.joined(separator: ";")
        var tag = tag
        tag.replaceSubrange(place, with: all)
        return tag
    }

    /// The attributes of a tag, read in the same way as in `HTMLTokens`. Their values may look like other attributes.
    private static func attributes(_ tag: String) -> [(name: String, range: Range<String.Index>, quoted: Range<String.Index>?)] {
        let signs = tag.unicodeScalars
        func isSpace(_ sign: Unicode.Scalar) -> Bool { sign == " " || (9...13).contains(sign.value) }
        func end(from start: String.Index, _ isEnd: (Unicode.Scalar) -> Bool) -> String.Index {
            signs[start...].firstIndex(where: isEnd) ?? signs.endIndex
        }
        var result: [(name: String, range: Range<String.Index>, quoted: Range<String.Index>?)] = []
        var place = end(from: signs.startIndex) { isSpace($0) || $0 == "/" || $0 == ">" }
        while place < signs.endIndex, signs[place] != ">" {
            if isSpace(signs[place]) || signs[place] == "/" {
                place = signs.index(after: place)
                continue
            }
            let start = place
            place = end(from: signs.index(after: start)) { isSpace($0) || "=>/".unicodeScalars.contains($0) }
            let name = tag[start..<place].lowercased()
            let equals = end(from: place) { !isSpace($0) }
            var quoted: Range<String.Index>?
            if equals < signs.endIndex, signs[equals] == "=" {
                place = end(from: signs.index(after: equals)) { !isSpace($0) }
                if place < signs.endIndex, signs[place] == "\"" || signs[place] == "'" {
                    let quote = signs[place]
                    let first = signs.index(after: place)
                    let last = end(from: first) { $0 == quote }
                    quoted = first..<last
                    place = last < signs.endIndex ? signs.index(after: last) : last
                } else {
                    place = end(from: place) { isSpace($0) || $0 == ">" }
                }
            }
            result.append((name, start..<place, quoted))
        }
        return result
    }

    /// Every tag of a piece of the page with a change. The text between them stays.
    static func tags(in html: String, _ change: (String, _ name: String) -> String) -> String {
        var result = ""
        var place = html.startIndex
        for match in html.matches(of: /<([A-Za-z][A-Za-z0-9:-]*)(?:"[^"]*"|'[^']*'|[^"'>])*>/) {
            result += html[place..<match.range.lowerBound] + change(String(match.0), match.1.lowercased())
            place = match.range.upperBound
        }
        return result + html[place...]
    }
}
