import AppKit
import SwiftUI

/// "Item deleted" or "Changes reset" over the bottom of the list while it can be taken back, and "Copied as Markdown" for a moment.
struct DeletedToast: View {
    static let height: CGFloat = 38
    let model: PanelModel
    private enum Note: Equatable {
        case deleted(Int)
        case reset, copied
    }
    /// Stays while it fades out.
    @State private var last = Note.deleted(1)
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        ZStack {
            if note != nil { content(note ?? last).transition(reducesMotion ? .opacity : .opacity.combined(with: .offset(y: 8))) }
        }
        .animation(.easeOut(duration: 0.2), value: note != nil)
        // While it fades out the next click belongs to the list.
        .allowsHitTesting(note != nil && note != .copied)
        .onChange(of: note) { _, new in if let new { last = new } }
        .onChange(of: model.deletedItems) { _, new in
            if !new.isEmpty { Announcement.post(model.l10n.deletedCount(new.count) + ". " + model.l10n("Undo ⌘Z").withoutKey) }
        }
        .onChange(of: model.resetChanges?.id) { _, new in
            if new != nil { Announcement.post(model.l10n("Changes reset") + ". " + model.l10n("Bring Back ⌘Z").withoutKey) }
        }
        .onChange(of: model.copiedPart) { _, new in if new != nil { Announcement.post(model.l10n("Copied as Markdown")) } }
    }

    private var note: Note? {
        if model.copiedPart != nil { return .copied }
        if model.resetChanges != nil { return .reset }
        return model.deletedItems.isEmpty ? nil : .deleted(model.deletedItems.count)
    }

    private func content(_ note: Note) -> some View {
        let (sign, words) =
            switch note {
            case .deleted(let count): ("trash", model.l10n.deletedCount(count))
            case .reset: ("arrow.counterclockwise", model.l10n("Changes reset"))
            case .copied: ("checkmark", model.l10n("Copied as Markdown"))
            }
        let text = Text(verbatim: words).lineLimit(1)
        return HStack(spacing: 9) {
            // In a narrow list the words matter more than the symbol.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 9) {
                    Image(systemName: sign).font(.system(size: 12)).accessibilityHidden(true)
                    text
                }
                text
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if note != .copied {
                let title = note == .reset ? model.l10n("Bring Back ⌘Z") : model.l10n("Undo ⌘Z")
                Button {
                    Task { if note == .reset { await model.bringBackChanges() } else { await model.undoDeletion() } }
                } label: {
                    Text(verbatim: title)
                        .fontWeight(.semibold)
                        .foregroundStyle(Theme.accent)
                        .fixedSize()
                        .padding(.horizontal, 8)
                        .frame(height: 28)
                }
                .buttonStyle(QuietButtonStyle(radius: 7))
                .accessibilityLabel(Text(verbatim: title.withoutKey))
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(colorScheme == .dark ? Theme.text : .white)
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .frame(height: Self.height)
        // The background is dark in the light theme and light in the dark one, so the colors on it are taken from the other theme.
        .environment(\.colorScheme, colorScheme == .dark ? .light : .dark)
        .background { RoundedRectangle(cornerRadius: 10).fill(Theme.toast).shadow(color: .black.opacity(0.22), radius: 10, y: 4) }
        .accessibilityElement(children: .contain)
    }
}
