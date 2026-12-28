import AppKit
import SwiftUI
import Testing
import TorbynaCore

@testable import Torbyna

/// Several chosen items in the panel. All data is made up.
@MainActor
struct SeveralItemsTests {
    @MainActor private final class Output {
        var written: [ClipCapture.Payload] = [], formats: [ClipFormats] = [], actions: [PrimaryAction] = [], saved = 0
        var outcome = PasteboardWriter.Outcome.written
    }

    private func text(_ text: String, _ type: ClipType = ClipType(.text), isConcealed: Bool = false) -> (ClipContent, ClipType, Bool) {
        (.text(text), type, isConcealed)
    }

    private func make(_ contents: [(ClipContent, ClipType, Bool)]) async throws -> (PanelModel, DatabaseClipRepository, Output, [UUID]) {
        let items = contents.enumerated().map {
            ClipItem(content: $1.0, type: $1.1, lastCopiedAt: Date() - Double($0 * 60 + 60), isConcealed: $1.2)
        }
        let repository = try DatabaseClipRepository.temporary(items)
        let model = PanelModel(repository: repository, recording: .on)
        let output = Output()
        model.onWrite = {
            output.written.append($0)
            return output.outcome
        }
        model.onWriteFormats = {
            output.formats.append($0)
            return output.outcome
        }
        model.onChoose = { output.actions.append($0) }
        model.onSaveEdited = { _ in
            output.saved += 1
            return UUID()
        }
        await model.prepareForOpening(targetIsTerminal: false)
        return (model, repository, output, items.map(\.id))
    }

    private func makeTexts(_ texts: String...) async throws -> (PanelModel, DatabaseClipRepository, Output, [UUID]) {
        try await make(texts.map { text($0) })
    }
    private func joined(_ model: PanelModel) -> String? {
        if case .text(let joined, _) = model.shownGroup?.result { joined.text } else { nil }
    }

    // MARK: Choosing

    @Test func keysChooseNeighbors() async throws {
        let (model, _, output, ids) = try await makeTexts("one", "two", "three", "four")
        await model.perform(.extendChoice(1))
        #expect(model.choice.ids == [ids[0], ids[1]] && model.selection == ids[1] && model.focus == .search)
        await model.perform(.extendChoice(1))
        await model.perform(.extendChoice(-1))
        #expect(model.choice.ids == [ids[0], ids[1]])
        await model.waitForPreview()
        #expect(joined(model) == "one\ntwo" && model.shown == nil && model.chosenIDs == [ids[0], ids[1]] && model.current == nil)
        await model.perform(.primary)
        #expect(output.written == [.text("one\ntwo")] && output.actions == [.copy] && output.saved == 0)
        // An arrow alone takes the choice off.
        await model.perform(.move(1))
        await model.waitForPreview()
        #expect(model.choice.isEmpty && model.shownGroup == nil && model.shown?.item.id == ids[2])
    }

    @Test func clicksChooseAnyRows() async throws {
        let (model, _, _, ids) = try await makeTexts("one", "two", "three", "four", "five")
        // The first row was selected by the panel, not by the user.
        model.addToChoice(ids[3])
        #expect(model.choice.ids == [ids[3]] && model.current == ids[3] && model.focus == .list)
        await model.waitForPreview()
        #expect(model.shown?.item.id == ids[3] && model.shownGroup == nil)
        model.select(ids[1])
        #expect(model.choice.isEmpty)
        model.addToChoice(ids[4])
        #expect(model.choice.ids == [ids[1], ids[4]])
        model.addToChoice(ids[2], upTo: true)
        #expect(model.choice.ids == [ids[1], ids[4], ids[3], ids[2]])
        model.addToChoice(ids[1])
        model.reverseChoice()
        await model.waitForPreview()
        #expect(joined(model) == "three\nfour\nfive")
    }

    @Test func choiceOutlivesSearchAndSections() async throws {
        let (model, _, output, ids) = try await makeTexts("red apple", "green pear", "red plum", "blue sky")
        await model.search("pear")
        await model.perform(.extendChoice(1))
        #expect(model.choice.ids == [ids[1]])
        await model.search("red")
        #expect(model.choice.ids == [ids[1]] && model.selection == ids[0] && model.shown?.item.id == ids[1] && model.chosenOutside == 1)
        // The first press takes the found item, the next one its neighbor.
        await model.perform(.extendChoice(1))
        #expect(model.choice.ids == [ids[1], ids[0]])
        await model.perform(.extendChoice(1))
        #expect(model.choice.ids == [ids[1], ids[0], ids[2]])
        await model.apply(.pinned)
        #expect(model.choice.ids.count == 3 && model.content != .list)
        await model.perform(.copy)
        #expect(output.written == [.text("green pear\nred apple\nred plum")])
        // Esc takes the choice off before the text of the search.
        await model.perform(.escape)
        #expect(model.choice.isEmpty && model.query.text == "red")
        await model.perform(.escape)
        #expect(model.query.text.isEmpty)
    }

    @Test func openingForgetsTheChoice() async throws {
        let (model, _, _, _) = try await makeTexts("one", "two")
        await model.perform(.extendChoice(1))
        await model.prepareForOpening(targetIsTerminal: false)
        #expect(model.choice.isEmpty && model.shownGroup == nil && model.shown != nil)
    }

    // MARK: Images

    @Test func imagesArePastedTogether() async throws {
        let repository = try DatabaseClipRepository.temporary()
        let images = (1...3).map { DebugData.sampleImage(hue: 0.2 * Double($0)) }
        let now = Date()
        for (index, image) in images.enumerated() {
            try await repository.add(ClipCapture(.image(image), date: now - Double(index)), limits: .unlimited)
        }
        let model = PanelModel(repository: repository, recording: .on)
        var written: [[Data]] = []
        var actions = 0
        model.onWriteImages = {
            written.append($0)
            return .written
        }
        model.onChoose = { _ in actions += 1 }
        await model.prepareForOpening(targetIsTerminal: false)
        await model.perform(.extendChoice(1))
        await model.perform(.extendChoice(1))
        await model.waitForPreview()
        guard case .images = model.shownGroup?.result else {
            Issue.record("Not images")
            return
        }
        #expect(model.shownGroup?.isMixed == false)
        await model.perform(.primary)
        // The one in the middle is taken off.
        model.addToChoice(model.list.items[1].id)
        model.reverseChoice()
        await model.perform(.primary)
        #expect(written.map { $0.map { images.firstIndex(of: $0) } } == [[0, 1, 2], [2, 0]] && actions == 2)
        // Together with a text there is nothing to paste.
        try await repository.add(ClipCapture(.text("made-up"), date: Date()), limits: .unlimited)
        await model.prepareForOpening(targetIsTerminal: false)
        await model.perform(.extendChoice(1))
        await model.perform(.primary)
        #expect(model.shownGroup?.isMixed == true && written.count == 2)
    }

    @Test func picturesOfFilesAreShownAndEnlarged() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "TorbynaTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let urls = (1...2).map { folder.appending(path: "\($0).png") }
        for (place, url) in urls.enumerated() { try DebugData.sampleImage(hue: 0.3 * Double(place)).write(to: url) }
        let repository = try DatabaseClipRepository.temporary()
        let id = try #require(await repository.add(ClipCapture(.files(urls)), limits: .unlimited))
        let area = ImageArea(x: 0, y: 0, width: 0.5, height: 0.5)
        try await repository.saveImageFileText("made-up", secretAreas: [area], for: #require(await repository.nextUnreadImageFile()))
        let model = PanelModel(repository: repository, recording: .on)
        var asked = 0
        model.onReadFiles = { asked += 1 }
        await model.prepareForOpening(targetIsTerminal: false)
        await model.waitForPreview()
        let item = try #require(model.shown?.item)
        let files = ShownFile.files(of: [item], isNumbered: false)
        #expect(
            files.map(\.tile) == [ImageTile(id: id, position: 0, areas: [area]), ImageTile(id: id, position: 1)]
                && files.allSatisfy { $0.number == nil }
        )
        #expect(model.shown?.hasSecrets == true && model.hidesImageParts)
        let tile = try #require(files[0].tile)
        let hidden = try #require(await model.image(tile, maxPixelSize: 50))
        model.showsSecrets = true
        let open = try #require(await model.image(tile, maxPixelSize: 50))
        #expect(hidden !== open && hidden.width == 50 && open.width == 50)
        #expect(await model.image(ImageTile(id: id, position: 5), maxPixelSize: 50) == nil)
        model.enlarge(tile)
        #expect(model.isImageEnlarged && model.enlargedTile == tile && model.keyPlace == .image)
        await model.perform(.closeImage)
        #expect(!model.isImageEnlarged && asked == 0)
        // Found out at the next opening, and once in it.
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -9_000)], ofItemAtPath: urls[0].path)
        await model.prepareForOpening(targetIsTerminal: false)
        await model.waitForPreview()
        for _ in 0..<200 where asked == 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(asked == 1)
    }

    // MARK: Sizes of files

    @Test func sizesOfFilesAndFolders() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "TorbynaTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appending(path: "Reports"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func write(_ name: String, _ count: Int) throws -> URL {
            let url = folder.appending(path: name)
            try Data(count: count).write(to: url)
            return url
        }
        let a = try write("a.bin", 2_000_000)
        let b = try write("b.bin", 1_000_000)
        let reports = folder.appending(path: "Reports", directoryHint: .isDirectory)
        _ = try write("Reports/one.bin", 1_000_000)
        let repository = try DatabaseClipRepository.temporary()
        let now = Date()
        for (place, urls) in [[a], [a, b, reports], [reports]].enumerated() {
            try await repository.add(ClipCapture(.files(urls), date: now - Double(place)), limits: .unlimited)
        }
        let model = PanelModel(repository: repository, recording: .on)
        model.settings.language = .english
        await model.prepareForOpening(targetIsTerminal: false)
        func facts() async -> String? {
            await model.waitForPreview()
            await model.sizes.wait()
            return model.sizes.facts(model.shownGroup?.items.flatMap(\.fileURLs) ?? model.shown?.item.fileURLs ?? [], model.l10n)
        }
        #expect(await facts() == "2 MB" && model.sizes.known == [a: .bytes(2_000_000)])
        await model.perform(.move(1))
        #expect(await facts() == "3 files · 4 MB" && model.sizes.known.count == 3)
        await model.perform(.move(1))
        #expect(await facts() == "1 MB" && model.sizes.known.count == 1)
        // Several items count together. The same file is pasted twice.
        await model.perform(.extendChoice(-1))
        await model.perform(.extendChoice(-1))
        #expect(await facts() == "5 files · 7 MB")
        model.clearChoice()
        // The size is the one of now, a deleted file does not count.
        try Data(count: 300).write(to: a)
        try FileManager.default.removeItem(at: b)
        await model.prepareForOpening(targetIsTerminal: false)
        #expect(await facts() == "300 B")
        await model.perform(.move(1))
        #expect(await facts() == "3 files · 1 MB" && model.sizes.known[b] == .missing)
        try FileManager.default.removeItem(at: a)
        await model.prepareForOpening(targetIsTerminal: false)
        #expect(await facts() == "1 file" && model.sizes.known == [a: .missing])
        #expect(model.sizes.facts([b], model.l10n) == nil && model.sizes.facts([a, b], model.l10n) == "2 files")
    }

    // MARK: The result

    @Test func separatorIsRemembered() async throws {
        let (model, _, _, _) = try await makeTexts("one", "two")
        await model.perform(.extendChoice(1))
        for (separator, text) in [
            (ClipSeparator.blankLine, "one\n\ntwo"), (.space, "one two"), (.comma, "one, two"), (.newLine, "one\ntwo")
        ] {
            model.setSeparator(separator)
            await model.waitForPreview()
            #expect(joined(model) == text)
        }
        let name = temporarySuite()
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(PanelSettings.load(from: defaults).separator == .newLine)
        PanelSettings(separator: .comma).save(to: defaults)
        #expect(PanelSettings.load(from: defaults).separator == .comma)
    }

    @Test func formattingAndPlainText() async throws {
        let (model, repository, output, ids) = try await makeTexts("bold", "plain")
        let formats = try #require(ClipFormats([[.init(type: "public.html", data: Data("<b>bold</b>".utf8))]]))
        try await repository.setFormats(formats, id: ids[0])
        await model.perform(.extendChoice(1))
        await model.waitForPreview()
        let group = try #require(model.shownGroup)
        #expect(group.hasFormats)
        if case .text(_, .text(let text, _)) = group.result {
            #expect(text.string == "bold\nplain\n" && text.parts.map(\.start) == [0, 5] && text.parts.map(\.number) == [0, 1])
        } else {
            Issue.record("No formatting")
        }
        await model.perform(.primary)
        let html = String(decoding: output.formats.first?.items.first?.first?.data ?? Data(), as: UTF8.self)
        #expect(html.contains("<b>bold</b>") && html.contains("<div>plain</div>") && output.written.isEmpty)
        await model.perform(.primaryPlain)
        #expect(output.written == [.text("bold\nplain")] && output.formats.count == 1)
        // One item goes back exactly as it was copied.
        model.select(ids[0])
        model.addToChoice(ids[1])
        model.addToChoice(ids[1])
        #expect(model.choice.ids == [ids[0]])
        await model.perform(.primary)
        #expect(output.formats.last == formats)
    }

    @Test func editedTextIsTaken() async throws {
        let (model, _, output, ids) = try await makeTexts("one", "two")
        await model.waitForPreview()
        model.edit("one, edited", of: try #require(model.shown?.item))
        await model.perform(.extendChoice(1))
        await model.perform(.primary)
        #expect(output.written == [.text("one, edited\ntwo")] && output.saved == 0 && model.drafts[ids[0]] == "one, edited")
        // Nothing is edited while several items are chosen.
        await model.perform(.edit)
        #expect(model.focus != .text)
    }

    @Test func passwordsStayHidden() async throws {
        let (model, _, _, _) = try await make([text("password: Qx7!vB2#mK9z"), text("whole", isConcealed: true)])
        await model.perform(.extendChoice(1))
        await model.waitForPreview()
        guard case .text(let joined, _) = model.shownGroup?.result else {
            Issue.record("Not a text")
            return
        }
        #expect(joined.secrets.map((joined.text as NSString).substring) == ["Qx7!vB2#mK9z", "whole"])
        model.showsSecrets = true
        model.reverseChoice()
        await model.perform(.extendChoice(-1))
        #expect(!model.showsSecrets)
    }

    /// Without the mark a copied part would come back as a usual item, with everything visible.
    @Test(arguments: [false, true]) func copiedPartOfConfidentialItemIsMarked(hasFormats: Bool) async throws {
        for isConcealed in [false, true] {
            let (model, repository, _, ids) = try await make([text("one"), text("whole", isConcealed: isConcealed)])
            if hasFormats {
                try await repository.setFormats(
                    #require(ClipFormats([[.init(type: "public.html", data: Data("<b>one</b>".utf8))]])),
                    id: ids[0]
                )
            }
            model.pasteboard = .withUniqueName()
            defer { model.pasteboard.releaseGlobally() }
            await model.perform(.extendChoice(1))
            await model.waitForPreview()
            let host = NSHostingView(rootView: GroupPreview(model: model, group: try #require(model.shownGroup)))
            host.frame = NSRect(x: 0, y: 0, width: 400, height: 400)
            host.layoutSubtreeIfNeeded()
            func find(_ view: NSView) -> CodeTextView? { view as? CodeTextView ?? view.subviews.lazy.compactMap(find).first }
            let view = try #require(find(host))
            #expect(view is FormattedTextView == hasFormats)
            view.setSelectedRange((view.string as NSString).range(of: "whole"))
            view.copy(nil)
            #expect(model.pasteboard.string(forType: .string) == "whole" && PasteboardReader.isConcealed(model.pasteboard) == isConcealed)
        }
    }

    /// Only what a password manager marked. A password that the app found itself is written as usual.
    @Test func confidentialItemsAreWrittenWithTheMark() async throws {
        let (model, repository, output, ids) = try await make([
            text("password: Qx7!vB2#mK9z"), text("usual"), text("whole", isConcealed: true)
        ])
        var marks = 0
        model.onConceal = { marks += 1 }
        model.onWriteImages = { _ in .written }
        func marked(_ write: () async throws -> Void) async rethrows -> Bool {
            let before = marks
            try await write()
            #expect(output.actions.count > 0)
            return marks > before
        }
        #expect(await !marked { await model.choose(ids[0], .paste) })
        #expect(await marked { await model.choose(ids[2], .paste) })
        #expect(await marked { await model.choose(ids[2], .copy, isPlain: true) })
        // Several items have the mark if one of them does.
        model.select(ids[0])
        await model.perform(.extendChoice(1))
        #expect(await !marked { await model.perform(.primary) })
        await model.perform(.extendChoice(1))
        #expect(await marked { await model.perform(.primary) })
        // An edited text and a text with formats.
        model.select(ids[2])
        await model.waitForPreview()
        model.edit("whole, edited", of: try #require(model.shown?.item))
        #expect(await marked { await model.choose(ids[2], .copy) })
        try await repository.setFormats(#require(ClipFormats([[.init(type: "public.html", data: Data("<b>whole</b>".utf8))]])), id: ids[2])
        #expect(await marked { await model.choose(ids[2], .copy) } && output.formats.count == 1)
        // The preview reads the formats when the item is shown again.
        model.select(ids[1])
        await model.waitForPreview()
        model.select(ids[2])
        #expect(await marked { await model.copyMarkdown(of: ids[2]) })
        // Nothing was written, so there is nothing to mark.
        output.outcome = .failed
        #expect(await !marked { await model.choose(ids[2], .copy) })
    }

    @Test func imagesAndFilesAreWrittenWithTheMark() async throws {
        let repository = try DatabaseClipRepository.temporary()
        let model = PanelModel(repository: repository, recording: .on)
        let url = URL(filePath: "/made-up/a.txt")
        let start = Date()
        var marks = 0
        model.onConceal = { marks += 1 }
        for (index, payload) in [
            ClipCapture.Payload.files([url]), .image(DebugData.sampleImage(hue: 0.2)), .image(DebugData.sampleImage(hue: 0.6))
        ].enumerated() {
            try await repository.add(ClipCapture(payload, isConcealed: index < 2, date: start - Double(index)), limits: .unlimited)
        }
        await model.prepareForOpening(targetIsTerminal: false)
        let ids = model.list.items.map(\.id)
        model.select(ids[1])
        await model.perform(.extendChoice(1))
        #expect(Set(model.choice.ids) == Set(ids[1...]))
        await model.perform(.primary)
        #expect(marks == 1)
        for id in ids { await model.choose(id, .copy) }
        #expect(marks == 3)
        try await repository.saveImageText("made-up words", for: #require(await repository.nextUnreadImage()))
        await model.copyImageText(try await repository.item(ids[1]))
        #expect(marks == 4)
    }

    @Test func filesGoTogetherAndOtherKindsDoNot() async throws {
        let a = URL(filePath: "/made-up/a.txt")
        let b = URL(filePath: "/made-up/b.txt")
        let c = URL(filePath: "/made-up/c.txt")
        let (model, repository, output, _) = try await makeTexts("one")
        try await repository.add(ClipCapture(.files([c]), date: Date() + 1), limits: .unlimited)
        try await repository.add(ClipCapture(.files([a, b]), date: Date() + 2), limits: .unlimited)
        await model.prepareForOpening(targetIsTerminal: false)
        let ids = model.list.items.map(\.id)
        await model.perform(.extendChoice(1))
        await model.perform(.primary)
        #expect(output.written == [.files([a, b, c])])
        output.outcome = .fileUnavailable
        await model.perform(.primary)
        #expect(model.copyProblem == .fileUnavailable && output.actions.count == 1 && model.choice.ids.count == 2)
        await model.perform(.extendChoice(1))
        await model.waitForPreview()
        #expect(model.shownGroup?.isMixed == true && model.copyProblem == nil)
        await model.perform(.primary)
        await model.perform(.copy)
        #expect(output.written.count == 2 && output.actions.count == 1)
        // Everything else works.
        await model.perform(.togglePin)
        #expect(model.list.items.allSatisfy(\.isPinned) && model.choice.ids == ids)
    }

    // MARK: Actions with all

    @Test func pinsAndTags() async throws {
        let (model, repository, _, ids) = try await makeTexts("one", "two", "three")
        await model.togglePin(ids[0])
        model.select(ids[0])
        model.addToChoice(ids[1])
        await model.perform(.togglePin)
        await model.waitForPreview()
        #expect(Set(model.list.items.filter(\.isPinned).map(\.id)) == [ids[0], ids[1]] && model.shownGroup?.isAllPinned == true)
        await model.perform(.togglePin)
        #expect(!model.list.items.contains(where: \.isPinned) && model.choice.ids == [ids[0], ids[1]])

        let tag = ClipTag(name: "Work", color: .blue)
        try await repository.saveTag(tag)
        try await repository.setTag(tag.id, true, itemID: ids[0])
        await model.save(ClipTag(name: "Home", color: .red), for: model.chosenIDs)
        await model.waitForPreview()
        let group = try #require(model.shownGroup)
        #expect(model.tagMenu(for: group.ids, current: group.items.map(\.tags)).items.map(\.state).prefix(2) == [.on, .off])
        await model.setTag(tag.id, true, for: group.ids)
        #expect(model.list.items.filter { $0.tags.contains(tag) }.count == 2)
        // Out of this section the items stay chosen.
        await model.apply(.tag(tag.id))
        await model.setTag(tag.id, false, for: group.ids)
        #expect(model.list.items.isEmpty && model.choice.ids == [ids[0], ids[1]])
    }

    @Test func deletingAndUndo() async throws {
        let (model, repository, _, ids) = try await makeTexts("one", "two", "three", "four")
        model.select(ids[0])
        model.addToChoice(ids[2])
        await model.perform(.delete)
        #expect(
            model.list.items.map(\.id) == [ids[1], ids[3]] && model.selection == ids[3] && model.choice.isEmpty
                && model.deletedItems == [ids[0], ids[2]]
        )
        await model.perform(.undoDeletion)
        #expect(model.list.items.map(\.id) == ids && model.selection == ids[0] && model.deletedItems.isEmpty)
        // An item of the choice deleted elsewhere leaves it.
        await model.perform(.extendChoice(1))
        await model.perform(.extendChoice(1))
        await model.waitForPreview()
        try await repository.delete(ids[1])
        await model.historyChanged()
        #expect(model.choice.ids == [ids[0], ids[2]] && joined(model) == "one\nthree")
        try await repository.delete(ids[0])
        await model.historyChanged()
        #expect(model.choice.ids == [ids[2]] && model.shownGroup == nil && model.shown?.item.id == ids[2])
        // One of two deleted items was copied again.
        await model.perform(.escape)
        await model.delete([ids[2], ids[3]])
        #expect(model.content == .emptyHistory)
        try await repository.add(ClipCapture(.text("four"), date: Date() + 1), limits: .unlimited)
        await model.historyChanged()
        #expect(model.deletedItems == [ids[2]] && model.list.items.map(\.id) == [ids[3]])
        await model.perform(.undoDeletion)
        #expect(model.list.items.count == 2)
    }

    @Test func largeTextsDoNotBlock() async throws {
        let long = String(repeating: "made-up words, ", count: 100_000)
        let (model, _, output, _) = try await makeTexts(long, long + "2", "end")
        await model.perform(.extendChoice(1))
        await model.perform(.extendChoice(1))
        let clock = ContinuousClock()
        let time = await clock.measure { await model.perform(.primary) }
        #expect(output.written == [.text(long + "\n" + long + "2\nend")] && time < allowed(.seconds(10)))
    }

    // MARK: The numbers in the preview

    @Test func numbersHaveTheirPlace() throws {
        let view = ExactTextView(
            text: "one\ntwo",
            isMonospaced: false,
            label: "",
            parts: [TextPart(number: 1, start: 0), TextPart(number: 2, start: 4)],
            pasteboard: .withUniqueName()
        )
        let host = NSHostingView(rootView: view)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> CodeTextView? { view as? CodeTextView ?? view.subviews.lazy.compactMap(find).first }
        let text = try #require(find(host))
        #expect(text.textContainerOrigin.x == 39 && text.textContainer?.size.width == 300 - 39 - 9)
        text.parts = []
        #expect(text.textContainerOrigin.x == 9)
    }
}
