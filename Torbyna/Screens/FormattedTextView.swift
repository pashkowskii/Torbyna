import AppKit
import TorbynaCore
import SwiftUI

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
    var pasteboard = NSPasteboard.general
    var isConcealed = false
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
        view.parts = parts
        view.onStart = editing?.onStart
        view.onEdit = editing?.onEdit
        view.onSelect = editing?.onSelect
        view.onClick = { [weak styles = editing?.styles] in styles?.leaveRow() }
        view.takesTabs = editing?.isPlain == true
        view.onState = { [weak view, weak styles = editing?.styles] in if let view { styles?.update(from: view) } }
        view.show(.init(text: text, hidden: hidden, showsSecrets: showsSecrets, words: words, l10n: l10n), pictures, draft: editing?.draft)
        view.setEditing(editing?.isOn == true, cursor: editing?.cursor)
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

    /// The changes that the view shows. `nil` if it has the text of the item.
    private weak var draft: FormattedDraft?
    private var isChanged = false

    /// - Parameter draft: the changes that are not used yet. They stay in the view while the user types, so another draft or none means that the text is another one.
    func show(_ new: Content, _ newPictures: PicturesOfText = PicturesOfText(), draft newDraft: FormattedDraft? = nil) {
        let old = content, oldPictures = pictures
        // Undone up to the original. It is on the screen already, so the place, the cursor and the undo stay.
        let isBack = newDraft == nil && isChanged && old?.text == new.text && edited.isSame(as: new.text)
        let isNew = newDraft == nil ? old?.text != new.text || isChanged && !isBack : newDraft !== draft && !(isChanged && draft == nil && newDraft?.text == edited)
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
        // A view may get the changes before the passwords in them are looked for. Nothing is visible even for a moment.
        // With the first letter they are where they were.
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
        guard isOn else {
            pause?.cancel()
            return finishPause()
        }
        guard let cursor, let textStorage, NSMaxRange(cursor) <= textStorage.length, selectedRange() != cursor else { return updateInsertionPointStateAndRestartTimer(true) }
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
            var first: Int?, last = 0, cells: [EditedText.Paragraph] = []
            for (index, paragraph) in edited.paragraphs.enumerated() {
                guard let cell = paragraph.content.cell, cell.table == table else { continue }
                (first, last) = (first ?? index, index)
                if places.contains([cell.row, cell.column]) { cells.append(paragraph) }
            }
            guard let first, formattedLayout?.fitColumns(of: table, cells) == true else { continue }
            isOther = true
            fitWidth()
            layoutManager?.invalidateLayout(forCharacterRange: letters(of: first..<last + 1), actualCharacterRange: nil)
            needsDisplay = true
        }
        return isOther
    }

    // MARK: Passwords

    /// Found while the cursor is still in them
    private var waitingSecrets: [NSRange] = []

    /// A password that is being typed is blurred only when the cursor has left it.
    private func hideSecrets(_ ranges: [NSRange]?) {
        guard let ranges else { return }
        let known = hiddenRanges
        waitingSecrets = isEditable && isChanged ? ranges.filter { range in isAtCursor(range) && !known.contains { NSIntersectionRange($0, range) == range } } : []
        hide(ranges.filter { !waitingSecrets.contains($0) })
    }

    private func isAtCursor(_ range: NSRange) -> Bool { selectedRange().location <= NSMaxRange(range) && NSMaxRange(selectedRange()) >= range.location }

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
        if let scroll = enclosingScrollView { NotificationCenter.default.addObserver(self, selector: #selector(scrollStarted), name: NSScrollView.willStartLiveScrollNotification, object: scroll) }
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

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        keepStart()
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
    private var loading: [String: Task<Void, Never>] = [:]

    private func forgetPictures(where isOld: (String) -> Bool) {
        for key in Set(drawnPictures.keys).union(loading.keys) where isOld(key) {
            drawnPictures[key] = nil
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

    override func picturesAdded(_ embedded: [String: EmbeddedPicture]) {
        for (key, picture) in embedded where pictures.shown.facts[key] == nil { pictures.shown.facts[key] = PictureFacts(picture, isConcealed: isConcealed) }
        formattedLayout?.setPictures(pictures.shown.facts)
    }

    private func readingPlace() -> (letter: Int, distance: CGFloat)? {
        guard let scroll = enclosingScrollView, let layoutManager, let textContainer, scroll.contentView.bounds.minY > textContainerInset.height, layoutManager.numberOfGlyphs > 0 else { return nil }
        let top = scroll.contentView.bounds.minY - textContainerOrigin.y
        let glyph = layoutManager.glyphIndex(for: NSPoint(x: 0, y: top), in: textContainer)
        return (layoutManager.characterIndexForGlyph(at: glyph), layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY - top)
    }

    /// - Returns: `nil` if this letter is out of sight
    private func readingPlace(of letter: Int) -> (letter: Int, distance: CGFloat)? {
        guard let scroll = enclosingScrollView, let layoutManager, let textStorage, letter < textStorage.length else { return nil }
        let line = layoutManager.lineFragmentRect(forGlyphAt: layoutManager.glyphIndexForCharacter(at: letter), effectiveRange: nil)
        let top = scroll.contentView.bounds.minY - textContainerOrigin.y
        return line.maxY > top && line.minY < top + scroll.contentSize.height ? (letter, line.minY - top) : nil
    }

    private func restore(_ place: (letter: Int, distance: CGFloat)) {
        guard let scroll = enclosingScrollView, let layoutManager, let textStorage, place.letter < textStorage.length else { return }
        layoutManager.ensureLayout(forCharacterRange: NSRange(location: 0, length: place.letter + 1))
        let line = layoutManager.lineFragmentRect(forGlyphAt: layoutManager.glyphIndexForCharacter(at: place.letter), effectiveRange: nil)
        let wanted = NSRect(origin: NSPoint(x: scroll.contentView.bounds.minX, y: line.minY + textContainerOrigin.y - place.distance), size: scroll.contentView.bounds.size)
        scroll.contentView.scroll(to: scroll.contentView.constrainBoundsRect(wanted).origin)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private func draw(_ key: String, in area: NSRect) {
        guard let picture = drawnPictures[key] else {
            fillPlace(area)
            return load(key, area.size)
        }
        guard let picture else {
            fillPlace(area)
            let sign = NSImage(systemSymbolName: "photo", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 13, weight: .regular).applying(.init(paletteColors: [NSColor(named: "textSecondary") ?? .secondaryLabelColor])))
            guard let sign, sign.size.width < area.width, sign.size.height < area.height else { return }
            return sign.draw(in: NSRect(x: area.midX - sign.size.width / 2, y: area.midY - sign.size.height / 2, width: sign.size.width, height: sign.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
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
        NSImage(cgImage: picture, size: area.size).draw(in: area, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    private func fillPlace(_ area: NSRect) {
        FormattedColors.fill.setFill()
        NSBezierPath(roundedRect: area, xRadius: 4, yRadius: 4).fill()
    }

    /// Only what is drawn gets decoded, in the size it is drawn.
    private func load(_ key: String, _ size: NSSize) {
        guard loading[key] == nil else { return }
        let pixels = Self.pixels(size, scale: window?.backingScaleFactor ?? 2), load = pictures.load
        loading[key] = Task { [weak self] in
            let image = await load(key, pixels)
            guard !Task.isCancelled, let self else { return }
            loading[key] = nil
            drawnPictures[key] = .some(image)
            redraw(key)
        }
    }

    /// The longer side. A very long picture is a little less sharp instead of taking all the memory.
    static func pixels(_ size: NSSize, scale: CGFloat) -> Int {
        let side = max(size.width, size.height) * scale, most = max(size.width, size.height) * (12_000_000 / max(size.width * size.height, 1)).squareRoot()
        return Int((min(side, most) / 256).rounded(.up)) * 256
    }

    private func redraw(_ key: String) {
        guard let textStorage else { return }
        textStorage.enumerateAttribute(.pictureKey, in: NSRange(location: 0, length: textStorage.length)) { value, range, _ in
            if value as? String == key { layoutManager?.invalidateDisplay(forCharacterRange: range) }
        }
    }

    private func picture(at event: NSEvent) -> String? {
        guard let layoutManager, let textContainer, let textStorage, textStorage.length > 0 else { return nil }
        let point = convert(event.locationInWindow, from: nil), place = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let glyph = layoutManager.glyphIndex(for: place, in: textContainer)
        guard layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer).contains(place) else { return nil }
        return textStorage.attribute(.pictureKey, at: layoutManager.characterIndexForGlyph(at: glyph), effectiveRange: nil) as? String
    }

    /// The item whose checkbox is under the pointer
    private func task(at event: NSEvent) -> Int? {
        guard let layoutManager, let textContainer, let textStorage, textStorage.length > 0, !edited.paragraphs.isEmpty else { return nil }
        let point = convert(event.locationInWindow, from: nil), place = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let index = paragraphIndex(at: layoutManager.characterIndexForGlyph(at: layoutManager.glyphIndex(for: place, in: textContainer)))
        guard ["☐", "☑"].contains(edited.paragraphs[index].content.marker) else { return nil }
        let sign = NSRange(location: letters(of: index..<index + 1).location, length: 1)
        return layoutManager.boundingRect(forGlyphRange: layoutManager.glyphRange(forCharacterRange: sign, actualCharacterRange: nil), in: textContainer).insetBy(dx: -4, dy: -3).contains(place) ? index : nil
    }

    /// A click on a picture enlarges it. Selecting a text that has pictures works as usual.
    override func mouseDown(with event: NSEvent) {
        // With the cursor in the text one click only chooses the picture.
        let key = event.clickCount == (isEditable ? 2 : 1) && event.modifierFlags.isDisjoint(with: [.shift, .command, .control]) ? picture(at: event) : nil
        staysAtStart = false
        onClick()
        if onStart != nil, !isCovered, event.modifierFlags.isDisjoint(with: [.shift, .command, .control]), let task = task(at: event) { return toggleTask(task) }
        if key == nil, !isEditable, !isCovered, event.modifierFlags.isDisjoint(with: [.command, .control]), let onStart {
            // The same click puts the cursor.
            setEditing(true, cursor: nil)
            onStart()
        }
        // It comes back after the button is released.
        super.mouseDown(with: event)
        guard let key, let window else { return }
        let end = NSApp.currentEvent.flatMap { $0.type == .leftMouseUp ? $0.locationInWindow : nil } ?? window.mouseLocationOutsideOfEventStream
        guard hypot(end.x - event.locationInWindow.x, end.y - event.locationInWindow.y) < 4 else { return }
        if !isEditable { setSelectedRange(NSRange(location: selectedRange().location, length: 0)) }
        pictures.onEnlarge(key)
    }

    private func markWords(showsFirst: Bool) {
        guard let content else { return }
        mark(content.words.isEmpty ? [] : content.words.ranges(in: string, outside: hiddenRanges + markers), showsFirst: showsFirst)
    }

    /// Dots and numbers of lists are not a part of the copied text.
    private var markers: [NSRange] {
        var ranges: [NSRange] = []
        textStorage?.enumerateAttribute(.listMarker, in: NSRange(location: 0, length: textStorage?.length ?? 0)) { value, range, _ in if value != nil { ranges.append(range) } }
        return ranges
    }

    private func layoutText() {
        guard let content, let scroll = enclosingScrollView else { return }
        shownWidth = scroll.contentSize.width
        // The new letters have no marks yet.
        mark([], showsFirst: false)
        formattedLayout = FormattedLayout(edited.paragraphs, width: max(shownWidth - margins, 120), l10n: content.l10n, pictures: pictures.shown.facts) { [weak self] in self?.draw($0, in: $1) }
        fitWidth()
        layoutAll()
    }

    private var margins: CGFloat { 2 * (textContainerInset.width + (textContainer?.lineFragmentPadding ?? 0)) }

    private func fitWidth() {
        guard let formattedLayout, let scroll = enclosingScrollView, let textContainer else { return }
        // A table with many columns does not get narrower than its words, it scrolls sideways. The text around it stays in sight.
        let isWide = formattedLayout.width > shownWidth - margins + 0.5
        isHorizontallyResizable = isWide
        scroll.hasHorizontalScroller = isWide
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        textContainer.widthTracksTextView = !isWide
        // The system does not count the width of a table.
        let whole = isWide ? formattedLayout.width + margins : shownWidth
        minSize = NSSize(width: isWide ? whole : 0, height: 0)
        autoresizingMask = isWide ? [] : [.width]
        setFrameSize(NSSize(width: whole, height: frame.height))
        textContainer.size = NSSize(width: whole - 2 * textContainerInset.width, height: .greatestFiniteMagnitude)
    }

    // MARK: Width

    /// The first text comes before the view has a size, and the preview gets wider with the narrow sidebar.
    override func layout() {
        if content != nil, let scroll = enclosingScrollView, scroll.contentSize.width > 0, abs(scroll.contentSize.width - shownWidth) > 0.5 {
            let isWaiting = wantedPlace != nil, isAtTop = scroll.contentView.bounds.minY <= 1
            layoutText()
            markWords(showsFirst: isWaiting)
            // The new letters may move the beginning of the text out of sight.
            if isAtTop, !isWaiting {
                super.layout()
                scroll.contentView.scroll(to: .zero)
                return scroll.reflectScrolledClipView(scroll.contentView)
            }
        }
        super.layout()
        keepStart()
    }

    // MARK: Copying

    /// The selected part with its styles, `nil` if nothing is selected
    var selectedPart: EditedText? {
        let parts = selectedRanges.map(\.rangeValue).filter { $0.length > 0 }.map { edited.part(textSelection($0)) }
        guard let first = parts.first else { return nil }
        return parts.count == 1 ? first : EditedText(parts.flatMap(\.paragraphs), embedded: first.embedded)
    }

    /// A selected part is copied with its styles and as a plain text.
    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.html, .string] }

    override func writeSelection(to pasteboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        guard let part = selectedPart else { return false }
        let (formats, text) = part.formats
        return (formats.map { PasteboardWriter.write($0, to: pasteboard) } ?? PasteboardWriter.write(.text(text), to: pasteboard)) == .written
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
        textStorage?.enumerateAttribute(.pictureName, in: NSIntersectionRange(range, NSRange(location: 0, length: textStorage?.length ?? 0))) { name, part, _ in
            guard let name else { return }
            result.addAttribute(.accessibilityCustomText, value: name, range: NSRange(location: part.location - range.location, length: part.length))
        }
        return result
    }

    // MARK: Drawing

    override func drawBack(in area: NSRect) {
        guard let layoutManager, let textContainer, let textStorage, textStorage.length > 0 else { return }
        let origin = textContainerOrigin
        let glyphs = layoutManager.glyphRange(forBoundingRect: area.offsetBy(dx: -origin.x, dy: -origin.y), in: textContainer)
        let visible = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil), all = NSRange(location: 0, length: textStorage.length)

        func blocks(_ key: NSAttributedString.Key, _ draw: (Any, NSRect) -> Void) {
            var place = visible.location
            while place < NSMaxRange(visible) {
                var range = NSRange()
                let value = textStorage.attribute(key, at: place, longestEffectiveRange: &range, in: all)
                if let value { draw(value, frame(of: range, layoutManager).offsetBy(dx: origin.x, dy: origin.y)) }
                place = NSMaxRange(range)
            }
        }
        blocks(.codeBlock) { value, frame in
            guard let block = value as? FormattedLayout.Block else { return }
            FormattedColors.fill.setFill()
            NSBezierPath(roundedRect: NSRect(x: frame.minX + block.left, y: frame.minY - 7, width: frame.width - block.left, height: frame.height + 14), xRadius: 8, yRadius: 8).fill()
        }
        blocks(.quoteBars) { value, frame in
            guard let block = value as? FormattedLayout.Block else { return }
            (NSColor(named: "accent") ?? .controlAccentColor).setFill()
            for level in 0..<block.count {
                NSBezierPath(roundedRect: NSRect(x: frame.minX + block.left + CGFloat(level) * FormattedLayout.quoteStep, y: frame.minY, width: 3, height: frame.height), xRadius: 1.5, yRadius: 1.5).fill()
            }
        }
        blocks(.rule) { value, frame in
            guard let block = value as? FormattedLayout.Block else { return }
            (NSColor(named: "line") ?? .separatorColor).setFill()
            NSRect(x: frame.minX + block.left, y: frame.midY.rounded(), width: frame.width - block.left, height: 1).fill()
        }
        drawCheckboxes(visible, textStorage, layoutManager, origin)
        for key in [NSAttributedString.Key.inlineCode, .textMark] {
            textStorage.enumerateAttribute(key, in: visible) { value, range, _ in
                guard let color = value as? NSColor else { return }
                color.setFill()
                for rect in pieces(of: range, layoutManager, textContainer) {
                    NSBezierPath(roundedRect: rect.offsetBy(dx: origin.x, dy: origin.y), xRadius: key == .inlineCode ? 4 : 3, yRadius: key == .inlineCode ? 4 : 3).fill()
                }
            }
        }
    }

    private func drawCheckboxes(_ visible: NSRange, _ textStorage: NSTextStorage, _ layoutManager: NSLayoutManager, _ origin: NSPoint) {
        let string = textStorage.string as NSString
        textStorage.enumerateAttribute(.listMarker, in: visible) { value, range, _ in
            guard value != nil, range.length > 0 else { return }
            let sign = string.substring(with: NSRange(location: range.location, length: 1)), isDone = sign == "☑"
            guard FormattedLayout.isCheckbox(sign), let font = textStorage.attribute(.font, at: NSMaxRange(range) - 1, effectiveRange: nil) as? NSFont else { return }
            let color = NSColor(named: isDone ? "accent" : "textSecondary") ?? .labelColor
            let look = NSImage.SymbolConfiguration(pointSize: font.pointSize, weight: .medium).applying(.init(paletteColors: isDone ? [NSColor(named: "onAccent") ?? .white, color] : [color]))
            guard let image = NSImage(systemSymbolName: isDone ? "checkmark.square.fill" : "square", accessibilityDescription: nil)?.withSymbolConfiguration(look) else { return }
            let glyph = layoutManager.glyphIndexForCharacter(at: range.location), line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil), place = layoutManager.location(forGlyphAt: glyph)
            let middle = line.minY + place.y - font.capHeight / 2
            image.draw(in: NSRect(x: origin.x + line.minX + place.x - 1.5, y: origin.y + middle - image.size.height / 2, width: image.size.width, height: image.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }

    /// From the first line to the last one, the whole width of the column.
    private func frame(of range: NSRange, _ manager: NSLayoutManager) -> NSRect {
        let glyphs = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        guard glyphs.length > 0 else { return .zero }
        let first = glyphs.location, last = NSMaxRange(glyphs) - 1
        let line = manager.lineFragmentRect(forGlyphAt: first, effectiveRange: nil)
        let top = manager.lineFragmentUsedRect(forGlyphAt: first, effectiveRange: nil), bottom = manager.lineFragmentUsedRect(forGlyphAt: last, effectiveRange: nil)
        // In a cell the line is as wide as the cell, elsewhere as the visible part of the text.
        let isInCell = (textStorage?.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle)?.textBlocks.isEmpty == false
        let padding = isInCell ? 0 : textContainer?.lineFragmentPadding ?? 0, spacing = (textStorage?.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle)?.lineSpacing ?? 0
        let right = isInCell ? line.maxX : min(line.maxX, shownWidth - 2 * textContainerInset.width) - padding
        return NSRect(x: line.minX + padding, y: top.minY, width: max(right - line.minX - padding, 0), height: bottom.maxY - spacing - top.minY)
    }

    private func pieces(of range: NSRange, _ manager: NSLayoutManager, _ container: NSTextContainer) -> [NSRect] {
        guard range.length > 0, let font = textStorage?.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont else { return [] }
        let glyphs = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        var result: [NSRect] = []
        manager.enumerateLineFragments(forGlyphRange: glyphs) { line, used, _, lineGlyphs, _ in
            let part = NSIntersectionRange(lineGlyphs, glyphs)
            guard part.length > 0 else { return }
            let bounds = manager.boundingRect(forGlyphRange: part, in: container), width = min(bounds.maxX, used.maxX) - bounds.minX
            guard width > 0 else { return }
            let baseline = line.minY + manager.location(forGlyphAt: part.location).y
            result.append(NSRect(x: bounds.minX - 2, y: baseline - font.ascender - 1.5, width: width + 4, height: font.ascender - font.descender + 3))
        }
        return result
    }
}

extension NSAttributedString.Key {
    static let codeBlock = NSAttributedString.Key("TorbynaCodeBlock")
    static let quoteBars = NSAttributedString.Key("TorbynaQuote")
    static let rule = NSAttributedString.Key("TorbynaRule")
    static let inlineCode = NSAttributedString.Key("TorbynaInlineCode")
    static let textMark = NSAttributedString.Key("TorbynaTextMark")
    static let pictureName = NSAttributedString.Key("TorbynaPicture")
    static let pictureKey = NSAttributedString.Key("TorbynaPictureKey")
}
