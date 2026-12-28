import AppKit
import SwiftUI
import TorbynaCore

/// The settings take the whole panel: the sections on the left, the chosen one on the right.
struct SettingsScreen: View {
    let model: PanelModel
    let section: SettingsSection

    var body: some View {
        HStack(spacing: 0) {
            SettingsSidebar(model: model, chosen: section)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(section.title).font(.system(size: 18, weight: .semibold)).padding(.leading, SettingsGroup<EmptyView>.margin)
                        .padding(.top, 17)
                        .accessibilityAddTraits(.isHeader)
                    if model.editor == nil { FailedChangeNote(model: model).padding(.top, 14) }
                    switch section {
                    case .general: GeneralSettings(model: model)
                    case .history: HistorySettings(model: model)
                    case .privacy: PrivacySettings(model: model)
                    case .organizer: OrganizerSettings(model: model)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 40)
                .padding(.bottom, 24)
            }
            .scrollBounceBehavior(.basedOnSize)
            .id(section)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text(section.title))
        }
    }
}

extension SettingsSection {
    var title: LocalizedStringKey {
        switch self {
        case .general: "General"
        case .history: "History"
        case .privacy: "Privacy"
        case .organizer: "Tags and Collections"
        }
    }

    fileprivate var symbol: String {
        switch self {
        case .general: "slider.horizontal.3"
        case .history: "clock"
        case .privacy: "shield"
        case .organizer: "tag"
        }
    }
}

private struct SettingsSidebar: View {
    let model: PanelModel
    let chosen: SettingsSection

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                model.closeSettings()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                    Text("Back").font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, 9)
                .frame(height: 28)
            }
            .buttonStyle(QuietButtonStyle())
            .help(Text(verbatim: "Esc"))
            .padding(.top, 7)
            .padding(.bottom, 10)
            ForEach(SettingsSection.allCases, id: \.self) { section in
                row(section.title, section.symbol, isChosen: section == chosen) { model.showSettings(section) }
            }
            Spacer(minLength: 0)
            row("Quit", "power", isChosen: false) { NSApp.terminate(nil) }.padding(.bottom, 8)
        }
        .padding(.horizontal, 8)
        .frame(width: SidebarView.width)
        .frame(maxHeight: .infinity)
        .sidebarBox()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Settings"))
    }

    private func row(_ title: LocalizedStringKey, _ symbol: String, isChosen: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol).font(.system(size: 12.5)).foregroundStyle(Theme.accent).frame(width: 16).accessibilityHidden(true)
                Text(title).font(.system(size: 13, weight: isChosen ? .semibold : .regular)).lineLimit(1)
                    // "Tags and Collections" is a little wider than the sidebar.
                    .minimumScaleFactor(0.9)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, 9)
            .padding(.trailing, 3)
            .frame(height: 27)
        }
        .buttonStyle(QuietButtonStyle(fill: isChosen ? Theme.selection : .clear))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

// MARK: Sections

private struct GeneralSettings: View {
    @Bindable var model: PanelModel

    var body: some View {
        SettingsGroup {
            VStack(spacing: 0) {
                SettingsRow(
                    "Record history",
                    isOn: Binding(get: { model.recording == .on || model.recording.isPaused }, set: { model.setRecording($0 ? .on : .off) })
                )
                if model.recording.isPaused { notice("Recording is paused", button: "Resume") { model.resume() } }
            }
            VStack(spacing: 0) {
                SettingsRow("Launch at login", isOn: Binding(get: { model.loginState != .off }, set: { model.setLaunchAtLogin($0) }))
                    .disabled(model.loginItem == nil)
                if model.loginChangeFailed {
                    notice("Couldn’t change launch at login.", action: LoginItem.openSystemSettings)
                } else if model.loginState == .needsApproval {
                    notice("macOS is waiting for your approval.", action: LoginItem.openSystemSettings)
                }
            }
        }
        SettingsGroup("Opening") {
            VStack(spacing: 0) {
                SettingsRow("Open from the keyboard", shortcutDetails) {
                    HStack(spacing: 12) {
                        if model.settings.opensByShortcut { ShortcutButton(model: model) }
                        Toggle(
                            "Open from the keyboard",
                            isOn: Binding(get: { model.settings.opensByShortcut }, set: { model.setOpensByShortcut($0) })
                        )
                        .labelsHidden().toggleStyle(.switch).tint(Theme.toggleOn)
                    }
                }
                if let problem = model.shortcutProblem { notice(shortcutText(problem)) }
            }
        }
        SettingsGroup("Pasting") {
            VStack(spacing: 0) {
                SettingsRow(
                    "Paste automatically",
                    "Enter pastes the item at once. Requires the Accessibility permission. In terminal apps it only copies.",
                    isOn: Binding(get: { model.settings.autoPaste }, set: { model.setAutoPaste($0) })
                )
                if model.settings.autoPaste, !model.canPaste {
                    notice("Not allowed yet, so Enter only copies.") {
                        NSWorkspace.shared.open(
                            URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility")!
                        )
                    }
                }
            }
        }
        SettingsGroup("Appearance") {
            SettingsRow("Language") {
                ChoiceButton(label: "Language", options: AppLanguage.allCases, title: model.l10n.name, selection: $model.settings.language)
            }
            SettingsRow("Theme") {
                ChoiceButton(label: "Theme", options: AppTheme.allCases, title: themeTitle, selection: $model.settings.theme)
            }
        }
        if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
            Text(verbatim: "Torbyna \(version)").font(Theme.meta).foregroundStyle(Theme.textSecondary).padding(
                .leading,
                SettingsGroup<EmptyView>.margin
            ).padding(.top, 17)
        }
    }

    private var shortcutDetails: LocalizedStringKey {
        if model.isRecordingShortcut { return "Esc keeps the previous shortcut." }
        return model.settings.opensByShortcut
            ? "Works in any app. Press it again to close the panel." : "The panel opens only from the icon."
    }

    private func shortcutText(_ problem: Shortcut.Problem) -> LocalizedStringKey {
        switch problem {
        case .needsModifiers: "Hold at least two of ⌃ ⌥ ⇧ ⌘, one of them ⌃ or ⌘."
        case .taken(let shortcut): "macOS already uses \(shortcut.title(model.l10n)). Choose another shortcut."
        case .usedInPanel(let shortcut): "\(shortcut.title(model.l10n)) already works inside the panel. Choose another shortcut."
        }
    }

    private func notice(_ text: LocalizedStringKey, button: LocalizedStringKey = "Open System Settings", action: (() -> Void)? = nil)
        -> some View
    {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 13)).accessibilityHidden(true)
            Text(text).font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading)
            if let action { Button(button, action: action).buttonStyle(PanelButtonStyle(kind: .warning, height: 28)).fixedSize() }
        }
        .foregroundStyle(Theme.onWarning)
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 7)
        .frame(minHeight: 36)
        .background(Theme.warning, in: .rect(cornerRadius: 9))
        .padding([.horizontal, .bottom], 8)
    }

    private func themeTitle(_ theme: AppTheme) -> String {
        switch theme {
        case .system: model.l10n("System")
        case .light: model.l10n("Light")
        case .dark: model.l10n("Dark")
        }
    }
}

private struct HistorySettings: View {
    @Bindable var model: PanelModel

    var body: some View {
        SettingsGroup("Keep regular items", footnote: "Pinned and tagged items have no limit.") {
            SettingsRow("Number of items") {
                ChoiceButton(label: "Number of items", options: PanelSettings.countLimits, title: countTitle, selection: limit(\.count))
            }
            SettingsRow("Storage period") {
                ChoiceButton(label: "Storage period", options: PanelSettings.dayLimits, title: dayTitle, selection: limit(\.days))
            }
        }
        SettingsGroup("Search") {
            SettingsRow(
                "Find text in images",
                "The text is recognized on this Mac. Without it, passwords on new images are not blurred.",
                isOn: Binding(get: { model.settings.findsTextInImages }, set: { model.setFindsTextInImages($0) })
            )
            SettingsRow(
                "Find text in files",
                "PDF, Word and text files that you copied.",
                isOn: Binding(get: { model.settings.findsTextInFiles }, set: { model.setFindsTextInFiles($0) })
            )
        }
        Button("Clear History…") { model.ask(.clearHistory) }.buttonStyle(PanelButtonStyle(kind: .destructive, height: 30)).padding(
            .top,
            17
        )
    }

    private func limit(_ part: WritableKeyPath<RetentionLimits, Int?>) -> Binding<Int?> {
        Binding(
            get: { model.settings.limits[keyPath: part] },
            set: { new in
                var limits = model.settings.limits
                limits[keyPath: part] = new
                Task { await model.changeLimits(limits) }
            }
        )
    }

    private func countTitle(_ count: Int?) -> String { count.map { model.l10n("up to \($0)") } ?? model.l10n("Unlimited") }
    private func dayTitle(_ count: Int?) -> String { count.map { model.l10n("\($0) days") } ?? model.l10n("No time limit") }
}

private struct PrivacySettings: View {
    @Bindable var model: PanelModel

    var body: some View {
        SettingsGroup {
            SettingsRow(
                "Hide passwords and tokens",
                "They are only blurred on the screen. Pasting works as usual.",
                isOn: $model.settings.hidesSecrets
            )
        }
        SettingsGroup {
            SettingsRow(
                "Download images of copied texts",
                "A text from a page often has only links to its images. They are loaded from their sites without cookies. Nothing else uses the internet.",
                isOn: Binding(get: { model.settings.loadsPictures }, set: { model.setLoadsPictures($0) })
            )
        }
        SettingsGroup("Don’t record from apps", footnote: "Content copied in these apps is not read at all.") {
            ForEach(model.settings.excludedApps.ids, id: \.self, content: app)
            AddButton("Add App…") {
                if let id = model.onChooseApplication() { model.settings.excludedApps.add(id) }
            }
        }
    }

    private func app(_ id: String) -> some View {
        let name = AppIcons.name(of: id)
        return HStack(spacing: 10) {
            Image(nsImage: AppIcons.icon(of: id) ?? AppIcons.unknown).resizable().interpolation(.high).frame(width: 26, height: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                if let name { Text(verbatim: name).lineLimit(1) }
                Text(verbatim: id).font(name == nil ? Theme.body : Theme.meta).foregroundStyle(
                    name == nil ? Theme.text : Theme.textSecondary
                ).lineLimit(1).truncationMode(.middle)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            Button {
                model.settings.excludedApps.remove(id)
            } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .medium)).frame(width: 28, height: 28)
            }
            .buttonStyle(QuietButtonStyle())
            .help(Text("Remove \(name ?? id)"))
            .accessibilityLabel(Text("Remove \(name ?? id)"))
            .padding(.trailing, -7)
        }
        .padding(.horizontal, SettingsGroup<EmptyView>.margin)
        .padding(.vertical, 7)
        .frame(minHeight: 46)
    }
}

private struct OrganizerSettings: View {
    let model: PanelModel

    var body: some View {
        SettingsGroup("Tags", footnote: "You put tags on items yourself. Tagged items have no limit, like pinned ones.") {
            ForEach(model.tags) { tag in
                row(tag.name, details: model.tagCounts.map { model.l10n.itemCount($0[tag.id] ?? 0) }) {
                    Circle().fill(tag.color.color).frame(width: 9, height: 9)
                } editor: {
                    .tag(tag)
                }
            }
            AddButton("New Tag…") { open(.tag(model.newTag())) }
        }
        SettingsGroup("Collections", footnote: "A saved filter by type, app and tag. Matching items get into it by themselves.") {
            ForEach(model.collections) { collection in
                row(collection.name, details: collection.details(model.tags, model.l10n)) {
                    Image(systemName: "folder").font(.system(size: 13)).foregroundStyle(Theme.accent)
                } editor: {
                    .collection(collection)
                }
            }
            AddButton("New Collection…") { open(.collection(ClipCollection(name: ""))) }
        }
    }

    private func open(_ editor: PanelEditor) { Task { await model.open(editor) } }

    private func row(_ name: String, details: String?, @ViewBuilder icon: () -> some View, editor: @escaping () -> PanelEditor) -> some View
    {
        Button {
            open(editor())
        } label: {
            HStack(spacing: 10) {
                icon().frame(width: 16).accessibilityHidden(true)
                Text(verbatim: name).lineLimit(1)
                Spacer(minLength: 12)
                if let details { Text(verbatim: details).font(Theme.meta).foregroundStyle(Theme.textSecondary).lineLimit(1) }
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.textSecondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, SettingsGroup<EmptyView>.margin)
            .frame(height: 46)
        }
        .buttonStyle(QuietButtonStyle(radius: SettingsGroup<EmptyView>.radius))
    }
}

extension ClipCollection {
    /// The conditions in one line.
    func details(_ tags: [ClipTag], _ l10n: L10n) -> String {
        [type?.label(l10n), source?.name, tags.first { $0.id == tagID }?.name].compactMap(\.self).joined(separator: " · ")
    }
}

// MARK: Parts

/// Rows in one block with dividers between them.
private struct SettingsGroup<Rows: View>: View {
    private let title, footnote: LocalizedStringKey?
    private let rows: Rows

    init(_ title: LocalizedStringKey? = nil, footnote: LocalizedStringKey? = nil, @ViewBuilder rows: () -> Rows) {
        (self.title, self.footnote, self.rows) = (title, footnote, rows())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textSecondary)
                    .padding(.leading, SettingsGroup<EmptyView>.margin).padding(.bottom, 8).accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0) {
                Group(subviews: rows) { rows in
                    ForEach(rows) { row in
                        if row.id != rows.first?.id { Theme.line.frame(height: 1).padding(.horizontal, SettingsGroup<EmptyView>.margin) }
                        row
                    }
                }
            }
            .fieldBox(radius: SettingsGroup<EmptyView>.radius, fill: Theme.block, isRaised: false)
            if let footnote {
                Text(footnote).font(Theme.meta).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, SettingsGroup<EmptyView>.margin).padding(.top, 9)
            }
        }
        .padding(.top, 17)
    }
}

extension SettingsGroup where Rows == EmptyView {
    /// From the edge of the block to the text.
    static var margin: CGFloat { 14 }
    static var radius: PanelRadius { 14 }
}

private struct SettingsRow<Control: View>: View {
    let title: LocalizedStringKey
    let details: LocalizedStringKey?
    let control: Control

    init(_ title: LocalizedStringKey, _ details: LocalizedStringKey? = nil, @ViewBuilder control: () -> Control) {
        (self.title, self.details, self.control) = (title, details, control())
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let details {
                    Text(details).font(Theme.meta).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            // The control reads the same name.
            .accessibilityHidden(details == nil)
            Spacer(minLength: 0)
            control
        }
        .padding(.horizontal, SettingsGroup<EmptyView>.margin)
        .padding(.vertical, 8)
        .frame(minHeight: 46)
    }
}

extension SettingsRow where Control == AnyView {
    init(_ title: LocalizedStringKey, _ details: LocalizedStringKey? = nil, isOn: Binding<Bool>) {
        self.init(title, details) { AnyView(Toggle(title, isOn: isOn).labelsHidden().toggleStyle(.switch).tint(Theme.toggleOn)) }
    }
}

/// Shows the shortcut and waits for a new one after a click. The keys come from `PanelController`.
private struct ShortcutButton: View {
    let model: PanelModel

    var body: some View {
        let isRecording = model.isRecordingShortcut
        Button {
            if isRecording { model.stopRecordingShortcut() } else { model.startRecordingShortcut() }
        } label: {
            Group {
                if isRecording {
                    Text("Press the keys…").foregroundStyle(Theme.accent)
                } else {
                    Text(verbatim: model.settings.shortcut.title(model.l10n))
                }
            }
            .font(.system(size: 13))
            .padding(.horizontal, 12)
            .frame(height: 28)
        }
        .buttonStyle(QuietButtonStyle(radius: .capsule(height: 28)))
        .fieldBox(radius: .capsule(height: 28))
        .focusRing(isRecording, radius: .capsule(height: 28))
        .fixedSize()
        .accessibilityLabel(Text("Shortcut"))
        .accessibilityValue(isRecording ? Text("Press the keys…") : Text(verbatim: model.settings.shortcut.title(model.l10n)))
    }
}

/// The last row of a list that the user fills.
private struct AddButton: View {
    let title: LocalizedStringKey
    let action: () -> Void

    init(_ title: LocalizedStringKey, action: @escaping () -> Void) { (self.title, self.action) = (title, action) }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: "plus").font(.system(size: 11, weight: .medium)).accessibilityHidden(true)
                Text(title)
            }
        }
        .buttonStyle(PanelButtonStyle(kind: .secondary, height: 28))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, SettingsGroup<EmptyView>.margin)
        .frame(height: 46)
    }
}
