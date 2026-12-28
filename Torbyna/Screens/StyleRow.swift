import AppKit
import SwiftUI
import TorbynaCore

/// The styles of a text, in the place of the header while the cursor is in the text. It stands exactly beside the search field.
struct StyleRow: View {
    static let height: CGFloat = 34

    let model: PanelModel
    let moreAnchor: MenuAnchor
    @State private var paragraphAnchor = MenuAnchor()
    @State private var listAnchor = MenuAnchor()
    @State private var colorAnchor = MenuAnchor()
    @State private var alignmentAnchor = MenuAnchor()
    @State private var opened: StyleControl?

    private var styles: StyleControls { model.styles }
    private var state: StyleState { styles.state }
    private var l10n: L10n { model.l10n }

    var body: some View {
        Group { if model.isWholePanel { wholeRow } else { row } }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("Styles"))
    }

    /// Every group on the whole panel has a box of its own.
    private var wholeRow: some View {
        GeometryReader { place in
            let groups = StyleControl.wholeGroups(place.size.width, paragraphWidth: Self.paragraphWidth(l10n))
            HStack(spacing: StyleControl.wholeGap) {
                ForEach(groups, id: \.self) { group in
                    if group == [.whole] { Spacer(minLength: 0) }
                    HStack(spacing: 0) { ForEach(group, id: \.self) { button($0, hasName: true) } }
                        .padding(StyleControl.margin)
                        .fieldBox(radius: .capsule(height: Self.height, solid: 9))
                }
            }
            .onAppear { connect(groups.flatMap(\.self)) }
            .onChange(of: groups) { connect(groups.flatMap(\.self)) }
        }
        .frame(height: Self.height)
    }

    private var row: some View {
        GeometryReader { place in
            let (controls, hasName) = StyleControl.fitting(place.size.width, paragraphWidth: Self.paragraphWidth(l10n))
            HStack(spacing: 0) {
                ForEach(Array(controls.enumerated()), id: \.element) { index, control in
                    if index > 0, controls[index - 1].group != control.group {
                        // The last group stands at the right edge.
                        if control.group == StyleControl.more.group { Spacer(minLength: 0) } else { divider }
                    }
                    button(control, hasName: hasName)
                }
            }
            .padding(.horizontal, StyleControl.margin)
            .frame(width: place.size.width, height: Self.height)
            .onAppear { connect(controls) }
            .onChange(of: controls) { connect(controls) }
        }
        .frame(height: Self.height)
        .fieldBox(radius: .capsule(height: Self.height, solid: 9))
    }

    private var divider: some View { Theme.line.frame(width: 1, height: 16).padding(.horizontal, 3).accessibilityHidden(true) }

    private func connect(_ controls: [StyleControl]) {
        styles.visible = controls
        styles.press = press
    }

    // MARK: Buttons

    @ViewBuilder private func button(_ control: StyleControl, hasName: Bool) -> some View {
        let isActive = isActive(control)
        let isEnabled = isEnabled(control)
        Button {
            press(control)
        } label: {
            label(control, hasName: hasName).foregroundStyle(isActive || isOpened(control) ? Theme.accent : Theme.text)
        }
        .buttonStyle(
            QuietButtonStyle(
                fill: isOpened(control) ? PanelFill(Theme.pressed) : isActive ? Theme.selection : .clear,
                radius: .capsule(height: 28, solid: 6)
            )
        )
        .focusRing(styles.cursor == control, radius: .capsule(height: 28, solid: 6))
        .disabled(!isEnabled)
        .background { if let anchor = anchor(control) { MenuAnchorView(anchor: anchor) } }
        .help(Text(verbatim: [title(control), key(control)].compactMap(\.self).joined(separator: " ")))
        .accessibilityLabel(Text(verbatim: control == .paragraph ? l10n(state.kind.name) : title(control)))
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private func key(_ control: StyleControl) -> String? {
        switch control {
        case .link: "⌘K"
        case .whole: "⌃⌘F"
        case .undo: "⌘Z"
        case .redo: "⇧⌘Z"
        default: command(control)?.key?.title
        }
    }

    private func isOpened(_ control: StyleControl) -> Bool { opened == control || control == .link && styles.link != nil }

    @ViewBuilder private func label(_ control: StyleControl, hasName: Bool) -> some View {
        switch control {
        case .paragraph:
            HStack(spacing: 5) {
                if hasName {
                    Text(verbatim: l10n(state.kind.name)).font(.system(size: 13)).foregroundStyle(Theme.text).lineLimit(1).frame(
                        maxWidth: .infinity,
                        alignment: .leading
                    )
                } else {
                    Self.sign(of: state.kind)
                }
                arrow
            }
            .padding(.leading, hasName ? 9 : 6)
            .padding(.trailing, hasName ? 8 : 6)
            .frame(width: hasName ? Self.paragraphWidth(l10n) : StyleControl.signWidth, height: StyleControl.button)
        case .lists:
            HStack(spacing: 3) {
                Image(systemName: (state.list ?? .dots).symbol).font(.system(size: 13))
                arrow
            }
            .frame(width: StyleControl.menuButton, height: StyleControl.button)
        case .colors:
            VStack(spacing: 1.5) {
                Image(systemName: "character").font(.system(size: 12, weight: .medium))
                RoundedRectangle(cornerRadius: 1).fill(state.color.map { Color(nsColor: FormattedColors.text($0)) } ?? Theme.text).frame(
                    width: 14,
                    height: 3
                )
            }
            .frame(width: StyleControl.button, height: StyleControl.button)
        default:
            Image(systemName: symbol(control)).font(.system(size: 13, weight: .medium)).frame(
                width: StyleControl.button,
                height: StyleControl.button
            )
        }
    }

    private var arrow: some View { Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)) }

    @ViewBuilder static func sign(of kind: StyleState.Kind) -> some View {
        switch kind {
        case .heading(let level): Text(verbatim: "H\(level)").font(.system(size: 13, weight: .semibold))
        case .body: Image(systemName: "paragraphsign").font(.system(size: 13))
        case .quote: Image(systemName: "text.quote").font(.system(size: 13))
        case .code: Image(systemName: "curlybraces").font(.system(size: 13))
        case .line: Image(systemName: "minus").font(.system(size: 13))
        case .table: Image(systemName: "tablecells").font(.system(size: 13))
        case .image: Image(systemName: "photo").font(.system(size: 13))
        }
    }

    /// The same for every style, so nothing moves when the cursor goes through the text.
    static func paragraphWidth(_ l10n: L10n) -> CGFloat {
        let kinds: [StyleState.Kind] = [.body, .heading(1), .quote, .code, .line, .table, .image]
        let font = NSFont.systemFont(ofSize: 13)
        let longest = kinds.map { (l10n($0.name) as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        return max(112, (longest + 9 + 5 + 10 + 8).rounded(.up))
    }

    private func symbol(_ control: StyleControl) -> String {
        switch control {
        case .mark(let mark): mark.symbol
        case .link: "link"
        case .highlight: "highlighter"
        case .list(let kind): kind.symbol
        case .alignment: state.alignment.symbol
        case .clear: "eraser"
        case .indent: "increase.indent"
        case .outdent: "decrease.indent"
        case .table: "tablecells"
        case .line: "minus"
        case .undo: "arrow.uturn.backward"
        case .redo: "arrow.uturn.forward"
        case .whole: model.isWholePanel ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
        default: "ellipsis"
        }
    }

    private func title(_ control: StyleControl) -> String {
        switch control {
        case .paragraph: l10n(state.kind == .table ? "Table" : state.kind == .image ? "Image" : "Paragraph Style")
        case .link: l10n(state.isLink ? "Edit Link" : "Add Link")
        case .lists: l10n("List")
        case .colors: l10n("Colors")
        case .alignment: l10n("Alignment")
        case .more: l10n("More")
        case .undo: l10n("Undo")
        case .redo: l10n("Redo")
        case .whole: l10n(model.isWholePanel ? "Back to the Column" : "Whole Panel")
        default: command(control).map { l10n($0.name) } ?? ""
        }
    }

    /// What a control without a menu does
    private func command(_ control: StyleControl) -> TextCommand? {
        switch control {
        case .mark(let mark): .mark(mark)
        case .highlight: .highlight(state.highlight == nil ? StylePalette.highlight : nil)
        case .list(let kind): .list(kind)
        case .clear: .clear
        case .indent: .indent
        case .outdent: .outdent
        case .table: .insertTable
        case .line: .line
        default: nil
        }
    }

    private func isActive(_ control: StyleControl) -> Bool {
        switch control {
        case .mark(let mark): state.marks.contains(mark)
        case .link: state.isLink
        case .highlight: state.highlight != nil
        case .list(let kind): state.list == kind
        case .lists: state.list != nil
        case .colors: state.color != nil
        case .alignment: state.alignment != .natural
        case .whole: model.isWholePanel
        case .paragraph, .clear, .more, .indent, .outdent, .table, .line, .undo, .redo: false
        }
    }

    private func isEnabled(_ control: StyleControl) -> Bool {
        switch control {
        case .mark(.bold): state.hasStyles && state.canBeBold
        case .mark, .link, .highlight, .colors, .alignment: state.hasStyles
        case .list, .lists: state.canBeBlock && state.kind != .code && state.kind != .line
        case .indent, .outdent: state.list != nil
        case .table: state.canBeBlock && state.table == nil
        case .line: state.canBeBlock
        case .undo: styles.steps.canUndo
        case .redo: styles.steps.canRedo
        case .clear: state.kind != .image
        case .paragraph, .more, .whole: true
        }
    }

    private func anchor(_ control: StyleControl) -> MenuAnchor? {
        switch control {
        case .paragraph: paragraphAnchor
        case .lists: listAnchor
        case .colors: colorAnchor
        case .alignment: alignmentAnchor
        case .more: moreAnchor
        default: nil
        }
    }

    private func press(_ control: StyleControl) {
        guard isEnabled(control) else { return }
        switch control {
        case .link: return styles.openLink()
        case .undo: return styles.undo()
        case .redo: return styles.redo()
        case .whole:
            Task { await model.toggleWholePanel() }
            return
        default: break
        }
        if let command = command(control) { return styles.perform(command) }
        guard let anchor = anchor(control) else { return }
        opened = control
        // The button has to be drawn as pressed first.
        DispatchQueue.main.async {
            anchor.open(menu(control))
            opened = nil
        }
    }

    // MARK: Menus

    private func menu(_ control: StyleControl) -> ActionMenu {
        switch control {
        case .paragraph: paragraphMenu()
        case .lists: listMenu()
        case .colors: colorMenu()
        case .alignment: alignmentMenu()
        default: moreMenu()
        }
    }

    private func add(_ command: TextCommand, to menu: ActionMenu, isOn: Bool = false, isEnabled: Bool = true, font: NSFont? = nil) {
        menu.add(
            l10n(command.name),
            key: command.key?.key ?? "",
            modifiers: command.key?.modifiers ?? [],
            isOn: isOn,
            isEnabled: isEnabled,
            font: font
        ) { styles.perform(command) }
    }

    private func paragraphMenu() -> ActionMenu {
        let menu = ActionMenu()
        if state.kind == .image {
            menu.addPicture(canEnlarge: styles.canEnlargePicture, l10n) {
                styles.enlargePicture()
            } delete: {
                styles.deletePicture()
            } perform: {
                styles.perform($0)
            }
            return menu
        }
        if state.kind == .table, let table = state.table {
            menu.addTable(table, l10n) { styles.perform($0) }
            return menu
        }
        add(.body, to: menu, isOn: state.kind == .body)
        for (level, size) in [(1, 19.0), (2, 17.0), (3, 15.5)] {
            add(
                .heading(level),
                to: menu,
                isOn: state.kind == .heading(level),
                isEnabled: state.canBeBlock,
                font: .systemFont(ofSize: size, weight: .bold)
            )
        }
        menu.addItem(.separator())
        add(.quote, to: menu, isOn: state.kind == .quote)
        add(.code, to: menu, isOn: state.kind == .code, isEnabled: state.canBeBlock)
        menu.addItem(.separator())
        let isInFold = state.box == .title || state.box == .inside
        menu.add(l10n("Panel"), submenu: panelMenu(), isEnabled: state.canBeBlock && !isInFold)
        add(.fold, to: menu, isOn: isInFold, isEnabled: state.canBeBlock && (state.box == nil || isInFold))
        return menu
    }

    private func panelMenu() -> ActionMenu {
        let menu = ActionMenu()
        for panel in FormattedText.Panel.allCases {
            let sign = NSImage(systemSymbolName: panel.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(
                .init(paletteColors: [FormattedColors.panel(panel).sign])
            )
            menu.add(l10n(panel.name), isOn: state.box == .panel(panel), image: sign) {
                styles.perform(.panel(state.box == .panel(panel) ? nil : panel))
            }
        }
        menu.addItem(.separator())
        menu.add(l10n(TextCommand.panel(nil).name), isEnabled: state.box != nil) { styles.perform(.panel(nil)) }
        return menu
    }

    private func statusMenu() -> ActionMenu {
        let menu = ActionMenu()
        for status in FormattedText.Status.allCases {
            menu.add(l10n(status.name), isOn: state.status == status, image: Self.pill(status)) {
                styles.perform(.status(state.status == status ? nil : status))
            }
        }
        menu.addItem(.separator())
        menu.add(l10n(TextCommand.status(nil).name), isEnabled: state.status != nil) { styles.perform(.status(nil)) }
        return menu
    }

    private static func pill(_ status: FormattedText.Status) -> NSImage {
        NSImage(size: NSSize(width: 20, height: 14), flipped: false) { area in
            let colors = FormattedColors.status(status)
            colors.back.setFill()
            NSBezierPath(roundedRect: area.insetBy(dx: 0, dy: 1), xRadius: 4, yRadius: 4).fill()
            colors.text.setFill()
            NSBezierPath(roundedRect: NSRect(x: 5, y: area.midY - 1, width: 10, height: 2), xRadius: 1, yRadius: 1).fill()
            return true
        }
    }

    private func listMenu() -> ActionMenu {
        let menu = ActionMenu()
        let isEnabled = isEnabled(.lists)
        for kind in [ListKind.dots, .numbers, .tasks] { add(.list(kind), to: menu, isOn: state.list == kind, isEnabled: isEnabled) }
        add(.noList, to: menu, isEnabled: state.list != nil)
        menu.addItem(.separator())
        add(.indent, to: menu, isEnabled: state.list != nil)
        add(.outdent, to: menu, isEnabled: state.list != nil)
        menu.addItem(.separator())
        add(.done, to: menu, isOn: state.isDone, isEnabled: state.list == .tasks)
        return menu
    }

    private func colorMenu() -> ActionMenu {
        let menu = ActionMenu()
        menu.addItem(.sectionHeader(title: l10n("Text Color")))
        menu.add(l10n("Default"), isOn: state.color == nil, image: Self.swatch(nil, isText: true)) { styles.perform(.color(nil)) }
        for (name, color) in StylePalette.colors {
            menu.add(l10n(name), isOn: state.color == color, image: Self.swatch(color, isText: true)) { styles.perform(.color(color)) }
        }
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: l10n("Highlight")))
        menu.add(l10n("No Highlight"), isOn: state.highlight == nil, image: Self.swatch(nil, isText: false)) {
            styles.perform(.highlight(nil))
        }
        for (name, color) in StylePalette.highlights {
            menu.add(l10n(name), isOn: state.highlight == color, image: Self.swatch(color, isText: false)) {
                styles.perform(.highlight(color))
            }
        }
        return menu
    }

    /// A letter in its color, or a filled circle
    static func swatch(_ color: FormattedText.RGB?, isText: Bool) -> NSImage {
        NSImage(size: NSSize(width: 16, height: 16), flipped: false) { area in
            if isText {
                let text = NSAttributedString(
                    string: "A",
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 14, weight: .semibold),
                        .foregroundColor: color.map(FormattedColors.text) ?? .labelColor
                    ]
                )
                let size = text.size()
                text.draw(at: NSPoint(x: area.midX - size.width / 2, y: area.midY - size.height / 2))
            } else {
                let circle = NSBezierPath(ovalIn: area.insetBy(dx: 1.5, dy: 1.5))
                if let color {
                    FormattedColors.highlight(color).setFill()
                    circle.fill()
                }
                NSColor.tertiaryLabelColor.setStroke()
                circle.stroke()
            }
            return true
        }
    }

    private func alignmentMenu() -> ActionMenu {
        let menu = ActionMenu()
        for alignment in [FormattedText.Alignment.natural, .center, .right] {
            menu.add(
                l10n(TextCommand.align(alignment).name),
                isOn: state.alignment == alignment,
                isEnabled: state.hasStyles,
                image: NSImage(systemSymbolName: alignment.symbol, accessibilityDescription: nil)
            ) { styles.perform(.align(alignment)) }
        }
        return menu
    }

    private func moreMenu() -> ActionMenu {
        let menu = ActionMenu()
        let visible = styles.visible
        if !visible.contains(.undo) {
            menu.add(l10n("Undo"), key: "z", modifiers: .command, isEnabled: styles.canUndo) { styles.undo() }
            menu.add(l10n("Redo"), key: "z", modifiers: [.shift, .command], isEnabled: styles.canRedo) { styles.redo() }
            menu.addItem(.separator())
        }
        // What the row has no room for
        for mark in [TextMark.italic, .underlined, .struck, .code] where !visible.contains(.mark(mark)) {
            add(.mark(mark), to: menu, isOn: state.marks.contains(mark), isEnabled: state.hasStyles)
        }
        for mark in [TextMark.above, .below] { add(.mark(mark), to: menu, isOn: state.marks.contains(mark), isEnabled: state.hasStyles) }
        if !visible.contains(.highlight), let command = command(.highlight) {
            add(command, to: menu, isOn: state.highlight != nil, isEnabled: state.hasStyles)
        }
        menu.add(l10n("Status"), submenu: statusMenu(), isEnabled: state.canBeStatus)
        if !visible.contains(.colors) { menu.add(l10n("Colors"), submenu: colorMenu(), isEnabled: state.hasStyles) }
        if !visible.contains(.lists), !visible.contains(.list(.dots)) {
            menu.add(l10n("List"), submenu: listMenu(), isEnabled: isEnabled(.lists))
        }
        if !visible.contains(.alignment) { menu.add(l10n("Alignment"), submenu: alignmentMenu(), isEnabled: state.hasStyles) }
        menu.addItem(.separator())
        if visible.contains(.list(.dots)) {
            if !visible.contains(.indent) {
                for command in [TextCommand.indent, .outdent] { add(command, to: menu, isEnabled: state.list != nil) }
            }
            add(.done, to: menu, isOn: state.isDone, isEnabled: state.list == .tasks)
            menu.addItem(.separator())
        }
        if !visible.contains(.table) { add(.insertTable, to: menu, isEnabled: isEnabled(.table)) }
        if !visible.contains(.line) { add(.line, to: menu, isEnabled: state.canBeBlock) }
        add(.moveUp, to: menu)
        add(.moveDown, to: menu)
        menu.addItem(.separator())
        if !visible.contains(.clear) { add(.clear, to: menu, isEnabled: isEnabled(.clear)) }
        menu.add(l10n("Find and Replace"), key: "f", modifiers: [.option, .command]) { Task { await model.perform(.openFind) } }
        menu.add(l10n("Copy as Markdown"), key: "c", modifiers: [.shift, .command], isEnabled: model.isStyled) {
            Task { await model.perform(.copyOtherForm) }
        }
        if let lengths = styles.countNow() {
            menu.addItem(.separator())
            menu.add(l10n.lengths(lengths), isEnabled: false) {}
        }
        return menu
    }
}
