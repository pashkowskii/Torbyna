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
                    row("Keep regular items", "Pinned items have no limit.") {
                        ChoiceButton(label: "Number of items", options: PanelSettings.countLimits, title: countTitle, selection: $model.settings.limits.count)
                        ChoiceButton(label: "Storage period", options: PanelSettings.dayLimits, title: dayTitle, selection: $model.settings.limits.days)
                    }
                    exclusions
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

/// A button that shows the selected value and opens a menu of options.
private struct ChoiceButton<Value: Hashable>: View {
    let label: LocalizedStringKey
    let options: [Value]
    let title: (Value) -> String
    @Binding var selection: Value
    @State private var anchor = MenuAnchor()

    var body: some View {
        Button {
            let menu = ActionMenu()
            for option in options { menu.add(title(option), isOn: option == selection) { selection = option } }
            anchor.open(menu)
        } label: {
            HStack(spacing: 8) {
                Text(verbatim: title(selection)).font(.system(size: 13))
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .padding(.leading, 11)
            .padding(.trailing, 9)
            .frame(height: 28)
            .fieldBox(radius: 8)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .background(MenuAnchorView(anchor: anchor))
        .accessibilityLabel(Text(label))
        .accessibilityValue(Text(verbatim: title(selection)))
    }
}

private struct ClearConfirmation: View {
    let model: PanelModel
    @State private var includesPinned = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.25).ignoresSafeArea().onTapGesture { model.isConfirmingClear = false }
            VStack(alignment: .leading, spacing: 12) {
                Text("Delete regular items?").font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Text("The system clipboard won’t change.").foregroundStyle(Theme.textSecondary)
                Toggle("Also delete pinned items", isOn: $includesPinned).toggleStyle(.checkbox)
                HStack(spacing: 8) {
                    Spacer()
                    Button("Cancel") { model.isConfirmingClear = false }.buttonStyle(PanelButtonStyle(kind: .secondary, height: 30))
                    Button("Delete") { Task { await model.clearHistory(includingPinned: includesPinned) } }
                        .buttonStyle(PanelButtonStyle(kind: .destructive, height: 30))
                }
                .padding(.top, 4)
            }
            .padding(18)
            .frame(width: 340)
            .background(Theme.background, in: .rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.line) }
        }
    }
}
