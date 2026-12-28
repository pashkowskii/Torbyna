import SwiftUI
import TorbynaCore

/// Several chosen items: what they give together and what can be done with all of them.
struct GroupPreview: View {
    let model: PanelModel
    let group: ShownGroup
    @State private var tagAnchor = MenuAnchor()

    private var hidesSecrets: Bool { model.settings.hidesSecrets && !model.showsSecrets }
    /// A copied part of the joined text may come from a confidential item.
    private var isConcealed: Bool { group.items.contains(where: model.isConcealed) }

    var body: some View {
        VStack(spacing: 0) {
            header.frame(height: 38).padding(.top, 10).padding(.bottom, 12)
            PreviewBlock(model: model, group: group) { content }
            ActionLine(model: model, group: group)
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
                HStack(spacing: 4) {
                    Text(verbatim: model.l10n.itemCount(group.items.count)).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                    Button {
                        model.clearChoice()
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.textSecondary).frame(
                            width: 22,
                            height: 20
                        )
                    }
                    .buttonStyle(QuietButtonStyle(radius: 6))
                    .help(Text(verbatim: "\(model.l10n("Clear Choice")) Esc"))
                    .accessibilityLabel(Text("Clear Choice"))
                }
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
        case .files(let urls): model.sizes.facts(urls, model.l10n) ?? model.l10n.fileCount(urls.count)
        case .images:
            model.l10n("Images") + " · "
                + model.l10n.byteCount(
                    group.items.reduce(0) { sum, item in if case .image(let info) = item.content { sum + info.byteCount } else { sum } }
                )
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
        return names.enumerated()
            .map { $0 == 0 || $1 == $1.uppercased() ? $1 : $1.lowercased(with: model.l10n.locale) }
            .joined(separator: ", ")
    }

    /// Takes the items from the model: ⌘T keeps this function from the first drawing.
    private func openTags() {
        guard let group = model.shownGroup else { return }
        tagAnchor.open(model.tagMenu(for: group.ids, current: group.items.map(\.tags)))
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        switch group.result {
        case .text(_, .text(let text, let places)):
            FormattedTextPreview(
                text: text,
                hidden: hidesSecrets ? places : [],
                words: model.foundWords,
                l10n: model.l10n,
                parts: text.parts.map { TextPart(number: $0.number + 1, start: $0.start) },
                pictures: model.picturesOfText,
                isFocused: model.focus == .preview,
                onFocus: { model.focus = .preview },
                pasteboard: model.pasteboard,
                isConcealed: isConcealed
            )
        case .text(let joined, _):
            JoinedTextPreview(model: model, group: group, joined: joined, hidesSecrets: hidesSecrets, isConcealed: isConcealed)
        case .files: FilesPreview(model: model, files: ShownFile.files(of: group.items, isNumbered: true))
        case .images:
            PictureGrid(
                model: model,
                elements: Array(group.items.enumerated()),
                tile: { ImageTile(id: $0.element.id, areas: $0.element.hiddenAreas) }
            ) { place, item in
                HStack(spacing: 6) {
                    PartNumber(number: place + 1, width: 0)
                    ItemTitle(model: model, item: ClipSummary(item))
                }
            }
        case .mixed: MixedPreview(model: model, items: group.items)
        }
    }
}

/// The result without formatting. Pieces of one language keep its colors.
private struct JoinedTextPreview: View {
    let model: PanelModel
    let group: ShownGroup
    let joined: JoinedText
    let hidesSecrets: Bool
    let isConcealed: Bool
    @State private var colors: (text: String, runs: [SyntaxRun])?

    var body: some View {
        let types = Set(group.items.map(\.type))
        let type = types.count == 1 ? types.first : nil
        let isCode = group.items.map { ClipPresentation($0.type).isMonospaced }
        let isMonospaced = isCode.allSatisfy(\.self)
        ExactTextView(
            text: joined.text,
            runs: colors?.text.isExactly(joined.text) == true ? colors?.runs : nil,
            isMonospaced: isMonospaced,
            growsIfFits: model.isSidebarCollapsed,
            label: model.l10n("Item content"),
            secrets: hidesSecrets ? .hidden : .shown,
            known: .init(text: joined.text, secrets: joined.secrets),
            parts: parts,
            codeRanges: isMonospaced ? [] : codeRanges(isCode),
            words: model.foundWords,
            style: CodeStyle(type ?? .code(nil)),
            isFocused: model.focus == .preview,
            onFocus: { model.focus = .preview },
            pasteboard: model.pasteboard,
            isConcealed: isConcealed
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
        return starts.indices.filter { $0 + 1 == starts.count || starts[$0] != starts[$0 + 1] }.map {
            TextPart(number: $0 + 1, start: starts[$0])
        }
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
                    let row = ClipSummary(item)
                    let presentation = ClipPresentation(row)
                    let size = FileSize.total(of: item.fileURLs, in: model.sizes.known).map(model.l10n.byteCount)
                    let details = [presentation.label(model.l10n), size].compactMap(\.self).joined(separator: " · ")
                    HStack(spacing: 12) {
                        PartNumber(number: place + 1)
                        ClipIcon(type: row.type, content: row.snippet, size: 26, fileNames: row.fileNames, fileSet: row.fileSet)
                        VStack(alignment: .leading, spacing: 2) {
                            ItemTitle(model: model, item: row)
                            Text(verbatim: details).font(Theme.meta).foregroundStyle(Theme.textSecondary).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if row.hasPicture {
                            RowThumbnail(
                                model: model,
                                id: row.id,
                                isFile: row.type.kind == .file,
                                hiddenAreas: model.settings.hidesSecrets ? row.hiddenAreas : []
                            )
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(
                        Text(
                            verbatim: "\(place + 1), \(details), \(row.spokenTitle(model.l10n, hidesSecrets: model.settings.hidesSecrets))"
                        )
                    )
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
        Text(verbatim: number.map(String.init) ?? "")
            .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
            .foregroundStyle(Theme.accent)
            .frame(minWidth: width, alignment: .trailing)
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
