import AppKit
import SwiftUI

struct FirstRunView: View {
    let model: PanelModel

    var body: some View {
        MessageView(
            icon: nil, iconColor: Theme.accent, titleSize: 22,
            title: "Save newly copied text on this Mac?",
            details: "The history stays on this computer only. What is already on the clipboard is not read. You can pause recording at any time."
        ) {
            Button("Turn On History") { model.setRecording(.on) }.buttonStyle(PanelButtonStyle(kind: .primary, height: 34))
            Button("Later") { model.onClose() }.buttonStyle(PanelButtonStyle(kind: .secondary, height: 34))
        }
    }
}

struct AccessDeniedView: View {
    let model: PanelModel

    var body: some View {
        MessageView(
            icon: "lock", iconColor: Theme.danger, titleSize: 20,
            title: "macOS restricted clipboard access",
            details: "New copies don’t reach the history. Check access for Torbyna in System Settings, under Privacy & Security."
        ) {
            Button("Open System Settings") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Pasteboard")!)
            }
            .buttonStyle(PanelButtonStyle(kind: .primary, height: 34))
            Button("Go to History") { model.isAccessNoticeHidden = true }.buttonStyle(PanelButtonStyle(kind: .secondary, height: 34))
        }
    }
}

struct OpenFailedView: View {
    let model: PanelModel

    var body: some View {
        MessageView(
            icon: "exclamationmark.triangle", iconColor: Theme.danger, titleSize: 20,
            title: model.isKeyUnavailable ? "Encryption key unavailable" : "Couldn’t open history",
            details: model.isKeyUnavailable
                ? "The history is encrypted with a key from your login keychain. Unlock the keychain and try again. The history is unchanged."
                : "The database is unchanged."
        ) {
            Button("Try Again") { Task { await model.retry() } }.buttonStyle(PanelButtonStyle(kind: .primary, height: 34))
        }
    }
}

private struct MessageView<Buttons: View>: View {
    /// An SF Symbol. `nil` shows the app icon.
    let icon: String?
    let iconColor: Color
    let titleSize: CGFloat
    let title: LocalizedStringKey
    let details: LocalizedStringKey
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let icon {
                Image(systemName: icon).font(.system(size: 34)).foregroundStyle(iconColor).accessibilityHidden(true)
            } else {
                // The picture has its own margins, so it is moved to line up with the text.
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 72, height: 72).padding(.leading, -7).accessibilityHidden(true)
            }
            Text(title).font(.system(size: titleSize, weight: .semibold)).padding(.top, 18).accessibilityAddTraits(.isHeader)
            Text(details).foregroundStyle(Theme.textSecondary).lineSpacing(3).padding(.top, 14)
            HStack(spacing: 8) { buttons }.padding(.top, 20)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 56)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.bottom, 28)
    }
}

struct EmptyHistoryView: View {
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "clipboard").font(.system(size: 32)).foregroundStyle(Theme.textSecondary).accessibilityHidden(true)
            Text("Copy text with ⌘C. It will appear here.").font(.system(size: 15))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct NoMatchesView: View {
    let model: PanelModel
    let canClearQuery: Bool
    let canResetFilter: Bool

    var body: some View {
        VStack(spacing: 14) {
            Text("No matches found").font(.system(size: 15, weight: .semibold))
            HStack(spacing: 8) {
                if canClearQuery { Button("Clear Search") { run { await model.search("") } } }
                if canResetFilter {
                    Button("Reset Filter") {
                        model.filterStop = .all
                        run { await model.apply(.all) }
                    }
                }
            }
            .buttonStyle(PanelButtonStyle(kind: .secondary, height: 30))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func run(_ action: @escaping @MainActor () async -> Void) {
        Task {
            await action()
            model.focus = .search
        }
    }
}
