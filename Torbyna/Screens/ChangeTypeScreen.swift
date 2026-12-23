import TorbynaCore
import SwiftUI

struct ChangeTypeScreen: View {
    let model: PanelModel
    let item: ClipItem
    @State private var search = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScreenHeader(title: "Type or Language") { model.back() }
            SearchField(
                placeholder: model.l10n("Find a type"), text: search, isFocused: true,
                onChange: { search = $0 }, onFocus: {}, onSubmit: chooseFirst
            )
            .padding(.horizontal, 12)
            .frame(height: 36)
            .fieldBox(radius: 9)
            .padding(.horizontal, 17)
            .padding(.top, 12)
            // The list already knows the title. Making it again checks the whole text for passwords.
            ItemTitle(model: model, item: model.list.items.first { $0.id == item.id && $0.match == nil } ?? ClipSummary(item))
                .padding(.horizontal, 13)
                .frame(maxWidth: .infinity, minHeight: 35, alignment: .leading)
                .fieldBox(radius: 8)
                .padding(.horizontal, 17)
                .padding(.top, 10)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 2) {
                        ForEach(options, id: \.self, content: option)
                    }
                    if options.isEmpty { Text("Nothing Found").font(Theme.body).foregroundStyle(Theme.textSecondary) }
                    Button("Detect Automatically") { Task { await model.setType(nil, for: item.id) } }
                        .buttonStyle(PanelButtonStyle(kind: .secondary, height: 30))
                }
                .padding(.horizontal, 17)
                .padding(.vertical, 12)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var options: [ClipType] { ClipType.options(matching: search, model.l10n) }

    /// Return chooses only after a search, so an accidental press changes nothing.
    private func chooseFirst() {
        guard !search.trimmingCharacters(in: .whitespaces).isEmpty, let type = options.first else { return }
        Task { await model.setType(type, for: item.id) }
    }

    private func option(_ type: ClipType) -> some View {
        let isCurrent = item.type == type
        let label = type.optionLabel(model.l10n)
        return Button { Task { await model.setType(type, for: item.id) } } label: {
            HStack(spacing: 10) {
                ClipIcon(type: type, content: item.text ?? "", size: 28)
                Text(verbatim: label).font(.system(size: 13))
                Spacer(minLength: 0)
                if isCurrent {
                    Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.accent)
                }
            }
            .padding(.leading, 6)
            .padding(.trailing, 12)
            .frame(height: 38)
            .background(isCurrent ? Theme.selection : .clear, in: .rect(cornerRadius: 8))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

extension ClipType {
    /// Finds types by name and by the usual extension: "yml" finds YAML. The exact extension goes first.
    @MainActor static func options(matching search: String, _ l10n: L10n) -> [ClipType] {
        let all = allOptions.filter { $0.language == nil } + ClipPresentation.languages.map { .code($0) }
        let word = search.trimmingCharacters(in: .whitespaces)
        guard !word.isEmpty else { return all }
        let exact = ClipSourceHint(editorLanguage: word)?.type ?? FileTypes.ofFile("file." + word)
        return all.filter { $0 == exact } + all.filter { $0 != exact && $0.optionLabel(l10n).localizedStandardContains(word) }
    }

    @MainActor func optionLabel(_ l10n: L10n) -> String {
        self == .code(nil) ? l10n("Code, no language") : ClipPresentation(self).label(l10n)
    }
}
