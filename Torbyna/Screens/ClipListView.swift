import SwiftUI
import TorbynaCore

struct ClipListView: View {
    let model: PanelModel
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    private static let fade: CGFloat = 14

    var body: some View {
        let numbers = Dictionary(uniqueKeysWithValues: model.list.items.prefix(9).enumerated().map { ($1.id, $0 + 1) })
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(ListLine.lines(of: model.sections)) { line in
                        switch line {
                        case .title(let title):
                            Text(verbatim: model.l10n.sectionTitle(title, now: model.now, calendar: model.calendar))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Theme.textSecondary)
                                .padding(.leading, 11)
                                .frame(height: 30, alignment: .center)
                                .accessibilityAddTraits(.isHeader)
                                .collapsing()
                        case .item(let item):
                            RowState(model: model, item: item, number: numbers[item.id])
                                .onAppear { model.rowAppeared(item.id) }
                                .collapsing()
                        }
                    }
                }
                .animation(reducesMotion ? nil : .easeInOut(duration: 0.2), value: model.removedRows)
                .padding(.horizontal, 10)
            }
            // With a mouse macOS would take a strip of the narrow column for the scroller.
            .scrollIndicators(.never)
            // A selected row stops above the fade, and the last rows can be scrolled out from under "Item deleted".
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Color.clear.frame(height: model.deletedItems.isEmpty && model.resetChanges == nil ? Self.fade : DeletedToast.height + 12)
            }
            // The last visible row fades out instead of being cut.
            .mask {
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: Self.fade)
                }
            }
            // On its own, so that another selection does not build the whole list again.
            .background { SelectionWatcher(model: model) { scroll(to: $0, proxy) } }
            .onAppear { scroll(to: model.selection, proxy) }
        }
    }

    /// Scrolls just enough to make the row visible. For the first row it also shows the group title.
    private func scroll(to id: UUID?, _ proxy: ScrollViewProxy) {
        guard let id else { return }
        if id == model.list.items.first?.id, let title = model.sections.first?.title {
            proxy.scrollTo(ListLine.ID.title(title), anchor: .top)
        } else {
            proxy.scrollTo(ListLine.ID.item(id))
        }
    }
}

/// A row that goes away is cut from below while the next ones move up over it.
private struct RowCut: ViewModifier {
    let height: CGFloat

    func body(content: Content) -> some View { content.mask { Rectangle().padding(-3).scaleEffect(y: height, anchor: .top) } }
}

extension View {
    /// Only the place of a row moves smoothly. The selection, the numbers and the text in it change at once.
    fileprivate func collapsing() -> some View {
        transaction { $0.animation = nil }
            .geometryGroup()
            .transition(.asymmetric(insertion: .identity, removal: .modifier(active: RowCut(height: 0), identity: RowCut(height: 1))))
    }
}

/// One flat list: with a loop for every group, an item that moves to another one would keep its old row.
private enum ListLine: Identifiable {
    enum ID: Hashable {
        case title(ClipSection.Title)
        case item(UUID)
    }

    case title(ClipSection.Title)
    case item(ClipSummary)

    var id: ID {
        switch self {
        case .title(let title): .title(title)
        case .item(let item): .item(item.id)
        }
    }

    static func lines(of sections: [ClipSection]) -> [ListLine] { sections.flatMap { [.title($0.title)] + $0.items.map { .item($0) } } }
}

private struct SelectionWatcher: View {
    let model: PanelModel
    let onChange: (UUID?) -> Void

    var body: some View { Color.clear.onChange(of: model.selection) { _, id in onChange(id) } }
}

/// The part that every row looks at when the selection moves. A row is drawn again only if something changes for it.
private struct RowState: View {
    let model: PanelModel
    let item: ClipSummary
    let number: Int?

    var body: some View {
        ClipRow(
            model: model,
            item: item,
            number: number,
            isSelected: model.selection == item.id,
            chosenNumber: model.choice.numbers[item.id],
            isChoosing: !model.choice.isEmpty,
            isEdited: model.isEdited(item.id),
            isPlain: model.drafts[item.id] != nil
        ).equatable()
    }
}

private struct ClipRow: View, Equatable {
    let model: PanelModel
    let item: ClipSummary
    let number: Int?
    let isSelected: Bool
    /// The place among several chosen items.
    let chosenNumber: Int?
    let isChoosing: Bool
    let isEdited: Bool
    /// It was edited without its styles.
    let isPlain: Bool
    @State private var isHovered = false
    @GestureState private var isPressed = false
    @Environment(\.isGlass) private var isGlass

    nonisolated static func == (a: ClipRow, b: ClipRow) -> Bool {
        a.model === b.model && a.isSelected == b.isSelected && a.chosenNumber == b.chosenNumber && a.isChoosing == b.isChoosing
            && a.isEdited == b.isEdited && a.isPlain == b.isPlain && a.number == b.number && a.item == b.item
    }

    /// The action is about this row.
    private var isTaken: Bool { isChoosing ? chosenNumber != nil : isSelected }
    private var typeName: String { ClipPresentation(item).label(model.l10n) }
    private var time: ClipTimeLabel { .make(for: item, now: model.now, calendar: model.calendar) }

    var body: some View {
        HStack(spacing: 10) {
            ClipIcon(
                type: item.type,
                content: item.snippet,
                size: 26,
                fileNames: item.fileNames,
                fileSet: item.fileSet,
                isSelected: isTaken
            )
            VStack(alignment: .leading, spacing: 3) {
                ItemTitle(model: model, item: item)
                if item.fileMatch != nil { FileMatch(model: model, item: item) }
                details
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if item.hasPicture {
                RowThumbnail(
                    model: model,
                    id: item.id,
                    isFile: item.type.kind == .file,
                    hiddenAreas: model.settings.hidesSecrets ? item.hiddenAreas : []
                )
            }
            sign
        }
        .padding(.leading, 11)
        .padding(.trailing, 10)
        .frame(height: item.fileMatch == nil ? 52 : 70)
        .background(
            isPressed ? PanelFill(Theme.pressed) : isTaken ? Theme.selection : isHovered || isSelected ? PanelFill(Theme.hover) : .clear,
            in: Theme.rowRadius.shape(isGlass)
        )
        .overlay(alignment: .leading) {
            if isSelected {
                RoundedRectangle(cornerRadius: 1.5).fill(Theme.accent).frame(width: 3).padding(.vertical, 13).padding(.leading, 3)
            }
        }
        .contentShape(.rect)
        .focusRing(isSelected && model.focus == .list, radius: Theme.rowRadius)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.1), value: isHovered)
        .onTapGesture {
            let keys = heldKeys
            if keys.contains(.command) {
                model.addToChoice(item.id)
            } else if keys.contains(.shift) {
                model.addToChoice(item.id, upTo: true)
            } else {
                model.select(item.id)
            }
        }
        .simultaneousGesture(
            TapGesture(count: 2).onEnded {
                if heldKeys.isDisjoint(with: [.command, .shift]) { Task { await model.choose(item.id, model.primaryAction) } }
            }
        )
        .simultaneousGesture(
            DragGesture(minimumDistance: 0).updating($isPressed) { value, state, _ in
                state = abs(value.translation.width) + abs(value.translation.height) < 8
            }
        )
        .overlay {
            RightClickCatcher(onUpdate: isSelected ? { model.selectedRow = $0 } : nil) {
                if chosenNumber != nil, let group = model.shownGroup { return groupMenu(group) }
                // The text that is edited stays open: this item may be inserted into it.
                if !model.canInsert(item) { model.select(item.id) }
                return menu()
            }
        }
        .help(Text(item.tags.count > 1 ? item.tags.line : AttributedString()))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spoken))
        .accessibilityAddTraits(isTaken ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { Task { await model.choose(item.id, model.primaryAction) } }
        .accessibilityActions {
            if model.canInsert(item) { Button("Insert into the Text") { Task { await model.insertIntoText(item.id) } } }
            Button("Show Preview") { model.select(item.id) }
            Button(chosenNumber == nil ? "Add to Chosen" : "Remove from Chosen") { model.addToChoice(item.id) }
            if offersPlain { Button(model.l10n(plainTitle)) { Task { await model.choose(item.id, model.primaryAction, isPlain: true) } } }
            if offersMarkdown { Button("Copy as Markdown") { Task { await model.copyMarkdown(of: item.id) } } }
            if item.type.kind == .image { Button("Enlarge") { Task { await model.enlargeImage(of: item.id) } } }
            if item.isEditable { Button("Edit") { Task { await model.startEditing(item.id) } } }
            if model.offersWholePanel(item) { Button("Edit on the Whole Panel") { Task { await model.openWholePanel(item.id) } } }
            if item.type.isChangeable { Button("Change Type or Language…") { Task { await model.openPicker(item.id) } } }
            Button("Tags") {
                model.select(item.id)
                Task { await model.perform(.openTags) }
            }
            Button(item.isPinned ? "Unpin" : "Pin") { Task { await model.togglePin(item.id) } }
            Button("Delete") { Task { await model.delete(item.id) } }
        }
    }

    /// They belong to the click and not to the moment when it is handled.
    private var heldKeys: NSEvent.ModifierFlags { NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags }

    /// When space runs out the tag goes first, then the name of the type. The time stays complete.
    private var details: some View {
        HStack(spacing: 0) {
            if isEdited {
                Image(systemName: "pencil").font(.system(size: 10, weight: .semibold)).padding(.trailing, 4)
                Text("Edited").fontWeight(.semibold).foregroundStyle(Theme.text).fixedSize()
                Text(verbatim: " · ").fixedSize()
            }
            if model.settings.hidesSecrets, item.hasSecrets { Image(systemName: "lock.fill").font(.system(size: 9)).padding(.trailing, 5) }
            Text(verbatim: typeName).lineLimit(1).layoutPriority(1)
            Text(verbatim: " · \(model.l10n.shortTime(time))").fixedSize()
            if !item.tags.isEmpty { Text(item.tags.short).lineLimit(1).padding(.leading, 8) }
        }
        .font(Theme.meta)
        .foregroundStyle(Theme.textSecondary)
    }

    /// The shortcut, or what Enter takes. It never moves the title.
    private var sign: some View {
        ZStack(alignment: .trailing) {
            if let chosenNumber {
                Text(verbatim: "\(chosenNumber)").font(.system(size: 11.5, weight: .bold).monospacedDigit()).foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 4).frame(minWidth: 22, minHeight: 19).background(Theme.accent, in: .rect(cornerRadius: 6))
                    .fixedSize()
            } else if isTaken {
                Image(systemName: "return").font(.system(size: 10.5, weight: .bold)).foregroundStyle(Theme.onAccent)
                    .frame(width: 22, height: 19).background(Theme.accent, in: .rect(cornerRadius: 6))
            } else if let number {
                Text(verbatim: "⌘\(number)").font(Theme.meta).foregroundStyle(Theme.textSecondary).fixedSize()
            }
        }
        .frame(width: 24, alignment: .trailing)
    }

    private var spoken: String {
        let title = item.spokenTitle(model.l10n, hidesSecrets: model.settings.hidesSecrets)
        let parts: [String?] = [
            chosenNumber.map { model.l10n("Chosen, number \($0)") }, isEdited ? model.l10n("Edited") : nil,
            item.isPinned ? model.l10n("Pinned item") : nil, typeName, title, item.sourceName, model.l10n.time(time)
        ]
        return (parts.compactMap(\.self) + item.tags.map(\.name)).joined(separator: ", ")
    }

    private var offersPlain: Bool { item.hasFormats && !isPlain }
    /// A draft tells whether there are styles, for other rows it is known only that their copy had them.
    private var offersMarkdown: Bool {
        if let draft = model.styledDrafts[item.id] { return draft.hasStyles }
        return item.type.kind == .text && item.hasFormats && model.drafts[item.id] == nil
    }
    private var plainTitle: LocalizedStringResource { model.primaryAction == .paste ? "Paste Without Styles" : "Copy Without Styles" }

    private func groupMenu(_ group: ShownGroup) -> ActionMenu {
        let menu = ActionMenu()
        if !group.isMixed {
            if model.primaryAction == .paste {
                menu.add(model.l10n("Paste \(group.items.count)"), key: "\r") { Task { await model.perform(.primary) } }
            }
            menu.add(model.l10n("Copy \(group.items.count)"), key: "\r", modifiers: .command) { Task { await model.perform(.copy) } }
            if group.hasFormats {
                menu.add(model.l10n(plainTitle), key: "\r", modifiers: .shift) { Task { await model.perform(.primaryPlain) } }
            }
            if model.isStyled {
                menu.add(model.l10n("Copy as Markdown"), key: "c", modifiers: [.shift, .command]) {
                    Task { await model.perform(.copyOtherForm) }
                }
            }
        }
        return
            menu
            .add(model.l10n("Tags"), submenu: model.tagMenu(for: group.ids, current: group.items.map(\.tags)))
            .add(group.isAllPinned ? model.l10n("Unpin") : model.l10n("Pin"), key: "p", modifiers: .command) {
                Task { await model.togglePin(group.ids) }
            }
            .add(model.l10n("Clear Choice"), key: "\u{1B}") { model.clearChoice() }
            .add(model.l10n("Delete \(group.items.count)"), key: "\u{8}", modifiers: .command, isDestructive: true) {
                Task { await model.delete(group.ids) }
            }
    }

    private func menu() -> ActionMenu {
        let id = item.id
        let menu = ActionMenu()
        if model.canInsert(item) {
            menu.add(model.l10n("Insert into the Text")) { Task { await model.insertIntoText(id) } }
            menu.addItem(.separator())
        }
        if model.primaryAction == .paste { menu.add(model.l10n("Paste"), key: "\r") { Task { await model.choose(id, .paste) } } }
        menu.add(model.l10n("Copy"), key: "\r", modifiers: .command) { Task { await model.choose(id, .copy) } }
        if offersPlain {
            menu.add(model.l10n(plainTitle), key: "\r", modifiers: .shift) {
                Task { await model.choose(id, model.primaryAction, isPlain: true) }
            }
        }
        if offersMarkdown {
            menu.add(model.l10n("Copy as Markdown"), key: "c", modifiers: [.shift, .command]) { Task { await model.copyMarkdown(of: id) } }
        }
        if item.type.kind == .image { menu.add(model.l10n("Enlarge")) { Task { await model.enlargeImage(of: id) } } }
        if item.isEditable { menu.add(model.l10n("Edit"), key: "e", modifiers: .command) { Task { await model.startEditing(id) } } }
        if model.offersWholePanel(item) {
            menu.add(model.l10n("Edit on the Whole Panel"), key: "f", modifiers: [.control, .command]) {
                Task { await model.openWholePanel(id) }
            }
        }
        if item.type.isChangeable {
            menu.add(model.l10n("Change Type or Language…")) { Task { await model.openPicker(id) } }
        }
        menu
            .add(model.l10n("Tags"), submenu: model.tagMenu(for: [id], current: [item.tags]))
            .add(item.isPinned ? model.l10n("Unpin") : model.l10n("Pin"), key: "p", modifiers: .command) {
                Task { await model.togglePin(id) }
            }
            .addItem(.separator())
        return menu.add(model.l10n("Delete"), key: "\u{8}", modifiers: .command, isDestructive: true) {
            Task { await model.delete(id) }
        }
    }
}

extension ClipSummary {
    /// Images and files have no text of their own.
    fileprivate var isEditable: Bool { type.kind != .image && type.kind != .file }
}
