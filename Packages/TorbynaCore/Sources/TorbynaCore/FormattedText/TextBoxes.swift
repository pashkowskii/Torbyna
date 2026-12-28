import Foundation

extension FormattedText {
    /// A colored block for something important, as in Confluence and Jira
    public enum Panel: String, Codable, CaseIterable, Sendable { case info, note, success, warning, error }

    /// What a paragraph stands in. Neighbors with the same one are one block.
    public enum Box: Hashable, Codable, Sendable {
        case panel(Panel)
        /// The line of a folding block that is always seen
        case title
        /// What folds under it
        case inside

        var isFold: Bool { self == .title || self == .inside }
    }

    /// The color of a short word like "DONE"
    public enum Status: String, Codable, CaseIterable, Sendable { case neutral, purple, blue, red, yellow, green }
}

// MARK: In a page

extension FormattedText.Panel {
    /// Confluence of today, the one of before and GitHub mark their panels in their own ways.
    init?(_ attributes: [String: String]) {
        if let type = attributes["data-panel-type"] {
            self = Self(rawValue: type.lowercased()) ?? .info
            return
        }
        guard let names = attributes["class"], names.contains("confluence-information-macro") || names.contains("markdown-alert") else {
            return nil
        }
        let signs: [(String, Self)] = [
            ("confluence-information-macro-information", .info), ("confluence-information-macro-tip", .success),
            ("confluence-information-macro-note", .warning), ("confluence-information-macro-warning", .error),
            ("markdown-alert-note", .info), ("markdown-alert-tip", .success), ("markdown-alert-important", .note),
            ("markdown-alert-warning", .warning), ("markdown-alert-caution", .error)
        ]
        let all = Set(names.split(separator: " ").map(String.init))
        guard let found = signs.first(where: { all.contains($0.0) }) else { return nil }
        self = found.1
    }

    /// The background on a white page
    public var color: FormattedText.RGB {
        switch self {
        case .info: .init(0xE9F2FF)
        case .note: .init(0xF3F0FF)
        case .success: .init(0xDCFFF1)
        case .warning: .init(0xFFF7D6)
        case .error: .init(0xFFECEB)
        }
    }
}

extension FormattedText.Status {
    init?(_ name: String, _ attributes: [String: String]) {
        if attributes["data-node-type"] == "status" {
            self = Self(rawValue: attributes["data-color"]?.lowercased() ?? "") ?? .neutral
            return
        }
        guard name == "span", let names = attributes["class"], names.contains("status-macro") else { return nil }
        let signs: [(String, Self)] = [
            ("aui-lozenge-success", .green), ("aui-lozenge-error", .red), ("aui-lozenge-current", .yellow), ("aui-lozenge-complete", .blue),
            ("aui-lozenge-progress", .blue), ("aui-lozenge-new", .purple)
        ]
        self = signs.first { names.contains($0.0) }?.1 ?? .neutral
    }

    /// The background and the letters on a white page
    public var colors: (back: FormattedText.RGB, text: FormattedText.RGB) {
        switch self {
        case .neutral: (.init(0xDFE1E6), .init(0x44546F))
        case .purple: (.init(0xDFD8FD), .init(0x5E4DB2))
        case .blue: (.init(0xCCE0FF), .init(0x0055CC))
        case .red: (.init(0xFFD5D2), .init(0xAE2E24))
        case .yellow: (.init(0xF8E6A0), .init(0x7F5F01))
        case .green: (.init(0xBAF3DB), .init(0x216E4E))
        }
    }

    /// Confluence and Jira make their own status of it, everything else shows the colors.
    var tag: String {
        let (back, text) = colors
        return
            " data-node-type=\"status\" data-color=\"\(rawValue)\" data-style=\"bold\" style=\"background-color:\(HTMLRenderer.color(back));color:\(HTMLRenderer.color(text));font-weight:bold;border-radius:3px;padding:0 4px\""
    }
}

extension FormattedText.RGB {
    init(_ hex: Int) { self.init(Double(hex >> 16 & 255) / 255, Double(hex >> 8 & 255) / 255, Double(hex & 255) / 255) }
}

extension FormattedText.Style {
    /// A status has its own look, only a link can stand around it.
    var plainInStatus: Self {
        guard status != nil else { return self }
        var result = Self()
        (result.status, result.link) = (status, link)
        return result
    }
}

// MARK: Editing

extension EditedText {
    /// The whole block that this paragraph stands in: a panel, or a folding block with its title
    func box(at index: Int) -> Range<Int>? {
        guard paragraphs.indices.contains(index), let box = paragraphs[index].content.box else { return nil }
        let cell = paragraphs[index].content.cell
        func isIn(_ index: Int) -> Bool { paragraphs.indices.contains(index) && paragraphs[index].content.cell == cell }
        var start = index
        var end = index + 1
        if box.isFold {
            while paragraphs[start].content.box == .inside, isIn(start - 1), paragraphs[start - 1].content.box?.isFold == true {
                start -= 1
            }
            while isIn(end), paragraphs[end].content.box == .inside { end += 1 }
        } else {
            while isIn(start - 1), paragraphs[start - 1].content.box == box { start -= 1 }
            while isIn(end), paragraphs[end].content.box == box { end += 1 }
        }
        return start..<end
    }

    /// What folds under this title
    public func folded(under title: Int) -> Range<Int>? {
        guard paragraphs.indices.contains(title), paragraphs[title].content.box == .title, let all = box(at: title), all.count > 1 else {
            return nil
        }
        return title + 1..<all.upperBound
    }

    /// The same panel again takes it away.
    func boxing(_ panel: FormattedText.Panel?, _ range: Range<Int>, _ selection: TextSelection) -> ParagraphEdit? {
        let own = range.filter { paragraphs[$0].content.cell == nil }
        // One block does not stand in the other one.
        guard let first = own.first, let last = own.last, !own.contains(where: { paragraphs[$0].content.box?.isFold == true }) else {
            return nil
        }
        var new = Array(paragraphs[first...last])
        var all = first..<last + 1
        let isOff = panel == nil || own.allSatisfy { paragraphs[$0].content.box == panel.map(FormattedText.Box.panel) }
        if isOff, own.count == 1, let whole = box(at: first) {
            // Without a selection the whole block goes.
            all = whole
            new = Array(paragraphs[whole])
        }
        for index in new.indices where new[index].content.cell == nil {
            new[index].content.box = isOff ? nil : panel.map(FormattedText.Box.panel)
        }
        return edit(all, new, selection)
    }

    /// The first paragraph becomes the title, the others fold under it.
    func folding(_ range: Range<Int>, _ selection: TextSelection) -> ParagraphEdit? {
        if let own = box(at: range.lowerBound), paragraphs[range.lowerBound].content.box?.isFold == true {
            var new = Array(paragraphs[own])
            for index in new.indices { new[index].content.box = nil }
            return edit(own, new, selection)
        }
        guard paragraphs[range].allSatisfy({ $0.content.cell == nil && $0.content.box == nil }) else { return nil }
        var new = Array(paragraphs[range])
        var selection = selection
        if new[0].content.kind == .line || new[0].content.kind == .code {
            // The new title gets the cursor.
            new.insert(Paragraph(.body(), origin: nil), at: 0)
            selection = TextSelection(TextPlace(range.lowerBound, 0), TextPlace(range.lowerBound, 0))
        } else {
            new[0] = Paragraph(
                FormattedText.Paragraph(like: new[0].content, runs: new[0].content.runs).withMarker(nil),
                origin: new[0].origin
            )
        }
        (new[0].content.box, new[0].content.level, new[0].content.quote) = (.title, 0, 0)
        if new.count == 1 { new.append(Paragraph(.body(), origin: nil)) }
        for index in new.indices.dropFirst() { new[index].content.box = .inside }
        return edit(range, new, selection)
    }
}

// MARK: A status

extension EditedText {
    /// The status at the cursor with all of its letters
    func status(at place: TextPlace) -> (range: Range<Int>, status: FormattedText.Status)? {
        var parts: [(range: Range<Int>, status: FormattedText.Status?)] = []
        var start = 0
        for run in paragraphs[place.paragraph].content.runs {
            let end = start + run.text.utf16.count
            if let last = parts.last, last.status == run.style.status {
                parts[parts.count - 1].range = last.range.lowerBound..<end
            } else {
                parts.append((start..<end, run.style.status))
            }
            start = end
        }
        return parts.lazy.compactMap { part in part.status.map { (part.range, $0) } }.first { range, _ in
            range.lowerBound <= place.letter && range.upperBound >= place.letter
        }
    }

    /// The selection, the status or the word at the cursor
    func statusPlace(_ selection: TextSelection) -> TextSelection? {
        guard selection.isEmpty else {
            let hasLetters = (selection.start.paragraph...selection.end.paragraph).contains { index in
                let content = paragraphs[index].content
                return content.kind != .code && content.kind != .line
                    && paragraphs[index].runs(letters(of: selection, in: index)).contains {
                        $0.picture == nil && $0.text.contains { !$0.isWhitespace }
                    }
            }
            return hasLetters ? selection : nil
        }
        let index = selection.start.paragraph
        if let range = status(at: selection.start)?.range {
            return TextSelection(TextPlace(index, range.lowerBound), TextPlace(index, range.upperBound))
        }
        guard let word = linkPlace(selection)?.selection, !word.isEmpty else { return nil }
        return word
    }

    func labeling(_ status: FormattedText.Status?, _ selection: TextSelection) -> ParagraphEdit? {
        guard let place = statusPlace(selection) else { return nil }
        let all = place.start.paragraph..<place.end.paragraph + 1
        let isOff = status == nil || state(of: selection).status == status
        var new = Array(paragraphs[all])
        for index in all {
            let content = paragraphs[index].content
            guard content.kind != .code, content.kind != .line else { continue }
            new[index - all.lowerBound] = paragraphs[index].changingStyles(in: letters(of: place, in: index)) { style in
                if isOff {
                    style.status = nil
                } else {
                    style.status = status
                    style = style.plainInStatus
                }
            }
        }
        return edit(all, new, selection)
    }
}
