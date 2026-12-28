import Foundation
import TorbynaCore

/// A row of the sidebar. Exactly one is always chosen.
enum PanelSection: Hashable {
    case all, pinned
    case kind(ClipKind)
    /// Emails, UUID and colors. The menu chooses one of them.
    case other
    case tag(UUID)
    case collection(UUID)

    static let kinds: [ClipKind] = [.text, .code, .image, .url, .command, .json, .file]
    static let otherKinds: [ClipKind] = [.email, .uuid, .color]

    /// The section that shows this filter.
    init(_ filter: ClipFilter) {
        self =
            switch filter {
            case .all: .all
            case .pinned: .pinned
            case .kind(let kind): Self.kinds.contains(kind) ? .kind(kind) : .other
            case .language: .kind(.code)
            case .tag(let id): .tag(id)
            case .collection(let collection): .collection(collection.id)
            }
    }
}

/// A menu that belongs to a section.
enum SectionMenu { case languages, other }

extension PanelModel {
    var section: PanelSection { PanelSection(query.filter) }

    /// The section with the keyboard focus. "Other…" can have it without being chosen: it only opens a menu.
    var focusedSection: PanelSection { sectionCursor ?? section }

    /// While the history is empty, the types have nothing to show.
    func isEnabled(_ section: PanelSection) -> Bool {
        guard list.historyIsEmpty else { return true }
        return switch section {
        case .all, .tag, .collection: true
        case .pinned, .kind, .other: false
        }
    }

    var sectionStops: [PanelSection] {
        let all: [PanelSection] =
            [.all, .pinned] + PanelSection.kinds.map { .kind($0) } + [.other]
            + tags.map { .tag($0.id) } + collections.map { .collection($0.id) }
        return all.filter(isEnabled)
    }

    /// `nil` for "Other…" and for what no longer exists.
    func filter(of section: PanelSection) -> ClipFilter? {
        switch section {
        case .all: .all
        case .pinned: .pinned
        case .kind(let kind): .kind(kind)
        case .other: nil
        case .tag(let id): .tag(id)
        case .collection(let id): collections.first { $0.id == id }.map { .collection($0) }
        }
    }

    /// The number of items for the current query and dates.
    func count(of section: PanelSection) -> Int {
        switch section {
        case .all: counts.all
        case .pinned: counts.pinned
        case .kind(let kind): counts.kinds[kind] ?? 0
        case .other:
            if case .kind(let kind) = query.filter, self.section == .other {
                counts.kinds[kind] ?? 0
            } else {
                PanelSection.otherKinds.reduce(0) { $0 + (counts.kinds[$1] ?? 0) }
            }
        case .tag(let id): counts.tags[id] ?? 0
        case .collection(let id): counts.collections[id] ?? 0
        }
    }

    /// The number of items for the current query and dates in the menu of languages.
    func count(of language: ClipLanguage?) -> Int { counts.languages[language] ?? 0 }

    func choose(_ section: PanelSection) async {
        guard let filter = filter(of: section) else { return onOpenSectionMenu(.other) }
        await apply(filter)
    }
}
