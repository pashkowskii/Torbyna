import AppKit
import SwiftUI

/// "Item deleted" over the bottom of the list while the items can be brought back.
struct DeletedToast: View {
    static let height: CGFloat = 38
    let model: PanelModel
    /// While it fades out nothing is deleted any more.
    @State private var count = 1
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        ZStack {
            if !model.deletedItems.isEmpty { content.transition(reducesMotion ? .opacity : .opacity.combined(with: .offset(y: 8))) }
        }
        .animation(.easeOut(duration: 0.2), value: model.deletedItems.isEmpty)
        // While it fades out the next click belongs to the list.
        .allowsHitTesting(!model.deletedItems.isEmpty)
        .onChange(of: model.deletedItems) { old, new in
            count = new.isEmpty ? old.count : new.count
            guard !new.isEmpty else { return }
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
                .announcement: model.l10n.deletedCount(new.count) + ". " + model.l10n("Undo ⌘Z"),
                .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ])
        }
    }

    private var text: some View { Text(verbatim: model.l10n.deletedCount(model.deletedItems.isEmpty ? count : model.deletedItems.count)).lineLimit(1) }

    private var content: some View {
        HStack(spacing: 9) {
            // In a narrow list the words matter more than the symbol.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 9) {
                    Image(systemName: "trash").font(.system(size: 12)).accessibilityHidden(true)
                    text
                }
                text
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { Task { await model.undoDeletion() } } label: {
                Text("Undo ⌘Z").fontWeight(.semibold).foregroundStyle(Theme.accent).fixedSize().padding(.horizontal, 8).frame(height: 28)
            }
            .buttonStyle(QuietButtonStyle(radius: 7))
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
