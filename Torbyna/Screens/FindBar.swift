import SwiftUI
import TorbynaCore

/// "Find and Replace" over the text, in the same block. The text goes down a little, so nothing is covered.
struct FindBar: View {
    enum Layout { case line, rows, narrow }

    let model: PanelModel
    @State private var width: CGFloat = 0
    private var search: TextSearch { model.search }

    private static let field: CGFloat = 28, gap: CGFloat = 6, margin: CGFloat = 8

    static func layout(isWhole: Bool, width: CGFloat) -> Layout { isWhole ? .line : width < 290 ? .narrow : .rows }
    static func height(_ layout: Layout) -> CGFloat {
        let rows: CGFloat =
            switch layout {
            case .line: 1
            case .rows: 2
            case .narrow: 3
            }
        return 2 * margin + rows * field + (rows - 1) * gap + 1
    }

    var body: some View {
        let layout = Self.layout(isWhole: model.isWholePanel, width: width)
        Group {
            switch layout {
            case .line:
                HStack(spacing: 12) {
                    HStack(spacing: 4) {
                        findField
                        steps
                    }
                    HStack(spacing: 4) {
                        replaceField
                        buttons
                        close.padding(.leading, 4)
                    }
                }
            case .rows, .narrow:
                VStack(alignment: .trailing, spacing: Self.gap) {
                    HStack(spacing: 2) {
                        findField.padding(.trailing, 2)
                        steps
                        close
                    }
                    if layout == .rows {
                        HStack(spacing: 4) {
                            replaceField
                            buttons
                        }
                    } else {
                        replaceField
                        HStack(spacing: 4) { buttons }
                    }
                }
            }
        }
        .padding(Self.margin)
        .frame(height: Self.height(layout) - 1)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .bottom) { Theme.line.frame(height: 1).offset(y: 1).accessibilityHidden(true) }
        .padding(.bottom, 1)
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Find and Replace"))
    }

    // MARK: Fields

    private var findField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.textSecondary).accessibilityHidden(true)
            SearchField(
                placeholder: model.l10n("Find"),
                text: search.query,
                isFocused: model.focus == .find,
                size: 13,
                onChange: { search.type($0) },
                onFocus: { model.focus = .find }
            )
            if let count {
                Text(verbatim: count).font(Theme.meta).monospacedDigit().foregroundStyle(Theme.textSecondary).lineLimit(1).fixedSize()
            }
        }
        .modifier(Box(isFocused: model.focus == .find))
    }

    private var replaceField: some View {
        HStack(spacing: 6) {
            Image(systemName: "pencil").font(.system(size: 12)).foregroundStyle(Theme.textSecondary).accessibilityHidden(true)
            SearchField(
                placeholder: model.l10n("Replace with"),
                text: search.replacement,
                isFocused: model.focus == .replace,
                size: 13,
                onChange: { search.typeReplacement($0) },
                onFocus: { model.focus = .replace }
            )
        }
        .modifier(Box(isFocused: model.focus == .replace))
    }

    private struct Box: ViewModifier {
        let isFocused: Bool

        func body(content: Content) -> some View {
            content
                .padding(.horizontal, 8)
                .frame(height: FindBar.field)
                .fieldBox(radius: .capsule(height: FindBar.field, solid: 7))
                .focusRing(isFocused, radius: .capsule(height: FindBar.field, solid: 7), opacity: 0.55)
        }
    }

    private var count: String? {
        if let replaced = search.replaced { return model.l10n("\(replaced) replaced") }
        guard !search.query.isEmpty else { return nil }
        return search.count == 0
            ? model.l10n(
                LocalizedStringResource(
                    "Nothing found (in the text)",
                    defaultValue: "None",
                    comment: "In the field \"Find\", there is little room"
                )
            ) : search.current.map { model.l10n("\($0) of \(search.count)") } ?? String(search.count)
    }

    // MARK: Buttons

    @ViewBuilder private var steps: some View {
        sign("chevron.up", "Previous", key: "⇧⌘G") { search.step(by: -1) }.disabled(search.count == 0)
        sign("chevron.down", "Next", key: "⌘G") { search.step(by: 1) }.disabled(search.count == 0)
    }

    private var close: some View { sign("xmark", "Close", key: "Esc") { search.close() } }

    private func sign(_ symbol: String, _ name: LocalizedStringResource, key: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 11, weight: .medium)).frame(width: 26, height: 26) }
            .buttonStyle(QuietButtonStyle(radius: .capsule(height: 26, solid: 6)))
            .help(Text(verbatim: "\(model.l10n(name)) \(key)"))
            .accessibilityLabel(Text(verbatim: model.l10n(name)))
    }

    @ViewBuilder private var buttons: some View {
        word("Replace", key: "↵") { search.replace() }
        word(LocalizedStringResource("Replace All (button)", defaultValue: "All", comment: "Next to the button \"Replace\""), key: nil) {
            search.replaceAll()
        }
    }

    private func word(_ name: LocalizedStringResource, key: String?, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: model.l10n(name)).font(.system(size: 13)).lineLimit(1).fixedSize().padding(.horizontal, 8).frame(height: 26)
        }
        .buttonStyle(QuietButtonStyle(radius: .capsule(height: 26, solid: 6)))
        .disabled(search.count == 0)
        .help(Text(verbatim: [model.l10n(name), key].compactMap(\.self).joined(separator: " ")))
    }
}
