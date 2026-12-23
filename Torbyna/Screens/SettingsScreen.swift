import AppKit
import TorbynaCore
import SwiftUI

struct SettingsScreen: View {
    @Bindable var model: PanelModel

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader(title: "Settings") { model.back() }
            ScrollView {
                VStack(spacing: 0) {
                    row("Record history") {
                        toggle("Record history", isOn: Binding(get: { isRecordingEnabled }, set: { model.setRecording($0 ? .on : .off) }))
                    }
                    row("Paste automatically", "Requires the Accessibility permission. In Terminal it only copies.") {
                        toggle("Paste automatically", isOn: Binding(get: { model.settings.autoPaste }, set: { model.setAutoPaste($0) }))
                    }
                    if model.settings.autoPaste, !model.canPaste {
                        notice("Not allowed yet, so Enter only copies.") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility")!)
                        }
                    }
                    row("Launch at login") {
                        toggle("Launch at login", isOn: Binding(get: { model.loginState != .off }, set: { model.setLaunchAtLogin($0) }))
                            .disabled(model.loginItem == nil)
                    }
                    if model.loginChangeFailed {
                        notice("Couldn’t change launch at login.", action: LoginItem.openSystemSettings)
                    } else if model.loginState == .needsApproval {
                        notice("macOS is waiting for your approval.", action: LoginItem.openSystemSettings)
                    }
                    row("Find text in images", "The text is recognized on this Mac.") {
                        toggle("Find text in images", isOn: Binding(get: { model.settings.findsTextInImages }, set: { model.setFindsTextInImages($0) }))
                    }
                    row("Find text in files", "PDF, Word and text files that you copied.") {
                        toggle("Find text in files", isOn: Binding(get: { model.settings.findsTextInFiles }, set: { model.setFindsTextInFiles($0) }))
                    }
                    row("Hide passwords and tokens", "They are only blurred on the screen. Pasting works as usual.") {
                        toggle("Hide passwords and tokens", isOn: $model.settings.hidesSecrets)
                    }
                    row("Keep regular items", "Pinned and tagged items have no limit.") {
                        ChoiceButton(label: "Number of items", options: PanelSettings.countLimits, title: countTitle, selection: $model.settings.limits.count)
                        ChoiceButton(label: "Storage period", options: PanelSettings.dayLimits, title: dayTitle, selection: $model.settings.limits.days)
                    }
                    exclusions
                    row("Tags and collections") {
                        Button("Edit…") { Task { await model.open(.organizer) } }.buttonStyle(PanelButtonStyle(kind: .secondary, height: 28))
                    }
                    row("Language and appearance") {
                        ChoiceButton(label: "Language", options: AppLanguage.allCases, title: model.l10n.name, selection: $model.settings.language)
                        ChoiceButton(label: "Appearance", options: AppTheme.allCases, title: themeTitle, selection: $model.settings.theme)
                    }
                    HStack {
                        Button("Clear History…") { model.isConfirmingClear = true }
                            .buttonStyle(PanelButtonStyle(kind: .destructive, height: 30))
                        Spacer()
                        Button("Quit Torbyna") { NSApp.terminate(nil) }
                            .buttonStyle(PanelButtonStyle(kind: .secondary, height: 30))
                    }
                    .padding(.vertical, 14)
                }
                .padding(.horizontal, 21)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .disabled(model.isConfirmingClear)
        .accessibilityHidden(model.isConfirmingClear)
        .overlay { if model.isConfirmingClear { ClearConfirmation(model: model) } }
    }

    private var isRecordingEnabled: Bool { model.recording == .on || model.recording.isPaused }

    private func notice(_ text: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
            Text(text).font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading)
            Button("Open System Settings", action: action)
                .buttonStyle(PanelButtonStyle(kind: .warning, height: 28))
                .fixedSize()
        }
        .foregroundStyle(Theme.onWarning)
        .padding(.leading, 12)
        .padding([.trailing, .vertical], 8)
        .background(Theme.warning, in: .rect(cornerRadius: 9))
        .padding(.vertical, 8)
    }

    private var exclusions: some View {
        VStack(spacing: 10) {
            HStack {
                titles("Don’t record from apps", "By bundle identifier")
                Spacer()
                Button("Add App…") {
                    if let id = model.onChooseApplication() { model.settings.excludedApps.add(id) }
                }
                .buttonStyle(PanelButtonStyle(kind: .secondary, height: 28))
            }
            if !model.settings.excludedApps.ids.isEmpty {
                VStack(spacing: 0) {
                    ForEach(model.settings.excludedApps.ids, id: \.self) { id in
                        HStack {
                            Text(verbatim: id).font(.system(size: 12, design: .monospaced)).lineLimit(1)
                            Spacer()
                            Button { model.settings.excludedApps.remove(id) } label: {
                                Image(systemName: "xmark").font(.system(size: 10)).foregroundStyle(Theme.textSecondary)
                                    .frame(width: 24, height: 24).contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text("Remove \(id)"))
                        }
                        .padding(.leading, 13)
                        .padding(.trailing, 6)
                        .frame(height: 33)
                    }
                }
                .fieldBox(radius: 8)
            }
        }
        .padding(.vertical, 13)
        .overlay(alignment: .bottom) { Theme.line.frame(height: 1) }
    }

    private func row(_ title: LocalizedStringKey, _ details: LocalizedStringKey? = nil, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: 8) {
            titles(title, details)
            Spacer()
            control()
        }
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) { Theme.line.frame(height: 1) }
    }

    private func titles(_ title: LocalizedStringKey, _ details: LocalizedStringKey?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            if let details { Text(details).font(Theme.meta).foregroundStyle(Theme.textSecondary) }
        }
    }

    private func toggle(_ title: LocalizedStringKey, isOn: Binding<Bool>) -> some View {
        Toggle(title, isOn: isOn).labelsHidden().toggleStyle(.switch).tint(Theme.accent)
    }

    private func countTitle(_ count: Int?) -> String { count.map { model.l10n("up to \($0)") } ?? model.l10n("Unlimited") }
    private func dayTitle(_ count: Int?) -> String { count.map { model.l10n("\($0) days") } ?? model.l10n("No time limit") }
    private func themeTitle(_ theme: AppTheme) -> String {
        switch theme {
        case .system: model.l10n("System")
        case .light: model.l10n("Light")
        case .dark: model.l10n("Dark")
        }
    }
}

private struct ClearConfirmation: View {
    let model: PanelModel
    @State private var includesKept = false

    var body: some View {
        ConfirmationBox(title: "Delete regular items?", details: "The system clipboard won’t change.") {
            Toggle("Also delete pinned and tagged items", isOn: $includesKept).toggleStyle(.checkbox)
        } onCancel: {
            model.isConfirmingClear = false
        } onDelete: {
            Task { await model.clearHistory(includingKept: includesKept) }
        }
    }
}
