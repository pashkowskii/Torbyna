import AppKit
import Observation
import TorbynaCore

/// The field for the address of a link, under its words
@MainActor @Observable
final class LinkField {
    /// A link of the history that can be taken instead of typing
    struct Recent: Identifiable, Equatable {
        let id: UUID, address: String, copiedAt: Date
        /// The beginning is the same everywhere.
        var shown: String { address.hasPrefix("https://") ? String(address.dropFirst(8)) : address }
    }

    enum Answer: Equatable {
        case close, remove
        case link(String)
        case wrong
    }

    @ObservationIgnored let place: EditedText.LinkPlace
    /// The line above the field, in the visible part of the text
    let line: NSRect
    /// What the field shows: the address with dots in the place of its token
    private(set) var text: String
    /// Enter was pressed, but it is not an address.
    private(set) var isWrong = false
    private(set) var recent: [Recent] = []
    /// The offered links are known, so the field does not grow after it has appeared.
    private(set) var isReady: Bool
    /// The offered link that the arrows went to. `nil` while the keys belong to the field.
    private(set) var cursor: Int?

    @ObservationIgnored private var address: String
    @ObservationIgnored private var hidden: [NSRange]
    static let dot: Character = "•"

    var isNew: Bool { place.address == nil }

    init(_ place: EditedText.LinkPlace, line: NSRect, hidesSecrets: Bool, isConcealed: Bool = false) {
        (self.place, self.line) = (place, line)
        address = place.address ?? ""
        hidden = hidesSecrets ? SecretFinder.ranges(in: address, isConcealed: isConcealed) : []
        text = Self.dotted(address, hidden)
        isReady = place.address != nil
    }

    private static func dotted(_ address: String, _ hidden: [NSRange]) -> String {
        hidden.reduce(into: NSMutableString(string: address)) {
            $0.replaceCharacters(in: $1, with: String(repeating: dot, count: $1.length))
        } as String
    }

    /// Every dot stands for one letter, so a change of the shown text is the same change of the address.
    func type(_ new: String) {
        guard new != text else { return }
        let old = text as NSString
        let typed = new as NSString
        let most = min(old.length, typed.length)
        var start = 0
        var end = 0
        while start < most, old.character(at: start) == typed.character(at: start) { start += 1 }
        while end < most - start, old.character(at: old.length - 1 - end) == typed.character(at: typed.length - 1 - end) { end += 1 }
        let changed = NSRange(location: start, length: old.length - end - start)
        let letters = typed.substring(with: NSRange(location: start, length: typed.length - end - start))
        // Nobody can change what they do not see: the first key in a token only shows it.
        let touched = hidden.filter {
            NSMaxRange($0) > changed.location && $0.location < NSMaxRange(changed)
                || changed.length == 0 && $0.location < changed.location && NSMaxRange($0) > changed.location
        }
        if touched.contains(where: { NSIntersectionRange($0, changed) != $0 }) {
            hidden = []
            text = address
            return
        }
        address = (address as NSString).replacingCharacters(in: changed, with: letters)
        let shift = (letters as NSString).length - changed.length
        hidden = hidden.filter { !touched.contains($0) }.map {
            $0.location >= NSMaxRange(changed) ? NSRange(location: $0.location + shift, length: $0.length) : $0
        }
        text = Self.dotted(address, hidden)
        (isWrong, cursor) = (false, nil)
    }

    func offer(_ links: [Recent]) { (recent, isReady) = (links, true) }
    /// A busy disk does not keep the user waiting.
    func appear() { if !isReady { isReady = true } }

    func move(by offset: Int) {
        guard !recent.isEmpty else { return }
        let new = (cursor ?? -1) + offset
        cursor = new < 0 ? nil : min(new, recent.count - 1)
    }

    /// What Enter does
    func answer() -> Answer {
        if let cursor { return .link(recent[cursor].address) }
        guard address != place.address ?? "" else { return .close }
        if address.allSatisfy(\.isWhitespace) { return isNew ? .close : .remove }
        guard let new = LinkAddress.normalized(address) else {
            isWrong = true
            return .wrong
        }
        return .link(new)
    }

    /// The newest links of the history. What nobody should see is not offered.
    static func recent(in repository: any ClipRepository) async -> [Recent] {
        guard let list = try? await repository.list(ClipQuery(filter: .kind(.url)), after: nil, limit: 60) else { return [] }
        var result: [Recent] = []
        for row in list.items.filter({ !$0.hasSecrets }).sorted(by: { $0.lastCopiedAt > $1.lastCopiedAt }) {
            guard result.count < 3 else { break }
            guard let item = try? await repository.item(row.id), !item.isConcealed, let text = item.text,
                let address = LinkAddress.normalized(text), SecretFinder.ranges(in: address).isEmpty,
                !result.contains(where: { $0.address == address })
            else { continue }
            result.append(Recent(id: row.id, address: address, copiedAt: row.lastCopiedAt))
        }
        return result
    }
}
