import TorbynaCore
import SwiftUI

/// All tags and collections. A row opens its editor.
struct OrganizerScreen: View {
    let model: PanelModel

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader(title: "Tags and Collections") { model.back() }
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    group("Collections", "A saved filter by type, app and tag. Matching items get into it by themselves.") {
                        ForEach(model.collections) { collection in
                            row(collection.name, details: collection.details(model.tags, model.l10n), isLast: collection == model.collections.last) {
                                Image(systemName: "folder").font(.system(size: 13)).foregroundStyle(Theme.accent)
                            } action: { .collectionEditor(collection) }
                        }
                    } button: {
                        Button("New Collection…") { open(.collectionEditor(ClipCollection(name: ""))) }
                    }
                    group("Tags", "You put tags on items yourself. Tagged items have no limit, like pinned ones.") {
                        ForEach(model.tags) { tag in
                            row(tag.name, details: nil, isLast: tag == model.tags.last) {
                                Circle().fill(tag.color.color).frame(width: 11, height: 11)
                            } action: { .tagEditor(tag, item: nil) }
                        }
                    } button: {
                        Button("New Tag…") { open(.tagEditor(model.newTag(), item: nil)) }
                    }
                }
                .padding(.horizontal, 21)
                .padding(.vertical, 16)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func open(_ screen: PanelScreen) { Task { await model.open(screen) } }

    private func group(
        _ title: LocalizedStringKey, _ details: LocalizedStringKey,
        @ViewBuilder rows: () -> some View, @ViewBuilder button: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
                    Text(details).font(Theme.meta).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                button().buttonStyle(PanelButtonStyle(kind: .secondary, height: 28)).fixedSize()
            }
            VStack(spacing: 0) { rows() }.fieldBox(radius: 8)
        }
    }

    private func row(
        _ name: String, details: String?, isLast: Bool,
        @ViewBuilder icon: () -> some View, action: @escaping () -> PanelScreen
    ) -> some View {
        Button { open(action()) } label: {
            HStack(spacing: 10) {
                icon().frame(width: 18).accessibilityHidden(true)
                Text(verbatim: name).lineLimit(1)
                Spacer(minLength: 12)
                if let details { Text(verbatim: details).font(Theme.meta).foregroundStyle(Theme.textSecondary).lineLimit(1) }
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.textSecondary).accessibilityHidden(true)
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) { if !isLast { Theme.line.frame(height: 1) } }
    }
}

extension ClipCollection {
    /// The conditions in one line.
    func details(_ tags: [ClipTag], _ l10n: L10n) -> String {
        [type?.label(l10n), source?.name, tags.first { $0.id == tagID }?.name].compactMap(\.self).joined(separator: " · ")
    }
}

struct TagEditor: View {
    let model: PanelModel
    let itemID: UUID?
    private let isNew: Bool
    @State private var draft: ClipTag

    init(model: PanelModel, tag: ClipTag, itemID: UUID?) {
        self.model = model
        self.itemID = itemID
        isNew = !model.tags.contains { $0.id == tag.id }
        _draft = State(initialValue: tag)
    }

    var body: some View {
        EditorScreen(
            model: model, title: isNew ? "New Tag" : "Tag", name: $draft.name,
            otherNames: model.tags.filter { $0.id != draft.id }.map(\.name), isNew: isNew,
            removal: ("Delete the tag?", "Its items stay in the history, but the history limits apply to them again. Collections with this tag are deleted."),
            onSave: { await model.save(draft, for: itemID) },
            onDelete: { await model.deleteTag(draft.id) }
        ) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Color").font(Theme.meta).foregroundStyle(Theme.textSecondary)
                HStack(spacing: 10) { ForEach(TagColor.allCases, id: \.self, content: swatch) }
            }
        }
    }

    private func swatch(_ color: TagColor) -> some View {
        let isCurrent = draft.color == color
        return Button { draft.color = color } label: {
            Circle().fill(color.color).frame(width: 26, height: 26)
                .overlay { if isCurrent { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.background) } }
                .padding(3)
                .overlay { if isCurrent { Circle().strokeBorder(Theme.text, lineWidth: 1.5) } }
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: color.label(model.l10n)))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

struct CollectionEditor: View {
    let model: PanelModel
    private let isNew: Bool
    @State private var draft: ClipCollection

    init(model: PanelModel, collection: ClipCollection) {
        self.model = model
        isNew = !model.collections.contains { $0.id == collection.id }
        _draft = State(initialValue: collection)
    }

    var body: some View {
        EditorScreen(
            model: model, title: isNew ? "New Collection" : "Collection", name: $draft.name,
            otherNames: model.collections.filter { $0.id != draft.id }.map(\.name), isNew: isNew, canSave: draft.hasConditions,
            removal: ("Delete the collection?", "Its items stay in the history."),
            onSave: { await model.save(draft) },
            onDelete: { await model.deleteCollection(draft.id) }
        ) {
            VStack(spacing: 0) {
                condition("Type") {
                    ChoiceButton(label: "Type", options: [nil] + ClipCollection.TypeRule.allOptions, title: { $0?.label(model.l10n) ?? model.l10n("Any type") }, selection: $draft.type)
                }
                condition("App") {
                    ChoiceButton(label: "App", options: [nil] + sources, title: { $0?.name ?? model.l10n("Any app") }, image: { AppIcons.icon(of: $0?.bundleID) }, selection: $draft.source)
                }
                condition("Tag") {
                    ChoiceButton(label: "Tag", options: [nil] + model.tags.map(\.id), title: tagName, selection: $draft.tagID)
                }
                Text("An item must meet all the chosen conditions.")
                    .font(Theme.meta).foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 10)
            }
        }
    }

    /// The saved app stays available even if the history no longer has its items.
    private var sources: [ClipSource] {
        guard let saved = draft.source, !model.sources.contains(saved) else { return model.sources }
        return [saved] + model.sources.filter { $0.bundleID != saved.bundleID }
    }

    private func tagName(_ id: UUID?) -> String { model.tags.first { $0.id == id }?.name ?? model.l10n("Any tag") }

    private func condition(_ title: LocalizedStringKey, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: 12) {
            Text(title)
            Spacer()
            control()
        }
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { Theme.line.frame(height: 1) }
    }
}

/// The name, the rest of the form and the buttons. Return saves.
private struct EditorScreen<Form: View>: View {
    let model: PanelModel
    let title: LocalizedStringKey
    @Binding var name: String
    let otherNames: [String]
    let isNew: Bool
    var canSave = true
    let removal: (title: LocalizedStringKey, details: LocalizedStringKey)
    let onSave: () async -> Void
    let onDelete: () async -> Void
    @ViewBuilder let form: Form

    private var isTaken: Bool { OrganizerName.isTaken(name, among: otherNames) }
    private var isReady: Bool { canSave && !isTaken && !OrganizerName.clean(name).isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader(title: title) { model.back() }
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    SearchField(
                        placeholder: model.l10n("Name"), text: name, isFocused: !model.isConfirmingRemoval,
                        onChange: { name = $0 }, onFocus: {}, onSubmit: save
                    )
                    .padding(.horizontal, 12)
                    .frame(height: 36)
                    .fieldBox(radius: 9)
                    if isTaken { Text("This name is already used.").font(Theme.meta).foregroundStyle(Theme.danger) }
                }
                form
                HStack(spacing: 8) {
                    Button("Save", action: save).buttonStyle(PanelButtonStyle(kind: .primary)).disabled(!isReady).opacity(isReady ? 1 : 0.45)
                    Spacer()
                    if !isNew { Button("Delete…") { model.isConfirmingRemoval = true }.buttonStyle(PanelButtonStyle(kind: .destructive)) }
                }
            }
            .padding(.horizontal, 21)
            .padding(.vertical, 18)
            Spacer(minLength: 0)
        }
        .disabled(model.isConfirmingRemoval)
        .accessibilityHidden(model.isConfirmingRemoval)
        .overlay {
            if model.isConfirmingRemoval {
                ConfirmationBox(title: removal.title, details: removal.details) {} onCancel: {
                    model.isConfirmingRemoval = false
                } onDelete: {
                    Task { await onDelete() }
                }
            }
        }
    }

    private func save() {
        guard isReady else { return }
        Task { await onSave() }
    }
}
