import AppKit
import TorbynaCore

/// Fonts, colors, indents and tables of a formatted text. The letters are the same as in `FormattedText.string`.
@MainActor
final class FormattedLayout {
    /// What is drawn under several paragraphs together: a code block, the bars of a quote, a line, a panel or a folding block.
    final class Block: NSObject {
        let left: CGFloat, right: CGFloat, count: Int, box: FormattedText.Box?, isFolded: Bool
        init(left: CGFloat, right: CGFloat = 0, count: Int = 1, box: FormattedText.Box? = nil, isFolded: Bool = false) {
            (self.left, self.right, self.count, self.box, self.isFolded) = (left, right, count, box, isFolded)
        }
    }

    /// The style and the picture of the letters, so the text can be read back from the view
    final class Letters: NSObject {
        let style: FormattedText.Style, picture: FormattedText.Picture?
        init(_ style: FormattedText.Style, _ picture: FormattedText.Picture? = nil) { (self.style, self.picture) = (style, picture) }
        override func isEqual(_ object: Any?) -> Bool { (object as? Letters).map { $0.style == style && $0.picture == picture } ?? false }
        override var hash: Int { style.hashValue }
    }

    /// Everything about a paragraph except its letters. Its last line break has it.
    final class ParagraphKind: NSObject {
        let paragraph: EditedText.Paragraph
        init(_ paragraph: EditedText.Paragraph) {
            self.paragraph = EditedText.Paragraph(FormattedText.Paragraph(like: paragraph.content), origin: paragraph.origin)
        }
    }

    /// What all letters of a paragraph have in common
    static let paragraphKeys: [NSAttributedString.Key] = [.paragraphStyle, .codeBlock, .quoteBars, .rule, .box]
    static let quoteStep: CGFloat = 13, listStep: CGFloat = 20
    /// The room for the sign of a panel or the triangle of a folding block, and the one on the right
    static let boxLeft: CGFloat = 34, boxRight: CGFloat = 12
    fileprivate static let padding = NSSize(width: 8, height: 5), border: CGFloat = 1

    /// Not less than the visible one. A table may need more.
    var width: CGFloat { max(visibleWidth, tables.values.map(\.width).max() ?? 0) }
    var isWide: Bool { width > visibleWidth }
    /// From the last line of a panel or a folding block to the text under it
    nonisolated static let spaceUnderBox: CGFloat = 18
    /// The titles whose blocks are folded
    var folds: Set<Int> = []

    private let visibleWidth: CGFloat
    private let isConcealed: Bool
    private let draw: (String, NSRect) -> Void
    private let l10n: L10n
    private let main = NSColor(named: "text") ?? .labelColor, secondary = NSColor(named: "textSecondary") ?? .secondaryLabelColor
    private let accent = NSColor(named: "accent") ?? .linkColor, line = NSColor(named: "line") ?? .separatorColor
    /// The ones that can be shown. The others leave a mark in their place.
    private var pictures: [String: PictureFacts]
    private var tables: [Int: Table] = [:]

    /// - Parameter draw: draws a picture in the given place.
    init(
        _ paragraphs: [EditedText.Paragraph],
        width: CGFloat,
        l10n: L10n,
        pictures: [String: PictureFacts] = [:],
        isConcealed: Bool = false,
        draw: @escaping (String, NSRect) -> Void = { _, _ in }
    ) {
        (visibleWidth, self.l10n, self.pictures, self.isConcealed, self.draw) = (width, l10n, pictures, isConcealed, draw)
        takeTables(paragraphs)
    }

    /// Tables may have come, gone or got other cells.
    /// - Returns: the ones whose columns have to be laid out again
    @discardableResult func takeTables(_ paragraphs: [EditedText.Paragraph]) -> Set<Int> {
        var cells: [Int: [FormattedText.Cell]] = [:]
        var places: [Int: [Int]] = [:]
        for index in paragraphs.indices {
            guard let cell = paragraphs[index].content.cell else { continue }
            places[cell.table, default: []].append(index)
            if cells[cell.table]?.last != cell { cells[cell.table, default: []].append(cell) }
        }
        var changed: Set<Int> = []
        for number in tables.keys where cells[number] == nil {
            tables[number] = nil
            changed.insert(number)
        }
        for (number, cells) in cells where tables[number]?.cells != cells {
            let table = tables[number] ?? Table()
            tables[number] = table
            table.set(cells, places[number, default: []].map { need(paragraphs[$0].content) }, width: visibleWidth)
            changed.insert(number)
        }
        return changed
    }

    /// What a paragraph of a cell looks like, wherever the cell is
    private struct Look: Hashable {
        let runs: [FormattedText.Run], kind: FormattedText.Paragraph.Kind, marker: String?, level: Int, quote: Int, isHeader: Bool
    }
    /// Rows and columns move and come much more often than their words change.
    private var measured: [Look: (wanted: CGFloat, least: CGFloat)] = [:]

    private func need(_ paragraph: FormattedText.Paragraph) -> Table.Need {
        let cell = paragraph.cell!
        let look = Look(
            runs: paragraph.runs,
            kind: paragraph.kind,
            marker: paragraph.marker,
            level: paragraph.level,
            quote: paragraph.quote,
            isHeader: cell.isHeader
        )
        if let known = measured[look] { return (cell, known.wanted, known.least) }
        let text = letters(paragraph)
        let size = (wanted: ceil(text.size().width), least: Table.longestWord(text))
        measured[look] = size
        return (cell, size.wanted, size.least)
    }

    /// Reads the columns of a table again after these cells have changed.
    /// - Returns: whether they are wider or narrower now
    func fitColumns(of table: Int, _ cells: [EditedText.Paragraph]) -> Bool {
        tables[table]?.fit(cells.map { need($0.content) }, width: visibleWidth) ?? false
    }

    /// The place of a picture that was only a mark before
    func setPictures(_ new: [String: PictureFacts]) { (pictures, measured) = (new, [:]) }

    /// Whether they are in one panel or one folding block
    static func isOneBox(_ first: FormattedText.Paragraph?, _ second: FormattedText.Paragraph) -> Bool {
        guard let first, let box = second.box, first.cell == second.cell else { return false }
        return box == .title ? false : box == .inside ? first.box == .title || first.box == .inside : first.box == box
    }

    private static func isTogether(_ first: EditedText.Paragraph, _ second: EditedText.Paragraph) -> Bool {
        first.content.cell == second.content.cell
    }
    /// Whether they lie on one background or have a common bar of a quote
    private static func isOneBlock(_ first: EditedText.Paragraph, _ second: EditedText.Paragraph) -> Bool {
        isOneBox(first.content, second.content)
            || isTogether(first, second)
                && (first.content.kind == .code && second.content.kind == .code
                    || first.content.quote > 0 && second.content.quote == first.content.quote)
    }

    /// The look of a paragraph depends on its neighbors.
    static func neighbors(of range: Range<Int>, in paragraphs: [EditedText.Paragraph]) -> Range<Int> {
        var start = max(range.lowerBound - 1, 0)
        var end = min(range.upperBound + 1, paragraphs.count)
        while start > 0, isOneBlock(paragraphs[start - 1], paragraphs[start]) { start -= 1 }
        while end > 0, end < paragraphs.count, isOneBlock(paragraphs[end - 1], paragraphs[end]) { end += 1 }
        return start..<max(end, start)
    }

    /// The paragraphs with their signs and everything that is drawn under them
    /// - Parameter range: has to begin and end where a code block and a quote do.
    func text(_ range: Range<Int>, of paragraphs: [EditedText.Paragraph]) -> NSMutableAttributedString {
        let text = NSMutableAttributedString()
        var block: (kind: Block, isCode: Bool)?
        var quote: Block?
        var box: Block?
        // The title is outside only if the range begins in the middle of a block, and then it is laid out once more.
        var isFolded = false
        for index in range {
            let paragraph = paragraphs[index].content
            let previous = index > 0 ? paragraphs[index - 1].content : nil
            let next = index + 1 < paragraphs.count ? paragraphs[index + 1].content : nil
            func isTogether(_ other: FormattedText.Paragraph?) -> Bool { other?.cell == paragraph.cell && other != nil }
            // Pictures fit their column.
            let content = letters(paragraph, width: paragraph.cell.flatMap { cell in tables[cell.table]?.width(of: cell) })
            let all = NSRange(location: 0, length: content.length)
            let style = NSMutableParagraphStyle()
            let isBoxStart = !Self.isOneBox(previous, paragraph)
            let boxLeft = paragraph.box == nil ? 0 : Self.boxLeft
            let boxRight = paragraph.box == nil ? 0 : Self.boxRight
            if isBoxStart {
                isFolded = paragraph.box == .title && folds.contains(index)
            } else if paragraph.box == .inside, isFolded {
                text.append(folded(content, paragraphs[index]))
                (block, quote) = (nil, nil)
                continue
            }
            let quoteIndent = boxLeft + CGFloat(paragraph.quote) * Self.quoteStep
            var left = quoteIndent + CGFloat(paragraph.level) * Self.listStep
            style.firstLineHeadIndent = left
            style.alignment = paragraph.alignment == .center ? .center : paragraph.alignment == .right ? .right : .natural
            style.lineBreakMode = .byWordWrapping
            if let marker = paragraph.marker {
                let first = max(left - Self.listStep + 3, 0)
                let size = (Self.isCheckbox(marker) ? "☑" : marker as NSString).size(withAttributes: [.font: Self.font(14)]).width
                left = max(left, first + size + 6)
                style.firstLineHeadIndent = first
                style.tabStops = [NSTextTab(textAlignment: .left, location: left)]
            }
            let font =
                content.length > 0
                ? content.attribute(.font, at: content.length - 1, effectiveRange: nil) as? NSFont ?? Self.font(14) : Self.font(14)
            style.lineSpacing = max(0, 20 - Self.lineHeight(of: font))
            style.paragraphSpacing = !isTogether(next) ? 0 : paragraph.hasGap ? 9 : paragraph.marker != nil || next?.marker != nil ? 3 : 0
            if case .heading = paragraph.kind {
                (style.paragraphSpacing, style.paragraphSpacingBefore) = (isTogether(next) ? 6 : 0, isTogether(previous) ? 5 : 0)
            }
            // Around a table
            if paragraph.cell == nil {
                if previous?.cell != nil { style.paragraphSpacingBefore = max(style.paragraphSpacingBefore, 9) }
                if next?.cell != nil { style.paragraphSpacing = max(style.paragraphSpacing, 9) }
            }

            if boxRight > 0 { style.tailIndent = -boxRight }
            if paragraph.kind == .code {
                let isFirst =
                    !(isTogether(previous) && previous?.kind == .code && previous?.quote == paragraph.quote
                    && previous?.level == paragraph.level && previous?.hasGap == false)
                let isLast =
                    !(isTogether(next) && next?.kind == .code && next?.quote == paragraph.quote && next?.level == paragraph.level
                    && !paragraph.hasGap)
                if isFirst || block?.isCode != true { block = (Block(left: left, right: boxRight), true) }
                content.addAttribute(.codeBlock, value: block?.kind as Any, range: all)
                if isFirst { style.paragraphSpacingBefore = 8 }
                style.paragraphSpacing = isLast ? 16 : 0
                left += 10
                if paragraph.marker == nil {
                    style.firstLineHeadIndent = left
                } else {
                    style.tabStops = [NSTextTab(textAlignment: .left, location: left)]
                }
                style.tailIndent = -10 - boxRight
                style.defaultTabInterval = 4 * ("0" as NSString).size(withAttributes: [.font: font]).width
            } else {
                block = nil
            }
            if paragraph.kind == .line { content.addAttribute(.rule, value: Block(left: left, right: boxRight), range: all) }
            if paragraph.quote > 0 {
                if !isTogether(previous) || previous?.quote != paragraph.quote || quote == nil {
                    quote = Block(left: boxLeft, count: paragraph.quote)
                }
                content.addAttribute(.quoteBars, value: quote as Any, range: all)
            } else {
                quote = nil
            }
            if let kind = paragraph.box {
                if isBoxStart || box == nil { box = Block(left: 0, box: kind, isFolded: isFolded) }
                content.addAttribute(.box, value: box as Any, range: all)
                if isBoxStart { style.paragraphSpacingBefore += 10 }
                if isFolded || !(next.map { Self.isOneBox(paragraph, $0) } ?? false) {
                    style.paragraphSpacing = paragraph.kind == .code ? 27 : Self.spaceUnderBox
                }
            } else {
                box = nil
            }
            style.headIndent = left
            if let cell = paragraph.cell, let block = tables[cell.table]?.block(cell, line) {
                style.textBlocks = [block]
            } else if width > visibleWidth {
                // Next to a wide table the text still wraps at the edge of the preview.
                style.tailIndent = visibleWidth + style.tailIndent
            }
            content.addAttribute(.paragraphStyle, value: style, range: all)
            content.addAttribute(
                .paragraphKind,
                value: ParagraphKind(paragraphs[index]),
                range: NSRange(location: content.length - 1, length: 1)
            )
            text.append(content)
        }
        return text
    }

    /// Every line of it is still there, but as thin as a hair and without its letters.
    private func folded(_ content: NSMutableAttributedString, _ paragraph: EditedText.Paragraph) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        let all = NSRange(location: 0, length: content.length)
        (style.minimumLineHeight, style.maximumLineHeight) = (0.001, 0.001)
        content.addAttributes([.paragraphStyle: style, .folded: true], range: all)
        content.addAttribute(.paragraphKind, value: ParagraphKind(paragraph), range: NSRange(location: content.length - 1, length: 1))
        return content
    }

    // MARK: Letters

    static func font(_ size: CGFloat, isBold: Bool = false, isItalic: Bool = false, isCode: Bool = false) -> NSFont {
        let font: NSFont =
            isCode
            ? .monospacedSystemFont(ofSize: size - 1.5, weight: isBold ? .semibold : .regular)
            : .systemFont(ofSize: size, weight: isBold ? .semibold : .regular)
        return isItalic
            ? NSFont(
                descriptor: font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.italic)),
                size: font.pointSize
            ) ?? font : font
    }

    /// Many paragraphs have the same few fonts.
    private static var lineHeights: [NSFont: CGFloat] = [:]
    private static func lineHeight(of font: NSFont) -> CGFloat {
        if let height = lineHeights[font] { return height }
        let height = NSLayoutManager().defaultLineHeight(for: font)
        lineHeights[font] = height
        return height
    }

    /// The same color is one object. Otherwise letters that look the same would be drawn as separate pieces.
    private static var textColors: [FormattedText.RGB: NSColor] = [:], backColors: [FormattedText.RGB: NSColor] = [:],
        markedColors: [[FormattedText.RGB]: NSColor] = [:]
    private static func color(
        _ color: FormattedText.RGB,
        _ make: (FormattedText.RGB) -> NSColor,
        _ made: inout [FormattedText.RGB: NSColor]
    ) -> NSColor {
        if let known = made[color] { return known }
        let new = make(color)
        made[color] = new
        return new
    }
    private static var statusColors: [FormattedText.Status: (back: NSColor, text: NSColor)] = [:]
    private static func color(_ color: FormattedText.RGB, on mark: FormattedText.RGB) -> NSColor {
        if let known = markedColors[[color, mark]] { return known }
        let new = FormattedColors.text(color, on: mark)
        markedColors[[color, mark]] = new
        return new
    }

    private static func size(_ paragraph: FormattedText.Paragraph) -> (letters: CGFloat, isBold: Bool) {
        var size: CGFloat = 14
        var isBold = paragraph.cell?.isHeader == true
        if case .heading(let level) = paragraph.kind { (size, isBold) = ([19, 17, 15.5][min(level, 3) - 1], true) }
        if paragraph.cell != nil { size = min(size, 13) }
        return (size, isBold)
    }

    /// No font has a pair of them that look alike, so the view draws them itself.
    static func isCheckbox(_ marker: String) -> Bool { marker == "☐" || marker == "☑" }

    /// How letters of this style look in the paragraph
    func attributes(_ style: FormattedText.Style, in paragraph: FormattedText.Paragraph) -> [NSAttributedString.Key: Any] {
        let (size, isBold) = Self.size(paragraph)
        let isCode = paragraph.kind == .code
        var attributes: [NSAttributedString.Key: Any] = [
            .font: Self.font(
                style.baseline == 0 ? size : size * 0.78,
                isBold: isBold || style.isBold,
                isItalic: style.isItalic,
                isCode: isCode || style.isCode
            ),
            .foregroundColor: paragraph.quote > 0 ? secondary : main, .letters: Letters(style)
        ]
        let isOnColor = style.highlight != nil || paragraph.cell?.fill != nil
        if let highlight = style.highlight, let own = style.color {
            attributes[.foregroundColor] = Self.color(own, on: highlight)
        } else if isOnColor {
            attributes[.foregroundColor] = main
        } else if let own = style.color {
            attributes[.foregroundColor] = Self.color(own, FormattedColors.text, &Self.textColors)
        }
        if style.isUnderlined { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if style.isStruck { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if style.baseline != 0 { attributes[.baselineOffset] = CGFloat(style.baseline) * size * (style.baseline > 0 ? 0.35 : 0.18) }
        if let link = style.link {
            if !isOnColor { attributes[.foregroundColor] = accent }
            attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
            // An address may carry a token, and it is not blurred in a hint.
            if !link.isEmpty, SecretFinder.ranges(in: link, isConcealed: isConcealed).isEmpty { attributes[.toolTip] = link }
        }
        if style.isCode, !isCode { attributes[.inlineCode] = FormattedColors.fill }
        if let status = style.status {
            attributes[.font] = Self.font(size - 1.5, isBold: true)
            let colors = Self.statusColors[status] ?? FormattedColors.status(status)
            Self.statusColors[status] = colors
            (attributes[.foregroundColor], attributes[.status]) = (colors.text, colors.back)
        } else if let highlight = style.highlight {
            attributes[.textMark] = Self.color(highlight, FormattedColors.highlight, &Self.backColors)
        }
        return attributes
    }

    private func letters(_ paragraph: FormattedText.Paragraph, width: CGFloat? = nil) -> NSMutableAttributedString {
        let result = NSMutableAttributedString()
        let size = Self.size(paragraph).letters
        let isCode = paragraph.kind == .code
        if let marker = paragraph.marker {
            result.append(
                NSAttributedString(
                    string: marker + "\t",
                    attributes: [.font: Self.font(size), .foregroundColor: Self.isCheckbox(marker) ? .clear : secondary, .listMarker: true]
                )
            )
        }
        for run in paragraph.runs {
            if let picture = run.picture {
                let indent =
                    CGFloat(paragraph.quote) * Self.quoteStep + CGFloat(paragraph.level) * Self.listStep
                    + (paragraph.marker == nil ? 0 : 12) + (isCode ? 20 : 0) + (paragraph.box == nil ? 0 : Self.boxLeft + Self.boxRight)
                let image = NSMutableAttributedString(attributedString: self.picture(picture, width: (width ?? visibleWidth) - 4 - indent))
                image.addAttribute(.letters, value: Letters(run.style, picture), range: NSRange(location: 0, length: image.length))
                result.append(image)
                continue
            }
            result.append(NSAttributedString(string: run.text, attributes: attributes(run.style, in: paragraph)))
        }
        result.append(
            NSAttributedString(
                string: "\n",
                attributes: [.font: Self.font(size, isCode: isCode), .foregroundColor: paragraph.quote > 0 ? secondary : main]
            )
        )
        return result
    }

    // MARK: Pictures

    /// As in its document, but not wider than its place. The proportions are always the ones of the picture.
    static func size(of picture: FormattedText.Picture, _ facts: PictureFacts, width: CGFloat) -> NSSize {
        let ratio = facts.height / facts.width
        let wanted = picture.width ?? picture.height.map { $0 / ratio } ?? facts.width
        let result = max(min(wanted, width), 1)
        return NSSize(width: result, height: max(result * ratio, 1))
    }

    private func picture(_ picture: FormattedText.Picture, width: CGFloat) -> NSAttributedString {
        guard let key = picture.key, let facts = pictures[key] else { return mark(of: picture, width: width) }
        let name = picture.name ?? l10n("Image")
        let draw = draw
        let image = NSImage(size: Self.size(of: picture, facts, width: width), flipped: true) { area in
            draw(key, area)
            return true
        }
        image.cacheMode = .never
        let attachment = NSTextAttachment()
        attachment.image = image
        attachment.bounds = NSRect(origin: .zero, size: image.size)
        let result = NSMutableAttributedString(attachment: attachment)
        result.addAttributes(
            [.pictureName: name, .pictureID: key, .cursor: NSCursor.pointingHand, .font: Self.font(14)],
            range: NSRange(location: 0, length: result.length)
        )
        if let name = picture.name { result.addAttribute(.toolTip, value: name, range: NSRange(location: 0, length: result.length)) }
        return result
    }

    private func mark(of picture: FormattedText.Picture, width: CGFloat) -> NSAttributedString {
        let name = [picture.name ?? l10n("Image"), picture.host].compactMap(\.self).joined(separator: " · ")
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let label = NSAttributedString(
            string: name,
            attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: secondary, .paragraphStyle: style]
        )
        let sign = NSImage(systemSymbolName: "photo", accessibilityDescription: nil)?.withSymbolConfiguration(
            .init(pointSize: 13, weight: .regular).applying(.init(paletteColors: [secondary]))
        )
        let size = NSSize(width: min(ceil(label.size().width) + 42, max(width, 34)), height: 28)
        let color = secondary
        let image = NSImage(size: size, flipped: true) { area in
            let outline = NSBezierPath(roundedRect: area.insetBy(dx: 0.5, dy: 1.5), xRadius: 7, yRadius: 7)
            outline.setLineDash([3, 2.5], count: 2, phase: 0)
            color.withAlphaComponent(0.6).setStroke()
            outline.stroke()
            if let sign {
                sign.draw(
                    in: NSRect(x: 10, y: (area.height - sign.size.height) / 2, width: sign.size.width, height: sign.size.height),
                    from: .zero,
                    operation: .sourceOver,
                    fraction: 1,
                    respectFlipped: true,
                    hints: nil
                )
            }
            label.draw(
                with: NSRect(x: 33, y: 6, width: area.width - 41, height: 18),
                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine]
            )
            return true
        }
        // The colors follow the theme.
        image.cacheMode = .never
        let attachment = NSTextAttachment()
        attachment.image = image
        attachment.bounds = NSRect(x: 0, y: -9, width: size.width, height: size.height)
        let result = NSMutableAttributedString(attachment: attachment)
        result.addAttributes([.pictureName: name, .toolTip: name, .font: Self.font(14)], range: NSRange(location: 0, length: result.length))
        return result
    }

    // MARK: Tables

    @MainActor
    private final class Table {
        typealias Need = (cell: FormattedText.Cell, wanted: CGFloat, least: CGFloat)

        let table = NSTextTable()
        /// All of them in the order of the text
        private(set) var cells: [FormattedText.Cell] = []
        private var columns: [CGFloat] = []
        private var blocks: [FormattedText.Cell: NSTextTableBlock] = [:]
        /// What the paragraphs of every cell need, so only the changed ones are measured again
        private var needs: [[Int]: Need] = [:]
        var width: CGFloat { columns.reduce(0, +) }

        init() {
            table.hidesEmptyCells = false
            table.layoutAlgorithm = .fixedLayoutAlgorithm
        }

        /// Other rows and columns than before
        func set(_ cells: [FormattedText.Cell], _ paragraphs: [Need], width: CGFloat) {
            let all = Set(cells)
            self.cells = cells
            blocks = blocks.filter { all.contains($0.key) }
            needs = [:]
            _ = fit(paragraphs, width: width)
        }

        /// Columns get what their text needs. If there is too little space, long texts wrap, but words stay whole.
        /// - Parameter cells: all paragraphs of the changed cells
        func fit(_ cells: [Need], width: CGFloat) -> Bool {
            let extra = 2 * padding.width + border
            for place in Set(cells.map { [$0.cell.row, $0.cell.column] }) { needs[place] = nil }
            for (cell, wanted, least) in cells {
                let place = [cell.row, cell.column]
                let old = needs[place]
                needs[place] = (
                    cell, max(old?.wanted ?? 24, min(wanted + extra + 1, 320)), max(old?.least ?? 24, min(least + extra + 1, 180))
                )
            }
            let count = needs.values.map { $0.cell.column + $0.cell.columns }.max() ?? 1
            var wanted = [CGFloat](repeating: 24, count: count)
            var least = [CGFloat](repeating: 24, count: count)
            for need in needs.values where need.cell.columns == 1 {
                wanted[need.cell.column] = max(wanted[need.cell.column], need.wanted)
                least[need.cell.column] = max(least[need.cell.column], need.least)
            }
            let old = columns
            let all = wanted.reduce(0, +)
            let smallest = least.reduce(0, +)
            if all <= width {
                columns = wanted.map { $0 * width / all }
            } else if smallest <= width {
                let free = width - smallest
                let need = zip(wanted, least).reduce(0) { $0 + max($1.0 - $1.1, 0) }
                columns = zip(wanted, least).map { $1 + (need > 0 ? free * max($0 - $1, 0) / need : 0) }
            } else {
                columns = zip(wanted, least).map { max($1, min($0, 140)) }
            }
            if old.count == columns.count, zip(old, columns).allSatisfy({ abs($0 - $1) < 0.5 }) {
                columns = old
                return false
            }
            table.numberOfColumns = count
            table.setContentWidth(columns.reduce(0, +), type: .absoluteValueType)
            // The same objects stay: a taken back change may still have them.
            for (cell, block) in blocks { block.setContentWidth(self.width(of: cell), type: .absoluteValueType) }
            return true
        }

        /// The place for the text of a cell
        func width(of cell: FormattedText.Cell) -> CGFloat {
            columns[cell.column..<min(cell.column + cell.columns, columns.count)].reduce(0, +) - 2 * padding.width
                - (cell.column == 0 ? 2 : 1) * border
        }

        static func longestWord(_ text: NSAttributedString) -> CGFloat {
            let string = text.string as NSString
            var longest = NSRange()
            var place = 0
            while place < string.length {
                let end = string.rangeOfCharacter(
                    from: .whitespacesAndNewlines,
                    range: NSRange(location: place, length: string.length - place)
                )
                let stop = end.location == NSNotFound ? string.length : end.location
                if stop - place > longest.length { longest = NSRange(location: place, length: stop - place) }
                place = stop + 1
            }
            return longest.length == 0 ? 0 : ceil(text.attributedSubstring(from: longest).size().width)
        }

        /// All paragraphs of a cell share it.
        func block(_ cell: FormattedText.Cell, _ line: NSColor) -> NSTextTableBlock {
            if let block = blocks[cell] { return block }
            let block = CellBlock(
                table: table,
                startingRow: cell.row,
                rowSpan: cell.rows,
                startingColumn: cell.column,
                columnSpan: cell.columns
            )
            block.setContentWidth(width(of: cell), type: .absoluteValueType)
            // Every line is drawn once.
            block.setWidth(border, type: .absoluteValueType, for: .border, edge: .maxX)
            block.setWidth(border, type: .absoluteValueType, for: .border, edge: .maxY)
            if cell.row == 0 { block.setWidth(border, type: .absoluteValueType, for: .border, edge: .minY) }
            if cell.column == 0 { block.setWidth(border, type: .absoluteValueType, for: .border, edge: .minX) }
            block.setWidth(padding.width, type: .absoluteValueType, for: .padding, edge: .minX)
            block.setWidth(padding.width, type: .absoluteValueType, for: .padding, edge: .maxX)
            block.setWidth(padding.height, type: .absoluteValueType, for: .padding, edge: .minY)
            block.setWidth(padding.height, type: .absoluteValueType, for: .padding, edge: .maxY)
            block.setBorderColor(line)
            block.verticalAlignment = .topAlignment
            block.backgroundColor = cell.fill.map(FormattedColors.back) ?? (cell.isHeader ? FormattedColors.fill : nil)
            blocks[cell] = block
            return block
        }
    }
}
