import Foundation

/// A paragraph of the original with everything that stands in its place now. It has no pieces if it was deleted.
struct EditedUnit {
    /// A part of the edited text that came from one paragraph of the original
    struct Piece {
        /// Its place in the edited text
        let index: Int
        let content: FormattedText.Paragraph
        var letters: [EditedLetter]
    }

    var pieces: [Piece] = []

    /// One for every paragraph of the original. The new letters know which old ones they are.
    /// - Parameter letters: the letters of the original, paragraph by paragraph
    static func all(_ text: EditedText, _ letters: [[EditedLetter]]) -> [EditedUnit]? {
        var units = [EditedUnit](repeating: EditedUnit(), count: letters.count), last = -1
        for (index, paragraph) in text.paragraphs.enumerated() {
            let place = paragraph.origin.flatMap { letters.indices.contains($0) && $0 >= last ? $0 : nil } ?? max(last, 0)
            guard letters.indices.contains(place) else { return nil }
            units[place].pieces.append(Piece(index: index, content: paragraph.content, letters: EditedLetter.all(paragraph.content)))
            last = place
        }
        for index in units.indices where !units[index].pieces.isEmpty {
            // Joined paragraphs also have letters of the deleted ones.
            var places = [index], next = index + 1
            while next < units.count, units[next].pieces.isEmpty, places.count < 200 { places.append(next); next += 1 }
            let sizes = units[index].pieces.map(\.letters.count)
            let old = places.flatMap { place in letters[place].indices.map { EditedLetter.Place(paragraph: place, letter: $0) } }
            var new = units[index].pieces.flatMap(\.letters)
            for (number, from) in LetterMatch.match(old.map { letters[$0.paragraph][$0.letter] }, new).enumerated() { new[number].from = from.map { old[$0] } }
            var start = 0
            for (piece, size) in sizes.enumerated() {
                units[index].pieces[piece].letters = Array(new[start..<(start + size)])
                start += size
            }
        }
        return units
    }
}

/// Finds the letters of the original in the edited text.
enum LetterMatch {
    /// - Returns: for every new letter the place of the old one, in rising order.
    static func match<Letter: Hashable>(_ old: [Letter], _ new: [Letter]) -> [Int?] {
        var result = [Int?](repeating: nil, count: new.count), start = 0, end = 0
        while start < min(old.count, new.count), old[start] == new[start] {
            result[start] = start
            start += 1
        }
        while end < min(old.count, new.count) - start, old[old.count - 1 - end] == new[new.count - 1 - end] {
            result[new.count - 1 - end] = old.count - 1 - end
            end += 1
        }
        let oldPart = Array(old[start..<(old.count - end)]), newPart = Array(new[start..<(new.count - end)])
        guard !oldPart.isEmpty, !newPart.isEmpty, oldPart.count * newPart.count <= 25_000_000 else { return result }
        var gone: Set<Int> = [], added: Set<Int> = []
        for change in newPart.difference(from: oldPart) {
            switch change {
            case .remove(let offset, _, _): gone.insert(offset)
            case .insert(let offset, _, _): added.insert(offset)
            }
        }
        var place = 0
        for index in newPart.indices where !added.contains(index) {
            while gone.contains(place) { place += 1 }
            result[start + index] = start + place
            place += 1
        }
        return result
    }
}
