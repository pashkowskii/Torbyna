import AppKit
import TorbynaCore
import SwiftUI

/// The selected item: what it is, its content and what can be done with it.
struct PreviewColumn: View {
    let model: PanelModel

    var body: some View {
        Group {
            if let group = model.shownGroup {
                GroupPreview(model: model, group: group)
            } else if let shown = model.shown {
                ItemPreview(model: model, shown: shown)
            } else {
                Group {
                    if model.selection == nil { Text("The selected item will be shown here").foregroundStyle(Theme.textSecondary) } else { Color.clear }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .fieldBox(radius: ItemPreview.radius, fill: Theme.block, isRaised: false)
                .focusRing(model.focus == .preview, radius: ItemPreview.radius)
                .padding(.top, 60)
                .padding(.bottom, 52)
            }
        }
        .padding(.leading, 4)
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
    @State private var imageTextHeight: CGFloat = 0

    static let radius = Theme.blockRadius

    private var item: ClipItem { shown.item }
    private var fileNames: [String] {
        if case .files(let urls) = item.content { urls.map(\.lastPathComponent) } else { [] }
    }
    private var secrets: ExactTextView.Secrets { !model.settings.hidesSecrets || model.showsSecrets ? .shown : item.isConcealed ? .allHidden : .hidden }

    var body: some View {
        GeometryReader { column in
            VStack(spacing: 0) {
                header.frame(height: 38).padding(.top, 10).padding(.bottom, 12)
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .fieldBox(radius: Self.radius, fill: Theme.block, isRaised: false)
                    .clipped(radius: Self.radius)
                    .focusRing(model.focus == .text || model.focus == .preview, radius: Self.radius)
                if let text = item.imageText { imageText(text, maxHeight: column.size.height / 3) }
                if let match = foundLine { fileText(match) }
                notes
                if model.drafts[item.id] != nil { editNote }
                footer.frame(height: 32).padding(.vertical, 10)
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
                    Text(verbatim: metadata.text).lineLimit(1).layoutPriority(1)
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
        tagAnchor.open(model.tagMenu(for: [item.id], current: [item.tags]))
    }

    @ViewBuilder private var typeName: some View {
        let name = Text(verbatim: ClipPresentation(item.type, fileNames: fileNames, fileSet: item.fileSet).label(model.l10n)).font(.system(size: 14, weight: .semibold)).lineLimit(1)
        if item.type.isChangeable {
            Button { Task { await model.openPicker(item.id) } } label: {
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

    /// `size` is what the header has no room for.
    private var metadata: (text: String, size: String?) {
        let time = model.l10n.time(.make(copiedAt: item.lastCopiedAt, isPinned: item.isPinned, now: model.now, calendar: model.calendar))
        var bytes: String?
        let size: String
        switch item.content {
        case .text(let text): size = model.l10n.byteCount((model.drafts[item.id] ?? text).utf8.count)
        case .image(let info): (size, bytes) = ("\(info.width) × \(info.height)", model.l10n.byteCount(info.byteCount))
        case .files(let urls): size = model.l10n.fileCount(urls.count)
        }
        return ([item.sourceName, time, size].compactMap(\.self).joined(separator: " · "), bytes)
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        switch item.content {
        case .text:
            if model.showsFormatting, case .text(let text, let places) = model.formatting {
                FormattedTextPreview(
                    text: text, hidden: secrets == .shown ? [] : places, words: model.foundWords, l10n: model.l10n, pictures: model.picturesOfText,
                    isFocused: model.focus == .preview, onFocus: { model.focus = .preview }
                )
                .id(item.id)
            } else {
                TextPreview(model: model, shown: shown, secrets: secrets)
            }
        case .image(let info):
            ImagePreview(model: model, id: item.id, info: info, areas: item.hiddenAreas, isHidden: model.hidesImageParts, onTap: { model.enlargeImage() })
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .topTrailing) { EnlargeButton { model.enlargeImage() } }
        case .files: FilesPreview(model: model, files: ShownFile.files(of: [item], isNumbered: false))
        }
    }

    /// The line of a file that the search found, the same as in the list. The text of a single picture is shown whole.
    private var foundLine: (text: String, secrets: [NSRange])? {
        guard case .files = item.content, item.imageText == nil, let row = model.list.items.first(where: { $0.id == item.id }), let line = row.fileMatch else { return nil }
        return (line, row.secrets)
    }

    private func fileText(_ line: (text: String, secrets: [NSRange])) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Found in the file").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textSecondary).accessibilityAddTraits(.isHeader)
            MarkedText(text: line.text, secrets: secrets == .shown ? [] : line.secrets, words: model.foundWords, font: .systemFont(ofSize: 14))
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
                Text("Text in the image").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textSecondary).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Copy Text") { Task { await model.copyImageText(item) } }
                    .buttonStyle(LinkButtonStyle())
                    .font(.system(size: 13, weight: .medium))
                KeyLabel(key: "⇧⌘C").accessibilityHidden(true)
            }
            .padding(.leading, 14)
            .padding(.trailing, 10)
            .padding(.top, 8)
            ExactTextView(
                text: text, isMonospaced: false, label: model.l10n("Text in the image"), secrets: secrets, known: shown.known, words: model.foundWords, topMargin: 6,
                isFocused: model.focus == .preview, onFocus: { model.focus = .preview }, onHeight: { imageTextHeight = $0 }
            )
            .id(item.id)
        }
        .frame(height: min(maxHeight, 34 + max(imageTextHeight, 20)))
        .fieldBox(radius: Self.radius, fill: Theme.block, isRaised: false)
        .clipped(radius: Self.radius)
        .padding(.top, 10)
    }

    // MARK: Notes under the content

    /// The switch of the formatting and the note about passwords share a line if it is wide enough.
    @ViewBuilder private var notes: some View {
        let hasSecretNote = model.settings.hidesSecrets && (shown.hasSecrets || foundLine?.secrets.isEmpty == false)
        let conversion = model.offeredConversion
        switch model.formatting {
        case .none:
            if let conversion {
                if hasSecretNote { withSecrets { conversionButton(conversion) } } else { conversionButton(conversion).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 10) }
            } else if hasSecretNote {
                SecretNote(model: model)
            }
        case .tooLarge:
            TooLargeNote()
            if hasSecretNote { SecretNote(model: model) }
        case .text:
            if hasSecretNote { withSecrets { formattingSwitch } } else { formattingSwitch.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 10) }
            if model.showsFormatting { PicturesNote(model: model) }
        }
        if model.formatting != .none, let conversion { conversionButton(conversion).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 10) }
    }

    private func withSecrets(@ViewBuilder _ control: () -> some View) -> some View {
        let control = control()
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 7) {
                control
                Spacer(minLength: 0)
                Image(systemName: model.showsSecrets ? "eye" : "lock.fill").font(.system(size: 11))
                    .help(Text(model.showsSecrets ? "Passwords and tokens are visible" : "Passwords and tokens are hidden"))
                    .accessibilityLabel(Text(model.showsSecrets ? "Passwords and tokens are visible" : "Passwords and tokens are hidden"))
                SecretButton(model: model)
            }
            .font(.system(size: 13)).padding(.trailing, 6).padding(.top, 10)
            VStack(alignment: .leading, spacing: 0) {
                control.padding(.top, 10)
                SecretNote(model: model)
            }
        }
    }

    private func conversionButton(_ conversion: TextConversion) -> some View {
        HStack(spacing: 8) {
            Button(conversion.name) { Task { await model.perform(.convert) } }.buttonStyle(PanelButtonStyle(kind: .secondary, height: 28))
            if model.isConvertingLong { ProgressView().controlSize(.small) } else { KeyLabel(key: "⌘J").accessibilityHidden(true) }
        }
        .fixedSize()
    }

    private var formattingSwitch: some View {
        HStack(spacing: 2) {
            formattingChoice("With Formatting", isOn: true)
            formattingChoice("Plain Text", isOn: false)
        }
        .padding(2)
        .fieldBox(radius: .capsule(height: 28, solid: 8))
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("How to show the text"))
    }

    private func formattingChoice(_ name: LocalizedStringKey, isOn: Bool) -> some View {
        let isChosen = model.showsFormatting == isOn
        return Button { model.showFormatting(isOn) } label: {
            Text(name).font(.system(size: 12.5, weight: isChosen ? .semibold : .regular)).foregroundStyle(isChosen ? Theme.text : Theme.textSecondary)
                .padding(.horizontal, 9).frame(height: 24)
        }
        .buttonStyle(QuietButtonStyle(fill: isChosen ? Theme.selection : .clear, radius: .capsule(height: 24, solid: 6)))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private var editNote: some View {
        HStack(spacing: 6) {
            Image(systemName: "pencil").font(.system(size: 12, weight: .semibold)).accessibilityHidden(true)
            Text("Edited").fontWeight(.semibold)
            Text(model.recording == .on ? "Will be a new item, this one stays" : "Not recording, so it won’t be saved")
                .foregroundStyle(Theme.textSecondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button("Reset Changes") { model.resetEdit(of: item.id) }.buttonStyle(LinkButtonStyle()).fontWeight(.medium).fixedSize()
        }
        .font(.system(size: 13))
        .padding(.horizontal, 6)
        .padding(.top, 10)
    }

    // MARK: What the keys do

    private var footer: some View {
        let isEmpty = model.drafts[item.id] == ""
        return HStack(spacing: 8) {
            KeyHints(hints: hints)
            if model.primaryAction == .paste {
                Button("Copy ⌘↵") { Task { await model.perform(.copy) } }.buttonStyle(PanelButtonStyle(kind: .secondary)).disabled(isEmpty).fixedSize()
            }
            Button { Task { await model.perform(.primary) } } label: {
                Text(model.primaryAction == .paste ? "Paste ↵" : item.type.kind == .image ? "Copy Image ↵" : "Copy ↵")
            }
            .buttonStyle(PanelButtonStyle(kind: .primary))
            .disabled(isEmpty)
            .fixedSize()
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var hints: [KeyHints.Hint] {
        if model.focus == .text { return [("Esc", "To List"), ("⇧↵", "Line")] }
        // An edited text is plain anyway.
        let plain: [KeyHints.Hint] = item.hasFormats && model.drafts[item.id] == nil ? [("⇧↵", "Without Formatting")] : []
        let edit: [KeyHints.Hint] = item.text == nil ? [] : plain + [("⌘E", "Edit")]
        if model.primaryAction == .paste, !edit.isEmpty { return edit }
        return edit + [(model.l10n("Space"), model.isSidebarCollapsed ? "Standard View" : "Wider")]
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
        .padding(2)
        .fieldBox(radius: .capsule(height: 32, solid: 9))
    }

    private func action(_ name: LocalizedStringResource, _ symbol: String, shortcut: String, isOn: Bool = false, color: Color = Theme.text, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(isOn ? Theme.accent : color).frame(width: 32, height: 28)
        }
        .buttonStyle(QuietButtonStyle(fill: isOn ? Theme.selection : .clear, radius: .capsule(height: 28, solid: 7)))
        .help(Text(verbatim: "\(model.l10n(name)) \(shortcut)"))
        .accessibilityLabel(Text(verbatim: model.l10n(name)))
    }
}

struct TooLargeNote: View {
    var body: some View {
        Text("Too large to show the formatting. Pasting keeps it.")
            .font(.system(size: 13)).foregroundStyle(Theme.textSecondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6).padding(.top, 10)
    }
}

/// The pictures that the text only refers to
struct PicturesNote: View {
    let model: PanelModel

    var body: some View {
        if let note = model.picturesNote {
            HStack(spacing: 6) {
                Image(systemName: "photo").font(.system(size: 11)).accessibilityHidden(true)
                Text(note == .offer ? "Images from the internet" : note == .loading ? "Loading images…" : "Some images are unavailable").fontWeight(.medium).lineLimit(1)
                Spacer(minLength: 8)
                if note != .loading {
                    Button(note == .offer ? "Show Images" : "Try Again") { Task { await model.loadPictures() } }.buttonStyle(LinkButtonStyle()).fontWeight(.medium).fixedSize()
                }
            }
            .font(.system(size: 13))
            .padding(.horizontal, 6)
            .padding(.top, 10)
        }
    }
}

private extension TextConversion {
    var name: LocalizedStringKey {
        switch self {
        case .formatJSON: "Format JSON"
        case .compactJSON: "In One Line"
        case .decodeText, .decodeImage: "Decode Base64"
        }
    }
}

extension PanelModel {
    var picturesOfText: PicturesOfText {
        PicturesOfText(shown: shownPictures, isHidden: hidesImageParts, load: { [weak self] in await self?.picture($0, maxPixelSize: $1) }, onEnlarge: { [weak self] in self?.enlargePicture($0) })
    }
}

struct SecretNote: View {
    let model: PanelModel

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: model.showsSecrets ? "eye" : "lock.fill").font(.system(size: 11)).accessibilityHidden(true)
            Text(model.showsSecrets ? "Passwords and tokens are visible" : "Passwords and tokens are hidden").fontWeight(.medium).lineLimit(1)
            Spacer(minLength: 8)
            SecretButton(model: model)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 6)
        .padding(.top, 10)
    }
}

private struct SecretButton: View {
    let model: PanelModel

    var body: some View {
        Button(model.showsSecrets ? "Hide" : "Show All") { model.showsSecrets.toggle() }.buttonStyle(LinkButtonStyle()).fontWeight(.medium).fixedSize()
    }
}

/// What the keys do. On a narrow panel the hints give way to the buttons.
struct KeyHints: View {
    typealias Hint = (key: String, name: LocalizedStringKey)
    let hints: [Hint]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { ForEach(hints, id: \.key) { row($0) } }
            HStack(spacing: 14) { ForEach(hints.prefix(2), id: \.key) { row($0) } }
            if let first = hints.first { row(first) }
            Color.clear.frame(width: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ hint: Hint) -> some View {
        HStack(spacing: 6) {
            KeyLabel(key: hint.key)
            Text(hint.name).font(Theme.meta).foregroundStyle(Theme.textSecondary)
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

private struct KeyLabel: View {
    let key: String

    var body: some View {
        Text(verbatim: key).font(.system(size: 11.5, weight: .semibold)).padding(.horizontal, 6).frame(height: 20).fieldBox(radius: 6).fixedSize()
    }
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
        let item = shown.item, type = model.shownType(of: item)
        let source = Source(id: item.id, type: type, text: model.drafts[item.id] ?? item.text ?? "")
        // The colors of another item, type or text never fit. Until the new ones come, the letters keep theirs.
        ExactTextView(
            text: source.text, runs: colors?.source == source ? colors?.runs : nil, isMonospaced: ClipPresentation(type).isMonospaced,
            growsIfFits: model.isSidebarCollapsed, label: model.l10n("Item content"), secrets: secrets, known: shown.known, words: model.foundWords,
            style: CodeStyle(type), isFocused: model.focus == .text, isDraft: model.drafts[item.id] != nil,
            onFocus: { model.focus = .text }, onEdit: { model.edit($0, of: item) }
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
                    .frame(maxWidth: CGFloat(info.width) * scale, maxHeight: CGFloat(info.height) * scale)
                    .clipShape(.rect(cornerRadius: 6))
                Group {
                    if let onTap { Button(action: onTap) { picture.contentShape(.rect) }.buttonStyle(.plain) } else { picture }
                }
                .padding(10)
            } else if isMissing {
                Text("File unavailable").foregroundStyle(Theme.textSecondary)
            } else {
                Color.clear
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Item content"))
        .task(id: key) {
            isMissing = false
            if let image = await model.thumbnail(id, hiding: areas), !Task.isCancelled { small = (key, image) }
            // A large image takes a while to decode, so the selection has to rest first.
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            let images = await model.previewImage(id, hiding: areas)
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
    var onFocus: () -> Void = {}
    /// The height of the whole text with its margins.
    var onHeight: ((CGFloat) -> Void)?
    /// Makes the text editable.
    var onEdit: ((String) -> Void)?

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
            func register() { undoManager.registerUndo(withTarget: self) { target in MainActor.assumeIsolated { target.bringBack(old, hidden: hidden) } } }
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
        shown.onEdit = onEdit
        if view.style != style {
            view.style = style
            if view.guides != nil { view.guides = IndentGuides(view.string, usualStep: style.step) }
        }
        view.parts = parts
        view.onFocus = onFocus
        // Tab does not get under an editor.
        view.isCovered = !context.environment.isEnabled
        view.wantsFocus = isFocused
        if shown.text?.isExactly(text) != true || shown.isMonospaced != isMonospaced {
            let old = shown.text, isNew = old?.isExactly(text) != true, hidden = shown.secrets == .shown ? nil : view.hiddenRanges
            shown.longestLine = isMonospaced && text.utf16.count <= 100_000 ? Self.longestLine(text) : .max
            show(text, in: scroll, view, fontSize: fontSize(in: scroll, shown.longestLine))
            (shown.text, shown.isMonospaced, shown.runs, shown.secrets) = (text, isMonospaced, [], .shown)
            (shown.words, shown.needsMarks) = (FoundWords(), true)
            view.breakUndoCoalescing()
            // Otherwise the steps of undo belong to the text that is gone.
            if isNew { if isDraft, let old { shown.remember(old, hidden: hidden) } else { view.undoManager?.removeAllActions() } }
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
            // Typing and "Show All" do not move the text, a new text or query does.
            view.mark(words.isEmpty ? [] : words.ranges(in: view.string, outside: view.hiddenRanges), showsFirst: shown.words != words)
            (shown.words, shown.needsMarks) = (words, false)
        }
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
        text.split(whereSeparator: \.isNewline).reduce(0) { longest, line in max(longest, line.reduce(0) { $0 + ($1 == "\t" ? 4 - $0 % 4 : 1) }) }
    }

    private func fontSize(in scroll: NSScrollView, _ longestLine: Int) -> CGFloat {
        guard growsIfFits, longestLine != .max else { return Self.codeSize }
        let letter = ("0" as NSString).size(withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: Self.largeCodeSize, weight: .regular)]).width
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
        for range in codeRanges { letters.addAttribute(.font, value: NSFont.monospacedSystemFont(ofSize: Self.codeSize, weight: .regular), range: range) }
        view.textStorage?.setAttributedString(letters)
        view.typingAttributes = attributes
        view.guides = isMonospaced ? IndentGuides(text, usualStep: style.step) : nil
        view.setSelectedRange(NSRange(location: 0, length: 0))
    }
}
