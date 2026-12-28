import AppKit
import SwiftUI
import TorbynaCore

/// A copied text the way it looks in its document, in the fonts and colors of the panel. Reading and editing are one view, so nothing moves after a click.
struct FormattedTextPreview: NSViewRepresentable {
    /// What the view needs to let the user change the text
    struct Editing {
        /// The cursor is in the text.
        var isOn = false
        /// `nil` while nothing is changed
        var draft: FormattedDraft?
        /// Where the cursor was before
        var cursor: NSRange?
        var onStart: () -> Void = {}
        var onEdit: (EditedText) -> Void = { _ in }
        var onSelect: (NSRange) -> Void = { _ in }
        var styles: StyleControls?
        /// The text had no formatting until now.
        var isPlain = false
        /// What ⌘J made this text of
        var previous: EditedText?
    }

    /// The text of the item, also while it is edited
    let text: FormattedText
    /// The places of passwords that are blurred now. `nil` if they are not known for the edited text yet.
    let hidden: [NSRange]?
    var showsSecrets = false
    let words: FoundWords
    let l10n: L10n
    var parts: [TextPart] = []
    var pictures = PicturesOfText()
    var isFocused = false
    var onFocus: () -> Void = {}
    /// `nil` if the text can only be read
    var editing: Editing?
    /// Where the copied parts go
    let pasteboard: NSPasteboard
    var isConcealed = false
    var isOnWholePanel = false
    var textReturn: TextReturn?
    var onView: (FormattedTextView) -> Void = { _ in }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = FormattedTextView.scrollableTextView()
        guard let view = scroll.documentView as? FormattedTextView else { return scroll }
        view.prepare(in: scroll, topMargin: 14)
        view.prepareForEditing()
        view.isEditable = false
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? FormattedTextView else { return }
        view.setAccessibilityLabel(l10n("Item content"))
        view.onFocus = onFocus
        view.pasteboard = pasteboard
        view.isConcealed = isConcealed
        view.onLink = { [weak styles = editing?.styles] in styles?.openLink() }
        view.previous = editing?.previous
        onView(view)
        view.isCovered = !context.environment.isEnabled
        view.isOnWholePanel = isOnWholePanel
        view.parts = parts
        view.onStart = editing?.onStart
        view.onEdit = editing?.onEdit
        view.onSelect = editing?.onSelect
        view.onClick = { [weak styles = editing?.styles] in styles?.leaveRow() }
        view.takesTabs = editing?.isPlain == true
        view.onState = { [weak view, weak styles = editing?.styles] in if let view { styles?.update(from: view) } }
        view.show(.init(text: text, hidden: hidden, showsSecrets: showsSecrets, words: words, l10n: l10n), pictures, draft: editing?.draft)
        view.setEditing(editing?.isOn == true, cursor: editing?.cursor)
        view.comeBack(to: textReturn)
        if editing?.isOn == true { editing?.styles?.connect(view) }
        view.wantsFocus = isFocused
    }
}

/// The pictures of the shown text and how to get them
struct PicturesOfText {
    var shown = ShownPictures()
    /// The passwords on them are blurred now.
    var isHidden = false
    var load: (String, Int) async -> CGImage? = { _, _ in nil }
    var onEnlarge: (String) -> Void = { _ in }

    /// What can be drawn
    fileprivate var sizes: [String: CGSize] { shown.facts.mapValues { CGSize(width: $0.width, height: $0.height) } }
    fileprivate func hiddenAreas(_ key: String) -> [ImageArea] { isHidden ? shown.facts[key]?.secretAreas ?? [] : [] }
}

final class FormattedTextView: FormattedEditor {
    struct Content: Equatable {
        let text: FormattedText
        let hidden: [NSRange]?
        var showsSecrets = false
        let words: FoundWords
        let l10n: L10n
    }

    private(set) var content: Content?
    /// The text and the columns of tables are laid out for this width.
    private var shownWidth: CGFloat = 0
    private var wasOnWholePanel = false
    private var isLaidOutWide = false

    /// The changes that the view shows. `nil` if it has the text of the item.
    private weak var draft: FormattedDraft?
    private var isChanged = false

    /// - Parameter draft: the changes that are not used yet. They stay in the view while the user types, so another draft or none means that the text is another one.
    func show(_ new: Content, _ newPictures: PicturesOfText = PicturesOfText(), draft newDraft: FormattedDraft? = nil) {
        let old = content
        let oldPictures = pictures
        // Undone up to the original. It is on the screen already, so the place, the cursor and the undo stay.
        let isBack = newDraft == nil && isChanged && old?.text == new.text && edited.isSame(as: new.text)
        let isNew =
            newDraft == nil
            ? old?.text != new.text || isChanged && !isBack : newDraft !== draft && !(isChanged && draft == nil && newDraft?.text == edited)
        content = new
        l10n = new.l10n
        pictures = newPictures
        draft = newDraft
        if isNew {
            forgetPictures { _ in true }
        } else {
            if isBack { isChanged = false }
            forgetPictures { oldPictures.hiddenAreas($0) != newPictures.hiddenAreas($0) }
            if oldPictures.sizes != newPictures.sizes { showNewPictures() }
        }
        if isNew {
            isChanged = newDraft != nil
            let original = newDraft?.original ?? new.text
            load(newDraft?.text ?? EditedText(original), original: original)
            layoutText()
            scroll(.zero)
            if let previous { rememberOriginal(previous) } else if takesTabs { rememberOriginal(EditedText(original)) }
        } else if old?.l10n != new.l10n {
            layoutText()
        }
        // The changes may come before their passwords are found. Nothing is visible even for a moment. With the first letter they are where they were.
        let changesHidden = isNew || isBack || old?.showsSecrets != new.showsSecrets || new.hidden != nil && old?.hidden != new.hidden
        if changesHidden { hideSecrets(new.showsSecrets ? [] : newDraft?.findSecrets() ?? new.hidden) }
        if changesHidden || old?.words != new.words { markWords(showsFirst: isNew || old?.words != new.words) }
        if isNew { staysAtStart = wantedPlace == nil }
        // Other changes while the cursor is in the text: a reset or its return. The view is in the middle of its update.
        if isNew, isEditable { Task { @MainActor [weak self] in self?.onState?() } }
    }

    // MARK: Editing

    var onStart: (() -> Void)?
    /// The text before another view made this one out of it
    var previous: EditedText?
    var onClick: () -> Void = {}

    /// - Parameter cursor: where it stood when the user left the text
    func setEditing(_ isOn: Bool, cursor: NSRange?) {
        guard isEditable != isOn else { return }
        isEditable = isOn
        // Otherwise every new line in a cell lays out all rows under it before the letter is seen.
        layoutManager?.allowsNonContiguousLayout = isOn && edited.paragraphs.count { $0.content.cell != nil } > 150
        defer { placeSigns() }
        guard isOn else {
            pause?.cancel()
            choose(nil)
            return finishPause()
        }
        guard let cursor, let textStorage, NSMaxRange(cursor) <= textStorage.length, selectedRange() != cursor else {
            return updateInsertionPointStateAndRestartTimer(true)
        }
        setSelectedRange(cursor)
        scrollRangeToVisible(cursor)
    }

    /// Everything that may wait for a moment without keys
    private var pause: Task<Void, Never>?
    /// The cells whose columns may need another width
    private var changedCells: [Int: Set<[Int]>] = [:]

    override func textChanged(_ range: NSRange, _ delta: Int) {
        staysAtStart = false
        isChanged = true
        waitingSecrets = []
        moveMarks(from: range.location, to: NSMaxRange(range) - delta, by: delta)
        noteCells(in: range)
        pause?.cancel()
        pause = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { self?.finishPause() }
        }
    }

    private func noteCells(in range: NSRange) {
        guard let textStorage, textStorage.length > 0 else { return }
        for place in Set([min(range.location, textStorage.length - 1), min(NSMaxRange(range), textStorage.length - 1)]) {
            guard let cell = edited.paragraphs[paragraphIndex(at: place)].content.cell else { continue }
            changedCells[cell.table, default: []].insert([cell.row, cell.column])
        }
    }

    private func finishPause() {
        guard pause != nil else { return }
        // An unfinished composition would lose its look.
        guard !hasMarkedText() else {
            pause = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                if !Task.isCancelled { self?.finishPause() }
            }
            return
        }
        pause = nil
        if !changedCells.isEmpty {
            // Other widths make other heights of all rows. The line with the cursor stays where the eyes are.
            let place = isEditable ? readingPlace(of: selectedRange().location) ?? readingPlace() : readingPlace()
            if fitTables(), let place, let textContainer {
                layoutManager?.ensureLayout(for: textContainer)
                sizeToFit()
                restore(place)
            }
        }
        markWords(showsFirst: false)
    }

    /// The columns get their new widths only now, otherwise the table would tremble under the fingers.
    @discardableResult private func fitTables() -> Bool {
        let changed = changedCells
        var isOther = false
        changedCells = [:]
        for (table, places) in changed {
            var first: Int?
            var last = 0
            var cells: [EditedText.Paragraph] = []
            for (index, paragraph) in edited.paragraphs.enumerated() {
                guard let cell = paragraph.content.cell, cell.table == table else { continue }
                (first, last) = (first ?? index, index)
                if places.contains([cell.row, cell.column]) { cells.append(paragraph) }
            }
            guard let first, formattedLayout?.fitColumns(of: table, cells) == true else { continue }
            isOther = true
            layoutManager?.invalidateLayout(forCharacterRange: letters(of: first..<last + 1), actualCharacterRange: nil)
        }
        if isOther { widthsChanged() }
        return isOther
    }

    private func widthsChanged() {
        fitWidth()
        // The text around tables wraps in another way when the first one becomes wide and when the last one is not.
        if formattedLayout?.isWide != isLaidOutWide {
            isLaidOutWide.toggle()
            restyle(edited.paragraphs.indices)
        }
        needsDisplay = true
    }

    override func tablesReshaped(_ tables: Set<Int>) {
        for table in tables {
            guard let first = edited.paragraphs.firstIndex(where: { $0.content.cell?.table == table }), let all = edited.table(at: first)
            else { continue }
            layoutManager?.invalidateLayout(forCharacterRange: letters(of: all), actualCharacterRange: nil)
        }
        widthsChanged()
    }

    // MARK: Passwords

    /// Found while the cursor is still in them
    private var waitingSecrets: [NSRange] = []

    /// A password that is being typed is blurred only when the cursor has left it.
    private func hideSecrets(_ ranges: [NSRange]?) {
        guard let ranges else { return }
        let known = hiddenRanges
        waitingSecrets =
            isEditable && isChanged
            ? ranges.filter { range in isAtCursor(range) && !known.contains { NSIntersectionRange($0, range) == range } } : []
        hide(ranges.filter { !waitingSecrets.contains($0) })
    }

    private func isAtCursor(_ range: NSRange) -> Bool {
        selectedRange().location <= NSMaxRange(range) && NSMaxRange(selectedRange()) >= range.location
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        guard !waitingSecrets.isEmpty, !stillSelecting else { return }
        let left = waitingSecrets.filter { !isAtCursor($0) }
        guard !left.isEmpty else { return }
        waitingSecrets.removeAll(where: left.contains)
        hide(hiddenRanges + left)
    }

    /// The text gets its height piece by piece, and that may move its beginning out of sight before anyone scrolls.
    private var staysAtStart = false

    /// Also while the scroller is dragged
    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        NotificationCenter.default.removeObserver(self, name: NSScrollView.willStartLiveScrollNotification, object: nil)
        NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: nil)
        guard let scroll = enclosingScrollView else { return }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(scrollStarted),
            name: NSScrollView.willStartLiveScrollNotification,
            object: scroll
        )
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(scrolled),
            name: NSView.boundsDidChangeNotification,
            object: scroll.contentView
        )
    }

    @objc private func scrollStarted() { staysAtStart = false }

    override func scrollWheel(with event: NSEvent) {
        staysAtStart = false
        super.scrollWheel(with: event)
    }

    override func keyDown(with event: NSEvent) {
        staysAtStart = false
        super.keyDown(with: event)
    }

    /// The room under a short text belongs to the text too: a click there puts the cursor to its end.
    override func roomHeightChanged(to height: CGFloat) {
        guard formattedLayout != nil, minSize.height != height else { return }
        minSize.height = height
        sizeToFit()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        keepStart()
    }

    // MARK: Signs over the text

    private lazy var rowHandle = handle(isRow: true)
    private lazy var columnHandle = handle(isRow: false)
    private lazy var pictureButtons = {
        let buttons = PictureButtons()
        buttons.onEnlarge = { [weak self] in if let self, let picture = selectedPicture { enlarge(picture) } }
        buttons.onDelete = { [weak self] in self?.deleteBackward(nil) }
        addSubview(buttons)
        return buttons
    }()
    private(set) lazy var edgeShadow = {
        let shadow = EdgeShadow()
        shadow.isHidden = true
        if let scroll = enclosingScrollView { scroll.addSubview(shadow, positioned: .above, relativeTo: scroll.contentView) }
        return shadow
    }()
    /// The cell with the cursor and where it is
    private(set) var activeCell: (cell: FormattedText.Cell, frame: NSRect, table: NSPoint)?
    /// The frames of the cells in the chosen row or column
    private(set) var chosenCells: [NSRect] = []
    private(set) var pictureFrame: NSRect?

    private func handle(isRow: Bool) -> TableHandle {
        let handle = TableHandle(isRow: isRow)
        handle.onChoose = { [weak self] in
            guard let self, let cell = activeCell?.cell else { return }
            window?.makeFirstResponder(self)
            choose(.init(table: cell.table, isRow: isRow, index: isRow ? cell.row : cell.column))
        }
        handle.onMenu = { [weak self] in
            guard let self, let table = styleState.table else { return nil }
            let menu = ActionMenu()
            menu.addTable(table, isRow: isRow, l10n) { [weak self] in self?.perform($0) }
            return menu
        }
        addSubview(handle)
        return handle
    }

    override func stateChanged() {
        super.stateChanged()
        placeSigns()
    }
    override func chosenLineChanged() { needsDisplay = true }

    /// The frame of a cell with its padding
    private func frame(ofCell paragraphs: Range<Int>) -> NSRect? {
        guard let layoutManager, let textStorage else { return nil }
        let range = letters(of: paragraphs)
        guard range.length > 0, NSMaxRange(range) <= textStorage.length,
            let block = (textStorage.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle)?.textBlocks
                .first
        else { return nil }
        // A cell gets the height of its row only when all of the row is laid out.
        if let cell = edited.paragraphs[paragraphs.lowerBound].content.cell {
            var end = paragraphs.upperBound
            while end < edited.paragraphs.count, let other = edited.paragraphs[end].content.cell, other.table == cell.table,
                other.row <= cell.row + cell.rows
            { end += 1 }
            layoutManager.ensureLayout(forCharacterRange: letters(of: paragraphs.lowerBound..<end))
        }
        let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let frame = layoutManager.boundsRect(for: block, glyphRange: glyphs)
        return frame.width > 0 ? frame.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y) : nil
    }

    /// Handles, the outline of the cell and the buttons of a picture follow the cursor, the text and the scrolling.
    private func placeSigns() {
        guard let visible = enclosingScrollView?.contentView.bounds, !edited.paragraphs.isEmpty, let textStorage, textStorage.length > 0,
            formattedLayout != nil
        else { return }
        placeShadow(visible)
        let old = (activeCell?.frame, activeCell?.cell, chosenCells, pictureFrame)
        let index = textSelection.start.paragraph
        (activeCell, chosenCells, pictureFrame) = (nil, [], nil)
        if isEditable, let cell = edited.paragraphs[index].content.cell, let own = edited.cell(at: index),
            let table = edited.table(at: index), let first = edited.cell(at: table.lowerBound),
            let frame = frame(ofCell: own.start.paragraph..<own.end.paragraph + 1),
            let start = self.frame(ofCell: first.start.paragraph..<first.end.paragraph + 1)
        {
            activeCell = (cell, frame, start.origin)
            if let chosenLine {
                chosenCells = edited.cells(of: chosenLine).compactMap { self.frame(ofCell: $0.start.paragraph..<$0.end.paragraph + 1) }
            }
        }
        if selectedPicture != nil { pictureFrame = frame(ofPicture: selectedRange().location) }
        if old.0 != activeCell?.frame || old.1 != activeCell?.cell || old.2 != chosenCells || old.3 != pictureFrame { needsDisplay = true }
        placeHandles(
            visible,
            isOther: old.1.map { [$0.table, $0.row, $0.column] } != activeCell.map { [$0.cell.table, $0.cell.row, $0.cell.column] }
        )
        placePictureButtons(visible)
    }

    private func placeHandles(_ visible: NSRect, isOther: Bool) {
        guard let (cell, frame, table) = activeCell else {
            if isOther { (rowHandle.isHidden, columnHandle.isHidden) = (true, true) }
            return
        }
        let row = TableHandle.rowSize
        let column = TableHandle.columnSize
        // In a wide table the one of the row stays at the visible edge.
        rowHandle.setFrameOrigin(NSPoint(x: max(table.x, visible.minX + 8) - row.width / 2, y: (frame.midY - row.height / 2).rounded()))
        columnHandle.setFrameOrigin(NSPoint(x: (frame.midX - column.width / 2).rounded(), y: table.y - column.height / 2))
        (rowHandle.isChosen, columnHandle.isChosen) = (chosenLine?.isRow == true, chosenLine?.isRow == false)
        rowHandle.setAccessibilityLabel(l10n("Row, menu"))
        columnHandle.setAccessibilityLabel(l10n("Column, menu"))
        guard isOther else { return }
        for handle in [rowHandle, columnHandle] {
            handle.isHidden = false
            guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, window?.isVisible == true else { continue }
            // It only looks like fading in: whatever stops the animation, the handle is there.
            let fade = CABasicAnimation(keyPath: "opacity")
            (fade.fromValue, fade.toValue, fade.duration) = (0, 1, 0.1)
            handle.wantsLayer = true
            handle.layer?.add(fade, forKey: "appear")
        }
        announce(cell)
    }

    /// Screen readers say the row and the heading of the column first.
    private func announce(_ cell: FormattedText.Cell) {
        let index = textSelection.start.paragraph
        guard let table = edited.table(at: index),
            let header = edited.paragraphs[table].first(where: {
                $0.content.cell.map { $0.row == 0 && $0.column <= cell.column && $0.column + $0.columns > cell.column } == true
            })?.content
        else { return }
        let name =
            cell.row > 0 && header.cell?.isHeader == true
            ? header.runs.filter { $0.picture == nil }.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let isKnown = !name.isEmpty && SecretFinder.ranges(in: name, isConcealed: isConcealed).isEmpty
        announce(l10n("Row \(cell.row + 1)") + ", " + (isKnown ? name : l10n("column \(cell.column + 1)")))
    }

    private func placeShadow(_ visible: NSRect) {
        guard isHorizontallyResizable || edgeShadow.edges != (false, false) else { return }
        edgeShadow.frame = enclosingScrollView?.contentView.frame ?? .zero
        edgeShadow.edges = isHorizontallyResizable ? (visible.minX > 1, visible.maxX < frame.width - 1) : (false, false)
    }

    private func frame(ofPicture letter: Int) -> NSRect? {
        guard let layoutManager, let textStorage, letter < textStorage.length else { return nil }
        let glyph = layoutManager.glyphIndexForCharacter(at: letter)
        let line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let place = layoutManager.location(forGlyphAt: glyph)
        let size = layoutManager.attachmentSize(forGlyphAt: glyph)
        let below = (textStorage.attribute(.attachment, at: letter, effectiveRange: nil) as? NSTextAttachment)?.bounds.minY ?? 0
        guard size.width > 0, size.height > 0 else { return nil }
        return NSRect(
            x: textContainerOrigin.x + line.minX + place.x,
            y: textContainerOrigin.y + line.minY + place.y - below - size.height,
            width: size.width,
            height: size.height
        )
    }

    private func placePictureButtons(_ visible: NSRect) {
        guard let pictureFrame, let picture = selectedPicture else {
            if !subviews.isEmpty, subviews.contains(where: { $0 is PictureButtons && !$0.isHidden }) { pictureButtons.isHidden = true }
            return
        }
        let buttons = pictureButtons
        let height = PictureButtons.height
        buttons.canEnlarge = canEnlarge(picture)
        var place = NSPoint(x: pictureFrame.maxX - 8 - buttons.width, y: pictureFrame.minY + 8)
        if pictureFrame.width < buttons.width + 24 || pictureFrame.height < height + 16 {
            // They would cover all of a small picture.
            place = NSPoint(x: pictureFrame.maxX + 8, y: pictureFrame.midY - height / 2)
            if place.x + buttons.width > visible.maxX - 4 {
                place = NSPoint(x: max(visible.maxX - 4 - buttons.width, 0), y: pictureFrame.maxY + 6)
            }
        } else {
            // The corner of a tall one may be out of sight.
            place.y = min(max(place.y, visible.minY + 8), pictureFrame.maxY - 8 - height)
        }
        buttons.frame = NSRect(x: place.x.rounded(), y: place.y.rounded(), width: buttons.width, height: height)
        buttons.isHidden = false
    }

    @objc private func scrolled() { placeSigns() }

    override func drawFront(in area: NSRect) {
        let accent = NSColor(named: "accent") ?? .controlAccentColor
        accent.setStroke()
        if let first = chosenCells.first {
            let outline = NSBezierPath(rect: chosenCells.reduce(first) { $0.union($1) }.insetBy(dx: 0.75, dy: 0.75))
            outline.lineWidth = 1.5
            outline.stroke()
        } else if let activeCell {
            let outline = NSBezierPath(rect: activeCell.frame.insetBy(dx: 0.75, dy: 0.75))
            outline.lineWidth = 1.5
            outline.stroke()
        }
        if let pictureFrame {
            let ring = NSBezierPath(roundedRect: pictureFrame.insetBy(dx: -3, dy: -3), xRadius: 6, yRadius: 6)
            ring.lineWidth = 2
            ring.stroke()
        }
    }

    private func keepStart() {
        guard staysAtStart, wantedPlace == nil, let scroll = enclosingScrollView, scroll.contentView.bounds.minY > 0 else { return }
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    // MARK: Pictures

    private(set) var pictures = PicturesOfText()
    /// Only the pictures that have been in sight. `nil` is one that cannot be decoded.
    private(set) var drawnPictures: [String: CGImage?] = [:]
    /// The size they were decoded for. On the whole panel a picture may need more.
    private var decodedPixels: [String: Int] = [:]
    private var loading: [String: Task<Void, Never>] = [:]

    private func forgetPictures(where isOld: (String) -> Bool) {
        for key in Set(drawnPictures.keys).union(loading.keys) where isOld(key) {
            drawnPictures[key] = nil
            decodedPixels[key] = nil
            loading.removeValue(forKey: key)?.cancel()
            redraw(key)
        }
    }

    /// Pictures come while the text is already being read or changed, so what is in sight stays in its place, and undo and the cursor stay too.
    private func showNewPictures() {
        let place = readingPlace()
        staysAtStart = place == nil
        formattedLayout?.setPictures(pictures.shown.facts)
        for index in edited.paragraphs.indices where edited.paragraphs[index].content.runs.contains(where: { $0.picture != nil }) {
            if let cell = edited.paragraphs[index].content.cell { changedCells[cell.table, default: []].insert([cell.row, cell.column]) }
        }
        fitTables()
        for index in edited.paragraphs.indices where edited.paragraphs[index].content.runs.contains(where: { $0.picture != nil }) {
            restyle(FormattedLayout.neighbors(of: index..<index + 1, in: edited.paragraphs))
        }
        if let place { restore(place) }
    }

    /// What is known about pictures that will come into the text in a moment. Their passwords are never seen.
    func expect(_ facts: [String: PictureFacts]) { pictures.shown.facts.merge(facts) { first, _ in first } }

    override func picturesAdded(_ embedded: [String: EmbeddedPicture]) {
        for (key, picture) in embedded where pictures.shown.facts[key] == nil {
            pictures.shown.facts[key] = PictureFacts(picture, isConcealed: isConcealed)
        }
        formattedLayout?.setPictures(pictures.shown.facts)
    }

    override func restore(_ place: ReadingPlace) {
        staysAtStart = false
        super.restore(place)
    }

    private func draw(_ key: String, in area: NSRect) {
        guard let picture = drawnPictures[key] else {
            fillPlace(area)
            return load(key, area.size)
        }
        guard let picture else {
            fillPlace(area)
            let sign = NSImage(systemSymbolName: "photo", accessibilityDescription: nil)?.withSymbolConfiguration(
                .init(pointSize: 13, weight: .regular).applying(
                    .init(paletteColors: [NSColor(named: "textSecondary") ?? .secondaryLabelColor])
                )
            )
            guard let sign, sign.size.width < area.width, sign.size.height < area.height else { return }
            return sign.draw(
                in: NSRect(
                    x: area.midX - sign.size.width / 2,
                    y: area.midY - sign.size.height / 2,
                    width: sign.size.width,
                    height: sign.size.height
                ),
                from: .zero,
                operation: .sourceOver,
                fraction: 1,
                respectFlipped: true,
                hints: nil
            )
        }
        if pixels(area.size) > decodedPixels[key] ?? 0 { load(key, area.size) }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        // Badges and icons have their own shape.
        let isLarge = min(area.width, area.height) >= 40
        if isLarge { NSBezierPath(roundedRect: area, xRadius: 4, yRadius: 4).addClip() }
        // Drawings are made for white pages: black lines would disappear on the dark panel.
        if isLarge, effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua, picture.isSeeThrough {
            NSColor.white.setFill()
            area.fill()
        }
        NSGraphicsContext.current?.imageInterpolation = .high
        NSImage(cgImage: picture, size: area.size).draw(
            in: area,
            from: .zero,
            operation: .sourceOver,
            fraction: 1,
            respectFlipped: true,
            hints: nil
        )
    }

    private func fillPlace(_ area: NSRect) {
        FormattedColors.fill.setFill()
        NSBezierPath(roundedRect: area, xRadius: 4, yRadius: 4).fill()
    }

    /// Only what is drawn gets decoded, in the size it is drawn.
    private func load(_ key: String, _ size: NSSize) {
        guard loading[key] == nil else { return }
        let pixels = pixels(size)
        let load = pictures.load
        loading[key] = Task { [weak self] in
            let image = await load(key, pixels)
            guard !Task.isCancelled, let self else { return }
            loading[key] = nil
            drawnPictures[key] = .some(image ?? drawnPictures[key] ?? nil)
            decodedPixels[key] = pixels
            redraw(key)
        }
    }

    private func pixels(_ size: NSSize) -> Int { Self.pixels(size, scale: window?.backingScaleFactor ?? 2) }

    /// The longer side. A very long picture is a little less sharp instead of taking all the memory.
    static func pixels(_ size: NSSize, scale: CGFloat) -> Int {
        let side = max(size.width, size.height) * scale
        let most = max(size.width, size.height) * (12_000_000 / max(size.width * size.height, 1)).squareRoot()
        return Int((min(side, most) / 256).rounded(.up)) * 256
    }

    private func redraw(_ key: String) {
        guard let textStorage else { return }
        textStorage.enumerateAttribute(.pictureID, in: NSRange(location: 0, length: textStorage.length)) { value, range, _ in
            if value as? String == key { layoutManager?.invalidateDisplay(forCharacterRange: range) }
        }
    }

    private func picture(at event: NSEvent) -> Int? {
        guard let layoutManager, let textContainer, let textStorage, textStorage.length > 0 else { return nil }
        let point = convert(event.locationInWindow, from: nil)
        let place = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let glyph = layoutManager.glyphIndex(for: place, in: textContainer)
        let letter = layoutManager.characterIndexForGlyph(at: glyph)
        guard textStorage.attribute(.pictureName, at: letter, effectiveRange: nil) != nil, frame(ofPicture: letter)?.contains(point) == true
        else { return nil }
        return letter
    }

    private func pictureKey(at letter: Int) -> String? { textStorage?.attribute(.pictureID, at: letter, effectiveRange: nil) as? String }

    override func canEnlarge(_ picture: FormattedText.Picture) -> Bool { picture.key.map { pictures.shown.facts[$0] != nil } ?? false }
    override func enlarge(_ picture: FormattedText.Picture) { if canEnlarge(picture), let key = picture.key { pictures.onEnlarge(key) } }

    /// The background of a selected letter would stand around the picture like a second ring.
    override var hidesSelection: Bool { selectedPicture != nil || super.hidesSelection }

    override func menu(for event: NSEvent) -> NSMenu? {
        // The menu of a picture is about the picture and not about a word beside it.
        if isEditable, let letter = picture(at: event) { setSelectedRange(NSRange(location: letter, length: 1)) }
        return super.menu(for: event)
    }

    /// The title whose triangle is under the pointer
    private func foldTitle(at event: NSEvent) -> Int? {
        guard let layoutManager, let textContainer, let textStorage, textStorage.length > 0, !edited.paragraphs.isEmpty else { return nil }
        let point = convert(event.locationInWindow, from: nil)
        let place = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let index = paragraphIndex(at: layoutManager.characterIndexForGlyph(at: layoutManager.glyphIndex(for: place, in: textContainer)))
        guard edited.folded(under: index) != nil else { return nil }
        let line = layoutManager.lineFragmentUsedRect(
            forGlyphAt: layoutManager.glyphIndexForCharacter(at: letters(of: index..<index + 1).location),
            effectiveRange: nil
        )
        return place.x < textContainer.lineFragmentPadding + FormattedLayout.boxLeft - 4 && place.y > line.minY - 6
            && place.y < line.maxY + 6 ? index : nil
    }

    override func foldChanged() {
        sizeToFit()
        placeSigns()
        needsDisplay = true
    }

    /// The item whose checkbox is under the pointer
    private func task(at event: NSEvent) -> Int? {
        guard let layoutManager, let textContainer, let textStorage, textStorage.length > 0, !edited.paragraphs.isEmpty else { return nil }
        let point = convert(event.locationInWindow, from: nil)
        let place = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let index = paragraphIndex(at: layoutManager.characterIndexForGlyph(at: layoutManager.glyphIndex(for: place, in: textContainer)))
        guard ["☐", "☑"].contains(edited.paragraphs[index].content.marker) else { return nil }
        let sign = NSRange(location: letters(of: index..<index + 1).location, length: 1)
        return layoutManager.boundingRect(
            forGlyphRange: layoutManager.glyphRange(forCharacterRange: sign, actualCharacterRange: nil),
            in: textContainer
        ).insetBy(dx: -4, dy: -3).contains(place) ? index : nil
    }

    /// A click on a picture enlarges it. Selecting a text that has pictures works as usual.
    override func mouseDown(with event: NSEvent) {
        // With the cursor in the text one click only chooses the picture.
        let picture = event.modifierFlags.isDisjoint(with: [.shift, .command, .control]) ? picture(at: event) : nil
        let key = event.clickCount == (isEditable ? 2 : 1) ? picture.flatMap(pictureKey) : nil
        let isChosen = isEditable
        staysAtStart = false
        onClick()
        if !isCovered, event.modifierFlags.isDisjoint(with: [.shift, .command, .control]), let title = foldTitle(at: event) {
            return toggleFold(title)
        }
        if onStart != nil, !isCovered, event.modifierFlags.isDisjoint(with: [.shift, .command, .control]), let task = task(at: event) {
            return toggleTask(task)
        }
        if key == nil, !isEditable, !isCovered, event.modifierFlags.isDisjoint(with: [.command, .control]), let onStart {
            // The same click puts the cursor.
            setEditing(true, cursor: nil)
            onStart()
        }
        // It comes back after the button is released.
        super.mouseDown(with: event)
        guard let window, let picture, key != nil || isChosen else { return }
        let end =
            NSApp.currentEvent.flatMap { $0.type == .leftMouseUp ? $0.locationInWindow : nil } ?? window.mouseLocationOutsideOfEventStream
        guard hypot(end.x - event.locationInWindow.x, end.y - event.locationInWindow.y) < 4 else { return }
        if isEditable {
            setSelectedRange(NSRange(location: picture, length: 1))
        } else {
            setSelectedRange(NSRange(location: selectedRange().location, length: 0))
        }
        if let key { pictures.onEnlarge(key) }
    }

    private func markWords(showsFirst: Bool) {
        guard let content else { return }
        mark(content.words.isEmpty ? [] : content.words.ranges(in: string, outside: hiddenRanges + markers), showsFirst: showsFirst)
    }

    /// Dots and numbers of lists are not a part of the copied text.
    private var markers: [NSRange] {
        var ranges: [NSRange] = []
        textStorage?.enumerateAttribute(.listMarker, in: NSRange(location: 0, length: textStorage?.length ?? 0)) { value, range, _ in
            if value != nil { ranges.append(range) }
        }
        return ranges
    }

    private func layoutText() {
        guard let content, let scroll = enclosingScrollView else { return }
        (shownWidth, wasOnWholePanel) = (scroll.contentSize.width, isOnWholePanel)
        // The new letters have no marks yet.
        mark([], showsFirst: false)
        formattedLayout = FormattedLayout(
            edited.paragraphs,
            width: max(min(shownWidth - leastMargins, Self.columnWidth), 120),
            l10n: content.l10n,
            pictures: pictures.shown.facts,
            isConcealed: isConcealed
        ) { [weak self] in self?.draw($0, in: $1) }
        isLaidOutWide = formattedLayout?.isWide == true
        fitWidth()
        layoutAll()
        placeSigns()
    }

    override func mark(_ ranges: [NSRange], showsFirst: Bool) {
        if showsFirst, let first = ranges.first { openFold(at: first.location) }
        super.mark(ranges, showsFirst: showsFirst)
    }

    private func fitWidth() {
        guard let formattedLayout, let scroll = enclosingScrollView, let textContainer else { return }
        isFitting = true
        defer { isFitting = false }
        // On the whole panel a wide table takes the room beside the text.
        setMargins(for: shownWidth, textWidth: formattedLayout.width)
        let margins = 2 * (textContainerInset.width + textContainer.lineFragmentPadding)
        // A table with many columns does not get narrower than its words, it scrolls sideways. The text around it stays in sight.
        let isWide = formattedLayout.width > shownWidth - leastMargins + 0.5
        isHorizontallyResizable = isWide
        scroll.hasHorizontalScroller = isWide
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        textContainer.widthTracksTextView = !isWide
        // The system does not count the width of a table.
        let whole = isWide ? formattedLayout.width + margins : shownWidth
        minSize = NSSize(width: isWide ? whole : 0, height: scroll.contentSize.height)
        autoresizingMask = isWide ? [] : [.width]
        setFrameSize(NSSize(width: whole, height: max(frame.height, minSize.height)))
        textContainer.size = NSSize(width: whole - 2 * textContainerInset.width, height: .greatestFiniteMagnitude)
    }

    // MARK: Width

    /// The first text comes before the view has a size, and the preview gets wider with the narrow sidebar.
    override func layout() {
        if content != nil, let scroll = enclosingScrollView, scroll.contentSize.width > 0,
            abs(scroll.contentSize.width - shownWidth) > 0.5 || isOnWholePanel != wasOnWholePanel
        {
            let isWaiting = wantedPlace != nil
            let stayed = staysAtStart
            keepPlace()
            layoutText()
            markWords(showsFirst: isWaiting)
            super.layout()
            // The new letters may move the text out of sight.
            if !isWaiting { restoreKeptPlace() }
            staysAtStart = stayed && scroll.contentView.bounds.minY <= 1
            forgetKeptPlace()
            return
        }
        super.layout()
        forgetKeptPlace()
        keepStart()
        placeSigns()
    }

    // MARK: Copying

    /// The selected part with its styles, `nil` if nothing is selected
    var selectedPart: EditedText? {
        if let chosenLine { return edited.part(chosenLine) }
        let parts = selectedRanges.map(\.rangeValue).filter { $0.length > 0 }.map { edited.part(textSelection($0)) }
        guard let first = parts.first else { return nil }
        return parts.count == 1 ? first : EditedText(parts.flatMap(\.paragraphs), embedded: first.embedded)
    }

    /// A selected part is copied with its styles and as a plain text.
    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.html, .string] }

    override func copy(_ sender: Any?) {
        guard chosenLine != nil else { return super.copy(sender) }
        if writeSelection(to: pasteboard, types: writablePasteboardTypes), isConcealed { PasteboardWriter.markAsConcealed(pasteboard) }
    }

    override func cut(_ sender: Any?) {
        guard chosenLine != nil, isEditable else { return super.cut(sender) }
        copy(sender)
        deleteBackward(sender)
    }

    override func writeSelection(to pasteboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        guard let part = selectedPart else { return false }
        let (formats, text) = part.formats
        return (formats.map { PasteboardWriter.write($0, to: pasteboard) } ?? PasteboardWriter.write(text, to: pasteboard)) == .written
    }

    override func writeSelection(to pasteboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard let (formats, text) = selectedPart?.formats else { return false }
        if type == .string { return pasteboard.setString(text, forType: .string) }
        return formats?.items.first?.first { $0.type == type.rawValue }.map { pasteboard.setData($0.data, forType: type) } ?? false
    }

    // MARK: Screen readers

    /// A picture is read by its name.
    override func accessibilityAttributedString(for range: NSRange) -> NSAttributedString? {
        guard let text = accessibilityString(for: range) else { return nil }
        let result = NSMutableAttributedString(string: text)
        textStorage?.enumerateAttribute(
            .pictureName,
            in: NSIntersectionRange(range, NSRange(location: 0, length: textStorage?.length ?? 0))
        ) { name, part, _ in
            guard let name else { return }
            result.addAttribute(
                .accessibilityCustomText,
                value: name,
                range: NSRange(location: part.location - range.location, length: part.length)
            )
        }
        return result
    }

    // MARK: Drawing

    override func drawBack(in area: NSRect) {
        guard let layoutManager, let textContainer, let textStorage, textStorage.length > 0 else { return }
        let origin = textContainerOrigin
        let glyphs = layoutManager.glyphRange(forBoundingRect: area.offsetBy(dx: -origin.x, dy: -origin.y), in: textContainer)
        let visible = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let all = NSRange(location: 0, length: textStorage.length)

        func blocks(_ key: NSAttributedString.Key, _ draw: (Any, NSRect) -> Void) {
            var place = visible.location
            while place < NSMaxRange(visible) {
                var range = NSRange()
                let value = textStorage.attribute(key, at: place, longestEffectiveRange: &range, in: all)
                if let value { draw(value, frame(of: range, layoutManager).offsetBy(dx: origin.x, dy: origin.y)) }
                place = NSMaxRange(range)
            }
        }
        if !chosenCells.isEmpty {
            (NSColor(named: "selection") ?? .selectedTextBackgroundColor).setFill()
            for cell in chosenCells { cell.fill() }
        }
        blocks(.box) { value, frame in if let block = value as? FormattedLayout.Block { drawBox(block, frame) } }
        blocks(.codeBlock) { value, frame in
            guard let block = value as? FormattedLayout.Block else { return }
            FormattedColors.fill.setFill()
            NSBezierPath(
                roundedRect: NSRect(
                    x: frame.minX + block.left,
                    y: frame.minY - 7,
                    width: frame.width - block.left - block.right,
                    height: frame.height + 14
                ),
                xRadius: 8,
                yRadius: 8
            ).fill()
        }
        blocks(.quoteBars) { value, frame in
            guard let block = value as? FormattedLayout.Block else { return }
            (NSColor(named: "accent") ?? .controlAccentColor).setFill()
            for level in 0..<block.count {
                NSBezierPath(
                    roundedRect: NSRect(
                        x: frame.minX + block.left + CGFloat(level) * FormattedLayout.quoteStep,
                        y: frame.minY,
                        width: 3,
                        height: frame.height
                    ),
                    xRadius: 1.5,
                    yRadius: 1.5
                ).fill()
            }
        }
        blocks(.rule) { value, frame in
            guard let block = value as? FormattedLayout.Block else { return }
            (NSColor(named: "line") ?? .separatorColor).setFill()
            NSRect(x: frame.minX + block.left, y: frame.midY.rounded(), width: frame.width - block.left - block.right, height: 1).fill()
        }
        drawCheckboxes(visible, textStorage, layoutManager, origin)
        for key in [NSAttributedString.Key.inlineCode, .textMark, .status] {
            textStorage.enumerateAttribute(key, in: visible) { value, range, _ in
                guard let color = value as? NSColor else { return }
                color.setFill()
                for rect in pieces(of: range, layoutManager, textContainer) {
                    NSBezierPath(
                        roundedRect: rect.offsetBy(dx: origin.x, dy: origin.y),
                        xRadius: key == .status ? 5 : key == .inlineCode ? 4 : 3,
                        yRadius: key == .status ? 5 : key == .inlineCode ? 4 : 3
                    ).fill()
                }
            }
        }
    }

    /// The colored background of a panel with its sign, or the outline of a folding block with its triangle
    private func drawBox(_ block: FormattedLayout.Block, _ frame: NSRect) {
        let area = NSRect(x: frame.minX, y: frame.minY - 9, width: frame.width, height: frame.height + 18)
        let shape = NSBezierPath(roundedRect: area, xRadius: 8, yRadius: 8)
        let name: String
        let color: NSColor
        switch block.box {
        case .panel(let panel):
            let colors = FormattedColors.panel(panel)
            colors.back.setFill()
            shape.fill()
            (name, color) = (panel.symbol, colors.sign)
        case .title:
            (NSColor(named: "line") ?? .separatorColor).setStroke()
            NSBezierPath(roundedRect: area.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8).stroke()
            (name, color) = (block.isFolded ? "chevron.right" : "chevron.down", NSColor(named: "textSecondary") ?? .secondaryLabelColor)
        case .inside, nil: return
        }
        let look = NSImage.SymbolConfiguration(
            pointSize: block.box == .title ? 10.5 : 14,
            weight: block.box == .title ? .semibold : .medium
        ).applying(.init(paletteColors: [color]))
        guard let sign = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(look) else { return }
        sign.draw(
            in: NSRect(
                x: (area.minX + 18 - sign.size.width / 2).rounded(),
                y: (frame.minY + 8.5 - sign.size.height / 2).rounded(),
                width: sign.size.width,
                height: sign.size.height
            ),
            from: .zero,
            operation: .sourceOver,
            fraction: 1,
            respectFlipped: true,
            hints: nil
        )
    }

    private func drawCheckboxes(_ visible: NSRange, _ textStorage: NSTextStorage, _ layoutManager: NSLayoutManager, _ origin: NSPoint) {
        let string = textStorage.string as NSString
        textStorage.enumerateAttribute(.listMarker, in: visible) { value, range, _ in
            guard value != nil, range.length > 0 else { return }
            let sign = string.substring(with: NSRange(location: range.location, length: 1))
            let isDone = sign == "☑"
            guard FormattedLayout.isCheckbox(sign),
                let font = textStorage.attribute(.font, at: NSMaxRange(range) - 1, effectiveRange: nil) as? NSFont
            else { return }
            let color = NSColor(named: isDone ? "accent" : "textSecondary") ?? .labelColor
            let look = NSImage.SymbolConfiguration(pointSize: font.pointSize, weight: .medium).applying(
                .init(paletteColors: isDone ? [NSColor(named: "onAccent") ?? .white, color] : [color])
            )
            guard
                let image = NSImage(systemSymbolName: isDone ? "checkmark.square.fill" : "square", accessibilityDescription: nil)?
                    .withSymbolConfiguration(look)
            else { return }
            let glyph = layoutManager.glyphIndexForCharacter(at: range.location)
            let line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let place = layoutManager.location(forGlyphAt: glyph)
            let middle = line.minY + place.y - font.capHeight / 2
            image.draw(
                in: NSRect(
                    x: origin.x + line.minX + place.x - 1.5,
                    y: origin.y + middle - image.size.height / 2,
                    width: image.size.width,
                    height: image.size.height
                ),
                from: .zero,
                operation: .sourceOver,
                fraction: 1,
                respectFlipped: true,
                hints: nil
            )
        }
    }

    /// From the first line to the last one, the whole width of the column.
    private func frame(of range: NSRange, _ manager: NSLayoutManager) -> NSRect {
        let glyphs = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        guard glyphs.length > 0 else { return .zero }
        let first = glyphs.location
        let last = NSMaxRange(glyphs) - 1
        let line = manager.lineFragmentRect(forGlyphAt: first, effectiveRange: nil)
        let top = manager.lineFragmentUsedRect(forGlyphAt: first, effectiveRange: nil)
        let bottom = manager.lineFragmentUsedRect(forGlyphAt: last, effectiveRange: nil)
        // In a cell the line is as wide as the cell, elsewhere as the visible part of the text.
        let isInCell =
            (textStorage?.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle)?.textBlocks.isEmpty
            == false
        let padding = isInCell ? 0 : textContainer?.lineFragmentPadding ?? 0
        let spacing =
            (textStorage?.attribute(.paragraphStyle, at: NSMaxRange(range) - 1, effectiveRange: nil) as? NSParagraphStyle)?.lineSpacing ?? 0
        let right = isInCell ? line.maxX : min(line.maxX, shownWidth - 2 * textContainerInset.width) - padding
        return NSRect(
            x: line.minX + padding,
            y: top.minY,
            width: max(right - line.minX - padding, 0),
            height: bottom.maxY - spacing - top.minY
        )
    }

    private func pieces(of range: NSRange, _ manager: NSLayoutManager, _ container: NSTextContainer) -> [NSRect] {
        guard range.length > 0, let font = textStorage?.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont else {
            return []
        }
        let glyphs = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        var result: [NSRect] = []
        manager.enumerateLineFragments(forGlyphRange: glyphs) { line, used, _, lineGlyphs, _ in
            let part = NSIntersectionRange(lineGlyphs, glyphs)
            guard part.length > 0 else { return }
            let bounds = manager.boundingRect(forGlyphRange: part, in: container)
            let width = min(bounds.maxX, used.maxX) - bounds.minX
            guard width > 0 else { return }
            let baseline = line.minY + manager.location(forGlyphAt: part.location).y
            result.append(
                NSRect(x: bounds.minX - 2, y: baseline - font.ascender - 1.5, width: width + 4, height: font.ascender - font.descender + 3)
            )
        }
        return result
    }
}

extension NSAttributedString.Key {
    static let codeBlock = NSAttributedString.Key("TorbynaCodeBlock")
    static let quoteBars = NSAttributedString.Key("TorbynaQuote")
    static let box = NSAttributedString.Key("TorbynaBox")
    static let status = NSAttributedString.Key("TorbynaStatus")
    static let rule = NSAttributedString.Key("TorbynaRule")
    static let inlineCode = NSAttributedString.Key("TorbynaInlineCode")
    static let textMark = NSAttributedString.Key("TorbynaTextMark")
    static let pictureName = NSAttributedString.Key("TorbynaPicture")
    static let pictureID = NSAttributedString.Key("TorbynaPictureKey")
}
