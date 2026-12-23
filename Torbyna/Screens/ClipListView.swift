import TorbynaCore
import SwiftUI

struct ClipListView: View {
    let model: PanelModel

    var body: some View {
        let numbers = Dictionary(uniqueKeysWithValues: model.list.items.prefix(9).enumerated().map { ($1.id, $0 + 1) })
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(model.sections) { section in
                        Text(verbatim: model.l10n.sectionTitle(section.title, now: model.now, calendar: model.calendar))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.textSecondary)
                            .padding(.leading, 8)
                            .frame(height: 30, alignment: .center)
                            .accessibilityAddTraits(.isHeader)
                            .id(section.title)
                        ForEach(section.items) { item in
                            ClipRow(model: model, item: item, number: numbers[item.id])
                                .id(item.id)
                                .onAppear { model.rowAppeared(item.id) }
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
            }
            .onChange(of: model.selection) { _, id in
                scroll(to: id, proxy)
            }
            .onAppear { scroll(to: model.selection, proxy) }
        }
    }

    /// Scrolls just enough to make the row visible. For the first row it also shows the group title.
    private func scroll(to id: UUID?, _ proxy: ScrollViewProxy) {
        guard let id else { return }
        if id == model.list.items.first?.id, let title = model.sections.first?.title {
            proxy.scrollTo(title, anchor: .top)
        } else {
            proxy.scrollTo(id)
        }
    }
}

private struct ClipRow: View {
    let model: PanelModel
    let item: ClipSummary
    let number: Int?
    @State private var anchor = MenuAnchor()

    private var isSelected: Bool { model.selection == item.id }

    var body: some View {
        HStack(spacing: 12) {
            texts
            if isSelected {
                Button { model.select(item.id); anchor.open(menu()) } label: {
                    Image(systemName: "ellipsis").frame(width: 28, height: 28).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .background(MenuAnchorView(anchor: anchor))
                .accessibilityLabel(Text("Item actions"))
            }
            if let number {
                Text(verbatim: "⌘\(number)").font(Theme.meta).foregroundStyle(Theme.textSecondary).accessibilityHidden(true)
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .frame(height: item.fileMatch == nil ? 52 : 70)
        .background(isSelected ? Theme.selection : .clear, in: .rect(cornerRadius: 8))
        .overlay(alignment: .leading) {
            if isSelected { RoundedRectangle(cornerRadius: 1.5).fill(Theme.accent).frame(width: 3, height: 28) }
        }
        .contentShape(.rect)
        .onTapGesture { model.select(item.id) }
        .simultaneousGesture(TapGesture(count: 2).onEnded { Task { await model.choose(item.id, model.primaryAction) } })
        .overlay { RightClickCatcher { model.select(item.id); return menu() } }
    }

    private var texts: some View {
        let presentation = ClipPresentation(item.type, fileNames: item.fileNames)
        let time = model.l10n.time(.make(for: item, now: model.now, calendar: model.calendar))
        return HStack(spacing: 12) {
            ItemIcon(model: model, id: item.id, type: item.type, content: item.snippet, fileNames: item.fileNames, hiddenAreas: model.settings.hidesSecrets ? item.hiddenAreas : [])
            VStack(alignment: .leading, spacing: 3) {
                ItemTitle(model: model, item: item)
                if item.fileMatch != nil { FileMatch(model: model, item: item) }
                // When space runs out the source is truncated, the type and the time stay complete.
                HStack(spacing: 0) {
                    if model.settings.hidesSecrets, item.hasSecrets {
                        Image(systemName: "lock.fill").font(.system(size: 9)).foregroundStyle(Theme.textSecondary).padding(.trailing, 5)
                    }
                    Text(verbatim: presentation.label(model.l10n)).fontWeight(.medium).fixedSize()
                    if let source = item.sourceName {
                        Text(verbatim: " · ").foregroundStyle(Theme.textSecondary).fixedSize()
                        AppIcon(bundleID: item.sourceBundleID)
                        Text(verbatim: source).foregroundStyle(Theme.textSecondary).lineLimit(1)
                    }
                    Text(verbatim: " · \(time)").foregroundStyle(Theme.textSecondary).fixedSize()
                    if !item.tags.isEmpty {
                        Text(item.tags.line).foregroundStyle(Theme.textSecondary).lineLimit(1).padding(.leading, 8).layoutPriority(-1)
                    }
                }
                .font(Theme.meta)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: ([presentation.label(model.l10n), item.spokenTitle(model.l10n, hidesSecrets: model.settings.hidesSecrets), item.sourceName, time].compactMap(\.self) + item.tags.map(\.name)).joined(separator: ", ")))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { Task { await model.choose(item.id, model.primaryAction) } }
    }

    private func menu() -> ActionMenu {
        let id = item.id
        let menu = ActionMenu()
            .add(model.l10n("Copy"), key: "\r", modifiers: .command) { Task { await model.choose(id, .copy) } }
            .add(model.l10n("Show Preview"), key: " ") { Task { await model.open(.preview(id)) } }
        if item.type.isChangeable {
            menu.add(model.l10n("Change Type or Language…")) { Task { await model.open(.changeType(id)) } }
        }
        return menu
            .add(model.l10n("Tags"), submenu: model.tagMenu(for: id, current: item.tags))
            .add(item.isPinned ? model.l10n("Unpin") : model.l10n("Pin"), key: "p", modifiers: .command) {
                Task { await model.togglePin(id) }
            }
            .add(model.l10n("Delete"), key: "\u{8}", modifiers: .command, isDestructive: true) {
                Task { await model.delete(id) }
            }
    }
}
