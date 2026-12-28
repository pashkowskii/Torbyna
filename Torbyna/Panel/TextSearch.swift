import AppKit
import Observation
import TorbynaCore

/// "Find and Replace" in the open text. It never looks into blurred passwords.
@MainActor @Observable
final class TextSearch {
    enum Field { case find, replace }

    private(set) var isOpen = false
    private(set) var query = ""
    private(set) var replacement = ""
    /// How many places there are
    private(set) var count = 0
    /// The number of the selected place, from 1. `nil` while the cursor is somewhere else.
    private(set) var current: Int?
    /// How many places "Replace All" has changed. Shown until something else happens.
    private(set) var replaced: Int?
    /// The keys go to one of the fields or back to the text.
    @ObservationIgnored var onFocus: (Field?) -> Void = { _ in }
    @ObservationIgnored var l10n: () -> L10n = { L10n(.english) }

    @ObservationIgnored private(set) weak var view: CodeTextView?
    @ObservationIgnored private var places: [NSRange] = []
    @ObservationIgnored private var isStale = false

    /// The view that shows the text. Another one may take its place: a plain text gets its first style, code becomes a text.
    func connect(_ view: CodeTextView) {
        if self.view !== view {
            self.view = view
            view.onTextChange = { [weak self, weak view] in if let view, self?.view === view { self?.lookAgain() } }
            view.onCursorChange = { [weak self, weak view] in if let view, self?.view === view { self?.selectionChanged() } }
        }
        if isOpen { lookAgain() }
    }

    // MARK: Opening

    func open() {
        guard let view else { return NSSound.beep() }
        if !isOpen {
            isOpen = true
            replaced = nil
            // A selected word is what the user is looking for.
            let selection = view.selectedRange()
            let letters = view.string as NSString
            if selection.length > 0, selection.length <= 200,
                !view.hiddenRanges.contains(where: { NSIntersectionRange($0, selection).length > 0 })
            {
                let word = letters.substring(with: selection)
                if !word.contains(where: { $0.isNewline || $0 == "\u{FFFC}" || $0 == "\t" }) { query = word }
            }
            refresh()
            findCurrent()
            if !query.isEmpty, current == nil { choose(first(from: selection.location)) }
        }
        onFocus(.find)
    }

    /// The found place stays selected in the text.
    func close() {
        guard isOpen else { return }
        forget()
        onFocus(nil)
    }

    func forget() {
        guard isOpen else { return }
        isOpen = false
        (places, count, current, replaced) = ([], 0, nil, nil)
        view?.find(nil, current: nil)
    }

    /// Another opening of the panel starts with empty fields.
    func reset() {
        forget()
        (query, replacement) = ("", "")
    }

    // MARK: Looking

    func type(_ new: String) {
        guard new != query else { return }
        query = new
        replaced = nil
        refresh()
        choose(first(from: view?.selectedRange().location ?? 0))
    }

    func typeReplacement(_ new: String) { replacement = new }

    private func first(from location: Int) -> Int? {
        places.isEmpty ? nil : places.firstIndex { $0.location >= location } ?? 0
    }

    /// The letters or their passwords may be others now. The view may be in the middle of its update.
    private func lookAgain() {
        guard isOpen, !isStale else { return }
        isStale = true
        Task { [weak self] in
            // A long text is not looked through after every letter.
            if let self, let view, view.string.utf16.count > 200_000 { try? await Task.sleep(for: .milliseconds(300)) }
            guard let self, isOpen, isStale else { return }
            refresh()
            findCurrent()
        }
    }

    private func refresh() {
        isStale = false
        guard let view else { return }
        places = view.places(of: query)
        if count != places.count { count = places.count }
        mark()
    }

    private func mark() {
        view?.find(query.isEmpty ? nil : places, current: current.flatMap { places.indices.contains($0 - 1) ? places[$0 - 1] : nil })
    }

    private func findCurrent() {
        let selection = view?.selectedRange()
        let new = places.firstIndex { $0 == selection }.map { $0 + 1 }
        guard new != current else { return }
        current = new
        mark()
    }

    /// The cursor went somewhere else.
    func selectionChanged() { if isOpen, !isStale { findCurrent() } }

    private func choose(_ index: Int?) {
        current = index.map { $0 + 1 }
        mark()
        guard let index, let view else { return }
        view.showFound(places[index])
        view.announce(l10n()("\(index + 1) of \(places.count)"))
    }

    /// The next place or the previous one, around the ends of the text
    func step(by offset: Int) {
        guard let view else { return }
        if isStale { refresh() }
        findCurrent()
        guard !places.isEmpty else { return NSSound.beep() }
        replaced = nil
        if let current { return choose((current - 1 + offset + places.count) % places.count) }
        let selection = view.selectedRange()
        choose(
            offset > 0 ? first(from: NSMaxRange(selection)) : places.lastIndex { NSMaxRange($0) <= selection.location } ?? places.count - 1
        )
    }

    // MARK: Replacing

    /// Replaces the selected place and goes to the next one.
    func replace() {
        guard let view else { return }
        if isStale { refresh() }
        findCurrent()
        guard let current else { return step(by: 1) }
        let place = places[current - 1]
        guard isDone([place], in: view) || view.replace([place], with: replacement) else { return NSSound.beep() }
        refresh()
        replaced = nil
        let next = place.location + replacement.utf16.count
        view.setSelectedRange(NSRange(location: next, length: 0))
        choose(first(from: next))
    }

    /// The new letters are there already.
    private func isDone(_ places: [NSRange], in view: CodeTextView) -> Bool {
        let text = view.string as NSString
        return places.allSatisfy { text.substring(with: $0) == replacement }
    }

    /// One step of undo
    func replaceAll() {
        guard let view else { return }
        if isStale { refresh() }
        guard !places.isEmpty else { return NSSound.beep() }
        let count = places.count
        guard isDone(places, in: view) || view.replace(places, with: replacement) else { return NSSound.beep() }
        refresh()
        current = nil
        findCurrent()
        replaced = count
        view.announce(l10n()("\(count) replaced"))
    }
}
