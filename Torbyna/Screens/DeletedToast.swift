import AppKit
import SwiftUI

/// "Item deleted" or "Changes reset" over the bottom of the list while it can be taken back.
struct DeletedToast: View {
    static let height: CGFloat = 38
    let model: PanelModel
    /// While it fades out nothing is deleted any more.
    @State private var count = 1
    @State private var wasReset = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        ZStack {
            if isShown { content.transition(reducesMotion ? .opacity : .opacity.combined(with: .offset(y: 8))) }
        }
        .animation(.easeOut(duration: 0.2), value: isShown)
        // While it fades out the next click belongs to the list.
        .allowsHitTesting(isShown)
        .onChange(of: model.deletedItems) { old, new in
            count = new.isEmpty ? old.count : new.count
            guard !new.isEmpty else { return }
            wasReset = false
            announce(model.l10n.deletedCount(new.count) + ". " + model.l10n("Undo ⌘Z"))
        }
        .onChange(of: model.resetChanges?.id) { _, new in
            guard new != nil else { return }
            wasReset = true
            announce(model.l10n("Changes reset") + ". " + model.l10n("Bring Back ⌘Z"))
        }
    }

    private var isReset: Bool { model.resetChanges != nil || wasReset && model.deletedItems.isEmpty }
    private var isShown: Bool { !model.deletedItems.isEmpty || model.resetChanges != nil }

    private func announce(_ text: String) {
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    private var text: some View { Text(verbatim: isReset ? model.l10n("Changes reset") : model.l10n.deletedCount(model.deletedItems.isEmpty ? count : model.deletedItems.count)).lineLimit(1) }

    private var content: some View {
        HStack(spacing: 9) {
            // In a narrow list the words matter more than the symbol.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 9) {
                    Image(systemName: isReset ? "arrow.counterclockwise" : "trash").font(.system(size: 12)).accessibilityHidden(true)
                    text
                }
                text
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { Task { if isReset { await model.bringBackChanges() } else { await model.undoDeletion() } } } label: {
                Text(isReset ? "Bring Back ⌘Z" : "Undo ⌘Z").fontWeight(.semibold).foregroundStyle(Theme.accent).fixedSize().padding(.horizontal, 8).frame(height: 28)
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
