import SwiftUI
import TorbynaCore

/// The address of a link, right under its words.
struct LinkFieldView: View {
    let model: PanelModel
    let field: LinkField

    static let width: CGFloat = 344
    private static let margin: CGFloat = 8, fieldHeight: CGFloat = 30, row: CGFloat = 28, small: CGFloat = 22

    /// Known in advance: it decides whether there is enough room under the words.
    static func height(of field: LinkField) -> CGFloat {
        var height = 2 * margin + fieldHeight
        if field.isWrong { height += small }
        if !field.isNew { height += 6 + row } else if !field.recent.isEmpty { height += small + 4 + row * CGFloat(field.recent.count) }
        return height
    }

    /// Under the line, or above it if the panel ends there.
    /// - Parameter line: in the panel
    static func top(for line: CGRect, height: CGFloat, panelHeight: CGFloat) -> CGFloat {
        let under = line.maxY + 6
        let above = line.minY - 6 - height
        return under + height <= panelHeight - 8 || above < 8 ? max(8, min(under, panelHeight - 8 - height)) : above
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "link").font(.system(size: 12)).foregroundStyle(Theme.textSecondary).accessibilityHidden(true)
                SearchField(
                    placeholder: model.l10n("Address"),
                    text: field.text,
                    isFocused: model.focus == .link,
                    onChange: { field.type($0) },
                    onFocus: { model.focus = .link }
                )
                Button {
                    model.styles.confirmLink()
                } label: {
                    Image(systemName: "return").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.textSecondary).frame(
                        width: 24,
                        height: 22
                    )
                }
                .buttonStyle(QuietButtonStyle(radius: 6))
                .help(Text(verbatim: "\(model.l10n(title)) ↵"))
                .accessibilityLabel(Text(verbatim: model.l10n(title)))
            }
            .padding(.leading, 9)
            .padding(.trailing, 3)
            .frame(height: Self.fieldHeight)
            .fieldBox(radius: 8)
            .focusRing(field.cursor == nil, radius: 8, opacity: 0.55)
            if field.isWrong {
                Text("This is not an address").font(.system(size: 12)).foregroundStyle(Theme.danger)
                    .frame(height: Self.small, alignment: .bottomLeading).padding(.leading, 9)
            }
            if !field.isNew {
                Button {
                    model.styles.removeLink()
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "minus.circle").font(.system(size: 12))
                        Text("Remove Link").font(.system(size: 13))
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 9)
                    .frame(height: Self.row)
                }
                .buttonStyle(QuietButtonStyle(radius: 6))
                .padding(.top, 6)
            } else if !field.recent.isEmpty {
                Text("Recent links").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Theme.textSecondary)
                    .frame(height: Self.small, alignment: .bottomLeading).padding(.leading, 9).padding(.bottom, 4)
                    .accessibilityAddTraits(.isHeader)
                ForEach(Array(field.recent.enumerated()), id: \.element.id) { row($0, $1) }
            }
        }
        .padding(Self.margin)
        .frame(width: Self.width)
        .popup()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: model.l10n(title)))
        .accessibilityAddTraits(.isModal)
    }

    private var title: LocalizedStringResource { field.isNew ? "Add Link" : "Edit Link" }

    private func row(_ index: Int, _ link: LinkField.Recent) -> some View {
        let isTaken = field.cursor == index
        let time = ClipTimeLabel.make(copiedAt: link.copiedAt, isPinned: false, now: model.now, calendar: model.calendar)
        return Button {
            model.styles.chooseLink(index)
        } label: {
            HStack(spacing: 8) {
                Text(verbatim: link.shown).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Text(verbatim: model.l10n.shortTime(time)).font(Theme.meta).foregroundStyle(Theme.textSecondary).fixedSize()
            }
            .padding(.horizontal, 9)
            .frame(height: Self.row)
        }
        .buttonStyle(QuietButtonStyle(fill: isTaken ? Theme.selection : .clear, radius: 6))
        .help(Text(verbatim: link.address))
        .accessibilityLabel(Text(verbatim: "\(link.shown), \(model.l10n.time(time))"))
        .accessibilityAddTraits(isTaken ? .isSelected : [])
    }
}
