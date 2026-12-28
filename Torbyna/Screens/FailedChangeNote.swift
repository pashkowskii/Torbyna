import AppKit
import SwiftUI

/// Says in the settings or in an editor that a change was not written. Every place shows it only for its own changes.
struct FailedChangeNote: View {
    let model: PanelModel

    var body: some View {
        if let failed = model.failedChange {
            let text = model.l10n(failed == .deletion ? "Couldn’t write to disk. Nothing was deleted." : "Couldn’t write to disk. Nothing was saved.")
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 13)).accessibilityHidden(true)
                Text(verbatim: text).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(Theme.onWarning)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .frame(minHeight: 36)
            .background(Theme.warning, in: .rect(cornerRadius: 9))
            .onAppear {
                NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
            }
        }
    }
}
