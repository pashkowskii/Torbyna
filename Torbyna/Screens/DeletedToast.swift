import AppKit
import SwiftUI

/// "Item deleted" over the bottom of the list while the item can be brought back.
struct DeletedToast: View {
    static let height: CGFloat = 38
    let model: PanelModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        ZStack {
            if model.deletedItem != nil { content.transition(reducesMotion ? .opacity : .opacity.combined(with: .offset(y: 8))) }
        }
        .animation(.easeOut(duration: 0.2), value: model.deletedItem == nil)
        // While it fades out the next click belongs to the list.
        .allowsHitTesting(model.deletedItem != nil)
        .onChange(of: model.deletedItem) { _, id in
            guard id != nil else { return }
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
                .announcement: model.l10n("Item deleted") + ". " + model.l10n("Undo ⌘Z"),
                .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ])
        }
    }

    private var content: some View {
        HStack(spacing: 9) {
            Image(systemName: "trash").font(.system(size: 12)).accessibilityHidden(true)
            Text("Item deleted").lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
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
