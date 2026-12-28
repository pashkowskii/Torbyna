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

    /// One for every paragraph of the original. Its new letters know which old ones they are.
    /// `letters` and `cells` are those of the original. `cells` keeps a new paragraph after a table out of its last cell.
    static func all(_ text: EditedText, _ letters: [[EditedLetter]], _ cells: [FormattedText.Cell?]) -> [EditedUnit]? {
        var units = [EditedUnit](repeating: EditedUnit(), count: letters.count)
        var last = -1
        let origins = text.paragraphs.map { $0.origin.flatMap { letters.indices.contains($0) ? $0 : nil } }
        let inOrder = inOrder(origins)
        var moved: [(unit: Int, piece: Int, origin: Int)] = []
        for (index, paragraph) in text.paragraphs.enumerated() {
            let own = inOrder.contains(index) ? origins[index] : nil
            let cell = paragraph.content.cell
            var place = own ?? max(last, 0)
            if own == nil, cells.indices.contains(place), cells[place] != cell,
                let next = (index + 1..<origins.count).first(where: inOrder.contains).flatMap({ origins[$0] }), cells[next] == cell
            {
                place = next
            }
            guard letters.indices.contains(place) else { return nil }
            if let origin = origins[index], origin != place { moved.append((place, units[place].pieces.count, origin)) }
            units[place].pieces.append(Piece(index: index, content: paragraph.content, letters: EditedLetter.all(paragraph.content)))
            last = place
        }
        for index in units.indices where !units[index].pieces.isEmpty {
            // Joined paragraphs also have letters of the deleted ones.
            var places = [index]
            var next = index + 1
            while next < units.count, units[next].pieces.isEmpty, places.count < 200 {
                places.append(next)
                next += 1
            }
            let sizes = units[index].pieces.map(\.letters.count)
            let old = places.flatMap { place in letters[place].indices.map { EditedLetter.Place(paragraph: place, letter: $0) } }
            var new = units[index].pieces.flatMap(\.letters)
            let found = LetterMatch.match(old.map { letters[$0.paragraph][$0.letter] }, new)
            for (number, from) in found.enumerated() { new[number].from = from.map { old[$0] } }
            findRestyled(&new, found, old, letters)
            var start = 0
            for (piece, size) in sizes.enumerated() {
                units[index].pieces[piece].letters = Array(new[start..<(start + size)])
                start += size
            }
        }
        // A paragraph that was moved over another one still has its letters.
        for (unit, piece, origin) in moved {
            var new = units[unit].pieces[piece].letters
            guard new.contains(where: { $0.from == nil }) else { continue }
            let old = letters[origin].indices.map { EditedLetter.Place(paragraph: origin, letter: $0) }
            let found = LetterMatch.match(letters[origin], new)
            for number in new.indices { (new[number].from, new[number].was) = (found[number].map { old[$0] }, nil) }
            findRestyled(&new, found, old, letters)
            units[unit].pieces[piece].letters = new
        }
        return units
    }

    /// The longest row of paragraphs that did not change places. The others were moved.
    private static func inOrder(_ origins: [Int?]) -> Set<Int> {
        var ends: [Int] = []
        var before = [Int?](repeating: nil, count: origins.count)
        for (index, origin) in origins.enumerated() {
            guard let origin else { continue }
            var low = 0
            var high = ends.count
            while low < high {
                let middle = (low + high) / 2
                if origins[ends[middle]]! <= origin { low = middle + 1 } else { high = middle }
            }
            before[index] = low > 0 ? ends[low - 1] : nil
            if low == ends.count { ends.append(index) } else { ends[low] = index }
        }
        var result: Set<Int> = []
        var place = ends.last
        while let index = place {
            result.insert(index)
            place = before[index]
        }
        return result
    }

    /// Letters that only got another style know which ones they were, so their font and size are not lost.
    private static func findRestyled(_ new: inout [EditedLetter], _ found: [Int?], _ old: [EditedLetter.Place], _ letters: [[EditedLetter]])
    {
        struct Sign: Hashable { let sign: Unicode.Scalar, picture: FormattedText.Picture? }
        var place = 0
        var next = 0
        while place < new.count {
            if let from = found[place] {
                (next, place) = (from + 1, place + 1)
                continue
            }
            var end = place
            while end < new.count, found[end] == nil { end += 1 }
            let limit = end < new.count ? found[end]! : old.count
            if next < limit {
                let signs = old[next..<limit].map {
                    Sign(sign: letters[$0.paragraph][$0.letter].sign, picture: letters[$0.paragraph][$0.letter].picture)
                }
                for (number, was) in LetterMatch.match(signs, new[place..<end].map { Sign(sign: $0.sign, picture: $0.picture) })
                    .enumerated()
                { new[place + number].was = was.map { old[next + $0] } }
            }
            place = end
        }
        // A new word in the place of a bold one has the font of the old one.
        place = 0
        for number in new.indices
        where new[number].from == nil && new[number].was == nil && new[number].picture == nil && new[number].style != .init() {
            let style = new[number].style
            if number > 0, new[number - 1].from == nil, new[number - 1].style == style, let was = new[number - 1].was {
                new[number].was = was
                continue
            }
            let near = number > 0 ? new[number - 1].from ?? new[number - 1].was : nil
            func isLike(_ place: EditedLetter.Place) -> Bool {
                letters[place.paragraph][place.letter].style == style && letters[place.paragraph][place.letter].picture == nil
            }
            new[number].was =
                near.flatMap { near in old.first { ($0.paragraph, $0.letter) >= (near.paragraph, near.letter) && isLike($0) } }
                ?? old.first(where: isLike)
        }
    }
}

/// Finds the letters of the original in the edited text.
enum LetterMatch {
    /// - Returns: for every new letter the place of the old one, in rising order.
    static func match<Letter: Hashable>(_ old: [Letter], _ new: [Letter]) -> [Int?] {
        var result = [Int?](repeating: nil, count: new.count)
        var start = 0
        var end = 0
        while start < min(old.count, new.count), old[start] == new[start] {
            result[start] = start
            start += 1
        }
        while end < min(old.count, new.count) - start, old[old.count - 1 - end] == new[new.count - 1 - end] {
            result[new.count - 1 - end] = old.count - 1 - end
            end += 1
        }
        let oldPart = Array(old[start..<(old.count - end)])
        let newPart = Array(new[start..<(new.count - end)])
        guard !oldPart.isEmpty, !newPart.isEmpty, oldPart.count * newPart.count <= 25_000_000 else { return result }
        var gone: Set<Int> = []
        var added: Set<Int> = []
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
