import TorbynaCore
import SwiftUI

/// The block with the content. The line of the state is its bottom, so the content scrolls above it.
struct PreviewBlock<Content: View>: View {
    let model: PanelModel
    var group: ShownGroup?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            StateLine(model: model, group: group)
        }
        .fieldBox(radius: Theme.blockRadius, fill: Theme.block, isRaised: false)
        .clipped(radius: Theme.blockRadius)
        .focusRing(model.focus == .text || model.focus == .preview, radius: Theme.blockRadius)
    }
}

// MARK: The line of the state

/// What is hidden, missing or changed. Several chosen items also have here what stands between them and their order.
struct StateLine: View {
    /// How much of the actions is written.
    enum Length: CaseIterable { case words, short, signs }

    let model: PanelModel
    let group: ShownGroup?
    @State private var separatorAnchor = MenuAnchor()

    var body: some View {
        let states = model.previewStates
        if let group {
            if group.isMixed { mixedNote } else { line { groupLines(group, states) } }
        } else if !states.isEmpty {
            line {
                if states.count == 1, let state = states.first, state.isSentence { Sentence(model: model, state: state) }
                ForEach(Length.allCases, id: \.self) { length in
                    HStack(spacing: 4) {
                        actions(states, length)
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    private func line(@ViewBuilder _ lines: () -> some View) -> some View {
        ViewThatFits(in: .horizontal, content: lines)
            .font(.system(size: 13))
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 36)
            .overlay(alignment: .top) { Theme.line.frame(height: 1).accessibilityHidden(true) }
    }

    private func actions(_ states: [PanelModel.PreviewState], _ length: Length) -> some View {
        ForEach(Array(states.enumerated()), id: \.offset) { StateAction(model: model, state: $1, length: length) }
    }

    // MARK: Several items

    @ViewBuilder private func groupLines(_ group: ShownGroup, _ states: [PanelModel.PreviewState]) -> some View {
        groupLine(group, states, .words)
        groupLine(group, states, .short)
        if case .text = group.result { groupLine(group, states, .short, hasTitle: false) }
        // The last one is taken even if it does not fit, then the name of the separator is cut.
        groupLine(group, states, .signs, hasTitle: false)
    }

    private func groupLine(_ group: ShownGroup, _ states: [PanelModel.PreviewState], _ length: Length, hasTitle: Bool = true) -> some View {
        HStack(spacing: 4) {
            if case .text = group.result {
                if hasTitle { Text("Between").foregroundStyle(Theme.textSecondary).lineLimit(1).padding(.leading, 6).accessibilityHidden(true) }
                separatorButton(group.separator)
                reverseButton(hasName: false)
            } else {
                reverseButton(hasName: true)
            }
            Spacer(minLength: 4)
            actions(states, length)
        }
    }

    private func separatorButton(_ current: ClipSeparator) -> some View {
        Button {
            let menu = ActionMenu()
            for separator in ClipSeparator.allCases {
                menu.add(model.l10n(separator.name), isOn: separator == model.settings.separator) { model.setSeparator(separator) }
            }
            separatorAnchor.open(menu)
        } label: {
            HStack(spacing: 6) {
                Text(verbatim: model.l10n(current.name)).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .padding(.horizontal, 6)
            .frame(height: 24)
        }
        .buttonStyle(QuietButtonStyle(radius: 6))
        .background(MenuAnchorView(anchor: separatorAnchor))
        .help(Text("Between texts"))
        .accessibilityLabel(Text("Between texts"))
        .accessibilityValue(Text(verbatim: model.l10n(current.name)))
    }

    private func reverseButton(hasName: Bool) -> some View {
        Button { model.reverseChoice() } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.up.arrow.down").font(.system(size: 12, weight: .medium))
                if hasName { Text("Reverse").lineLimit(1) }
            }
            .padding(.horizontal, 6)
            .frame(height: 24)
        }
        .buttonStyle(QuietButtonStyle(radius: 6))
        .fixedSize()
        .help(Text("Reverse the Order"))
        .accessibilityLabel(Text("Reverse the Order"))
    }

    private var mixedNote: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "info.circle").font(.system(size: 12)).accessibilityHidden(true)
            Text("Only items of one kind can be pasted together: texts, files or images. Everything can be pinned, tagged and deleted.")
                .font(.system(size: 13)).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(Theme.onWarning)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Theme.warning)
        .overlay(alignment: .top) { Theme.line.frame(height: 1).accessibilityHidden(true) }
    }
}

/// The only state: a sentence and its action on the right. The passwords have only their button.
struct Sentence: View {
    let model: PanelModel
    let state: PanelModel.PreviewState

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                // The letters of this sign are wider than the other ones, and its sentence is the longest.
                Image(systemName: state.sign).font(.system(size: state == .tooLarge ? 11 : 13)).foregroundStyle(Theme.textSecondary)
                if case .edited(let edited) = state {
                    (Text("Edited").fontWeight(.semibold) + Text(verbatim: " · ").foregroundStyle(Theme.textSecondary)
                        + Text(!edited.isSaved ? "won’t be saved" : edited.losesMacros ? "macros will become text" : "will be a new item").foregroundStyle(Theme.textSecondary)).lineLimit(1)
                } else {
                    Text(verbatim: model.l10n(state.sentence)).lineLimit(1)
                }
            }
            .padding(.leading, 6)
            .help(Text(verbatim: state.explained(model.l10n)))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: state.spoken(model.l10n)))
            Spacer(minLength: 0)
            if let name = state.action(isOnly: true) {
                Button { model.act(on: state) } label: { StateAction.label(Text(verbatim: model.l10n(name))) }.buttonStyle(QuietButtonStyle(radius: 6)).fixedSize().padding(.leading, 6)
            }
        }
    }
}

/// One of several states: its action with a sign, or only the sign if nothing can be done. The sentence is in the tooltip.
private struct StateAction: View {
    let model: PanelModel
    let state: PanelModel.PreviewState
    let length: StateLine.Length

    var body: some View {
        if let action = state.action(isOnly: false) {
            Button { model.act(on: state) } label: {
                Self.label(HStack(spacing: 6) {
                    Image(systemName: state.sign).font(.system(size: 12.5))
                    if let name = state.name(length) { Text(verbatim: model.l10n(name)).lineLimit(1) }
                })
            }
            .buttonStyle(QuietButtonStyle(radius: 6))
            .fixedSize()
            .help(Text(verbatim: "\(state.spoken(model.l10n)) · \(model.l10n(action))"))
            .accessibilityLabel(Text(verbatim: "\(state.spoken(model.l10n)). \(model.l10n(action))"))
        } else {
            Image(systemName: state.sign).font(.system(size: 13)).foregroundStyle(Theme.textSecondary).padding(.horizontal, 6).frame(height: 24)
                .help(Text(verbatim: state.explained(model.l10n)))
                .accessibilityLabel(Text(verbatim: state.explained(model.l10n)))
        }
    }

    static func label(_ content: some View) -> some View {
        content.font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.accent).padding(.horizontal, 6).frame(height: 24)
    }
}

extension PanelModel.PreviewState {
    var sign: String {
        switch self {
        case .edited: "pencil"
        case .passwords(let isShown): isShown ? "eye" : "eye.slash"
        case .pictures: "photo"
        case .tooLarge: "textformat"
        }
    }

    /// The eye of the passwords says the same as a sentence.
    var isSentence: Bool { if case .passwords = self { false } else { true } }

    var sentence: LocalizedStringResource {
        switch self {
        case .edited: "Edited"
        case .passwords(let isShown): isShown ? "Passwords and tokens are visible" : "Passwords and tokens are hidden"
        case .pictures(.offer): "Images from the internet"
        case .pictures(.loading): "Loading images…"
        case .pictures(.failed): "Some images are unavailable"
        case .tooLarge: "Too large to show the styles. Pasting keeps them."
        }
    }

    /// The tooltip and VoiceOver have room for everything.
    func explained(_ l10n: L10n) -> String {
        guard case .edited(let edited) = self else { return l10n(sentence) }
        var sentences: [LocalizedStringResource] = [edited.isSaved ? "Will be a new item, this one stays" : "Not recording, so it won’t be saved"]
        if edited.losesMacros { sentences.append("Macros will become text") }
        if edited.mayChangeFonts { sentences.append("Fonts and sizes may change") }
        if edited.losesPrivateData { sentences.append("What only its app understands will be lost") }
        return sentences.map { l10n($0) }.joined(separator: ". ")
    }

    func spoken(_ l10n: L10n) -> String {
        if case .edited = self { "\(l10n(sentence)). \(explained(l10n))" } else { explained(l10n) }
    }

    /// - Parameter isOnly: the sentence next to it already says what it is about.
    func action(isOnly: Bool) -> LocalizedStringResource? {
        switch self {
        case .edited: isOnly ? "Reset" : "Reset Changes"
        case .passwords(let isShown): isShown ? "Hide Passwords" : "Show Passwords"
        case .pictures(.offer): "Show Images"
        case .pictures(.failed): isOnly ? "Try Again" : "Load Images Again"
        case .pictures(.loading), .tooLarge: nil
        }
    }

    /// The written name. The passwords keep one word, their eye changes. The whole action is in the tooltip and for VoiceOver.
    func name(_ length: StateLine.Length) -> LocalizedStringResource? {
        switch (self, length) {
        case (_, .signs): nil
        case (.passwords, _): "Passwords"
        case (.edited, .short): "Reset"
        case (_, .short): nil
        case (_, .words): action(isOnly: false)
        }
    }
}

private extension PanelModel {
    func act(on state: PreviewState) {
        switch state {
        case .edited: if let id = shown?.item.id { resetEdit(of: id) }
        case .passwords: showsSecrets.toggle()
        case .pictures: Task { await loadPictures() }
        case .tooLarge: break
        }
    }
}

// MARK: The line of actions

/// What the line of actions offers for the shown item or for several ones.
struct PreviewTools: Equatable {
    var canEdit = false
    /// The cursor is in the text.
    var isEditing = false
    var offersStyles = false
    var conversion: TextConversion?
    /// The button before the main one: with automatic paste on.
    var offersCopy = false
    /// There is nothing to paste.
    var isEmpty = false

    /// What gives way when there is not enough room, from everything to the least. The switch and the main button always stay.
    struct Room: Hashable {
        enum Conversion: Int { case none, sign, short, name, full }

        var hasNewLineHint = true
        /// The word and the key of "Edit"
        var hasEditName = true
        var conversion = Conversion.full
        var hasEdit = true
        var hasCopy = true
        var hasStylesName = true
    }

    var rooms: [Room] {
        var room = Room(hasNewLineHint: isEditing, hasEditName: canEdit, conversion: conversion == nil ? .none : .full, hasEdit: canEdit, hasCopy: offersCopy, hasStylesName: offersStyles)
        var rooms = [room]
        func give(_ change: (inout Room) -> Void) {
            change(&room)
            if room != rooms.last { rooms.append(room) }
        }
        give { $0.hasNewLineHint = false }
        give { $0.hasEditName = false }
        while room.conversion != .none { give { $0.conversion = .init(rawValue: $0.conversion.rawValue - 1) ?? .none } }
        give { $0.hasEdit = false }
        give { $0.hasCopy = false }
        give { $0.hasStylesName = false }
        return rooms
    }
}

/// On the left what can be done with the text, on the right how it is taken.
struct ActionLine: View {
    let model: PanelModel
    var group: ShownGroup?

    var tools: PreviewTools {
        if let group {
            var isEmpty = group.isMixed
            if case .text(let joined, _) = group.result { isEmpty = joined.text.isEmpty }
            return PreviewTools(offersStyles: model.offersStyles, offersCopy: model.primaryAction == .paste && !group.isMixed, isEmpty: isEmpty)
        }
        guard let item = model.shown?.item else { return PreviewTools() }
        let isText = item.text != nil
        return PreviewTools(
            canEdit: isText, isEditing: isText && model.isEditing, offersStyles: model.offersStyles, conversion: model.offeredConversion,
            offersCopy: model.primaryAction == .paste, isEmpty: model.drafts[item.id] == "" || model.styledDrafts[item.id]?.hasLetters == false
        )
    }

    var body: some View {
        let tools = tools
        ViewThatFits(in: .horizontal) {
            ForEach(tools.rooms, id: \.self) { line(tools, $0) }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .frame(height: 32)
        .padding(.vertical, 10)
    }

    func line(_ tools: PreviewTools, _ room: PreviewTools.Room) -> some View {
        HStack(spacing: 4) {
            if room.hasEdit {
                if tools.isEditing { doneButton(hasKey: room.hasEditName) } else { editButton(hasName: room.hasEditName) }
            }
            if room.hasNewLineHint {
                Text("⇧↵ New line").font(.system(size: 12)).foregroundStyle(Theme.textSecondary).padding(.horizontal, 8)
            }
            if tools.offersStyles { stylesSwitch(hasName: room.hasStylesName) }
            if let conversion = tools.conversion, room.conversion != .none { conversionButton(conversion, room.conversion) }
            Spacer(minLength: 0)
            if room.hasCopy { copyButton.disabled(tools.isEmpty).padding(.trailing, 4) }
            mainButton.disabled(tools.isEmpty)
        }
        .lineLimit(1)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: On the left

    private func editButton(hasName: Bool) -> some View {
        Button { Task { await model.perform(.edit) } } label: {
            HStack(spacing: 6) {
                Image(systemName: "pencil").font(.system(size: 14)).frame(width: 16)
                if hasName {
                    Text("Edit")
                    key("⌘E")
                }
            }
        }
        .buttonStyle(ToolButtonStyle())
        .help(Text(verbatim: "\(model.l10n("Edit")) ⌘E"))
        .accessibilityLabel(Text("Edit"))
    }

    private func doneButton(hasKey: Bool) -> some View {
        Button { model.leaveText() } label: {
            HStack(spacing: 6) {
                Text("Done")
                if hasKey { key("Esc") }
            }
        }
        .buttonStyle(ToolButtonStyle())
        .help(Text(verbatim: "\(model.l10n("Done")) Esc"))
        .accessibilityLabel(Text("Done"))
    }

    /// 36 wide on macOS 26 and 32 on macOS 15. The small one of macOS 26 is 44 wide, and a long word next to it would not fit.
    private static var switchSize: ControlSize { if #available(macOS 26, *) { .mini } else { .small } }

    /// The whole of it is one button. The system switch inside only shows the state.
    private func stylesSwitch(hasName: Bool) -> some View {
        Button { model.usesStyles.toggle() } label: {
            HStack(spacing: 8) {
                if hasName { Text("Styles") }
                Toggle(isOn: .constant(model.usesStyles)) { EmptyView() }
                    .labelsHidden().toggleStyle(.switch).controlSize(Self.switchSize).tint(Theme.toggleOn)
                    .allowsHitTesting(false)
                    // Under the calendar or an editor the other buttons keep their look too.
                    .environment(\.isEnabled, true)
            }
        }
        .buttonStyle(ToolButtonStyle())
        .help(Text("Paste with styles. ⇧↵ always pastes without them"))
        .accessibilityRepresentation { Toggle("Styles", isOn: Binding { model.usesStyles } set: { model.usesStyles = $0 }) }
        .accessibilityHint(Text("Paste with styles. ⇧↵ always pastes without them"))
    }

    /// A long conversion shows a spinner in the place of the key, or of what is left of the button. Nothing moves.
    private func conversionButton(_ conversion: TextConversion, _ room: PreviewTools.Room.Conversion) -> some View {
        Button { Task { await model.perform(.convert) } } label: {
            HStack(spacing: 6) {
                switch room {
                case .none: EmptyView()
                case .sign: waiting(Image(systemName: conversion.sign).font(.system(size: 13)).frame(width: 16))
                case .short: waiting(Text(verbatim: model.l10n(conversion.shortName)))
                case .name: waiting(Text(verbatim: model.l10n(conversion.name)))
                case .full:
                    Text(verbatim: model.l10n(conversion.name))
                    waiting(key("⌘J"))
                }
            }
        }
        .buttonStyle(ToolButtonStyle())
        .help(Text(verbatim: "\(model.l10n(conversion.name)) ⌘J"))
        .accessibilityLabel(Text(verbatim: model.l10n(conversion.name)))
    }

    private func waiting(_ content: some View) -> some View {
        content.opacity(model.isConvertingLong ? 0 : 1).overlay { if model.isConvertingLong { ProgressView().controlSize(.small) } }
    }

    private func key(_ name: String) -> some View { Text(verbatim: name).font(.system(size: 12)).foregroundStyle(Theme.textSecondary) }

    // MARK: On the right

    private var copyButton: some View {
        Button { Task { await model.perform(.copy) } } label: {
            Image(systemName: "square.on.square").font(.system(size: 13)).frame(width: 36, height: 32)
        }
        .buttonStyle(QuietButtonStyle(radius: .capsule(height: 32, solid: 8)))
        .fieldBox(radius: .capsule(height: 32, solid: 8))
        .help(Text(verbatim: "\(model.l10n("Only Copy")) ⌘↵"))
        .accessibilityLabel(Text("Only Copy"))
    }

    private var mainButton: some View {
        Button { Task { await model.perform(.primary) } } label: { Text(verbatim: mainTitle) }.buttonStyle(PanelButtonStyle(kind: .primary)).fixedSize()
    }

    private var mainTitle: String {
        let l10n = model.l10n, pastes = model.primaryAction == .paste
        if let count = group?.items.count { return pastes ? l10n("Paste \(count) ↵") : l10n("Copy \(count) ↵") }
        return pastes ? l10n("Paste ↵") : model.shown?.item.type.kind == .image ? l10n("Copy Image ↵") : l10n("Copy ↵")
    }
}

/// A button of the line of actions: without a fill and an outline.
private struct ToolButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role, action: configuration.trigger) {
            configuration.label.font(.system(size: 13)).padding(.horizontal, 8).frame(height: 32)
        }
        .buttonStyle(QuietButtonStyle(radius: .capsule(height: 32, solid: 8)))
        .fixedSize()
    }
}

private extension TextConversion {
    var name: LocalizedStringResource {
        switch self {
        case .formatJSON: "Format JSON"
        case .compactJSON: "In One Line"
        case .decodeText, .decodeImage: "Decode Base64"
        }
    }

    var shortName: LocalizedStringResource {
        switch self {
        case .formatJSON: "Format"
        case .compactJSON: "In One Line"
        case .decodeText, .decodeImage: "Decode"
        }
    }

    var sign: String {
        switch self {
        case .formatJSON, .compactJSON: "curlybraces"
        case .decodeText, .decodeImage: "textformat.abc"
        }
    }
}
