import Foundation

/// Which item is selected when the list opens, changes or loses an item. The rules work on the list in display order.
public enum SelectionRules {
    /// Without a query: the newest regular item or the first pinned one. With a query: the first match.
    public static func initial(in items: [ClipSummary], isSearching: Bool) -> UUID? {
        if isSearching { return items.first?.id }
        return (items.first { !$0.isPinned } ?? items.first)?.id
    }

    /// The selection does not wrap around at the ends of the list.
    public static func moved(from id: UUID?, by offset: Int, in items: [ClipSummary]) -> UUID? {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return items.first?.id }
        return items[min(max(index + offset, 0), items.count - 1)].id
    }

    /// The item after the removed one, or the previous one if there is none.
    public static func afterRemoving(_ id: UUID, from items: [ClipSummary]) -> UUID? {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return nil }
        if index + 1 < items.count { return items[index + 1].id }
        return index > 0 ? items[index - 1].id : nil
    }

    /// The first item after all the removed ones, or the last one before them.
    public static func afterRemoving(_ ids: Set<UUID>, from items: [ClipSummary]) -> UUID? {
        guard let last = items.lastIndex(where: { ids.contains($0.id) }) else { return nil }
        return (items[(last + 1)...].first ?? items[..<last].last { !ids.contains($0.id) })?.id
    }

    /// The items from one to another, in this direction. `nil` if one of them is not in the list.
    public static func range(from start: UUID?, to end: UUID, in items: [ClipSummary]) -> [UUID]? {
        guard let first = items.firstIndex(where: { $0.id == start }), let last = items.firstIndex(where: { $0.id == end }) else { return nil }
        let range = items[min(first, last)...max(first, last)].map(\.id)
        return first <= last ? range : range.reversed()
    }

    /// The item for ⌘1–⌘9.
    public static func item(forShortcut number: Int, in items: [ClipSummary]) -> UUID? {
        guard (1...9).contains(number), number <= items.count else { return nil }
        return items[number - 1].id
    }
}
