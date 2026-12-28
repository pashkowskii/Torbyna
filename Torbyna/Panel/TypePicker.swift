import Foundation
import TorbynaCore

/// What the type picker shows: the found types and the row that Enter takes.
struct TypePicker: Equatable {
    enum Choice: Hashable {
        case type(ClipType)
        case automatic
    }

    let itemID: UUID
    /// The type of the item before choosing.
    let current: ClipType
    private(set) var text = ""
    private(set) var options: [ClipType]
    private(set) var highlighted: Choice?
    private let l10n: L10n

    @MainActor
    init(itemID: UUID, current: ClipType, l10n: L10n) {
        (self.itemID, self.current, self.l10n) = (itemID, current, l10n)
        options = ClipType.options(matching: "", l10n)
        highlighted = .type(current)
    }

    /// The best match is highlighted, without a query the current type.
    @MainActor
    mutating func search(_ text: String) {
        guard text != self.text else { return }
        self.text = text
        options = ClipType.options(matching: text, l10n)
        highlighted = text.allSatisfy(\.isWhitespace) ? .type(current) : options.first.map { .type($0) }
    }

    /// "Detect Automatically" is under the list, so the arrow down reaches it after the last type.
    mutating func move(_ offset: Int) {
        let choices = options.map(Choice.type) + [.automatic]
        guard let index = choices.firstIndex(where: { $0 == highlighted }) else {
            highlighted = offset > 0 ? choices.first : choices.last
            return
        }
        highlighted = choices[min(max(index + offset, 0), choices.count - 1)]
    }

    /// Tab goes between the list and "Detect Automatically".
    mutating func switchPart() {
        highlighted = highlighted != .automatic ? .automatic : (options.contains(current) ? current : options.first).map { .type($0) }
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
