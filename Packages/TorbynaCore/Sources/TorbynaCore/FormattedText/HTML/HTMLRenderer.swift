import Foundation

/// Writes paragraphs as simple HTML. It knows only what the preview shows, so it is used only where the original cannot be changed in its place.
struct HTMLRenderer {
    struct Block {
        let content: FormattedText.Paragraph
        let letters: [EditedLetter]
    }

    /// The tag of a letter in the original: of its picture or of its link
    var pictureTag: (EditedLetter) -> String? = { _ in nil }
    var linkTag: (EditedLetter) -> String? = { _ in nil }
    /// What the headings of the page give their letters, by the name of the tag
    var headings: [String: FormattedText.Style] = [:]
    /// What the letters get from the block around them
    var base = FormattedText.Style()
    /// Letters of a usual paragraph or an item with the fonts of the original
    var original: ([EditedLetter], FormattedText.Style) -> String? = { _, _ in nil }

    func html(of blocks: [Block]) -> String {
        var result = ""
        var place = 0
        while place < blocks.count {
            let cell = blocks[place].content.cell
            var end = place + 1
            while end < blocks.count, blocks[end].content.cell?.table == cell?.table { end += 1 }
            result += cell == nil ? flow(blocks[place..<end]) : table(blocks[place..<end])
            place = end
        }
        return result
    }

    // MARK: Tables

    private func table(_ blocks: ArraySlice<Block>) -> String {
        var result = "<table border=\"1\" style=\"border-collapse:collapse\"><tbody>"
        var row = -1
        var place = blocks.startIndex
        while place < blocks.endIndex {
            guard let cell = blocks[place].content.cell else { break }
            var end = place + 1
            while end < blocks.endIndex, blocks[end].content.cell == cell { end += 1 }
            if cell.row != row {
                result += (row < 0 ? "" : "</tr>") + "<tr>"
                // A row that has only the lower parts of tall cells
                for _ in 0..<max(cell.row - row - 1, 0) { result += "</tr><tr>" }
                row = cell.row
            }
            let name = cell.isHeader ? "th" : "td"
            result +=
                "<\(name)" + (cell.rows > 1 ? " rowspan=\"\(cell.rows)\"" : "") + (cell.columns > 1 ? " colspan=\"\(cell.columns)\"" : "")
            if let fill = cell.fill { result += " style=\"background-color:\(Self.color(fill))\"" }
            result += ">" + self.cell(blocks[place..<end]) + "</\(name)>"
            place = end
        }
        return result + "</tr></tbody></table>"
    }

    /// What stands in a cell. The only simple line needs no paragraph.
    func cell(_ blocks: ArraySlice<Block>) -> String {
        if blocks.count == 1, let block = blocks.first, block.content.kind == .body, block.content.marker == nil, block.content.level == 0,
            block.content.quote == 0, block.content.box == nil, block.content.alignment == .natural
        {
            return line(blocks)
        }
        return flow(blocks)
    }

    // MARK: Panels

    private func flow(_ blocks: ArraySlice<Block>) -> String {
        var result = ""
        var place = blocks.startIndex
        while place < blocks.endIndex {
            let box = blocks[place].content.box
            var end = place + 1
            switch box {
            case .panel(let panel):
                while end < blocks.endIndex, blocks[end].content.box == box { end += 1 }
                result +=
                    "<div data-panel-type=\"\(panel.rawValue)\" style=\"background-color:\(Self.color(panel.color));border-radius:4px;padding:8px 12px;margin:8px 0\">"
                    + inside(blocks[place..<end]) + "</div>"
            case .title, .inside:
                while end < blocks.endIndex, blocks[end].content.box == .inside { end += 1 }
                // Open, so nothing is out of sight where it is pasted.
                result += "<details open>"
                if box == .title {
                    let title = blocks[place].content
                    let isSimple =
                        title.kind == .body && title.alignment == .natural && title.quote == 0 && title.level == 0 && title.marker == nil
                    result += "<summary>" + (isSimple ? line(blocks[place..<place + 1]) : inside(blocks[place..<place + 1])) + "</summary>"
                    place += 1
                }
                result += inside(blocks[place..<end]) + "</details>"
            case nil:
                while end < blocks.endIndex, blocks[end].content.box == nil { end += 1 }
                result += inside(blocks[place..<end])
            }
            place = end
        }
        return result
    }

    // MARK: Paragraphs

    private func inside(_ blocks: ArraySlice<Block>) -> String {
        var result = ""
        var quote = 0
        var place = blocks.startIndex
        while place < blocks.endIndex {
            let content = blocks[place].content
            if content.quote != quote {
                result +=
                    content.quote > quote
                    ? String(repeating: "<blockquote>", count: content.quote - quote)
                    : String(repeating: "</blockquote>", count: quote - content.quote)
                quote = content.quote
            }
            var end = place + 1
            if content.level > 0 {
                while end < blocks.endIndex, blocks[end].content.level > 0, blocks[end].content.quote == quote { end += 1 }
                result += list(blocks[place..<end])
            } else {
                while content.kind == .code, end < blocks.endIndex, Self.isSameCode(blocks[end - 1].content, blocks[end].content) {
                    end += 1
                }
                result += block(blocks[place..<end])
            }
            place = end
        }
        return result + String(repeating: "</blockquote>", count: quote)
    }

    private static func isSameCode(_ first: FormattedText.Paragraph, _ second: FormattedText.Paragraph) -> Bool {
        second.kind == .code && !first.hasGap && second.quote == first.quote && second.level == first.level && second.marker == nil
            && second.alignment == first.alignment
    }

    /// One paragraph, or all lines of one code block
    private func block(_ blocks: ArraySlice<Block>) -> String {
        guard let first = blocks.first?.content else { return "" }
        let align = first.alignment == .center ? "text-align:center" : first.alignment == .right ? "text-align:right" : ""
        func open(_ name: String, _ css: String = "") -> String {
            let style = [css, align].filter { !$0.isEmpty }.joined(separator: ";")
            return "<\(name)" + (style.isEmpty ? "" : " style=\"\(style)\"") + ">"
        }
        switch first.kind {
        case .line: return "<hr>"
        case .code:
            // Browsers skip a line break right after the tag.
            let lines = blocks.map { text($0.letters, keepsSpaces: true) }
            return open("pre") + (lines[0].isEmpty ? "<br>" + lines.dropFirst().joined(separator: "\n") : lines.joined(separator: "\n"))
                + (lines.count > 1 && lines[lines.count - 1].isEmpty ? "\n" : "") + "</pre>"
        case .heading(let level):
            var inside = self
            inside.base = headings["h\(level)"] ?? base
            return open("h\(level)") + inside.line(blocks) + "</h\(level)>"
        case .body: return open("p", first.hasGap ? "" : "margin:0") + line(blocks) + "</p>"
        }
    }

    private func line(_ blocks: ArraySlice<Block>) -> String {
        guard let block = blocks.first, !block.letters.isEmpty else { return "<br>" }
        return (block.content.kind == .body ? original(block.letters, base) : nil) ?? text(block.letters)
    }

    // MARK: Lists

    private func list(_ blocks: ArraySlice<Block>) -> String {
        /// The open lists. `next` is the number of the next item.
        var result = ""
        var open: [(name: String, next: Int, hasItem: Bool)] = []
        func closeItem() {
            guard let last = open.indices.last, open[last].hasItem else { return }
            result += "</li>"
            open[last].hasItem = false
        }
        func close() {
            closeItem()
            if let last = open.popLast() { result += "</\(last.name)>" }
        }
        var place = blocks.startIndex
        while place < blocks.endIndex {
            let content = blocks[place].content
            let isItem = content.marker != nil
            var end = place + 1
            while content.kind == .code, end < blocks.endIndex, Self.isSameCode(blocks[end - 1].content, blocks[end].content) { end += 1 }
            defer { place = end }
            while open.count > content.level { close() }
            if !isItem, open.count == content.level, open.last?.hasItem == true {
                result += block(blocks[place..<end])
                continue
            }
            let number = content.marker.flatMap(ListNumber.init)
            let value = number.flatMap { sign in content.marker.flatMap { sign.value(of: $0) } } ?? 1
            let name = number == nil ? "ul" : "ol"
            if open.count == content.level, let last = open.last, last.name != name { close() }
            while open.count < content.level {
                let isLast = open.count == content.level - 1
                if isLast, let number {
                    result +=
                        "<ol" + (number.kind == .decimal ? "" : " type=\"\(number.htmlType)\"") + (value == 1 ? "" : " start=\"\(value)\"")
                        + ">"
                } else {
                    result += "<ul>"
                }
                open.append((isLast ? name : "ul", value, false))
            }
            closeItem()
            let last = open.count - 1
            result += "<li"
            if number != nil, open[last].next != value { result += " value=\"\(value)\"" }
            switch content.markerKind {
            case .task:
                result +=
                    " aria-checked=\"\(content.marker == "☑")\" style=\"list-style-type:none\"><input type=\"checkbox\" disabled\(content.marker == "☑" ? " checked" : "")>"
            case .none: result += " style=\"list-style-type:none\">"
            case .other:
                result +=
                    " style=\"list-style-type:none\"><span style=\"mso-list:Ignore\">\(HTMLRewriter.escaped(content.marker ?? ""))&nbsp;</span>"
            case .dot, .number: result += ">"
            }
            (open[last].next, open[last].hasItem) = (value + 1, true)
            let isSimple = content.kind == .body && content.alignment == .natural
            result += isSimple ? line(blocks[place..<end]) : block(blocks[place..<end])
        }
        while !open.isEmpty { close() }
        return result
    }

    // MARK: Letters

    /// One paragraph without its tag
    func text(_ letters: [EditedLetter], keepsSpaces: Bool = false) -> String {
        var result = ""
        var place = 0
        let hard = keepsSpaces ? [] : Self.hardSpaces(letters)
        while place < letters.count {
            let first = letters[place]
            if first.picture != nil {
                result += picture(first)
                place += 1
                continue
            }
            var end = place + 1
            while end < letters.count, letters[end].picture == nil, letters[end].style == first.style { end += 1 }
            var text = ""
            for index in place..<end {
                text += hard.contains(index) ? "&nbsp;" : Self.escaped(letters[index].sign, keepsSpaces: keepsSpaces)
            }
            let (open, close) = tags(first)
            result += open + text + close
            place = end
        }
        return result
    }

    /// Spaces that a browser would not show: at the ends of a line and after another space.
    static func hardSpaces(_ letters: [EditedLetter]) -> Set<Int> {
        var result: Set<Int> = []
        var isAfterSpace = true
        for (index, letter) in letters.enumerated() {
            guard letter.sign == " " else {
                isAfterSpace = false
                continue
            }
            if isAfterSpace || index == letters.count - 1 {
                result.insert(index)
                isAfterSpace = false
            } else {
                isAfterSpace = true
            }
        }
        return result
    }

    static func escaped(_ sign: Unicode.Scalar, keepsSpaces: Bool) -> String {
        sign == "\t" && !keepsSpaces ? "<span style=\"white-space:pre\">\t</span>" : HTMLRewriter.escaped(String(sign))
    }

    /// The tags of a style, from the outer one to the inner one
    func tags(_ letter: EditedLetter) -> (open: String, close: String) {
        let style = letter.style
        var open = ""
        var names: [String] = []
        func add(_ name: String, _ rest: String = "") {
            open += "<\(name)\(rest)>"
            names.append(name)
        }
        if let link = style.link {
            if !link.isEmpty {
                add("a", " href=\"\(HTMLRewriter.escaped(link, inQuotes: true))\"")
            } else {
                // The address was not shown, but it stays.
                open += linkTag(letter) ?? "<a href=\"#\">"
                names.append("a")
            }
        }
        if let status = style.status {
            add("span", status.tag)
            return (open, names.reversed().map { "</\($0)>" }.joined())
        }
        var css: [String] = []
        css += Self.change(from: base, to: style)
        if let highlight = style.highlight { css.append("background-color:\(Self.color(highlight))") }
        if !css.isEmpty { add("span", " style=\"\(css.joined(separator: ";"))\"") }
        for (isOn, name) in [
            (style.isBold, "strong"), (style.isItalic, "em"), (style.isUnderlined, "u"), (style.isStruck, "s"), (style.baseline > 0, "sup"),
            (style.baseline < 0, "sub"), (style.isCode, "code")
        ] where isOn { add(name) }
        return (open, names.reversed().map { "</\($0)>" }.joined())
    }

    /// Only these can be taken back by a tag inside.
    static func change(from base: FormattedText.Style, to style: FormattedText.Style) -> [String] {
        var css: [String] = []
        if style.color != base.color { css.append("color:\(style.color.map(color) ?? "#000000")") }
        if base.isBold, !style.isBold { css.append("font-weight:normal") }
        if base.isItalic, !style.isItalic { css.append("font-style:normal") }
        return css
    }

    func picture(_ letter: EditedLetter) -> String {
        guard let picture = letter.picture else { return "" }
        var tag = pictureTag(letter) ?? ""
        if tag.isEmpty {
            tag = "<img src=\"\(HTMLRewriter.escaped(picture.link?.absoluteString ?? "", inQuotes: true))\""
            if let name = picture.name { tag += " alt=\"\(HTMLRewriter.escaped(name, inQuotes: true))\"" }
            for (side, value) in [("width", picture.width), ("height", picture.height)] {
                if let value { tag += " \(side)=\"\(Int(value.rounded()))\"" }
            }
            tag += ">"
        }
        guard letter.style.link != nil else { return tag }
        let (open, close) = tags(letter)
        return open + tag + close
    }

    static func color(_ color: FormattedText.RGB) -> String {
        func part(_ value: Double) -> String { String(format: "%02x", Int((min(max(value, 0), 1) * 255).rounded())) }
        return "#" + part(color.red) + part(color.green) + part(color.blue)
    }
}
