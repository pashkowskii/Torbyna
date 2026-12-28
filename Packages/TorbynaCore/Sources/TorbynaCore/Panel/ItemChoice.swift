import Foundation

/// Several items chosen in the list, in the order they were chosen. It outlives a search, so the items can come from several lists.
public struct ItemChoice: Equatable, Sendable {
    public private(set) var ids: [UUID] = [] {
        didSet { numbers = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, $0 + 1) }) }
    }
    /// The place of every chosen item, from 1
    public private(set) var numbers: [UUID: Int] = [:]
    /// The range being chosen now begins here. What was chosen before it stays.
    private var anchor: UUID?
    private var before: [UUID] = []

    public init() {}

    public var isEmpty: Bool { ids.isEmpty }
    public func contains(_ id: UUID) -> Bool { numbers[id] != nil }

    /// - Parameter current: a selected item that becomes the first chosen one.
    public mutating func toggle(_ id: UUID, with current: UUID? = nil) {
        if isEmpty, let current, current != id { ids = [current] }
        if contains(id) { ids.removeAll { $0 == id } } else { ids.append(id) }
        endRange()
        if contains(id) { anchor = id }
    }

    /// Chooses everything from the beginning of the range to `end`. Going back takes the last ones off.
    public mutating func extend(from current: UUID?, to end: UUID, in items: [ClipSummary]) {
        if anchor == nil || !items.contains(where: { $0.id == anchor }) {
            endRange()
            anchor = current
        }
        let range = SelectionRules.range(from: anchor, to: end, in: items) ?? [end]
        let old = Set(before)
        ids = before + range.filter { !old.contains($0) }
    }

    /// The next range begins anew, for example in another list.
    public mutating func endRange() { (anchor, before) = (nil, ids) }

    public mutating func reverse() {
        ids.reverse()
        endRange()
    }

    /// Takes off the items that are gone.
    public mutating func keep(_ existing: Set<UUID>) {
        guard ids.contains(where: { !existing.contains($0) }) else { return }
        ids.removeAll { !existing.contains($0) }
        endRange()
    }

    public mutating func clear() { self = ItemChoice() }
}
