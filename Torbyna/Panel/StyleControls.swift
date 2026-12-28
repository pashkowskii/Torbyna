import AppKit
import Observation
import TorbynaCore

/// Connects the row of styles, its menus and keys with the text view that has the cursor.
@MainActor @Observable
final class StyleControls {
    /// What the selected letters and paragraphs have
    private(set) var state = StyleState()
    /// What ⌘Z and ⇧⌘Z can do in the text
    private(set) var steps = Steps()
    struct Steps: Equatable { var canUndo = false, canRedo = false }
    /// How long the text and the selected part of it are. Counted when the typing rests.
    private(set) var lengths: Lengths?
    struct Lengths: Equatable { var text: TextLength, selected: TextLength? }
    @ObservationIgnored private var counting: Task<Void, Never>?
    /// Only the whole panel shows them all the time.
    @ObservationIgnored var showsLengths = false { didSet { if showsLengths != oldValue { countLetters() } } }
    /// The control that ⌃Tab went to. `nil` while the keys belong to the text.
    private(set) var cursor: StyleControl?
    /// What the row has room for now, from left to right
    @ObservationIgnored var visible: [StyleControl] = []
    /// What a control does when it is pressed. The row knows where its menus open.
    @ObservationIgnored var press: (StyleControl) -> Void = { _ in }
    /// The field for the address of a link
    private(set) var link: LinkField?
    /// The keys go to the field of a link or come back.
    @ObservationIgnored var onLink: (LinkField?) -> Void = { _ in }
    @ObservationIgnored var hidesSecrets: () -> Bool = { true }
    /// A plain text needs a view that can show styles. `false` if it cannot get one.
    @ObservationIgnored var onFirstStyle: () -> Bool = { false }

    @ObservationIgnored private weak var editor: FormattedEditor?
    @ObservationIgnored private weak var plain: NSTextView?
    /// What a plain text gets as soon as another view shows it
    private enum FirstStyle {
        case command(TextCommand)
        case link
        case address(String)
        case content(PastedContent)
    }
    @ObservationIgnored private var waiting: (action: FirstStyle, selection: NSRange)?

    // MARK: Views

    /// The view of a formatted text has the cursor.
    func connect(_ view: FormattedEditor) {
        guard editor !== view else { return }
        (editor, plain) = (view, nil)
        update(from: view)
        countSteps()
        if let waiting {
            self.waiting = nil
            // The view is in the middle of its update.
            Task { @MainActor [weak self, weak view] in
                guard let self, let view else { return }
                view.setSelectedRange(waiting.selection)
                view.startStep()
                switch waiting.action {
                case .command(let command): view.perform(command)
                case .link: openLink()
                case .address(let address):
                    view.setLink(address, at: .init(selection: view.textSelection), name: "Add Link", isPasted: true)
                case .content(let content): view.insert(content)
                }
            }
        } else {
            view.announce([view.l10n("Styles"), state.spoken(view.l10n)].joined(separator: ": "))
        }
    }

    /// The view of a plain text has the cursor.
    func connect(plain view: NSTextView) {
        guard plain !== view else { return }
        (plain, editor, waiting) = (view, nil, nil)
        countSteps()
        if state != StyleState() { state = StyleState() }
    }

    func disconnect() {
        (editor, plain, waiting) = (nil, nil, nil)
        counting?.cancel()
        if lengths != nil { lengths = nil }
        forgetLink()
        if cursor != nil { cursor = nil }
    }

    /// The text has changed or a step was taken back.
    func countSteps() {
        countLetters()
        // The step is counted only after the key press that made it, and the view may be in the middle of its update.
        Task { @MainActor [weak self] in
            guard let self else { return }
            let new = Steps(canUndo: canUndo, canRedo: canRedo)
            if new != steps { steps = new }
        }
    }

    private func countLetters() {
        guard showsLengths else { return }
        counting?.cancel()
        counting = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let letters = self?.letters else { return }
            // Words of a long text take a while.
            let new = await Task.detached { Lengths(text: TextLength(letters.all), selected: letters.selected.map { TextLength($0) }) }
                .value
            if !Task.isCancelled, let self, lengths != new { lengths = new }
        }
    }

    private var letters: (all: String, selected: String?)? {
        if let editor {
            return (editor.plainLetters(), editor.selectedRange().length > 0 ? editor.plainLetters(in: editor.textSelection) : nil)
        }
        return plain.map { ($0.string, $0.selectedRange().length > 0 ? ($0.string as NSString).substring(with: $0.selectedRange()) : nil) }
    }

    /// For the menu, which is made at this moment
    func countNow() -> Lengths? { letters.map { Lengths(text: TextLength($0.all), selected: $0.selected.map { TextLength($0) }) } }

    func update(from view: FormattedEditor) {
        guard view === editor else { return }
        countSteps()
        let new = view.styleState
        let old = state
        guard new != old else { return }
        state = new
        // Two pictures one after another are two things.
        if new.kind == .image {
            return view.announce(
                [view.edited.picture(in: view.textSelection)?.name, new.block(view.l10n)].compactMap(\.self).joined(separator: ", ")
            )
        }
        if new.kind != old.kind || new.list != old.list || new.list != nil && new.level != old.level { view.announce(new.block(view.l10n)) }
    }

    // MARK: Actions

    func perform(_ command: TextCommand) {
        if let editor { return editor.perform(command) }
        guard let plain, !plain.hasMarkedText(), waiting == nil else { return }
        // Nothing of it changes a text that is plain already.
        switch command {
        case .clear, .body, .noList, .indent, .outdent, .done, .align(.natural), .color(nil), .highlight(nil), .panel(nil), .status(nil),
            .table:
            return
        default: wait(with: .command(command), for: plain)
        }
    }

    private func wait(with action: FirstStyle, for plain: NSTextView) {
        // The other view has one letter for a line break of Windows.
        let text = plain.string as NSString
        let range = plain.selectedRange()
        func place(_ location: Int) -> Int { location - text.substring(to: min(location, text.length)).utf16Count(of: "\r\n") }
        waiting = (action, NSRange(location: place(range.location), length: place(NSMaxRange(range)) - place(range.location)))
        if !onFirstStyle() { waiting = nil }
    }

    /// ⌘V in a plain text. Only something with styles makes a formatted text out of it.
    /// - Returns: `false` if it has to be pasted the usual way.
    func paste(_ pasteboard: NSPasteboard) -> Bool {
        guard let plain, !plain.hasMarkedText(), waiting == nil else { return false }
        let selected = (plain.string as NSString).substring(with: plain.selectedRange())
        if selected.contains(where: { !$0.isWhitespace }), LinkAddress.pasted(selected) == nil,
            let address = PastedContent.address(in: pasteboard)
        {
            wait(with: .address(address), for: plain)
            return waiting != nil
        }
        switch PastedContent.read(pasteboard, isPlain: false) {
        case .styled(let text):
            wait(with: .content(.styled(text)), for: plain)
            return waiting != nil
        // Names of files are not always on the pasteboard as a text.
        case .plain(let text) where pasteboard.string(forType: .string) == nil:
            plain.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
            return true
        case .plain, .refused, nil: return false
        }
    }

    var canInsert: Bool { editor != nil || plain != nil }

    /// The content of another item at the cursor
    /// - Returns: `false` if there is no text that can take it
    func insert(_ content: PastedContent) -> Bool {
        if let editor {
            editor.startStep()
            // Code has no pictures, only letters.
            if case .styled(let text) = content, editor.edited.isPlainPlace(editor.textSelection.start) {
                guard text.pictures.isEmpty else { return false }
                editor.insert(.plain(text.plainString))
            } else {
                editor.insert(content)
            }
            return true
        }
        guard let plain, !plain.hasMarkedText(), waiting == nil else { return false }
        if case .plain(let text) = content {
            plain.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        } else {
            wait(with: .content(content), for: plain)
        }
        return true
    }

    /// ⌘J in a formatted view. `false` if there is none with the cursor.
    func replaceAll(with text: FormattedText, name: LocalizedStringResource) -> Bool? {
        editor.map { $0.replaceAll(with: text, name: $0.l10n(name)) }
    }

    func enlargePicture() { if let editor, let picture = editor.selectedPicture { editor.enlarge(picture) } }
    var canEnlargePicture: Bool { editor.flatMap { editor in editor.selectedPicture.map(editor.canEnlarge) } ?? false }
    func deletePicture() { editor?.deleteBackward(nil) }

    /// Esc lets go of a chosen row or column first.
    var hasChosenLine: Bool { editor?.chosenLine != nil }
    func forgetChosenLine() { editor?.choose(nil) }

    /// ⇧Enter on the whole panel: a new line in the same paragraph
    func breakLine() { (editor ?? plain)?.insertNewlineIgnoringFieldEditor(nil) }

    /// Where the user is in the text now
    var textReturn: TextReturn? {
        guard let view = (editor ?? plain) as? CodeTextView else { return nil }
        return TextReturn(selection: view.selectedRange(), place: view.readingPlace())
    }

    // MARK: Link

    func openLink() {
        guard link == nil else { return }
        guard let editor else {
            if let plain, !plain.hasMarkedText(), waiting == nil { wait(with: .link, for: plain) }
            return
        }
        guard let (place, line) = editor.findLink() else { return NSSound.beep() }
        // It is seen what becomes a link.
        if place.address == nil { editor.showLinkWords(place) }
        leaveRow()
        link = LinkField(place, line: line, hidesSecrets: hidesSecrets(), isConcealed: editor.isConcealed)
        onLink(link)
    }

    /// Enter in the field
    func confirmLink() {
        guard let link else { return }
        switch link.answer() {
        case .close: closeLink()
        case .remove: removeLink()
        case .link(let address):
            closeLink()
            editor?.setLink(address, at: link.place, name: link.isNew ? "Add Link" : "Edit Link")
        case .wrong: if let editor { editor.announce(editor.l10n("This is not an address")) }
        }
    }

    func chooseLink(_ index: Int) {
        guard let link, link.recent.indices.contains(index) else { return }
        closeLink()
        editor?.setLink(link.recent[index].address, at: link.place, name: "Add Link")
    }

    func removeLink() {
        guard let link else { return }
        closeLink()
        editor?.setLink(nil, at: link.place, name: "Remove Link")
    }

    func closeLink() {
        guard link != nil else { return }
        editor?.hideLinkWords()
        link = nil
        onLink(nil)
    }

    /// The text of the link is gone.
    func forgetLink() { if link != nil { link = nil } }

    var canUndo: Bool { editor?.canUndo ?? plain?.undoManager?.canUndo ?? false }
    var canRedo: Bool { editor?.canRedo ?? plain?.undoManager?.canRedo ?? false }
    func undo() { if let editor { editor.takeBack() } else { plain?.undoManager?.undo() } }
    func redo() { if let editor { editor.repeatAgain() } else { plain?.undoManager?.redo() } }

    // MARK: Keyboard

    func enterRow() { cursor = visible.first }
    func leaveRow() { if cursor != nil { cursor = nil } }

    func move(by offset: Int) {
        guard let cursor, let index = visible.firstIndex(of: cursor) else { return enterRow() }
        self.cursor = visible[min(max(index + offset, 0), visible.count - 1)]
    }

    func pressCursor() { if let cursor { press(cursor) } }
}

extension String {
    fileprivate func utf16Count(of part: String) -> Int { components(separatedBy: part).count - 1 }
}

/// Everything that can be in the row
enum StyleControl: Hashable {
    case paragraph
    case mark(TextMark)
    case link, highlight, colors
    case list(ListKind)
    case lists
    case alignment, clear, more
    /// The button of the whole panel, there and back
    case whole
    /// Only on the whole panel
    case indent, outdent, table, line, undo, redo
}

extension StyleControl {
    /// What fits into this width. Whatever is left out is in "More".
    /// - Parameter paragraphWidth: the first control with the longest name
    static func fitting(_ width: CGFloat, paragraphWidth: CGFloat) -> (controls: [StyleControl], hasName: Bool) {
        let lists: [StyleControl] = [.list(.dots), .list(.numbers), .list(.tasks)]
        var controls: [StyleControl] =
            [.paragraph, .mark(.bold), .mark(.italic), .mark(.underlined), .mark(.struck), .mark(.code), .link, .highlight, .colors] + lists
            + [.alignment, .clear, .more, .whole]
        var hasName = true
        func isEnough() -> Bool { Self.width(controls, hasName ? paragraphWidth : signWidth) <= width }
        // What gives way first
        let steps: [() -> Void] = [
            { controls.removeAll { $0 == .alignment } }, { controls.removeAll { $0 == .colors } },
            { controls.removeAll { $0 == .highlight } }, { controls.removeAll { $0 == .mark(.underlined) } },
            { controls.removeAll { $0 == .mark(.struck) } },
            { controls = controls.flatMap { $0 == lists[0] ? [.lists] : lists.contains($0) ? [] : [$0] } },
            { controls.removeAll { $0 == .mark(.code) } }, { controls.removeAll { $0 == .clear } },
            { controls.removeAll { $0 == .mark(.italic) } }, { controls.removeAll { $0 == .lists } }, { hasName = false }
        ]
        for step in steps where !isEnough() { step() }
        return (controls, hasName)
    }

    /// Letters, lists and the rest are apart.
    var group: Int {
        switch self {
        case .paragraph: 0
        case .mark, .link, .highlight, .colors: 1
        case .list, .lists, .alignment: 2
        case .clear, .more, .whole: 3
        case .indent, .outdent: 2
        case .table, .line: 3
        case .undo, .redo: 4
        }
    }

    /// The groups on the whole panel from left to right. The last one stands alone at the right edge.
    static func wholeGroups(_ width: CGFloat, paragraphWidth: CGFloat) -> [[StyleControl]] {
        var groups: [[StyleControl]] = [
            [.paragraph], [.mark(.bold), .mark(.italic), .mark(.underlined), .mark(.struck), .mark(.code), .highlight, .colors, .link],
            [.list(.dots), .list(.numbers), .list(.tasks), .outdent, .indent, .alignment], [.table, .line, .clear], [.undo, .redo, .more],
            [.whole]
        ]
        func isEnough() -> Bool {
            let gaps = CGFloat(groups.count - 1) * wholeGap
            return groups.reduce(gaps) { $0 + $1.reduce(0) { $0 + ($1 == .paragraph ? paragraphWidth : button) } + 2 * margin } <= width
        }
        func leave(_ left: [StyleControl]) {
            guard !isEnough() else { return }
            groups = groups.map { $0.filter { !left.contains($0) } }.filter { !$0.isEmpty }
        }
        leave([.table, .line, .clear])
        leave([.alignment])
        leave([.colors])
        return groups
    }
    static let wholeGap: CGFloat = 8

    static let button: CGFloat = 28, menuButton: CGFloat = 40, signWidth: CGFloat = 44, margin: CGFloat = 3, divider: CGFloat = 7

    static func width(_ controls: [StyleControl], _ paragraph: CGFloat) -> CGFloat {
        let sizes = controls.map { $0 == .paragraph ? paragraph : $0 == .lists ? menuButton : button }
        // The last group has a free place before it instead of a line.
        return sizes.reduce(0, +) + CGFloat(Set(controls.map(\.group)).count - 2) * divider + 4 + 2 * margin
    }
}

// MARK: Names, signs and keys

extension TextMark {
    var symbol: String {
        switch self {
        case .bold: "bold"
        case .italic: "italic"
        case .underlined: "underline"
        case .struck: "strikethrough"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .above: "textformat.superscript"
        case .below: "textformat.subscript"
        }
    }
}

extension ListKind {
    var symbol: String {
        switch self {
        case .dots: "list.bullet"
        case .numbers: "list.number"
        case .tasks: "checklist"
        }
    }
}

extension FormattedText.Alignment {
    var symbol: String {
        switch self {
        case .natural: "text.alignleft"
        case .center: "text.aligncenter"
        case .right: "text.alignright"
        }
    }
}

/// A key of an action, in the way of menus
struct StyleKey {
    let key: String, modifiers: NSEvent.ModifierFlags

    init(_ key: String, _ modifiers: NSEvent.ModifierFlags) { (self.key, self.modifiers) = (key, modifiers) }

    var title: String {
        let signs: [(NSEvent.ModifierFlags, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return signs.filter { modifiers.contains($0.0) }.map(\.1).joined()
            + (["\t": "⇥", "\u{F700}": "↑", "\u{F701}": "↓"][key] ?? key.uppercased())
    }
}

extension TextCommand {
    var name: LocalizedStringResource {
        switch self {
        case .mark(.bold): "Bold"
        case .mark(.italic): "Italic"
        case .mark(.underlined): "Underline"
        case .mark(.struck): "Strikethrough"
        case .mark(.code): "Inline Code"
        case .mark(.above): "Superscript"
        case .mark(.below): "Subscript"
        case .color: "Text Color"
        case .highlight: "Highlight"
        case .clear: "Clear Styles"
        case .body: "Body"
        case .heading(let level): "Heading \(level)"
        case .quote: "Quote"
        case .code: "Code Block"
        case .list(.dots): "Bulleted List"
        case .list(.numbers): "Numbered List"
        case .list(.tasks): "Tasks"
        case .noList: "Not a List"
        case .indent: "Indent"
        case .outdent: "Outdent"
        case .done: "Mark as Done"
        case .align(.natural): "Align Left"
        case .align(.center): "Center"
        case .align(.right): "Align Right"
        case .line: "Insert Line"
        case .moveUp, .table(.rowUp): "Move Up"
        case .moveDown, .table(.rowDown): "Move Down"
        case .insertTable: "Insert Table"
        case .table(.rowAbove): "Row Above"
        case .table(.rowBelow): "Row Below"
        case .table(.columnLeft): "Column on the Left"
        case .table(.columnRight): "Column on the Right"
        case .table(.moveLeft): "Move Left"
        case .table(.moveRight): "Move Right"
        case .table(.headerRow): "Header Row"
        case .table(.sort(isRising: true)): "Sort Ascending"
        case .table(.sort(isRising: false)): "Sort Descending"
        case .table(.deleteRow): "Delete Row"
        case .table(.deleteColumn): "Delete Column"
        case .table(.deleteTable): "Delete Table"
        case .panel(let panel): panel?.name ?? "No Panel"
        case .fold: "Folding Block"
        case .status(let status): status == nil ? "No Status" : "Status"
        }
    }

    var key: StyleKey? {
        switch self {
        case .mark(.bold): .init("b", .command)
        case .mark(.italic): .init("i", .command)
        case .mark(.underlined): .init("u", .command)
        case .mark(.struck): .init("x", [.shift, .command])
        case .mark(.code): .init("m", [.shift, .command])
        case .highlight: .init("h", [.shift, .command])
        case .clear: .init("0", [.shift, .command])
        case .body: .init("0", [.option, .command])
        case .heading(let level): .init("\(level)", [.option, .command])
        case .quote: .init("4", [.option, .command])
        case .code: .init("5", [.option, .command])
        case .list(.numbers): .init("7", [.shift, .command])
        case .list(.dots): .init("8", [.shift, .command])
        case .list(.tasks): .init("9", [.shift, .command])
        case .indent: .init("\t", [])
        case .outdent: .init("\t", .shift)
        case .done: .init("u", [.shift, .command])
        case .table(.rowBelow): .init("\t", [])
        case .moveUp, .table(.rowUp): .init("\u{F700}", [.control, .command])
        case .moveDown, .table(.rowDown): .init("\u{F701}", [.control, .command])
        case .mark(.above), .mark(.below), .color, .noList, .align, .line, .table, .insertTable, .panel, .fold, .status: nil
        }
    }
}

extension StyleState.Kind {
    var name: LocalizedStringResource {
        switch self {
        case .body: "Body"
        case .heading(let level): "Heading \(level)"
        case .quote: "Quote"
        case .code: "Code Block"
        case .line: "Line"
        case .table: "Table"
        case .image: "Image"
        }
    }
}

extension StyleState {
    /// For VoiceOver: what kind of paragraph it is
    func block(_ l10n: L10n) -> String {
        guard let list else { return l10n(kind.name) }
        var parts = [list == .tasks ? l10n(isDone ? "Task, done" : "Task, not done") : l10n(TextCommand.list(list).name)]
        if level > 1 { parts.append(l10n("level \(level)")) }
        return parts.joined(separator: ", ")
    }

    func spoken(_ l10n: L10n) -> String {
        ([block(l10n)] + TextMark.allCases.filter(marks.contains).map { l10n(TextCommand.mark($0).name) }).joined(separator: ", ")
    }
}

extension FormattedText.Panel {
    var name: LocalizedStringResource {
        switch self {
        case .info: "Info"
        case .note: "Note"
        case .success: "Success"
        case .warning: LocalizedStringResource("Warning (panel)", defaultValue: "Warning", comment: "A yellow panel in a text")
        case .error: LocalizedStringResource("Error (panel)", defaultValue: "Error", comment: "A red panel in a text")
        }
    }

    var symbol: String {
        switch self {
        case .info: "info.circle"
        case .note: "note.text"
        case .success: "checkmark.circle"
        case .warning: "exclamationmark.triangle"
        case .error: "xmark.octagon"
        }
    }

    /// The color of the sign on a white page
    var signColor: FormattedText.RGB {
        switch self {
        case .info: .init(0x0C66E4)
        case .note: .init(0x6E5DC6)
        case .success: .init(0x1F845A)
        case .warning: .init(0xB65C02)
        case .error: .init(0xC9372C)
        }
    }
}

extension FormattedText.Status {
    /// The name of its color
    var name: LocalizedStringResource {
        switch self {
        case .neutral: "Gray"
        case .purple: "Purple"
        case .blue: "Blue"
        case .red: "Red"
        case .yellow: "Yellow"
        case .green: "Green"
        }
    }
}

// MARK: Colors

/// The colors that can be given to letters. They are readable on a white page, the panel makes them fit its theme.
enum StylePalette {
    static let highlight = FormattedText.RGB(0xFFF2A1)

    static let colors: [(name: LocalizedStringResource, color: FormattedText.RGB)] = [
        ("Red", .init(0xC9372C)), ("Orange", .init(0xC25100)), ("Green", .init(0x1F845A)), ("Teal", .init(0x1D7F8C)),
        ("Blue", .init(0x0C66E4)), ("Purple", .init(0x6E5DC6))
    ]
    static let highlights: [(name: LocalizedStringResource, color: FormattedText.RGB)] = [
        ("Yellow", highlight), ("Orange", .init(0xFFDDB8)), ("Green", .init(0xCDF3C4)), ("Blue", .init(0xCBE6FF)),
        ("Purple", .init(0xE4D7FF)), ("Pink", .init(0xFFD3E2))
    ]
}

extension FormattedText.RGB {
    init(_ hex: Int) { self.init(Double(hex >> 16 & 255) / 255, Double(hex >> 8 & 255) / 255, Double(hex & 255) / 255) }
}
