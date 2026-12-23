import AppKit
import TorbynaCore
import SwiftUI

struct PreviewScreen: View {
    let model: PanelModel
    let item: ClipItem
    @State private var tagAnchor = MenuAnchor()

    private var fileNames: [String] {
        if case .files(let urls) = item.content { urls.map(\.lastPathComponent) } else { [] }
    }

    var body: some View {
        let presentation = ClipPresentation(item.type, fileNames: fileNames)
        VStack(spacing: 0) {
            ScreenHeader(title: "Preview") { model.back() }
            details(presentation)
        }
    }

    private func details(_ presentation: ClipPresentation) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                ItemIcon(model: model, id: item.id, type: item.type, content: item.text ?? "", fileNames: fileNames, hiddenAreas: secrets == .shown ? [] : item.hiddenAreas)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: presentation.label(model.l10n)).font(.system(size: 14, weight: .semibold)).fixedSize()
                    HStack(spacing: 0) {
                        if item.sourceName != nil { AppIcon(bundleID: item.sourceBundleID) }
                        Text(verbatim: metadata).font(Theme.meta).foregroundStyle(Theme.textSecondary).lineLimit(1)
                    }
                    if !item.tags.isEmpty { Text(item.tags.line).font(Theme.meta).foregroundStyle(Theme.textSecondary).lineLimit(1) }
                }
                Spacer(minLength: 12)
                if item.type.isChangeable {
                    Button("Change Type or Language…") { Task { await model.open(.changeType(item.id)) } }
                        .buttonStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.accent)
                        .fixedSize()
                }
            }
            .padding(.vertical, 14)
            if let problem = model.copyProblem { BannerView(model: model, banner: problem).padding(.bottom, 8) }
            content(presentation)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .fieldBox(radius: 9)
                .clipShape(.rect(cornerRadius: 9))
            if let text = item.imageText { imageText(text) }
            if model.settings.hidesSecrets, model.hasSecrets { secretNote }
            if isEdited { editNote }
            HStack(spacing: 8) {
                Button { Task { await model.choose(item.id, model.primaryAction) } } label: {
                    Text(model.primaryAction == .paste ? "Paste ↵" : "Copy ↵")
                }
                .buttonStyle(PanelButtonStyle(kind: .primary))
                .disabled(model.drafts[item.id] == "")
                .opacity(model.drafts[item.id] == "" ? 0.45 : 1)
                Button { Task { await model.togglePin(item.id) } } label: {
                    Text(item.isPinned ? "Unpin" : "Pin")
                }
                .buttonStyle(PanelButtonStyle(kind: .secondary))
                Button { tagAnchor.open(model.tagMenu(for: item.id, current: item.tags)) } label: {
                    HStack(spacing: 7) {
                        Text("Tags")
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                    }
                }
                .buttonStyle(PanelButtonStyle(kind: .secondary))
                .background(MenuAnchorView(anchor: tagAnchor))
                Spacer()
                Button("Delete") { Task { await model.delete(item.id) } }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.danger)
                    .padding(.trailing, 14)
            }
            .padding(.vertical, 12)
        }
        .padding(.horizontal, 17)
        .padding(.bottom, 5)
    }

    private var secrets: ExactTextView.Secrets { !model.settings.hidesSecrets || model.showsSecrets ? .shown : item.isConcealed ? .allHidden : .hidden }

    private var isEdited: Bool { model.drafts[item.id] != nil }

    private var secretNote: some View {
        HStack(spacing: 6) {
            Image(systemName: model.showsSecrets ? "eye" : "lock.fill").font(.system(size: 12)).accessibilityHidden(true)
            Text(model.showsSecrets ? "Passwords and tokens are visible" : "Passwords and tokens are hidden").lineLimit(1)
            Spacer(minLength: 8)
            Button(model.showsSecrets ? "Hide" : "Show All") { model.showsSecrets.toggle() }.buttonStyle(.plain).foregroundStyle(Theme.accent).fixedSize()
        }
        .font(.system(size: 13))
        .padding(.top, 10)
    }

    private var editNote: some View {
        HStack(spacing: 6) {
            Image(systemName: "pencil").font(.system(size: 12, weight: .semibold)).accessibilityHidden(true)
            Text("Edited").fontWeight(.semibold)
            Text(model.recording == .on ? "Will be a new item, this one stays" : "Not recording, so it won’t be saved")
                .foregroundStyle(Theme.textSecondary).lineLimit(1)
            Spacer(minLength: 8)
            Button("Reset Changes") { model.resetEdit(of: item.id) }.buttonStyle(.plain).foregroundStyle(Theme.accent).fixedSize()
        }
        .font(.system(size: 13))
        .padding(.top, 10)
    }

    private func imageText(_ text: String) -> some View {
        VStack(spacing: 6) {
            HStack {
                Text("Text in the image").font(.system(size: 13, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Copy Text") { Task { await model.copyImageText(item) } }
                    .buttonStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.accent)
            }
            ExactTextView(text: text, isMonospaced: false, label: model.l10n("Text in the image"), secrets: secrets)
                .frame(height: 104)
                .fieldBox(radius: 9)
                .clipShape(.rect(cornerRadius: 9))
        }
        .padding(.top, 12)
    }

    @ViewBuilder private func content(_ presentation: ClipPresentation) -> some View {
        switch item.content {
        case .text(let text):
            TextPreview(
                id: item.id, text: model.drafts[item.id] ?? text, type: item.type, isMonospaced: presentation.isMonospaced,
                label: model.l10n("Item content"), secrets: secrets, onEdit: { model.edit($0, of: item) }
            )
        case .image: ImagePreview(model: model, id: item.id, areas: item.hiddenAreas, isHidden: secrets != .shown)
        case .files(let urls): FilesPreview(urls: urls)
        }
    }

    private var metadata: String {
        let time = model.l10n.time(.make(copiedAt: item.lastCopiedAt, isPinned: item.isPinned, now: model.now, calendar: model.calendar))
        let size: String? = switch item.content {
        case .text(let text): model.l10n.byteCount((model.drafts[item.id] ?? text).utf8.count)
        case .image(let info): "\(info.width) × \(info.height) · \(model.l10n.byteCount(info.byteCount))"
        case .files: nil
        }
        return [item.sourceName, time, size].compactMap(\.self).joined(separator: " · ")
    }
}

/// Shows the plain text at once. The colors come when they are found, while typing after a short rest.
private struct TextPreview: View {
    struct Source: Equatable {
        let id: UUID
        let type: ClipType
        let text: String

        static func == (a: Source, b: Source) -> Bool { a.id == b.id && a.type == b.type && a.text.isExactly(b.text) }
    }

    let id: UUID
    let text: String
    let type: ClipType
    let isMonospaced: Bool
    let label: String
    let secrets: ExactTextView.Secrets
    let onEdit: (String) -> Void
    @State private var colors: (source: Source, runs: [SyntaxRun])?

    var body: some View {
        let source = Source(id: id, type: type, text: text)
        // The colors of another item, type or text never fit. Until the new ones come, the letters keep theirs.
        ExactTextView(text: text, runs: colors?.source == source ? colors?.runs : nil, isMonospaced: isMonospaced, label: label, secrets: secrets,
                      prefersTabs: [.go, .gomod, .makefile].contains(type.language), onEdit: onEdit)
            .id(id)
            .task(id: source) {
                if colors?.source.id == id { try? await Task.sleep(for: .milliseconds(300)) }
                guard !Task.isCancelled else { return }
                let runs = await SyntaxHighlighter.runs(of: text, type: type)
                if !Task.isCancelled { colors = (source, runs) }
            }
    }
}

private struct ImagePreview: View {
    let model: PanelModel
    let id: UUID
    let areas: [ImageArea]
    let isHidden: Bool
    @State private var images: (image: CGImage, hidden: CGImage)?
    @State private var isMissing = false

    var body: some View {
        Group {
            if let image = isHidden ? images?.hidden : images?.image {
                Image(decorative: image, scale: 2).resizable().scaledToFit()
                    .frame(maxWidth: CGFloat(image.width), maxHeight: CGFloat(image.height))
                    .padding(10)
            } else if isMissing {
                Text("File unavailable").foregroundStyle(Theme.textSecondary)
            } else {
                Color.clear
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Item content"))
        .task(id: HiddenImage(id: id, areas: areas)) {
            images = await model.previewImage(id, hiding: areas)
            isMissing = images == nil
        }
    }
}

private struct FilesPreview: View {
    let urls: [URL]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(Array(urls.enumerated()), id: \.offset) { _, url in row(url) }
            }
            .padding(14)
        }
    }

    private func row(_ url: URL) -> some View {
        let exists = FileManager.default.fileExists(atPath: url.path)
        return HStack(spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 32, height: 32).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                Group {
                    if exists {
                        Text(verbatim: (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                    } else {
                        Text("File unavailable").foregroundStyle(Theme.danger)
                    }
                }
                .font(Theme.meta).foregroundStyle(Theme.textSecondary).lineLimit(1).truncationMode(.middle)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The exact text with all whitespace. Code does not wrap, it scrolls sideways.
struct ExactTextView: NSViewRepresentable {
    /// `allHidden` is for a copy that a password manager marked as confidential.
    enum Secrets { case shown, hidden, allHidden }

    let text: String
    /// `nil` while the colors of this text are not known.
    var runs: [SyntaxRun]?
    let isMonospaced: Bool
    let label: String
    var secrets = Secrets.shown
    /// How to indent a code that has no indentation yet.
    var prefersTabs = false
    /// Makes the text editable and puts the cursor into it.
    var onEdit: ((String) -> Void)?

    /// What the view shows now. An update without changes keeps the selection.
    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: String?
        var isMonospaced = false
        /// `nil` after typing: new letters took the color of their neighbors, so the colors have to be put again.
        var runs: [SyntaxRun]? = []
        var secrets = Secrets.shown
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
            (text, runs) = (new, nil)
            if isMonospaced { (view as? CodeTextView)?.guides = IndentGuides(new) }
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
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        guard let view = scroll.documentView as? CodeTextView else { return scroll }
        view.textContainer?.replaceLayoutManager(BlurLayoutManager())
        view.takesFocus = onEdit != nil
        view.isEditable = onEdit != nil
        view.allowsUndo = onEdit != nil
        view.delegate = context.coordinator
        context.coordinator.watchUndo(of: view)
        view.isRichText = false
        // Nothing may change the text except the user.
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticTextCompletionEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticDataDetectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.smartInsertDeleteEnabled = false
        view.inlinePredictionType = .no
        view.writingToolsBehavior = .none
        view.drawsBackground = false
        view.textContainerInset = NSSize(width: 9, height: 12)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? CodeTextView else { return }
        view.setAccessibilityLabel(label)
        let shown = context.coordinator
        shown.onEdit = onEdit
        view.prefersTabs = prefersTabs
        if shown.text?.isExactly(text) != true || shown.isMonospaced != isMonospaced {
            show(text, in: scroll, view)
            (shown.text, shown.isMonospaced, shown.runs, shown.secrets) = (text, isMonospaced, [], .shown)
        }
        if shown.secrets != secrets {
            view.hide(secrets == .shown ? [] : SecretFinder.ranges(in: view.string, isConcealed: secrets == .allHidden))
            shown.secrets = secrets
        }
        // Unfinished input method composition has its own look.
        if let runs, shown.runs != runs, !view.hasMarkedText(), let storage = view.textStorage {
            storage.beginEditing()
            Self.color(storage, with: runs)
            storage.endEditing()
            shown.runs = runs
        }
    }

    static func color(_ storage: NSMutableAttributedString, with runs: [SyntaxRun]) {
        let all = NSRange(location: 0, length: storage.length)
        storage.addAttribute(.foregroundColor, value: NSColor(named: "text") ?? .labelColor, range: all)
        let colors = SyntaxRun.Role.allCases.map { NSColor(named: $0.colorName) ?? .labelColor }
        for run in runs where NSMaxRange(run.range) <= all.length {
            storage.addAttribute(.foregroundColor, value: colors[run.role.rawValue], range: run.range)
        }
    }

    private func show(_ text: String, in scroll: NSScrollView, _ view: CodeTextView) {
        let font = isMonospaced ? NSFont.monospacedSystemFont(ofSize: 13, weight: .regular) : .systemFont(ofSize: 14)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        style.tabStops = []
        style.defaultTabInterval = 4 * ("0" as NSString).size(withAttributes: [.font: font]).width

        view.isHorizontallyResizable = isMonospaced
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        view.textContainer?.widthTracksTextView = !isMonospaced
        if isMonospaced {
            view.textContainer?.size = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        }
        scroll.hasHorizontalScroller = isMonospaced
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: style, .foregroundColor: NSColor(named: "text") ?? .labelColor]
        view.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: attributes))
        view.typingAttributes = attributes
        view.guides = isMonospaced ? IndentGuides(text) : nil
        view.setSelectedRange(NSRange(location: 0, length: 0))
        // The steps of undo belong to the text that is gone.
        view.breakUndoCoalescing()
        view.undoManager?.removeAllActions()
    }
}
