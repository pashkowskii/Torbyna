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
                ItemIcon(model: model, id: item.id, type: item.type, content: item.text ?? "", fileNames: fileNames)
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
            HStack(spacing: 8) {
                Button { Task { await model.choose(item.id, model.primaryAction) } } label: {
                    Text(model.primaryAction == .paste ? "Paste ↵" : "Copy ↵")
                }
                .buttonStyle(PanelButtonStyle(kind: .primary))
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
            ExactTextView(text: text, isMonospaced: false, label: model.l10n("Text in the image"))
                .frame(height: 104)
                .fieldBox(radius: 9)
                .clipShape(.rect(cornerRadius: 9))
        }
        .padding(.top, 12)
    }

    @ViewBuilder private func content(_ presentation: ClipPresentation) -> some View {
        switch item.content {
        case .text(let text): TextPreview(id: item.id, text: text, type: item.type, isMonospaced: presentation.isMonospaced, label: model.l10n("Item content"))
        case .image: ImagePreview(model: model, id: item.id)
        case .files(let urls): FilesPreview(urls: urls)
        }
    }

    private var metadata: String {
        let time = model.l10n.time(.make(for: ClipSummary(item), now: model.now, calendar: model.calendar))
        let size: String? = switch item.content {
        case .text(let text): model.l10n.byteCount(text.utf8.count)
        case .image(let info): "\(info.width) × \(info.height) · \(model.l10n.byteCount(info.byteCount))"
        case .files: nil
        }
        return [item.sourceName, time, size].compactMap(\.self).joined(separator: " · ")
    }
}

/// Shows the plain text at once. The colors come when they are found.
private struct TextPreview: View {
    struct Source: Equatable {
        let id: UUID
        let type: ClipType
    }

    let id: UUID
    let text: String
    let type: ClipType
    let isMonospaced: Bool
    let label: String
    @State private var colors: (source: Source, runs: [SyntaxRun])?

    var body: some View {
        let source = Source(id: id, type: type)
        // The colors of the previous item or type never fit another one.
        ExactTextView(text: text, runs: colors?.source == source ? colors?.runs ?? [] : [], isMonospaced: isMonospaced, label: label)
            .task(id: source) {
                let runs = await SyntaxHighlighter.runs(of: text, type: type)
                if !Task.isCancelled { colors = (source, runs) }
            }
    }
}

private struct ImagePreview: View {
    let model: PanelModel
    let id: UUID
    @State private var image: CGImage?
    @State private var isMissing = false

    var body: some View {
        Group {
            if let image {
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
        .task(id: id) {
            image = await model.previewImage(id)
            isMissing = image == nil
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
    let text: String
    var runs: [SyntaxRun] = []
    let isMonospaced: Bool
    let label: String

    /// What the view shows now. An update without changes keeps the selection.
    final class Coordinator {
        var text: String?
        var isMonospaced = false
        var runs: [SyntaxRun] = []
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.isEditable = false
        view.isRichText = false
        view.drawsBackground = false
        view.textContainerInset = NSSize(width: 9, height: 12)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView else { return }
        view.setAccessibilityLabel(label)
        let shown = context.coordinator
        if shown.text != text || shown.isMonospaced != isMonospaced {
            show(text, in: scroll, view)
            (shown.text, shown.isMonospaced, shown.runs) = (text, isMonospaced, [])
        }
        if shown.runs != runs, let storage = view.textStorage {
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

    private func show(_ text: String, in scroll: NSScrollView, _ view: NSTextView) {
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
        view.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: [
            .font: font, .paragraphStyle: style, .foregroundColor: NSColor(named: "text") ?? .labelColor,
        ]))
    }
}
