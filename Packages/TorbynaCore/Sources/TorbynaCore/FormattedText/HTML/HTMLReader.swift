import Foundation

/// Turns the HTML of a copy into paragraphs. It reads only the given text: no addresses are opened and no scripts run.
struct HTMLReader {
    typealias Paragraph = FormattedText.Paragraph
    typealias Run = FormattedText.Run

    static func paragraphs(_ html: String, _ pictures: PictureCollector = PictureCollector()) throws -> [Paragraph] {
        var reader = HTMLReader(pictures: pictures)
        try HTMLTokens.read(html) { try reader.take($0) }
        return reader.finished()
    }

    /// The same paragraphs, but every letter and every tag knows its place in the UTF-8 form of the page.
    static func traced(_ html: String) throws -> ([Paragraph], [HTMLNode]) {
        var reader = HTMLReader(pictures: PictureCollector())
        reader.isTracing = true
        try HTMLTokens.read(html, withPlaces: true) { token, place in
            reader.now = place
            try reader.take(token)
        }
        reader.now = html.utf8.count..<html.utf8.count
        return (reader.finished(), reader.nodes)
    }

    private var isTracing = false
    /// The place of the token that is read now
    private var now = 0..<0
    private var nodes: [HTMLNode] = []
    /// The letters of `wordMark`
    private var markPlaces: [Range<Int>] = []

    /// Most apps write UTF-8, some old ones name another encoding or start with the mark of UTF-16.
    static func text(of data: Data) -> String {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]), let text = String(data: data, encoding: .utf16) {
            return text
        }
        if let text = String(data: data, encoding: .utf8) { return text }
        let start = String(decoding: data.prefix(2_000), as: UTF8.self).lowercased()
        if let place = start.range(of: "charset=") {
            let name = start[place.upperBound...].drop { "\"' ".contains($0) }.prefix { $0.isLetter || $0.isNumber || "-_".contains($0) }
            let encoding = CFStringConvertIANACharSetNameToEncoding(String(name) as CFString)
            if encoding != kCFStringEncodingInvalidId,
                let text = String(data: data, encoding: .init(rawValue: CFStringConvertEncodingToNSStringEncoding(encoding)))
            {
                return text
            }
        }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: State

    /// What the text gets from the tags around it.
    private struct Context {
        var style = FormattedText.Style(), size: Double?
        var kind = Paragraph.Kind.body
        var keepsSpaces = false, isHidden = false, isListMark = false
        var quote = 0, level = 0
        var box: FormattedText.Box?
        var alignment = FormattedText.Alignment.natural
    }

    private struct Element {
        let name: String, attributes: [String: String], css: HTMLStyle
        var context: Context
        /// How many paragraphs there were before it
        let start: Int
        var hasGap = false
        var node = -1
        /// A cell of a table in another table. Its row is one line.
        let isInnerCell: Bool
        /// Pages also make blocks of other tags, for example the lines of code in Jira.
        let isBlock: Bool

        init(name: String, attributes: [String: String], css: HTMLStyle, context: Context, start: Int, isInTableOfCell: Bool) {
            (self.name, self.attributes, self.css, self.context, self.start) = (name, attributes, css, context, start)
            isInnerCell = isInTableOfCell && (name == "td" || name == "th")
            let display = css["display"]
            isBlock =
                !isInnerCell
                && (blocks.contains(name) ? name != "div" || display != "inline" : display.map(blockDisplays.contains) ?? false)
        }
    }

    private struct List {
        let isOrdered: Bool, sign: String
        var number: Int
    }

    private struct Table {
        let number: Int
        var row = -1, column = 0
        /// The last row that a tall cell takes in this column
        var taken: [Int: Int] = [:]
        var isHead = false
    }

    private let pictures: PictureCollector
    private init(pictures: PictureCollector) { self.pictures = pictures }

    private var sheet = HTMLStyleSheet()
    private var stack: [Element] = []
    /// Tags that are too deep are skipped together with their ends.
    private var skipped = 0
    private var lists: [List] = []
    private var table: Table?, tables = 0, innerTables = 0
    private var cell: FormattedText.Cell?, cellStart = 0
    private var done: [Paragraph] = []
    private var current: Paragraph?
    private var marker: String?
    /// What Word writes before the item of a list
    private var wordMark = ""
    private var endsWithSpace = false
    /// An attribute that tells where a part of a `JoinedText` begins, and the number of the part that waits for its first letters
    static let partMark = "data-clip-part"
    private var part: Int?
    private var letters = 0, cells = 0, tokens = 0

    private static let depth = 128
    static let blocks: Set<String> = [
        "p", "div", "h1", "h2", "h3", "h4", "h5", "h6", "ul", "ol", "li", "dl", "dt", "dd", "blockquote", "pre", "table", "caption",
        "thead", "tbody", "tfoot", "tr", "td", "th",
        "section", "article", "header", "footer", "main", "aside", "nav", "figure", "figcaption", "address", "form", "fieldset", "center",
        "details", "summary", "body", "html", "menu"
    ]
    private static let blockDisplays: Set<String> = ["block", "flex", "grid", "flow-root", "table", "list-item"]
    private static let inTables: Set<String> = ["thead", "tbody", "tfoot", "tr", "td", "th"]
    private static let empty: Set<String> = [
        "br", "img", "hr", "input", "meta", "link", "col", "wbr", "area", "base", "embed", "source", "track", "param", "colgroup"
    ]

    private var context: Context { stack.last?.context ?? Context() }

    private mutating func take(_ token: HTMLTokens.Token) throws {
        tokens += 1
        guard tokens <= 1_000_000, done.count <= FormattedText.limits.paragraphs, letters <= FormattedText.limits.letters else {
            throw FormattedText.TooLarge()
        }
        switch token {
        case .text(let text): add(text, [])
        case .placedText(let text, let places): add(text, places)
        case .css(let css): sheet.add(css)
        case .open(let name, let attributes): try open(name, attributes)
        case .close("br"): finishLine()
        case .close(let name): close(name)
        }
    }

    private mutating func finished() -> [Paragraph] {
        while !stack.isEmpty { pop(isImplied: true) }
        finish()
        // A tall cell never reaches out of its table.
        var last: [Int: Int] = [:]
        for cell in done.lazy.compactMap(\.cell) { last[cell.table] = max(last[cell.table] ?? 0, cell.row) }
        for index in done.indices {
            if let cell = done[index].cell { done[index].cell?.rows = min(cell.rows, (last[cell.table] ?? cell.row) - cell.row + 1) }
        }
        return done
    }

    // MARK: Text

    private mutating func add(_ text: String, _ places: [Range<Int>]) {
        let context = context
        guard !context.isHidden else { return }
        if context.isListMark {
            wordMark += text
            for (sign, place) in zip(text.unicodeScalars, places) where !sign.properties.isWhitespace && sign != "\u{A0}" {
                markPlaces.append(place)
            }
            return
        }
        guard context.keepsSpaces else {
            let (text, places) = collapsed(text, places)
            return append(text, context, places)
        }
        if isTracing { return addTraced(text, places, context) }
        let lines = text.split(omittingEmptySubsequences: false) { ["\n", "\r", "\r\n"].contains($0) }
        for (index, line) in lines.enumerated() {
            if index > 0 { finishLine() }
            append(clean(line), context)
            endsWithSpace = false
        }
    }

    /// The same lines with the place of every letter
    private mutating func addTraced(_ text: String, _ places: [Range<Int>], _ context: Context) {
        var line = String.UnicodeScalarView()
        var linePlaces: [[Range<Int>]] = []
        var isAfterReturn = false
        func isBreak(_ sign: Unicode.Scalar) -> Bool { sign == "\n" || sign == "\r" }
        for (sign, place) in zip(text.unicodeScalars, places) {
            defer { isAfterReturn = sign == "\r" }
            if sign == "\n", isAfterReturn {
                // Both signs are one line break.
                if let last = done.indices.last, let end = done[last].origin.end {
                    done[last].origin.end = end.lowerBound..<place.upperBound
                }
            } else if isBreak(sign) {
                append(String(line), context, linePlaces)
                (endsWithSpace, line, linePlaces, now) = (false, .init(), [], place)
                finishLine()
            } else {
                line.append(Self.shown(sign))
                linePlaces.append([place])
            }
        }
        append(String(line), context, linePlaces)
        endsWithSpace = false
    }

    /// Spaces and line breaks in a row are one space, like in a browser.
    private mutating func collapsed(_ text: String, _ from: [Range<Int>] = []) -> (String, [[Range<Int>]]) {
        var result = String.UnicodeScalarView()
        var isSpace = endsWithSpace || current == nil
        var places: [[Range<Int>]] = []
        var index = 0
        for sign in text.unicodeScalars {
            defer { index += 1 }
            switch sign {
            case " ", "\t", "\n", "\r", "\u{C}":
                if !isSpace {
                    result.append(" ")
                    if isTracing { places.append([from[index]]) }
                } else if isTracing, !places.isEmpty {
                    places[places.count - 1].append(from[index])
                } else if isTracing, endsWithSpace, let run = current?.runs.indices.last,
                    let last = current?.runs[run].origins.all.indices.last
                {
                    // The space before it swallowed this one.
                    current?.runs[run].origins.all[last].places.append(from[index])
                }
                isSpace = true
            default:
                result.append(Self.shown(sign))
                if isTracing { places.append([from[index]]) }
                isSpace = false
            }
        }
        if !result.isEmpty { endsWithSpace = isSpace }
        return (String(result), places)
    }

    private func clean(_ text: Substring) -> String {
        var result = String.UnicodeScalarView()
        for sign in text.unicodeScalars { result.append(Self.shown(sign)) }
        return String(result)
    }

    /// Hard spaces would not let the line break. Other separators and the sign of a picture have a meaning of their own here.
    private static func shown(_ sign: Unicode.Scalar) -> Unicode.Scalar {
        switch sign {
        case "\u{A0}", "\u{2028}", "\u{2029}", "\u{85}", "\u{B}", "\u{C}", "\u{FFFC}", "\0": " "
        default: sign
        }
    }

    /// - Parameter places: empty if the page does not have these signs as letters. Then they come from the whole tag.
    private mutating func append(_ text: String, _ context: Context, _ places: [[Range<Int>]] = []) {
        guard !text.isEmpty else { return }
        letters += text.utf16.count
        begin(context)
        var run = Run(text: text, style: context.style, size: context.size)
        if isTracing {
            let node = stack.last?.node ?? -1
            run.origins.all =
                places.isEmpty
                ? text.unicodeScalars.map { _ in LetterOrigin(places: [now], node: node, isText: false) }
                : places.map { LetterOrigin(places: $0, node: node, isText: true, keepsSpaces: context.keepsSpaces) }
        }
        current?.append(run)
    }

    private mutating func begin(_ context: Context) {
        guard current == nil else { return }
        var paragraph = Paragraph()
        (paragraph.kind, paragraph.level, paragraph.quote, paragraph.alignment, paragraph.cell) = (
            context.kind, context.level, context.quote, context.alignment, cell
        )
        paragraph.box = context.box
        paragraph.marker = marker ?? Self.marker(fromWord: wordMark)
        paragraph.part = part
        if isTracing {
            paragraph.origin = ParagraphOrigin(
                block: stack.last { $0.isBlock || $0.isInnerCell }?.node ?? -1,
                inner: stack.last?.node ?? -1,
                start: now.lowerBound,
                keepsSpaces: context.keepsSpaces
            )
            if marker == nil, paragraph.marker != nil { paragraph.origin.mark = markPlaces }
        }
        (marker, wordMark, part, markPlaces) = (nil, "", nil, [])
        current = paragraph
    }

    private static func marker(fromWord mark: String) -> String? {
        let text = mark.trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: "\u{A0}"))).prefix(12)
        guard !text.isEmpty else { return nil }
        // Dots are letters of special fonts there.
        return text.count == 1 && text.first?.isNumber == false ? "•" : String(text)
    }

    /// Ends the paragraph if there is one.
    private mutating func finish() {
        guard var paragraph = current else { return }
        if endsWithSpace, let last = paragraph.runs.indices.last, paragraph.runs[last].text.last == " " {
            paragraph.runs[last].text.removeLast()
            if isTracing { paragraph.runs[last].origins.all.removeLast() }
            if paragraph.runs[last].text.isEmpty { paragraph.runs.removeLast() }
        }
        (current, endsWithSpace) = (nil, false)
        if !paragraph.runs.isEmpty || paragraph.marker != nil { done.append(paragraph) } else { part = paragraph.part ?? part }
    }

    /// `<br>`: ends the line, also an empty one.
    private mutating func finishLine() {
        guard !context.isHidden else { return }
        if current != nil {
            if isTracing { current?.origin.end = now }
            return finish()
        }
        begin(context)
        if isTracing { current?.origin.end = now }
        if let paragraph = current { done.append(paragraph) }
        (current, endsWithSpace) = (nil, false)
    }

    // MARK: Tags

    private mutating func open(_ name: String, _ attributes: [String: String]) throws {
        if Self.empty.contains(name) { return openEmpty(name, attributes) }
        // The ends of these are often left out.
        switch name {
        case "li": closeOpen(["li"], until: ["ul", "ol", "menu", "td", "th", "table"])
        case "dt", "dd": closeOpen(["dt", "dd"], until: ["dl", "td", "th", "table"])
        case "td", "th": closeOpen(["td", "th"], until: ["table"])
        case "tr": closeOpen(["tr"], until: ["table"])
        case "thead", "tbody", "tfoot": closeOpen(["thead", "tbody", "tfoot"], until: ["table"])
        default: if Self.blocks.contains(name) { closeOpen(["p"], until: ["td", "th", "table", "li", "div", "blockquote"]) }
        }
        guard stack.count < Self.depth else {
            skipped += 1
            return
        }
        if let mark = attributes[Self.partMark] { part = Int(mark) }
        let css = sheet.style(of: name, attributes)
        var element = Element(
            name: name,
            attributes: attributes,
            css: css,
            context: context,
            start: done.count,
            isInTableOfCell: innerTables > 0
        )
        element.context = Self.inside(element, context)
        if element.isInnerCell, current != nil, !element.context.isHidden {
            append("   ", context)
            endsWithSpace = true
        }
        if element.isBlock {
            finish()
            element.hasGap = Self.hasGap(name, css, isInList: !lists.isEmpty) || (element.context.kind == .code && context.kind != .code)
            if element.hasGap, !element.context.isHidden { addGap(from: 0) }
        }
        if isTracing {
            element.node = nodes.count
            // The text before a block has just ended.
            var node = HTMLNode(name: name, open: now, close: now, parent: stack.last?.node ?? -1, isBlock: element.isBlock)
            (node.level, node.quote, node.isCode, node.box) = (
                element.context.level, element.context.quote, element.context.kind == .code, element.context.box
            )
            (node.style, node.keepsSpaces, node.isHidden) = (element.context.style, element.context.keepsSpaces, element.context.isHidden)
            node.paragraphs = done.count..<done.count
            nodes.append(node)
        }
        stack.append(element)
        switch name {
        case "ul", "menu":
            lists.append(List(isOrdered: false, sign: css["list-style-type"] ?? attributes["type"]?.lowercased() ?? "", number: 1))
        case "ol":
            lists.append(
                List(
                    isOrdered: true,
                    sign: css["list-style-type"] ?? attributes["type"] ?? "",
                    number: attributes["start"].flatMap { Int($0) } ?? 1
                )
            )
        case "li" where !element.context.isHidden: openItem(attributes, css)
        case "table": openTable()
        case "thead": table?.isHead = innerTables == 0
        case "tr" where element.context.isHidden: skipRow()
        case "tr" where table != nil && innerTables == 0:
            table?.row += 1
            table?.column = 0
        // A hidden cell keeps its place, a hidden row has none.
        case "td", "th": if stack.dropLast().last?.context.isHidden != true { try openCell(name, attributes, css) }
        default: break
        }
    }

    private mutating func closeOpen(_ names: Set<String>, until borders: Set<String>) {
        guard skipped == 0, let index = stack.lastIndex(where: { names.contains($0.name) || borders.contains($0.name) }),
            names.contains(stack[index].name)
        else { return }
        while stack.count > index { pop(isImplied: true) }
    }

    private mutating func close(_ name: String) {
        if skipped > 0 {
            if !Self.empty.contains(name) { skipped -= 1 }
            return
        }
        let borders: Set<String> =
            name == "table" ? [] : Self.inTables.contains(name) || name == "caption" ? ["table"] : ["td", "th", "table"]
        guard let index = stack.lastIndex(where: { $0.name == name || borders.contains($0.name) }), stack[index].name == name else {
            return
        }
        if stack[index].isBlock || index == stack.count - 1 {
            while stack.count > index { pop(isImplied: stack.count > index + 1) }
        } else if stack.count - index <= 16 {
            // `<b><i></b></i>`: the inner tags go on without the outer one.
            let removed = stack.remove(at: index)
            if isTracing { nodes[removed.node].close = now }
            for place in index..<stack.count {
                stack[place].context = Self.inside(stack[place], place > 0 ? stack[place - 1].context : Context())
            }
        }
    }

    /// - Parameter isImplied: the tag has no end of its own here.
    private mutating func pop(isImplied: Bool) {
        guard let element = stack.popLast() else { return }
        if isTracing { nodes[element.node].close = isImplied ? now.lowerBound..<now.lowerBound : now }
        defer { if isTracing, element.isBlock { nodes[element.node].paragraphs = nodes[element.node].paragraphs.lowerBound..<done.count } }
        guard element.isBlock else { return }
        finish()
        switch element.name {
        case "ul", "ol", "menu": _ = lists.popLast()
        case "li":
            // An item without a text
            if marker != nil {
                begin(element.context)
                finish()
            }
        case "td", "th": closeCell(element.node)
        case "thead": table?.isHead = false
        case "table":
            if innerTables > 0 { innerTables -= 1 } else { table = nil }
        default: break
        }
        if element.hasGap { addGap(from: element.start) }
    }

    /// - Parameter start: only a paragraph after this one gets the space.
    private mutating func addGap(from start: Int) {
        if done.count > max(start, cell == nil ? 0 : cellStart), done[done.count - 1].cell == cell || cell == nil {
            done[done.count - 1].hasGap = true
        }
    }

    private static func hasGap(_ name: String, _ css: HTMLStyle, isInList: Bool) -> Bool {
        switch name {
        case "h1", "h2", "h3", "h4", "h5", "h6", "blockquote", "pre", "table", "figure": return true
        case "ul", "ol", "dl": return !isInList
        case "p":
            guard !isInList else { return false }
            let sides = css["margin"]?.split(separator: " ").map(String.init) ?? []
            // One value is for all sides, the third of several is for the bottom.
            let bottom = css["margin-bottom"] ?? (sides.count >= 3 ? sides[2] : sides.first)
            return bottom.flatMap(HTMLStyle.length).map { $0 >= 4 } ?? true
        default: return false
        }
    }

    // MARK: Styles

    private static func inside(_ element: Element, _ outer: Context) -> Context {
        let name = element.name
        let css = element.css.withFont
        let attributes = element.attributes
        let isBlock = element.isBlock
        var context = outer
        switch name {
        case "b", "strong": context.style.isBold = true
        case "i", "em", "cite", "var", "dfn": context.style.isItalic = true
        case "u", "ins": context.style.isUnderlined = true
        case "s", "strike", "del": context.style.isStruck = true
        case "code", "kbd", "samp", "tt": context.style.isCode = context.kind != .code
        case "sup": context.style.baseline = 1
        case "sub": context.style.baseline = -1
        case "mark": context.style.highlight = HTMLStyle.color("yellow")
        case "a": if let address = attributes["href"] { context.style.link = link(address) }
        case "font": context.style.color = HTMLStyle.color(attributes["color"]?.lowercased()) ?? context.style.color
        case "h1", "h2", "h3", "h4", "h5", "h6": context.kind = .heading(Int(name.dropFirst()) ?? 1)
        case "pre": (context.kind, context.keepsSpaces, context.style.isCode) = (.code, true, false)
        case "blockquote": context.quote = min(context.quote + 1, 5)
        case "ul", "ol", "menu", "dd": context.level = min(context.level + 1, 9)
        case "li": context.level = max(context.level, 1)
        case "center": context.alignment = .center
        case "td", "th": (context.level, context.quote, context.kind, context.box) = (0, 0, .body, nil)
        case "details": context.box = .inside
        case "summary" where context.box == .inside: context.box = .title
        default: break
        }
        if isBlock, let panel = FormattedText.Panel(attributes) { context.box = .panel(panel) }
        if let weight = css["font-weight"] {
            if ["normal", "lighter"].contains(weight) {
                context.style.isBold = false
            } else if weight.hasPrefix("bold") {
                context.style.isBold = true
            } else if let number = Int(weight) {
                context.style.isBold = number >= 600
            }
        }
        if let slant = css["font-style"] { context.style.isItalic = slant.hasPrefix("italic") || slant.hasPrefix("oblique") }
        if let line = css["text-decoration-line"] ?? css["text-decoration"] {
            if line.contains("underline") { context.style.isUnderlined = true }
            if line.contains("line-through") { context.style.isStruck = true }
            if line.hasPrefix("none") { (context.style.isUnderlined, context.style.isStruck) = (false, false) }
        }
        if let align = css["vertical-align"], !isBlock {
            context.style.baseline = align == "super" ? 1 : align == "sub" ? -1 : align == "baseline" ? 0 : context.style.baseline
        }
        if let color = css["color"], color != "currentcolor" { context.style.color = HTMLStyle.color(color) }
        if !isBlock, let back = css["background-color"] ?? css["background"], let color = HTMLStyle.color(back, isBack: true) {
            context.style.highlight = color
        }
        if let size = css["font-size"] { context.size = HTMLStyle.length(size) ?? context.size }
        if let space = css["white-space"] ?? css["white-space-collapse"] {
            context.keepsSpaces = space.hasPrefix("pre") || space.hasPrefix("break-spaces")
        }
        if let families = css["font-family"], let family = families.split(separator: ",").first, context.kind != .code,
            families.contains("monospace") || ["mono", "menlo", "monaco", "consolas", "courier"].contains(where: family.contains)
        {
            if isBlock, context.keepsSpaces {
                (context.kind, context.style.isCode) = (.code, false)
            } else if !isBlock || name == "p" {
                context.style.isCode = true
            }
        }
        // Code has its own background here.
        if context.style.isCode || context.kind == .code, context.style.highlight?.isGray == true { context.style.highlight = nil }
        // Everything is bold in a heading.
        if case .heading = context.kind { context.style.isBold = false }
        switch css["text-align"] ?? (isBlock ? attributes["align"]?.lowercased() : nil) {
        case "center", "-webkit-center": context.alignment = .center
        case "right", "end", "-webkit-right": context.alignment = .right
        case "left", "start", "justify": context.alignment = .natural
        default: break
        }
        if css["display"] == "none" || css["visibility"] == "hidden" || css["mso-hide"] == "all" || css["opacity"].flatMap(Double.init) == 0
            || attributes["hidden"] != nil
            || css["font-size"].flatMap(HTMLStyle.length) == 0
        {
            context.isHidden = true
        }
        if let list = css["mso-list"] {
            if list == "ignore" {
                context.isListMark = true
            } else if let place = list.range(of: "level"), let level = list[place.upperBound...].first?.wholeNumberValue {
                context.level = max(level, 1)
            }
        }
        if !isBlock, context.style.status == nil { context.style.status = FormattedText.Status(name, attributes) }
        context.style = context.style.plainInStatus
        return context
    }

    /// Only addresses that a person would open. The others look like links, but have no address.
    private static func link(_ address: String) -> String {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        return ["http://", "https://", "mailto:", "tel:"].contains { address.lowercased().hasPrefix($0) }
            ? String(address.prefix(2_000)) : ""
    }

    // MARK: Lists

    private mutating func openItem(_ attributes: [String: String], _ css: HTMLStyle) {
        guard !lists.isEmpty else {
            marker = "•"
            return
        }
        let last = lists.count - 1
        if let value = attributes["value"].flatMap({ Int($0) }) { lists[last].number = value }
        let list = lists[last]
        let sign = css["list-style-type"] ?? list.sign
        lists[last].number = list.number &+ 1
        if let isChecked = attributes["aria-checked"] {
            marker = isChecked == "true" ? "☑" : "☐"
        } else if sign == "none" {
            marker = nil
        } else {
            marker = list.isOrdered ? Self.number(list.number, sign) + "." : ["•", "◦", "▪"][min(lists.count - 1, 2)]
        }
    }

    static func number(_ number: Int, _ sign: String) -> String {
        guard (1...3_999).contains(number) else { return String(number) }
        switch sign {
        case "a", "lower-alpha", "lower-latin", "A", "upper-alpha", "upper-latin":
            var rest = number
            var letters = ""
            while rest > 0 {
                letters = String(UnicodeScalar(UInt8(97 + (rest - 1) % 26))) + letters
                rest = (rest - 1) / 26
            }
            return sign == "A" || sign.hasPrefix("upper") ? letters.uppercased() : letters
        case "i", "lower-roman", "I", "upper-roman":
            var rest = number
            var result = ""
            for (value, sign) in [
                (1000, "m"), (900, "cm"), (500, "d"), (400, "cd"), (100, "c"), (90, "xc"), (50, "l"), (40, "xl"), (10, "x"), (9, "ix"),
                (5, "v"), (4, "iv"), (1, "i")
            ] {
                while rest >= value { (rest, result) = (rest - value, result + sign) }
            }
            return sign == "I" || sign.hasPrefix("upper") ? result.uppercased() : result
        default: return String(number)
        }
    }

    // MARK: Tables

    /// A table inside a cell gives only its text.
    private mutating func openTable() {
        guard table == nil else {
            innerTables += 1
            return
        }
        table = Table(number: tables)
        tables += 1
    }

    private mutating func openCell(_ name: String, _ attributes: [String: String], _ css: HTMLStyle) throws {
        guard var table, innerTables == 0, cell == nil else { return }
        func span(_ name: String, _ most: Int) -> Int { min(max(attributes[name].flatMap { Int($0) } ?? 1, 1), most) }
        table.row = max(table.row, 0)
        while let last = table.taken[table.column], last >= table.row { table.column += 1 }
        var cell = FormattedText.Cell(
            table: table.number,
            row: table.row,
            column: table.column,
            rows: span("rowspan", 1_000),
            columns: span("colspan", 100)
        )
        cell.isHeader = name == "th" || table.isHead
        cell.fill = HTMLStyle.color(css["background-color"] ?? css["background"] ?? attributes["bgcolor"]?.lowercased(), isBack: true)
        cells += 1
        guard cell.column + cell.columns <= FormattedText.limits.columns, cells <= FormattedText.limits.cells else {
            throw FormattedText.TooLarge()
        }
        for column in cell.column..<(cell.column + cell.columns) { table.taken[column] = cell.row + cell.rows - 1 }
        table.column += cell.columns
        (self.table, self.cell, cellStart) = (table, cell, done.count)
    }

    /// A hidden row. The tall cells above it also count it.
    private mutating func skipRow() {
        guard let table, innerTables == 0, cell == nil, table.taken.values.contains(where: { $0 > table.row }) else { return }
        for (column, last) in table.taken where last > table.row { self.table?.taken[column] = last - 1 }
        for index in done.indices.reversed() {
            guard let cell = done[index].cell, cell.table == table.number else { break }
            if cell.rowRange.upperBound > table.row + 1 { done[index].cell?.rows -= 1 }
        }
    }

    private mutating func closeCell(_ node: Int) {
        guard innerTables == 0, let cell else { return }
        if done.count == cellStart {
            var paragraph = Paragraph()
            paragraph.cell = cell
            if isTracing { paragraph.origin = ParagraphOrigin(block: node, inner: node, start: nodes[node].open.upperBound) }
            done.append(paragraph)
        }
        self.cell = nil
    }

    // MARK: Pictures and lines

    private mutating func openEmpty(_ name: String, _ attributes: [String: String]) {
        let context = context
        guard !context.isHidden else { return }
        switch name {
        case "br" where attributes["class"] != "Apple-interchange-newline": finishLine()
        case "hr":
            finish()
            var line = Paragraph()
            (line.kind, line.level, line.quote, line.cell, line.box) = (.line, context.level, context.quote, cell, context.box)
            line.origin = ParagraphOrigin(
                block: stack.last { $0.isBlock }?.node ?? -1,
                inner: stack.last?.node ?? -1,
                start: now.lowerBound,
                line: now
            )
            done.append(line)
        case "input" where attributes["type"]?.lowercased() == "checkbox":
            let sign = attributes["checked"] == nil ? "☐" : "☑"
            if current == nil, stack.contains(where: { $0.name == "li" }) { marker = sign } else { append(sign + " ", context) }
        case "img": addPicture(attributes, context)
        default: break
        }
    }

    private mutating func addPicture(_ attributes: [String: String], _ context: Context) {
        let css = HTMLStyle(Substring(attributes["style"] ?? ""))
        let name = (attributes["alt"] ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard css["display"] != "none", css["visibility"] != "hidden" else { return }
        let size = ["width", "height"].map { side in
            (css[Substring(side)].flatMap(HTMLStyle.length) ?? attributes[side].flatMap { Double($0) ?? HTMLStyle.length($0) }).flatMap {
                $0.isFinite ? min($0, 10_000) : nil
            }
        }
        // Google Docs draws the box of a task, the item already has it as its sign.
        if attributes["aria-roledescription"] == "checkbox" {
            if current == nil, marker == nil { marker = name == "checked" ? "☑" : "☐" }
            return
        }
        // Senders of letters count their readers with such pictures.
        if let side = size.compactMap(\.self).min(), side <= 2 { return }
        let isSign =
            attributes["data-stringify-emoji"] != nil || attributes["class"]?.contains("emoji") == true
            || name.unicodeScalars.contains { $0.properties.isEmojiPresentation }
        // A badge is low but wide, so the height alone says nothing.
        if isSign || (size[0].map { $0 <= 24 } == true && size[1] ?? 0 <= 24) {
            let (sign, _) = collapsed(name, isTracing ? name.unicodeScalars.map { _ in now } : [])
            return append(sign, context)
        }
        // Pages put the address there until the picture is in sight.
        let source = [attributes["src"], attributes["data-src"]].compactMap(\.self).first { !$0.isEmpty } ?? ""
        let place = pictures.find(source.trimmingCharacters(in: .whitespacesAndNewlines))
        var picture = FormattedText.Picture(host: place?.link?.host(), name: name.isEmpty ? nil : String(name.prefix(80)))
        (picture.key, picture.link, picture.width, picture.height) = (place?.key, place?.link, size[0], size[1])
        begin(context)
        var style = FormattedText.Style()
        style.link = context.style.link
        var run = Run(text: "\u{FFFC}", style: style, picture: picture)
        if isTracing { run.origins.all = [LetterOrigin(places: [now], node: stack.last?.node ?? -1, isText: false)] }
        current?.append(run)
        (letters, endsWithSpace) = (letters + 1, false)
    }
}
