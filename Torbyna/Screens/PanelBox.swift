import SwiftUI
import TorbynaCore

/// The editor or the question on top of the panel. What is under it stays visible and does nothing.
struct PanelBox: View {
    let model: PanelModel

    var body: some View {
        ZStack {
            if model.isCovered {
                Color.black.opacity(0.25).ignoresSafeArea().allowsHitTesting(false).transition(.opacity)
                // A click outside cancels a question. An editor stays, because it may have something typed.
                ClickShield(isActive: { model.isCovered }, onClick: { if model.question != nil { model.cancelQuestion() } })
                    .transition(.identity)
                    .accessibilityHidden(true)
            }
            if let editor = model.editor {
                Group {
                    switch editor {
                    case .tag(let tag, let items): TagEditor(model: model, tag: tag, items: items)
                    case .collection(let collection): CollectionEditor(model: model, collection: collection)
                    }
                }
                .id(editor)
                // It waits under its question with everything that was typed.
                .opacity(model.question == nil ? 1 : 0)
                .disabled(model.question != nil)
                .accessibilityHidden(model.question != nil)
                .transition(.opacity)
            }
            if let question = model.question { QuestionBox(model: model, question: question).id(question).transition(.opacity) }
        }
        .animation(.easeOut(duration: 0.15), value: model.editor)
        .animation(.easeOut(duration: 0.15), value: model.question)
        // While it fades out the next click belongs to the panel.
        .allowsHitTesting(model.isCovered)
    }
}

/// The look that the editors and the questions share.
private struct BoxFrame<Content: View>: View {
    let title: Text
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            title.font(.system(size: 16, weight: .semibold)).lineLimit(2).padding(.bottom, 12).accessibilityAddTraits(.isHeader)
            content
        }
        .padding(20)
        .frame(width: 380)
        .popup(radius: 20)
        .contentShape(.rect(cornerRadius: 20))
        // A click between the buttons is not a click outside.
        .onTapGesture {}
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }
}

// MARK: Questions

private struct QuestionBox: View {
    let model: PanelModel
    let question: PanelQuestion
    @State private var includesKept = false

    var body: some View {
        BoxFrame(title: title) {
            details.foregroundStyle(Theme.textSecondary).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            if question == .clearHistory {
                Toggle("Also delete pinned and tagged items", isOn: $includesKept).toggleStyle(.checkbox).padding(.top, 14)
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") { model.cancelQuestion() }.buttonStyle(PanelButtonStyle(kind: .secondary))
                Button("Delete") { Task { await model.confirm(question, includingKept: includesKept) } }.buttonStyle(
                    PanelButtonStyle(kind: .deletion)
                )
            }
            .padding(.top, 16)
        }
    }

    private var title: Text {
        switch question {
        case .clearHistory: Text(includesKept ? "Delete all items?" : "Delete regular items?")
        case .deleteTag(let tag): Text("Delete the tag “\(tag.name)”?")
        case .deleteCollection(let collection): Text("Delete the collection “\(collection.name)”?")
        case .lowerLimits(_, let count): Text("Delete \(count) older items?")
        }
    }

    private var details: Text {
        switch question {
        case .clearHistory: Text("The system clipboard won’t change.") + Text(verbatim: " ") + Text("This can’t be undone.")
        case .deleteTag:
            Text("Its items stay in the history, but the history limits apply to them again. Collections with this tag are deleted.")
        case .deleteCollection: Text("Its items stay in the history.")
        case .lowerLimits:
            Text("They are over the new limit. Pinned and tagged items stay.") + Text(verbatim: " ") + Text("This can’t be undone.")
        }
    }
}

// MARK: Editors

struct TagEditor: View {
    let model: PanelModel
    let items: [UUID]
    private let saved: ClipTag
    @State private var isNew: Bool
    @State private var draft: ClipTag

    init(model: PanelModel, tag: ClipTag, items: [UUID]) {
        self.model = model
        self.items = items
        saved = tag
        _isNew = State(initialValue: !model.tags.contains { $0.id == tag.id })
        _draft = State(initialValue: tag)
    }

    var body: some View {
        EditorBox(
            model: model,
            title: isNew ? "New Tag" : "Tag",
            name: $draft.name,
            otherNames: model.tags.filter { $0.id != draft.id }.map(\.name),
            deletion: isNew ? nil : .deleteTag(saved),
            onSave: { await model.save(draft, for: items) }
        ) {
            HStack(spacing: 12) { ForEach(TagColor.allCases, id: \.self, content: swatch) }
                .padding(.top, 14)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(Text("Color"))
        }
    }

    private func swatch(_ color: TagColor) -> some View {
        let isCurrent = draft.color == color
        return Button {
            draft.color = color
        } label: {
            Circle().fill(color.color).frame(width: 24, height: 24)
                .overlay {
                    if isCurrent { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.onAccent) }
                }
                .padding(4)
                .overlay { if isCurrent { Circle().strokeBorder(Theme.text, lineWidth: 1.5).padding(1) } }
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .help(Text(verbatim: color.label(model.l10n)))
        .accessibilityLabel(Text(verbatim: color.label(model.l10n)))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

struct CollectionEditor: View {
    let model: PanelModel
    private let saved: ClipCollection
    @State private var isNew: Bool
    @State private var draft: ClipCollection

    init(model: PanelModel, collection: ClipCollection) {
        self.model = model
        saved = collection
        _isNew = State(initialValue: !model.collections.contains { $0.id == collection.id })
        _draft = State(initialValue: collection)
    }

    var body: some View {
        EditorBox(
            model: model,
            title: isNew ? "New Collection" : "Collection",
            name: $draft.name,
            otherNames: model.collections.filter { $0.id != draft.id }.map(\.name),
            canSave: draft.hasConditions,
            deletion: isNew ? nil : .deleteCollection(saved),
            onSave: { await model.save(draft) }
        ) {
            VStack(spacing: 0) {
                condition("Type") {
                    ChoiceButton(
                        label: "Type",
                        options: [nil] + ClipCollection.TypeRule.allOptions,
                        title: { $0?.label(model.l10n) ?? model.l10n("Any type") },
                        selection: $draft.type
                    )
                }
                Theme.line.frame(height: 1)
                condition("App") {
                    ChoiceButton(
                        label: "App",
                        options: [nil] + sources,
                        title: { $0?.name ?? model.l10n("Any app") },
                        image: { AppIcons.icon(of: $0?.bundleID) },
                        selection: $draft.source
                    )
                }
                Theme.line.frame(height: 1)
                condition("Tag") {
                    ChoiceButton(label: "Tag", options: [nil] + model.tags.map(\.id), title: tagName, selection: $draft.tagID)
                }
                Text("An item must meet all the chosen conditions.")
                    .font(Theme.meta).foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 12)
            }
            .padding(.top, 10)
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
            Text(title).fixedSize()
            Spacer(minLength: 0)
            control()
        }
        .frame(height: 39)
    }
}

/// The name, the rest of the form and the buttons. Return saves.
private struct EditorBox<Form: View>: View {
    let model: PanelModel
    let title: LocalizedStringKey
    @Binding var name: String
    let otherNames: [String]
    var canSave = true
    /// `nil` for a new one.
    let deletion: PanelQuestion?
    let onSave: () async -> Void
    @ViewBuilder let form: Form

    private var isTaken: Bool { OrganizerName.isTaken(name, among: otherNames) }
    private var isReady: Bool { canSave && !isTaken && !OrganizerName.clean(name).isEmpty }
    private var isActive: Bool { model.question == nil && model.editor != nil }

    var body: some View {
        BoxFrame(title: Text(title)) {
            SearchField(
                placeholder: model.l10n("Name"),
                text: name,
                isFocused: isActive,
                onChange: { name = $0 },
                onFocus: {},
                onSubmit: save
            )
            .padding(.horizontal, 12)
            .frame(height: 36)
            .fieldBox(radius: .capsule(height: 36, solid: 9))
            .focusRing(isActive, radius: .capsule(height: 36, solid: 9), opacity: 0.55)
            if isTaken { Text("This name is already used.").font(Theme.meta).foregroundStyle(Theme.danger).padding(.top, 7) }
            form
            FailedChangeNote(model: model).padding(.top, 14)
            HStack(spacing: 8) {
                if let deletion { Button("Delete…") { model.ask(deletion) }.buttonStyle(PanelButtonStyle(kind: .destructive)) }
                Spacer()
                Button("Cancel") { model.closeEditor() }.buttonStyle(PanelButtonStyle(kind: .secondary))
                Button("Save", action: save).buttonStyle(PanelButtonStyle(kind: .primary)).disabled(!isReady)
            }
            .padding(.top, 18)
        }
    }

    private func save() {
        guard isReady, isActive else { return }
        Task { await onSave() }
    }
}
