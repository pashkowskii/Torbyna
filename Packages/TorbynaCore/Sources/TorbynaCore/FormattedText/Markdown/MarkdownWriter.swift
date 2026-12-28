import Foundation

/// Writes a formatted text as Markdown of GitHub. Colors, underlines, merged cells and the data of images have no signs there and are left out.
struct MarkdownWriter {
    typealias Paragraph = FormattedText.Paragraph

    static func write(_ paragraphs: [Paragraph]) -> String {
        var writer = Self(paragraphs: paragraphs)
        return writer.write()
    }

    private let paragraphs: [Paragraph]
    private var lines: [String] = []
    /// How far the text of the item of every level stands from the left
    private var widths: [Int] = []

    private init(paragraphs: [Paragraph]) { self.paragraphs = paragraphs }

    private mutating func write() -> String {
        var index = 0
        var last: Paragraph?
        while index < paragraphs.count {
            let content = paragraphs[index]
            var end = index + 1
            if case .panel(let panel)? = content.box, content.cell == nil, last?.box != content.box || last?.cell != nil {
                if last != nil { lines.append("") }
                lines.append("> [!\(Self.sign(panel))]")
                (last, hasGap) = (nil, false)
            }
            if let cell = content.cell {
                while end < paragraphs.count, paragraphs[end].cell?.table == cell.table { end += 1 }
                separate(last, content)
                table(paragraphs[index..<end])
            } else if content.kind == .code {
                while end < paragraphs.count, paragraphs[end].kind == .code, paragraphs[end].cell == nil, !paragraphs[end - 1].hasGap,
                    paragraphs[end].quote == content.quote, paragraphs[end].level == content.level, paragraphs[end].marker == nil
                { end += 1 }
                separate(last, content)
                code(paragraphs[index..<end])
            } else if content.kind == .line {
                separate(last, content)
                add(content, "---")
            } else if !content.isEmpty || content.marker != nil {
                paragraph(content, after: last)
            } else {
                // An empty line ends the paragraph before it.
                if let last, last.cell == nil { hasGap = true }
                index = end
                continue
            }
            last = paragraphs[end - 1]
            index = end
        }
        while lines.last?.isEmpty == true { lines.removeLast() }
        return lines.joined(separator: "\n")
    }

    private var hasGap = false

    /// The alerts of GitHub are quotes with a sign.
    private func prefix(_ content: Paragraph) -> String { String(repeating: "> ", count: Self.depth(content)) }
    private static func depth(_ content: Paragraph) -> Int { if case .panel = content.box { content.quote + 1 } else { content.quote } }
    private static func sign(_ panel: FormattedText.Panel) -> String {
        [.info: "NOTE", .note: "IMPORTANT", .success: "TIP", .warning: "WARNING", .error: "CAUTION"][panel]!
    }

    private mutating func separate(_ last: Paragraph?, _ content: Paragraph) {
        hasGap = false
        guard let last else { return }
        lines.append(
            String(
                repeating: "> ",
                count: last.box == content.box ? min(Self.depth(last), Self.depth(content)) : min(last.quote, content.quote)
            ).trimmingCharacters(in: .whitespaces)
        )
    }

    /// Spaces under the text of the item around
    private mutating func indentation(_ level: Int) -> String {
        widths = Array(widths.prefix(max(level, 0)))
        return String(repeating: " ", count: widths.reduce(0, +))
    }

    private mutating func add(_ content: Paragraph, _ text: String, sign: String = "") {
        let start = prefix(content) + indentation(content.level) + sign
        lines.append(start + text)
    }

    private mutating func paragraph(_ content: Paragraph, after last: Paragraph?) {
        var text = MarkdownLetters.write(content.runs)
        if case .heading(let level) = content.kind {
            separate(last, content)
            return add(
                content,
                String(repeating: "#", count: min(max(level, 1), 6)) + " "
                    + Self.escapedEnd(MarkdownLetters.write(content.runs, isBold: true))
            )
        }
        guard let marker = content.marker else {
            text = Self.escapedStart(text)
            let isSame = last.map { $0.cell == nil && $0.kind == .body && $0.quote == content.quote && $0.level == content.level } ?? false
            if isSame, last?.hasGap == false, !hasGap, let line = lines.last, !line.isEmpty {
                lines[lines.count - 1] = line + "  "
            } else {
                separate(last, content)
            }
            return add(content, text)
        }
        let isNext = last.map { $0.level > 0 && $0.cell == nil && $0.quote == content.quote && $0.kind == .body } ?? false
        if !isNext { separate(last, content) }
        hasGap = false
        let isTask = marker == "☐" || marker == "☑"
        let number = ListNumber.readings(marker).first?.value
        let sign = number.map { "\($0). " } ?? "- "
        // A level that is not there would become code.
        while widths.count < content.level - 1 { widths.append(2) }
        let own = indentation(content.level - 1)
        widths.append(sign.count)
        // Only a task has a checkbox there.
        if !isTask { text = Self.escapedStart(text).replacing(/^\[([ xX])\](?=\s|$)/) { "\\[\($0.1)]" } }
        lines.append(prefix(content) + own + sign + (isTask ? marker == "☑" ? "[x] " : "[ ] " : "") + text)
        if lines.last?.hasSuffix(" ") == true { lines[lines.count - 1].removeLast() }
    }

    private mutating func code(_ block: ArraySlice<Paragraph>) {
        guard var content = block.first else { return }
        let text = block.map { $0.runs.map(\.text).joined() }
        let longest = text.flatMap { $0.matches(of: /`{3,}/).map(\.output.count) }.max() ?? 2
        let fence = String(repeating: "`", count: longest + 1)
        var sign = ""
        if content.marker != nil {
            while widths.count < content.level - 1 { widths.append(2) }
            _ = indentation(content.level - 1)
            sign = "- "
            lines.append(prefix(content) + indentation(content.level - 1) + sign + fence)
            widths.append(2)
            content.marker = nil
        } else {
            add(content, fence)
        }
        for line in text { add(content, line) }
        add(content, fence)
    }

    // MARK: Tables

    private mutating func table(_ block: ArraySlice<Paragraph>) {
        guard let first = block.first else { return }
        var cells: [[Int]: [Paragraph]] = [:]
        var rows = 0
        var columns = 0
        for paragraph in block {
            guard let cell = paragraph.cell else { continue }
            cells[[cell.row, cell.column], default: []].append(paragraph)
            (rows, columns) = (max(rows, cell.row + cell.rows), max(columns, cell.column + cell.columns))
        }
        (rows, columns) = (min(rows, 1_000), min(columns, 1_000))
        for row in 0..<rows {
            let texts = (0..<columns).map { column in
                (cells[[row, column]] ?? []).map { paragraph in
                    let sign = paragraph.marker.map { ($0 == "☐" ? "[ ]" : $0 == "☑" ? "[x]" : $0) + " " } ?? ""
                    return sign + MarkdownLetters.write(paragraph.runs)
                }.joined(separator: "<br>").replacingOccurrences(of: "|", with: "\\|").trimmingCharacters(in: .whitespaces)
            }
            add(first, "| " + texts.joined(separator: " | ") + " |")
            guard row == 0 else { continue }
            let signs = (0..<columns).map { column in
                switch cells[[0, column]]?.first?.alignment {
                case .center: ":---:"
                case .right: "---:"
                default: "---"
                }
            }
            add(first, "| " + signs.joined(separator: " | ") + " |")
        }
    }

    /// The first letters of a line may look like the sign of a block.
    private static func escapedStart(_ text: String) -> String {
        let text = String(text.drop { $0 == " " || $0 == "\t" })
        if let number = text.firstMatch(of: /^(\d{1,9})([.)])(?=\s|$)/) {
            return number.1 + "\\" + number.2 + text[number.range.upperBound...]
        }
        if text.firstMatch(of: /^(?:#{1,6}(?:\s|$)|[-+*](?:\s|$)|>|=+\s*$|-{2,}\s*$|(?:-\s*){3,}$)/) != nil { return "\\" + text }
        // The address of a link that stands apart, but not a footnote, and the line under the head of a table
        if text.firstMatch(of: /^\[[^\^\]][^\]]*\]:/) != nil { return "\\" + text }
        if text.contains(where: { "|:".contains($0) }), text.firstMatch(of: /^\|?\s*:?-+:?\s*(?:\|\s*:?-+:?\s*)*\|?\s*$/) != nil {
            return "\\" + text
        }
        return text
    }

    /// Signs of a heading may also stand after it.
    private static func escapedEnd(_ text: String) -> String { text.replacing(/(^|\s)(#+\s*)$/) { "\($0.1)\\\($0.2)" } }
}

/// The letters of one line
private enum MarkdownLetters {
    private struct Letter {
        var text: String
        var marks: Set<TextMark>
        var link: String?
        /// Nothing is escaped in an address, there a backslash would be a part of it.
        var isInAddress = false
        var isSpace: Bool { text.allSatisfy(\.isWhitespace) }
    }

    static func write(_ runs: [FormattedText.Run], isBold: Bool = false) -> String {
        var letters: [Letter] = []
        for run in runs {
            if let picture = run.picture {
                // The data of an image has no place in a text.
                guard let address = picture.link?.absoluteString else { continue }
                letters.append(
                    Letter(
                        text: "![\(escaped(picture.name ?? "").replacingOccurrences(of: "]", with: "\\]"))](\(Self.address(address)))",
                        marks: [],
                        link: run.style.link
                    )
                )
                continue
            }
            var marks: Set<TextMark> = []
            for mark in [TextMark.bold, .italic, .struck, .code] where run.style[mark] && !(isBold && mark == .bold) { marks.insert(mark) }
            let link = run.style.link.flatMap { $0.isEmpty ? nil : $0 }
            if marks.contains(.code) {
                letters.append(Letter(text: code(run.text), marks: marks.subtracting([.code]), link: link))
            } else if link == run.text {
                // GitHub makes a link of it by itself.
                letters.append(Letter(text: run.text, marks: marks, link: nil))
            } else {
                letters += pieces(run.text).map { Letter(text: $0.text, marks: marks, link: link, isInAddress: $0.isInAddress) }
            }
        }
        // The end of a style or of a link and the beginning of the next one are signs too.
        for (index, letter) in letters.enumerated() where !letter.isInAddress {
            let next = index + 1 < letters.count ? letters[index + 1] : nil
            let isEnd = next?.link != letter.link || (next?.marks ?? []) != letter.marks
            switch letter.text {
            case "\\" where isEnd || next?.text.first.map(isSign) == true: letters[index].text = "\\\\"
            case "!" where next?.link != letter.link && next?.link != nil: letters[index].text = "\\!"
            case "[" where letter.link != nil, "]" where letter.link != nil: letters[index].text = "\\" + letter.text
            default: break
            }
        }
        // Signs next to a space are not read as styles.
        for mark in [TextMark.bold, .italic, .struck] {
            var place = 0
            while place < letters.count {
                guard letters[place].marks.contains(mark) else {
                    place += 1
                    continue
                }
                var end = place
                while end < letters.count, letters[end].marks.contains(mark) { end += 1 }
                var (first, last) = (place, end - 1)
                while first <= last, letters[first].isSpace {
                    letters[first].marks.remove(mark)
                    first += 1
                }
                while last > first, letters[last].isSpace {
                    letters[last].marks.remove(mark)
                    last -= 1
                }
                place = end
            }
        }
        var result = ""
        var open: [TextMark] = []
        var link: String?
        func sign(_ mark: TextMark) -> String { mark == .bold ? "**" : mark == .struck ? "~~" : "*" }
        func close(to count: Int) { while open.count > count { result += sign(open.removeLast()) } }
        for (index, letter) in letters.enumerated() {
            if letter.link != link {
                close(to: 0)
                if let link { result += "](\(address(link)))" }
                if letter.link != nil { result += "[" }
                link = letter.link
            }
            close(to: open.firstIndex { !letter.marks.contains($0) } ?? open.count)
            // What goes on longer is outside.
            func length(_ mark: TextMark) -> Int { letters[index...].prefix { $0.marks.contains(mark) && $0.link == letter.link }.count }
            for mark in letter.marks.subtracting(open).sorted(by: { (length($0), sign($0)) > (length($1), sign($1)) }) {
                result += sign(mark)
                open.append(mark)
            }
            result += letter.text
        }
        close(to: 0)
        if let link { result += "](\(address(link)))" }
        return result.replacingOccurrences(of: "\n", with: " ")
    }

    private static func address(_ text: String) -> String {
        let isSimple =
            !text.contains(where: \.isWhitespace) && text.count(where: { $0 == "(" }) == text.count(where: { $0 == ")" })
            && !text.contains("<")
        return isSimple
            ? text
            : "<"
                + text.replacingOccurrences(of: "<", with: "%3C").replacingOccurrences(of: ">", with: "%3E").replacingOccurrences(
                    of: "\n",
                    with: ""
                ) + ">"
    }

    private static func code(_ text: String) -> String {
        let longest = text.matches(of: /`+/).map(\.output.count).max() ?? 0
        let fence = String(repeating: "`", count: longest + 1)
        let needsSpace =
            text.hasPrefix("`") || text.hasSuffix("`") || text.hasPrefix(" ") && text.hasSuffix(" ") && !text.allSatisfy { $0 == " " }
        return needsSpace ? "\(fence) \(text) \(fence)" : fence + text + fence
    }

    /// Only the signs that would be read as something else. Every sign stays together with its backslash.
    private static func pieces(_ text: String) -> [(text: String, isInAddress: Bool)] {
        let signs = Array(text)
        var result: [(text: String, isInAddress: Bool)] = []
        var addresses: [Range<Int>] = []
        if text.contains("://") {
            var place = text.startIndex
            var count = 0
            for match in text.matches(of: /https?:\/\/[^\s<>"]+/) {
                let start = count + text.distance(from: place, to: match.range.lowerBound)
                (place, count) = (match.range.upperBound, start + match.output.count)
                addresses.append(start..<count)
            }
            addresses.reverse()
        }
        var close = 0
        for (index, sign) in signs.enumerated() {
            if let last = addresses.last, last.upperBound <= index { addresses.removeLast() }
            if sign == "[", close <= index { close = signs[index...].firstIndex(of: "]") ?? signs.count }
            let before = index > 0 ? signs[index - 1] : " "
            let after = index + 1 < signs.count ? signs[index + 1] : " "
            func isWord(_ sign: Character) -> Bool { sign.isLetter || sign.isNumber }
            let isRead: Bool =
                switch sign {
                case "`": true
                case "\\": isSign(after)
                case "*": !(before.isWhitespace && after.isWhitespace)
                case "_": !(isWord(before) && isWord(after)) && !(before.isWhitespace && after.isWhitespace)
                case "~": after == "~" || before == "~"
                case "<": after.isLetter || "/!?".contains(after)
                case "&": isName(signs[(index + 1)...].prefix { $0 != "&" && $0 != ";" }, in: signs)
                case "[": close + 1 < signs.count && "([".contains(signs[close + 1])
                default: false
                }
            let isInAddress = addresses.last?.contains(index) == true
            result.append((isRead && !isInAddress ? "\\" + String(sign) : String(sign), isInAddress))
        }
        return result
    }

    /// The name of a sign, like in `&amp;`
    private static func isName(_ name: ArraySlice<Character>, in signs: [Character]) -> Bool {
        name.endIndex < signs.count && signs[name.endIndex] == ";" && String(name).wholeMatch(of: /#?\w+/) != nil
    }

    private static func escaped(_ text: String) -> String { pieces(text).map(\.text).joined() }
    private static func isSign(_ letter: Character) -> Bool { letter.isASCII && (letter.isPunctuation || letter.isSymbol) }
}

extension FormattedText {
    public var markdown: String { MarkdownWriter.write(paragraphs) }
}

extension EditedText {
    public var markdown: String { MarkdownWriter.write(paragraphs.map(\.content)) }
}
