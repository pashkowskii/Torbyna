import AppKit
import SwiftUI
import TorbynaCore

/// The selected item: what it is, its content and what can be done with it.
struct PreviewColumn: View {
    let model: PanelModel
    /// The distance from the top of the panel to the block with the text
    static let blockTop: CGFloat = 60
    /// The same on the whole panel, above and below
    static let wholeMargin: CGFloat = 52
    /// The line of actions under the block
    static let actionsHeight: CGFloat = 52

    var body: some View {
        Group {
            if let group = model.shownGroup {
                GroupPreview(model: model, group: group)
            } else if let shown = model.shown {
                ItemPreview(model: model, shown: shown)
            } else {
                Group {
                    if model.selection == nil {
                        Text("The selected item will be shown here").foregroundStyle(Theme.textSecondary)
                    } else {
                        Color.clear
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .fieldBox(radius: ItemPreview.radius, fill: Theme.block, isRaised: false)
                .focusRing(model.focus == .preview, radius: ItemPreview.radius)
                .padding(.top, Self.blockTop)
                .padding(.bottom, Self.actionsHeight)
            }
        }
        .padding(.leading, model.isWholePanel ? 12 : 4)
        .padding(.trailing, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Item content"))
    }
}

private struct ItemPreview: View {
    let model: PanelModel
    let shown: ShownItem
    @State private var tagAnchor = MenuAnchor()
    @State private var moreAnchor = MenuAnchor()
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @State private var imageTextHeight: CGFloat = 0

    static let radius = Theme.blockRadius

    private var item: ClipItem { shown.item }
    private var fileNames: [String] { item.fileURLs.map(\.lastPathComponent) }
    private var secrets: ExactTextView.Secrets {
        !model.settings.hidesSecrets || model.showsSecrets ? .shown : model.isConcealed(item) ? .allHidden : .hidden
    }

    var body: some View {
        let isWhole = model.isWholePanel
        GeometryReader { column in
            VStack(spacing: 0) {
                ZStack {
                    // The same line as the search field: both are 34 high and 12 under the edge.
                    if model.showsStyleRow {
                        StyleRow(model: model, moreAnchor: moreAnchor).transition(.opacity)
                    } else {
                        header.transition(.opacity)
                    }
                }
                .frame(height: isWhole ? StyleRow.height : 38)
                .animation(reducesMotion ? nil : .easeInOut(duration: 0.12), value: model.showsStyleRow)
                .padding(.top, isWhole ? 9 : 10)
                .padding(.bottom, isWhole ? 9 : 12)
                PreviewBlock(model: model) { content }
                if let text = item.imageText { imageText(text, maxHeight: column.size.height / 3) }
                if let match = model.foundLine { fileText(match) }
                if isWhole { WholePanelLine(model: model) } else { ActionLine(model: model) }
            }
        }
        .onAppear { model.onOpenTags = openTags }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            ClipIcon(type: item.type, content: item.text ?? "", fileNames: fileNames, fileSet: item.fileSet)
            VStack(alignment: .leading, spacing: 2) {
                typeName
                HStack(spacing: 0) {
                    if item.sourceName != nil { AppIcon(bundleID: item.sourceBundleID) }
                    ViewThatFits(in: .horizontal) {
                        Text(verbatim: metadata.text)
                        // The icon already says which app it was. The size is more important.
                        if let short = metadata.short { Text(verbatim: short) }
                        Text(verbatim: metadata.text)
                    }
                    .lineLimit(1)
                    .layoutPriority(1)
                    if !item.tags.isEmpty { Text(item.tags.line).lineLimit(1).padding(.leading, 8) }
                }
                .font(Theme.meta)
                .foregroundStyle(Theme.textSecondary)
                .help(Text(verbatim: ([metadata.text, metadata.size].compactMap(\.self) + item.tags.map(\.name)).joined(separator: " · ")))
                .accessibilityElement(children: .combine)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            PreviewActions(model: model, ids: [item.id], isPinned: item.isPinned, tagAnchor: tagAnchor, openTags: openTags)
        }
    }

    /// Takes the item from the model: ⌘T keeps this function from the first drawing.
    private func openTags() {
        guard let item = model.shown?.item else { return }
        // The header is not there while the text is edited.
        (model.showsStyleRow ? moreAnchor : tagAnchor).open(model.tagMenu(for: [item.id], current: [item.tags]))
    }

    @ViewBuilder private var typeName: some View {
        let name = Text(verbatim: ClipPresentation(item.type, fileNames: fileNames, fileSet: item.fileSet).label(model.l10n)).font(
            .system(size: 14, weight: .semibold)
        ).lineLimit(1)
        if item.type.isChangeable {
            Button {
                Task { await model.openPicker(item.id) }
            } label: {
                HStack(spacing: 5) {
                    name
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                }
                .padding(.horizontal, 4)
            }
            .buttonStyle(QuietButtonStyle(radius: 5))
            .padding(.leading, -4)
            .help(Text("Change Type or Language…"))
            .accessibilityHint(Text("Change Type or Language…"))
        } else {
            name.accessibilityAddTraits(.isHeader)
        }
    }

    /// `size` is what the header has no room for, `short` is for files if the whole text does not fit.
    private var metadata: (text: String, short: String?, size: String?) {
        let time = model.l10n.time(.make(copiedAt: item.lastCopiedAt, isPinned: item.isPinned, now: model.now, calendar: model.calendar))
        var bytes: String?
        var short: String?
        let size: String?
        switch item.content {
        case .text(let text):
            size = model.l10n.byteCount(model.styledDrafts[item.id]?.byteCount ?? (model.drafts[item.id] ?? text).utf8.count)
        case .image(let info): (size, bytes) = ("\(info.width) × \(info.height)", model.l10n.byteCount(info.byteCount))
        case .files(let urls):
            size = model.sizes.facts(urls, model.l10n)
            if item.sourceBundleID != nil { short = [time, size].compactMap(\.self).joined(separator: " · ") }
        }
        return ([item.sourceName, time, size].compactMap(\.self).joined(separator: " · "), short, bytes)
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        switch item.content {
        case .text:
            if model.showsFormatting, case .text(let text, let places) = model.formatting {
                let draft = model.styledDrafts[item.id]
                FormattedTextPreview(
                    text: draft?.original ?? text,
                    hidden: draft == nil ? places : draft?.hidden,
                    showsSecrets: secrets == .shown,
                    words: model.foundWords,
                    l10n: model.l10n,
                    pictures: model.picturesOfText,
                    isFocused: model.focus == .preview || model.focus == .text,
                    onFocus: { if model.focus != .text { model.focus = model.search.isOpen ? .text : .preview } },
                    editing: .init(
                        isOn: model.isEditing,
                        draft: draft,
                        cursor: model.cursors[item.id],
                        onStart: { model.focus = .text },
                        onEdit: { model.edit($0, of: item, draft?.original ?? text) },
                        onSelect: { model.rememberCursor($0, of: item.id) },
                        styles: model.styles,
                        isPlain: model.isPlainOriginal,
                        previous: model.textBeforeFormatting(item.id)
                    ),
                    pasteboard: model.pasteboard,
                    isConcealed: model.isConcealed(item),
                    isOnWholePanel: model.isWholePanel,
                    textReturn: model.textReturn,
                    onView: {
                        model.textView = $0
                        connectSearch($0, model)
                    }
                )
                .id(item.id)
            } else {
                TextPreview(model: model, shown: shown, secrets: secrets)
            }
        case .image(let info):
            ImagePreview(
                model: model,
                id: item.id,
                info: info,
                areas: item.hiddenAreas,
                isHidden: model.hidesImageParts,
                onTap: { model.enlargeImage() }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .topTrailing) { EnlargeButton { model.enlargeImage() } }
        case .files: FilesPreview(model: model, files: ShownFile.files(of: [item], isNumbered: false))
        }
    }

    private func fileText(_ line: (text: String, secrets: [NSRange])) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Found in the file").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textSecondary)
                .accessibilityAddTraits(.isHeader)
            MarkedText(
                text: line.text,
                secrets: secrets == .shown ? [] : line.secrets,
                words: model.foundWords,
                font: .systemFont(ofSize: 14)
            )
            .lineLimit(5)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(Text(verbatim: secrets == .shown ? line.text : line.text.hiding(line.secrets, as: model.l10n("hidden"))))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .fieldBox(radius: Self.radius, fill: Theme.block, isRaised: false)
        .padding(.top, 10)
    }

    /// Takes as much as the text needs, but at most a third of the column.
    private func imageText(_ text: String, maxHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text("Text in the image").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textSecondary).lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Copy Text") { Task { await model.copyImageText(item) } }
                    .buttonStyle(LinkButtonStyle())
                    .font(.system(size: 13, weight: .medium))
                    .help(Text(verbatim: "\(model.l10n("Copy Text")) ⇧⌘C"))
                    .fixedSize()
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
            ExactTextView(
                text: text,
                isMonospaced: false,
                label: model.l10n("Text in the image"),
                secrets: secrets,
                known: shown.known,
                words: model.foundWords,
                topMargin: 6,
                isFocused: model.focus == .preview,
                onFocus: { model.focus = .preview },
                onHeight: { imageTextHeight = $0 },
                pasteboard: model.pasteboard
            )
            .id(item.id)
        }
        .frame(height: min(maxHeight, 34 + max(imageTextHeight, 20)))
        .fieldBox(radius: Self.radius, fill: Theme.block, isRaised: false)
        .clipped(radius: Self.radius)
        .padding(.top, 10)
    }
}

/// Pinning, tags and deleting, for one item or for several.
struct PreviewActions: View {
    let model: PanelModel
    let ids: [UUID]
    let isPinned: Bool
    let tagAnchor: MenuAnchor
    let openTags: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            action(isPinned ? "Unpin" : "Pin", "pin", shortcut: "⌘P", isOn: isPinned) { Task { await model.togglePin(ids) } }
            action("Tags", "tag", shortcut: "⌘T", run: openTags).background(MenuAnchorView(anchor: tagAnchor))
            action("Delete", "trash", shortcut: "⌘⌫", color: Theme.danger) { Task { await model.delete(ids) } }
        }
        .padding(3)
        .fieldBox(radius: .capsule(height: 34, solid: 9))
    }

    private func action(
        _ name: LocalizedStringResource,
        _ symbol: String,
        shortcut: String,
        isOn: Bool = false,
        color: Color = Theme.text,
        run: @escaping () -> Void
    ) -> some View {
        Button(action: run) {
            Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(isOn ? Theme.accent : color).frame(width: 32, height: 28)
        }
        .buttonStyle(QuietButtonStyle(fill: isOn ? Theme.selection : .clear, radius: .capsule(height: 28, solid: 7)))
        .help(Text(verbatim: "\(model.l10n(name)) \(shortcut)"))
        .accessibilityLabel(Text(verbatim: model.l10n(name)))
    }
}

extension PanelModel {
    var picturesOfText: PicturesOfText {
        PicturesOfText(
            shown: shownPictures,
            isHidden: hidesImageParts,
            load: { [weak self] in await self?.picture($0, maxPixelSize: $1) },
            onEnlarge: { [weak self] in self?.enlargePicture($0) }
        )
    }
}

/// "Find and Replace" works in the text of the shown item.
@MainActor private func connectSearch(_ view: CodeTextView, _ model: PanelModel) {
    view.findLine = .init(title: model.l10n("Find and Replace"), model: model)
    model.search.connect(view)
}

/// Shows the plain text at once. The colors come when the selection or the typing rests for a moment.
private struct TextPreview: View {
    struct Source: Equatable {
        let id: UUID
        let type: ClipType
        let text: String

        static func == (a: Source, b: Source) -> Bool { a.id == b.id && a.type == b.type && a.text.isExactly(b.text) }
    }

    let model: PanelModel
    let shown: ShownItem
    let secrets: ExactTextView.Secrets
    @State private var colors: (source: Source, runs: [SyntaxRun])?

    var body: some View {
        let item = shown.item
        let type = model.shownType(of: item)
        let source = Source(id: item.id, type: type, text: model.editedText(item.id) ?? item.text ?? "")
        // The colors of another item, type or text never fit. Until the new ones come, the letters keep theirs.
        ExactTextView(
            text: source.text,
            runs: colors?.source == source ? colors?.runs : nil,
            isMonospaced: ClipPresentation(type).isMonospaced,
            growsIfFits: model.isSidebarCollapsed,
            label: model.l10n("Item content"),
            secrets: secrets,
            known: shown.known,
            words: model.foundWords,
            style: CodeStyle(type),
            isFocused: model.focus == .text,
            isDraft: model.isEdited(item.id),
            previous: model.textBeforeConversion(item.id),
            onFocus: { model.focus = .text },
            onEdit: { model.edit($0, of: item) },
            isOnWholePanel: model.isWholePanel,
            textReturn: model.textReturn,
            styles: model.showsStyleRow ? model.styles : nil,
            pasteboard: model.pasteboard,
            onView: { connectSearch($0, model) }
        )
        .id(item.id)
        .task(id: source) {
            // Each analysis starts a separate process.
            try? await Task.sleep(for: .milliseconds(colors?.source.id == item.id ? 300 : 200))
            guard !Task.isCancelled else { return }
            await model.findConversion(in: source.text, of: source.id)
            let runs = await SyntaxHighlighter.runs(of: source.text, type: source.type)
            if !Task.isCancelled { colors = (source, runs) }
        }
    }
}

/// The small copy of the image comes first, then the full one in the same place.
struct ImagePreview: View {
    let model: PanelModel
    let id: UUID
    let info: ImageInfo
    let areas: [ImageArea]
    let isHidden: Bool
    var onTap: (() -> Void)?
    @State private var small: (id: HiddenImage, image: CGImage)?
    @State private var full: (id: HiddenImage, images: (image: CGImage, hidden: CGImage))?
    @State private var isMissing = false

    var body: some View {
        let key = HiddenImage(id: id, areas: areas)
        // The full copy is not larger than this either.
        let scale = min(1, 2000 / CGFloat(max(info.width, info.height, 1)))
        Group {
            if let image = full?.id == key ? (isHidden ? full?.images.hidden : full?.images.image) : small?.id == key ? small?.image : nil {
                let picture = Image(decorative: image, scale: 1).resizable()
                    .aspectRatio(CGFloat(max(info.width, 1)) / CGFloat(max(info.height, 1)), contentMode: .fit)
                    .onPaper(image)
                    .frame(maxWidth: CGFloat(info.width) * scale, maxHeight: CGFloat(info.height) * scale)
                    .clipShape(.rect(cornerRadius: 6))
                Group {
                    if let onTap { Button(action: onTap) { picture.contentShape(.rect) }.buttonStyle(.plain) } else { picture }
                }
                .padding(10)
            } else if isMissing {
                Text("Image unavailable").foregroundStyle(Theme.textSecondary)
            } else {
                Color.clear
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Item content"))
        .accessibilityHint(onTap == nil ? Text(verbatim: "") : Text("Enlarge"))
        .task(id: key) {
            isMissing = false
            if let image = await model.images.thumbnail(id, hiding: areas), !Task.isCancelled { small = (key, image) }
            // A large image takes a while to decode, so the selection has to rest first.
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            let images = await model.images.preview(id, hiding: areas)
            guard !Task.isCancelled else { return }
            full = images.map { (key, $0) }
            isMissing = images == nil
        }
    }
}

extension ShownItem {
    var known: ExactTextView.Known { .init(text: text, secrets: secrets, isConcealed: item.isConcealed) }
}

/// The exact text with all whitespace. Code does not wrap, it scrolls sideways.
struct ExactTextView: NSViewRepresentable {
    struct Known {
        let text: String, secrets: [NSRange]
        /// See `ClipItem.isConcealed`.
        var isConcealed = false
    }

    /// `allHidden` is for a copy that a password manager marked as confidential.
    enum Secrets { case shown, hidden, allHidden }

    let text: String
    /// `nil` while the colors of this text are not known.
    var runs: [SyntaxRun]?
    let isMonospaced: Bool
    /// Code gets a little larger if its longest line still fits.
    var growsIfFits = false
    let label: String
    var secrets = Secrets.shown
    /// The places of passwords if they are already known for this text.
    var known: Known?
    /// Where the parts of a joined text begin.
    var parts: [TextPart] = []
    /// Code between usual texts
    var codeRanges: [NSRange] = []
    /// The words of the search, marked in the text.
    var words = FoundWords()
    /// How code of this type is usually written.
    var style = CodeStyle(.code(nil))
    var topMargin: CGFloat = 14
    /// The panel wants the keyboard to be in the text.
    var isFocused = false
    /// Another text that is still an edit of the same item can be taken back with ⌘Z.
    var isDraft = false
    /// The text before a draft that another view has made
    var previous: String?
    var onFocus: () -> Void = {}
    /// The height of the whole text with its margins.
    var onHeight: ((CGFloat) -> Void)?
    /// Makes the text editable.
    var onEdit: ((String) -> Void)?
    var isOnWholePanel = false
    var textReturn: TextReturn?
    /// The text may get its first style.
    var styles: StyleControls?
    /// Where the copied parts go
    let pasteboard: NSPasteboard
    /// A part of this text is confidential, even if the text is not hidden whole.
    var isConcealed = false
    var onView: (CodeTextView) -> Void = { _ in }

    /// What the view shows now. An update without changes keeps the selection.
    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: String?
        var isMonospaced = false
        /// `nil` after typing: new letters took the color of their neighbors, so the colors have to be put again.
        var runs: [SyntaxRun]? = []
        var secrets = Secrets.shown
        var words = FoundWords()
        /// The text or its blurred parts changed, so the words have to be found again.
        var needsMarks = false
        /// The number of letters in the longest line of code.
        var longestLine = 0
        var height: CGFloat = 0
        var onEdit: ((String) -> Void)?

        private let undoManager = UndoManager()

        /// Undo belongs to this text only, not to the whole window.
        func undoManager(for view: NSTextView) -> UndoManager? { undoManager }

        /// Undo and redo do not always report a change of the text, and an old draft would be pasted then.
        func watchUndo(of view: NSTextView) {
            for name in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
                NotificationCenter.default.addObserver(self, selector: #selector(undoOrRedo), name: name, object: undoManager)
            }
            self.view = view
        }

        private weak var view: NSTextView?

        /// Makes the change from this text one step of undo.
        /// - Parameter hidden: `nil` if everything was visible.
        func remember(_ old: String, hidden: [NSRange]?) {
            func register() {
                undoManager.registerUndo(withTarget: self) { target in MainActor.assumeIsolated { target.bringBack(old, hidden: hidden) } }
            }
            if undoManager.isUndoing || undoManager.isRedoing { return register() }
            // This does not happen inside a key press, so the typing before or after it would get into the same step.
            while undoManager.groupingLevel > 0 { undoManager.endUndoGrouping() }
            undoManager.groupsByEvent = false
            undoManager.beginUndoGrouping()
            register()
            undoManager.endUndoGrouping()
            undoManager.groupsByEvent = true
        }

        private func bringBack(_ old: String, hidden: [NSRange]?) {
            guard let view = view as? CodeTextView, let storage = view.textStorage else { return }
            remember(view.string, hidden: secrets == .shown ? nil : view.hiddenRanges)
            storage.setAttributedString(NSAttributedString(string: old, attributes: view.typingAttributes))
            if secrets != .shown { view.hide(hidden ?? SecretFinder.ranges(in: old, isConcealed: secrets == .allHidden)) }
            view.setSelectedRange(NSRange(location: 0, length: 0))
        }

        @objc private func undoOrRedo(_ notification: Notification) {
            if let view { take(view) }
        }

        func textDidChange(_ notification: Notification) {
            if let view = notification.object as? NSTextView { take(view) }
        }

        private func take(_ view: NSTextView) {
            var new = view.string
            new.makeContiguousUTF8()
            guard text?.isExactly(new) != true else { return }
            (text, runs, needsMarks) = (new, nil, true)
            if isMonospaced, let view = view as? CodeTextView { view.guides = IndentGuides(new, usualStep: view.style.step) }
            onEdit?(new)
        }

        func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
            // ⌃Return would insert a special separator that other apps do not take for a line break.
            guard selector == #selector(NSResponder.insertLineBreak) else { return false }
            view.insertNewlineIgnoringFieldEditor(nil)
            return true
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = CodeTextView.scrollableTextView()
        guard let view = scroll.documentView as? CodeTextView else { return scroll }
        view.prepare(in: scroll, topMargin: topMargin)
        view.isEditable = onEdit != nil
        view.allowsUndo = onEdit != nil
        view.delegate = context.coordinator
        context.coordinator.watchUndo(of: view)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? CodeTextView else { return }
        view.setAccessibilityLabel(label)
        let shown = context.coordinator
        shown.onEdit = { [onEdit, weak styles] in
            onEdit?($0)
            styles?.countSteps()
        }
        view.isOnWholePanel = isOnWholePanel
        view.comeBack(to: textReturn)
        if view.style != style {
            view.style = style
            if view.guides != nil { view.guides = IndentGuides(view.string, usualStep: style.step) }
        }
        view.parts = parts
        view.onFocus = onFocus
        // Tab does not get under an editor.
        view.isCovered = !context.environment.isEnabled
        view.wantsFocus = isFocused
        view.pasteboard = pasteboard
        view.isConcealed = isConcealed || known?.isConcealed == true || secrets == .allHidden
        view.onPaste = styles.map { styles in { [weak styles] in styles?.paste($0) ?? false } }
        styles?.connect(plain: view)
        if shown.text?.isExactly(text) != true || shown.isMonospaced != isMonospaced {
            let old = shown.text
            let isNew = old?.isExactly(text) != true
            let hidden = shown.secrets == .shown ? nil : view.hiddenRanges
            shown.longestLine = isMonospaced && text.utf16.count <= 100_000 ? Self.longestLine(text) : .max
            show(text, in: scroll, view, fontSize: fontSize(in: scroll, shown.longestLine))
            (shown.text, shown.isMonospaced, shown.runs, shown.secrets) = (text, isMonospaced, [], .shown)
            (shown.words, shown.needsMarks) = (FoundWords(), true)
            view.breakUndoCoalescing()
            // Otherwise the steps of undo belong to the text that is gone.
            if isNew {
                if isDraft, let old = old ?? previous { shown.remember(old, hidden: hidden) } else { view.undoManager?.removeAllActions() }
            }
        }
        if shown.secrets != secrets {
            view.hide(secrets == .shown ? [] : knownSecrets ?? SecretFinder.ranges(in: view.string, isConcealed: secrets == .allHidden))
            (shown.secrets, shown.needsMarks) = (secrets, true)
        }
        if isMonospaced, let font = view.typingAttributes[.font] as? NSFont {
            let size = fontSize(in: scroll, shown.longestLine)
            if font.pointSize != size, !view.hasMarkedText() { resize(view, to: size) }
        }
        if let onHeight { measure(view, shown, onHeight) }
        // Unfinished input method composition has its own look.
        if let runs, shown.runs != runs, !view.hasMarkedText(), let storage = view.textStorage {
            storage.beginEditing()
            Self.color(storage, with: runs)
            storage.endEditing()
            shown.runs = runs
        }
        if shown.words != words || shown.needsMarks {
            // Typing and the button "Passwords" do not move the text, a new text or query does.
            view.mark(words.isEmpty ? [] : words.ranges(in: view.string, outside: view.hiddenRanges), showsFirst: shown.words != words)
            (shown.words, shown.needsMarks) = (words, false)
        }
        onView(view)
    }

    /// The search for passwords may take a while in a long text, so it is done before the text is shown.
    private var knownSecrets: [NSRange]? {
        guard let known, known.text.isExactly(text), known.isConcealed == (secrets == .allHidden) else { return nil }
        return known.secrets
    }

    private func measure(_ view: NSTextView, _ shown: Coordinator, _ onHeight: @escaping (CGFloat) -> Void) {
        guard let manager = view.layoutManager, let container = view.textContainer else { return }
        manager.ensureLayout(for: container)
        let height = ceil(manager.usedRect(for: container).height) + 2 * topMargin
        guard height != shown.height else { return }
        shown.height = height
        // Never changes the state in the middle of a SwiftUI update.
        DispatchQueue.main.async { onHeight(height) }
    }

    // MARK: Fonts

    static let codeSize: CGFloat = 12.5, largeCodeSize: CGFloat = 13

    private static func longestLine(_ text: String) -> Int {
        text.split(whereSeparator: \.isNewline).reduce(0) { longest, line in
            max(longest, line.reduce(0) { $0 + ($1 == "\t" ? 4 - $0 % 4 : 1) })
        }
    }

    private func fontSize(in scroll: NSScrollView, _ longestLine: Int) -> CGFloat {
        guard growsIfFits, longestLine != .max else { return Self.codeSize }
        let letter = ("0" as NSString).size(withAttributes: [
            .font: NSFont.monospacedSystemFont(ofSize: Self.largeCodeSize, weight: .regular)
        ]).width
        return CGFloat(longestLine) * letter + 28 <= scroll.contentSize.width ? Self.largeCodeSize : Self.codeSize
    }

    /// The text, its colors, the cursor and undo stay.
    private func resize(_ view: CodeTextView, to size: CGFloat) {
        let new = attributes(size)
        guard let storage = view.textStorage, let font = new[.font], let style = new[.paragraphStyle] else { return }
        storage.beginEditing()
        storage.addAttributes([.font: font, .paragraphStyle: style], range: NSRange(location: 0, length: storage.length))
        storage.endEditing()
        view.typingAttributes.merge([.font: font, .paragraphStyle: style]) { $1 }
        view.needsDisplay = true
    }

    private func attributes(_ codeSize: CGFloat) -> [NSAttributedString.Key: Any] {
        let font = isMonospaced ? NSFont.monospacedSystemFont(ofSize: codeSize, weight: .regular) : .systemFont(ofSize: 14)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = max(0, 20 - NSLayoutManager().defaultLineHeight(for: font))
        style.tabStops = []
        style.defaultTabInterval = 4 * ("0" as NSString).size(withAttributes: [.font: font]).width
        return [.font: font, .paragraphStyle: style, .foregroundColor: NSColor(named: "text") ?? .labelColor]
    }

    static func color(_ storage: NSMutableAttributedString, with runs: [SyntaxRun]) {
        let all = NSRange(location: 0, length: storage.length)
        storage.addAttribute(.foregroundColor, value: NSColor(named: "text") ?? .labelColor, range: all)
        let colors = SyntaxRun.Role.allCases.map { NSColor(named: $0.colorName) ?? .labelColor }
        for run in runs where NSMaxRange(run.range) <= all.length {
            storage.addAttribute(.foregroundColor, value: colors[run.role.rawValue], range: run.range)
        }
    }

    private func show(_ text: String, in scroll: NSScrollView, _ view: CodeTextView, fontSize: CGFloat) {
        view.isHorizontallyResizable = isMonospaced
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        view.textContainer?.widthTracksTextView = !isMonospaced
        if isMonospaced {
            view.textContainer?.size = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        }
        scroll.hasHorizontalScroller = isMonospaced
        // Only the visible part of a huge text is laid out. Otherwise the panel is busy with it for minutes.
        let isHuge = text.utf8.count > 1_000_000
        view.layoutManager?.allowsNonContiguousLayout = isHuge
        view.layoutManager?.backgroundLayoutEnabled = !isHuge
        let attributes = attributes(fontSize)
        let letters = NSMutableAttributedString(string: text, attributes: attributes)
        for range in codeRanges {
            letters.addAttribute(.font, value: NSFont.monospacedSystemFont(ofSize: Self.codeSize, weight: .regular), range: range)
        }
        view.textStorage?.setAttributedString(letters)
        view.typingAttributes = attributes
        view.guides = isMonospaced ? IndentGuides(text, usualStep: style.step) : nil
        view.setSelectedRange(NSRange(location: 0, length: 0))
    }
}
