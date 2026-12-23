import TorbynaCore
import SwiftUI

/// Several chosen items: what they give together and what can be done with all of them.
struct GroupPreview: View {
    let model: PanelModel
    let group: ShownGroup
    @State private var tagAnchor = MenuAnchor()
    @State private var separatorAnchor = MenuAnchor()

    private var hidesSecrets: Bool { model.settings.hidesSecrets && !model.showsSecrets }

    var body: some View {
        VStack(spacing: 0) {
            header.frame(height: 38).padding(.top, 10).padding(.bottom, 12)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .fieldBox(radius: Theme.blockRadius, fill: Theme.block, isRaised: false)
                .clipped(radius: Theme.blockRadius)
                .focusRing(model.focus == .preview, radius: Theme.blockRadius)
            notes
            footer.frame(height: 32).padding(.vertical, 10)
        }
        .onAppear { model.onOpenTags = openTags }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "square.on.square").font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.accent)
                .frame(width: 32, height: 32)
                .background(Theme.selection, in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: model.l10n.itemCount(group.items.count)).font(.system(size: 14, weight: .semibold)).lineLimit(1).accessibilityAddTraits(.isHeader)
                HStack(spacing: 0) {
                    Text(verbatim: details).lineLimit(1)
                    if let outside { Text(verbatim: " · " + outside).fixedSize() }
                }
                .font(Theme.meta)
                .foregroundStyle(Theme.textSecondary)
                .help(Text(verbatim: [details, outside].compactMap(\.self).joined(separator: " · ")))
                .accessibilityElement(children: .combine)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            PreviewActions(model: model, ids: group.ids, isPinned: group.isAllPinned, tagAnchor: tagAnchor, openTags: openTags)
        }
    }

    private var details: String {
        switch group.result {
        case .text(let joined, _): model.l10n("Texts") + " · " + model.l10n.byteCount(joined.text.utf8.count)
        case .files(let urls): model.l10n.fileCount(urls.count)
        case .images: model.l10n("Images") + " · " + model.l10n.byteCount(group.items.reduce(0) { sum, item in if case .image(let info) = item.content { sum + info.byteCount } else { sum } })
        case .mixed: kinds
        }
    }

    private var outside: String? {
        let count = model.chosenOutside
        return count == 0 ? nil : model.l10n("\(count) not in the list")
    }

    /// "Text, image, file"
    private var kinds: String {
        var names: [String] = []
        for item in group.items {
            let name = ClipPresentation(ClipType(item.type.kind)).label(model.l10n)
            if !names.contains(name) { names.append(name) }
        }
        return names.enumerated().map { $0 == 0 || $1 == $1.uppercased() ? $1 : $1.lowercased(with: model.l10n.locale) }.joined(separator: ", ")
    }

    /// Takes the items from the model: ⌘T keeps this function from the first drawing.
    private func openTags() {
        guard let group = model.shownGroup else { return }
        tagAnchor.open(model.tagMenu(for: group.ids, current: group.items.map(\.tags)))
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        switch group.result {
        case .text(_, .text(let text, let places)) where model.settings.showsFormatting:
            FormattedTextPreview(
                text: text, hidden: hidesSecrets ? places : [], words: model.foundWords, l10n: model.l10n,
                parts: text.parts.map { TextPart(number: $0.number + 1, start: $0.start) }, pictures: model.picturesOfText, isFocused: model.focus == .preview, onFocus: { model.focus = .preview }
            )
        case .text(let joined, _): JoinedTextPreview(model: model, group: group, joined: joined, hidesSecrets: hidesSecrets)
        case .files: FilesPreview(model: model, files: ShownFile.files(of: group.items, isNumbered: true))
        case .images:
            PictureGrid(model: model, elements: Array(group.items.enumerated()), tile: { ImageTile(id: $0.element.id, areas: $0.element.hiddenAreas) }) { place, item in
                HStack(spacing: 6) {
                    PartNumber(number: place + 1, width: 0)
                    ItemTitle(model: model, item: ClipSummary(item))
                }
            }
        case .mixed: MixedPreview(model: model, items: group.items)
        }
    }

    // MARK: Under the content

    @ViewBuilder private var notes: some View {
        switch group.result {
        case .text(let joined, let formatting):
            if case .tooLarge = formatting { TooLargeNote() }
            if model.settings.hidesSecrets, !joined.secrets.isEmpty || group.pictures.hasSecrets { SecretNote(model: model) }
            if model.settings.showsFormatting { PicturesNote(model: model) }
            HStack(spacing: 8) {
                Text("Between texts").font(.system(size: 13)).foregroundStyle(Theme.textSecondary).lineLimit(1).accessibilityHidden(true)
                separatorButton
                Spacer(minLength: 4)
                reverseButton
            }
            .padding(.top, 10)
        case .files, .images:
            if model.settings.hidesSecrets, group.hasHiddenParts { SecretNote(model: model) }
            reverseButton.frame(maxWidth: .infinity, alignment: .trailing).padding(.top, 10)
        case .mixed:
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "info.circle").font(.system(size: 12)).accessibilityHidden(true)
                Text("Texts, files and images can be pasted together only with their own kind. Everything can be pinned, tagged and deleted.")
                    .font(.system(size: 13)).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(Theme.onWarning)
            .padding(10)
            .background(Theme.warning, in: .rect(cornerRadius: 9))
            .padding(.top, 10)
        }
    }

    private var separatorButton: some View {
        let name = model.l10n(group.separator.name)
        return Button {
            let menu = ActionMenu()
            for separator in ClipSeparator.allCases {
                menu.add(model.l10n(separator.name), isOn: separator == model.settings.separator) { model.setSeparator(separator) }
            }
            separatorAnchor.open(menu)
        } label: {
            HStack(spacing: 6) {
                Text(verbatim: name).font(.system(size: 13)).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .padding(.horizontal, 11)
            .frame(height: 28)
        }
        .buttonStyle(QuietButtonStyle(radius: .capsule(height: 28, solid: 8)))
        .fieldBox(radius: .capsule(height: 28, solid: 8))
        .background(MenuAnchorView(anchor: separatorAnchor))
        .fixedSize()
        .accessibilityLabel(Text("Between texts"))
        .accessibilityValue(Text(verbatim: name))
    }

    private var reverseButton: some View {
        Button { model.reverseChoice() } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.up.arrow.down").font(.system(size: 11, weight: .medium))
                Text("Reverse").font(.system(size: 13)).lineLimit(1)
            }
            .padding(.horizontal, 11)
            .frame(height: 28)
        }
        .buttonStyle(QuietButtonStyle(radius: .capsule(height: 28, solid: 8)))
        .fieldBox(radius: .capsule(height: 28, solid: 8))
        .fixedSize()
        .help(Text("Reverse the Order"))
        .accessibilityLabel(Text("Reverse the Order"))
    }

    private var footer: some View {
        let count = group.items.count
        var isEmpty = group.isMixed
        if case .text(let joined, _) = group.result { isEmpty = joined.text.isEmpty }
        return HStack(spacing: 8) {
            KeyHints(hints: hints)
            Button { Task { await model.perform(.primary) } } label: {
                Text(verbatim: model.primaryAction == .paste ? model.l10n("Paste \(count) ↵") : model.l10n("Copy \(count) ↵"))
            }
            .buttonStyle(PanelButtonStyle(kind: .primary))
            .disabled(isEmpty)
            .fixedSize()
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var hints: [KeyHints.Hint] {
        let plain: [KeyHints.Hint] = group.hasFormats ? [("⇧↵", "Without Formatting")] : []
        return plain + (model.primaryAction == .paste && !group.isMixed ? [("⌘↵", "Copy")] : []) + [("Esc", "Clear Choice")]
    }
}

/// The result without formatting. Pieces of one language keep its colors.
private struct JoinedTextPreview: View {
    let model: PanelModel
    let group: ShownGroup
    let joined: JoinedText
    let hidesSecrets: Bool
    @State private var colors: (text: String, runs: [SyntaxRun])?

    var body: some View {
        let types = Set(group.items.map(\.type)), type = types.count == 1 ? types.first : nil
        let isCode = group.items.map { ClipPresentation($0.type).isMonospaced }, isMonospaced = isCode.allSatisfy(\.self)
        ExactTextView(
            text: joined.text, runs: colors?.text.isExactly(joined.text) == true ? colors?.runs : nil,
            isMonospaced: isMonospaced, growsIfFits: model.isSidebarCollapsed, label: model.l10n("Item content"),
            secrets: hidesSecrets ? .hidden : .shown, known: .init(text: joined.text, secrets: joined.secrets), parts: parts, codeRanges: isMonospaced ? [] : codeRanges(isCode), words: model.foundWords,
            style: CodeStyle(type ?? .code(nil)), isFocused: model.focus == .preview, onFocus: { model.focus = .preview }
        )
        .task(id: joined.text) {
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled, let type else { return }
            let runs = await SyntaxHighlighter.runs(of: joined.text, type: type)
            if !Task.isCancelled { colors = (joined.text, runs) }
        }
    }

    private func codeRanges(_ isCode: [Bool]) -> [NSRange] {
        let ends = joined.starts.dropFirst() + [joined.text.utf16.count]
        return zip(isCode, zip(joined.starts, ends)).filter(\.0).map { NSRange(location: $1.0, length: $1.1 - $1.0) }
    }

    /// Texts in one line have no place for numbers. An empty text begins together with the next one.
    private var parts: [TextPart] {
        guard group.separator == .newLine || group.separator == .blankLine else { return [] }
        let starts = joined.starts
        return starts.indices.filter { $0 + 1 == starts.count || starts[$0] != starts[$0 + 1] }.map { TextPart(number: $0 + 1, start: starts[$0]) }
    }
}

/// What was chosen if it cannot be joined.
private struct MixedPreview: View {
    let model: PanelModel
    let items: [ClipItem]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(Array(items.enumerated()), id: \.element.id) { place, item in
                    let row = ClipSummary(item), presentation = ClipPresentation(row)
                    HStack(spacing: 12) {
                        PartNumber(number: place + 1)
                        ClipIcon(type: row.type, content: row.snippet, size: 26, fileNames: row.fileNames, fileSet: row.fileSet)
                        VStack(alignment: .leading, spacing: 2) {
                            ItemTitle(model: model, item: row)
                            Text(verbatim: presentation.label(model.l10n)).font(Theme.meta).foregroundStyle(Theme.textSecondary).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if row.hasPicture { RowThumbnail(model: model, id: row.id, isFile: row.type.kind == .file, hiddenAreas: model.settings.hidesSecrets ? row.hiddenAreas : []) }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: "\(place + 1), \(presentation.label(model.l10n)), \(row.spokenTitle(model.l10n, hidesSecrets: model.settings.hidesSecrets))"))
                }
            }
            .padding(14)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

struct PartNumber: View {
    let number: Int?
    var width: CGFloat = 16

    var body: some View {
        Text(verbatim: number.map(String.init) ?? "").font(.system(size: 11.5, weight: .semibold).monospacedDigit()).foregroundStyle(Theme.accent).frame(minWidth: width, alignment: .trailing)
    }
}

extension ClipSeparator {
    var name: LocalizedStringResource {
        switch self {
        case .newLine: "New line"
        case .blankLine: "Blank line"
        case .space: "Space"
        case .comma: "Comma and space"
        }
    }
}
