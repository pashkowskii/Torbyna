import AppKit
import SwiftUI
import Testing
import TorbynaCore

@testable import Torbyna

/// Found words in the preview, the text of an image and the enlarged image. All values are made up.
@MainActor
struct FoundWordsViewTests {
    // MARK: Marks in a text

    /// A window lays its views out like the panel does.
    @MainActor private final class Field {
        let window: NSWindow
        let host: NSHostingView<ExactTextView>
        let view: CodeTextView

        init(_ content: ExactTextView) throws {
            window = NSWindow(
                contentRect: NSRect(x: -3000, y: 0, width: 400, height: 200),
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            host = NSHostingView(rootView: content)
            host.sizingOptions = []
            window.contentView = host
            func find(_ view: NSView) -> CodeTextView? { view as? CodeTextView ?? view.subviews.lazy.compactMap(find).first }
            host.layoutSubtreeIfNeeded()
            view = try #require(find(host))
            host.layoutSubtreeIfNeeded()
        }

        func show(_ content: ExactTextView) {
            host.rootView = content
            host.layoutSubtreeIfNeeded()
        }

        var marked: [String] { view.marks.map { (view.string as NSString).substring(with: $0) } }
        var scrolled: NSPoint { view.enclosingScrollView?.contentView.bounds.origin ?? .zero }
        /// The part of the text on the screen.
        var visible: NSRect { view.enclosingScrollView?.documentVisibleRect ?? .zero }

        deinit { MainActor.assumeIsolated { window.close() } }
    }

    private func content(_ text: String, _ query: String, isMonospaced: Bool = true, secrets: ExactTextView.Secrets = .hidden)
        -> ExactTextView
    {
        ExactTextView(
            text: text,
            isMonospaced: isMonospaced,
            label: "",
            secrets: secrets,
            words: FoundWords(query),
            onEdit: { _ in },
            pasteboard: .withUniqueName()
        )
    }

    private func lines(_ count: Int, _ change: [Int: String]) -> String {
        (0..<count).map { change[$0] ?? "line \($0)" }.joined(separator: "\n")
    }

    @Test func textScrollsToTheFirstWord() throws {
        let text = lines(300, [150: "a Deal here", 250: "deal"])
        let field = try Field(content(text, "deal"))
        #expect(field.marked == ["Deal", "deal"])
        let first = try #require(field.view.markRects(in: field.view.bounds).first)
        #expect(field.scrolled.y > 1_000 && field.visible.contains(first) && field.scrolled.x == 0)
        // Not at the bottom edge: what follows the word is visible too.
        #expect(first.midY - field.visible.minY < field.visible.height * 0.4)
        #expect(field.view.selectedRange() == NSRange(location: 0, length: 0))
        // Another query moves the text again, the same one does not.
        field.show(content(text, "line 250"))
        #expect(field.view.marks.count > 100)
        field.view.scroll(.zero)
        field.show(content(text, "line 250"))
        #expect(field.scrolled == .zero)
        // Without a query the text stays where it is.
        field.show(content(text, "deal"))
        let place = field.scrolled
        field.show(content(text, ""))
        #expect(field.marked.isEmpty && field.scrolled == place && place.y > 0)
    }

    @Test func visibleWordDoesNotMoveTheText() throws {
        #expect(try Field(content(lines(300, [2: "deal"]), "deal")).scrolled == .zero)
        #expect(try Field(content(lines(300, [2: "deal"]), "deal", isMonospaced: false)).scrolled == .zero)
        // A long line of code goes sideways, the last line does not leave an empty place under it.
        let wide = try Field(content(String(repeating: "x", count: 300) + " deal" + String(repeating: "x", count: 300), "deal"))
        let wideMark = try #require(wide.view.markRects(in: wide.view.bounds).first)
        #expect(wide.scrolled.x > 1_000 && wide.scrolled.y == 0 && wide.visible.contains(wideMark))
        let last = try Field(content(lines(300, [299: "deal"]), "deal"))
        let lastMark = try #require(last.view.markRects(in: last.view.bounds).first)
        #expect(last.visible.maxY <= last.view.frame.maxY + 1 && last.visible.contains(lastMark))
    }

    @Test func hiddenPasswordIsNeitherMarkedNorScrolledTo() throws {
        let text = "DB_PASSWORD=sunflower\n" + lines(200, [150: "a sunflower"])
        let field = try Field(content(text, "sunflower"))
        #expect(field.view.marks.map(\.location) == [(text as NSString).range(of: "a sunflower").location + 2] && field.scrolled.y > 1_000)
        let place = field.scrolled
        // After "Show All" the password is visible anyway. The text stays where it is.
        field.show(content(text, "sunflower", secrets: .shown))
        #expect(field.marked == ["sunflower", "sunflower"] && field.scrolled == place)
        field.show(content(text, "sunflower"))
        #expect(field.view.marks.count == 1)
        // A confidential copy has nothing to mark.
        #expect(try Field(content("sunflower one", "one", secrets: .allHidden)).marked.isEmpty)
    }

    @Test func marksFollowTyping() throws {
        let field = try Field(content("deal\nb", "deal"))
        field.view.insertText("a deal ", replacementRange: NSRange(location: 0, length: 0))
        field.show(content(field.view.string, "deal"))
        #expect(field.view.string == "a deal deal\nb" && field.view.marks.map(\.location) == [2, 7])
        field.view.insertText("x", replacementRange: NSRange(location: 4, length: 0))
        field.show(content(field.view.string, "deal"))
        #expect(field.view.marks.map(\.location) == [8])
    }

    @Test func marksAreOnlyDrawn() throws {
        let text = "let deal = 1 // Deal"
        let field = try Field(content(text, "deal"))
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        field.view.selectAll(nil)
        #expect(
            field.view.writeSelection(to: pasteboard, types: field.view.writablePasteboardTypes)
                && pasteboard.string(forType: .string) == text
        )
        #expect(field.view.string == text && field.view.markRects(in: field.view.bounds).count == 2)
        #expect(field.view.markRects(in: NSRect(x: 0, y: 100, width: 400, height: 100)).isEmpty)
    }

    /// The word in a wrapped line of a plain text gets a mark on both lines.
    @Test func wrappedWord() throws {
        let field = try Field(
            content(String(repeating: "ab ", count: 60), "\"" + String(repeating: "ab ", count: 40) + "\"", isMonospaced: false)
        )
        #expect(field.view.marks.count == 1 && field.view.markRects(in: field.view.bounds).count > 1)
    }

    /// A right-to-left word in the same line must not make the mark wider than its word.
    @Test func markNextToRightToLeftText() throws {
        let word = "River"
        let plain = try Field(content("\(word) here", word, isMonospaced: false))
        let mixed = try Field(content("\(word) 🇺🇦 שלום кінець", word, isMonospaced: false))
        let expected = plain.view.markRects(in: plain.view.bounds)
        #expect(expected.count == 1 && mixed.view.markRects(in: mixed.view.bounds) == expected)
    }

    @Test(arguments: [("let value = 1\n", "deal"), ("нехай ї = 1;\n", "а"), ("let value = 1 ", "a")])
    func longTextIsFast(_ line: String, _ query: String) throws {
        let text = String(repeating: line, count: 1_000_000 / line.count) + "deal а"
        let clock = ContinuousClock()
        let plain = try clock.measure { _ = try Field(content(text, "")) }
        var field: Field?
        let marked = try clock.measure { field = try Field(content(text, query)) }
        #expect(field?.view.marks.isEmpty == false)
        let drawing = clock.measure { _ = field.map { $0.view.markRects(in: $0.visible) } }
        print("TIME long", query, plain, marked, drawing)
        #expect(marked < allowed(.seconds(12)) && drawing < allowed(.seconds(1)))
    }

    // MARK: The panel

    private func makeImage() throws -> Data {
        let image = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 600,
            pixelsHigh: 300,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )
        return try #require(image?.representation(using: .png, properties: [:]))
    }

    private func makeModel(imageText: String?) async throws -> PanelModel {
        let repository = try DatabaseClipRepository.temporary()
        try await repository.add(ClipCapture(.text("a deal"), date: Date() - 60), limits: .unlimited)
        try await repository.add(ClipCapture(.image(makeImage())), limits: .unlimited)
        try await repository.saveImageText(imageText, for: #require(await repository.nextUnreadImage()))
        let model = PanelModel(repository: repository, recording: .on)
        await model.prepareForOpening(targetIsTerminal: false)
        return model
    }

    @Test func wordsChangeTogetherWithTheList() async throws {
        let model = try await makeModel(imageText: "Failed to update deal")
        #expect(model.foundWords.isEmpty)
        await model.search("deal")
        #expect(model.foundWords == FoundWords("deal") && model.list.items.count == 2)
        await model.search("")
        #expect(model.foundWords.isEmpty)
    }

    @Test func shortcutCopiesTheTextOfTheImage() async throws {
        let model = try await makeModel(imageText: "Failed\nto update")
        var written: [ClipCapture.Payload] = []
        var chosen: [PrimaryAction] = []
        model.onWrite = {
            written.append($0)
            return .written
        }
        model.onChoose = { chosen.append($0) }
        await model.perform(.copyOtherForm)
        #expect(written == [.text("Failed\nto update")] && chosen == [.copy])
        // A text item and an image without text have nothing to copy this way.
        await model.perform(.move(1))
        await model.perform(.copyOtherForm)
        let silent = try await makeModel(imageText: nil)
        silent.onWrite = {
            written.append($0)
            return .written
        }
        await silent.perform(.copyOtherForm)
        #expect(written.count == 1 && chosen.count == 1)
    }

    @Test func enlargedImageTakesTheKeys() async throws {
        let model = try await makeModel(imageText: nil)
        await model.toggleCalendar()
        model.enlargeImage()
        #expect(model.isImageEnlarged && model.keyPlace == .image)
        // Esc returns to what was there before.
        await model.perform(.escape)
        #expect(!model.isImageEnlarged && model.isCalendarOpen && model.focus == .search)
        model.enlargeImage()
        await model.perform(.closeImage)
        #expect(!model.isImageEnlarged)

        // Enter takes the image. If it fails, the reason is visible in the list.
        model.enlargeImage()
        var written = 0
        model.onWrite = { _ in
            written += 1
            return .written
        }
        await model.perform(.primary)
        #expect(written == 1)
        model.onWrite = { _ in .failed }
        model.enlargeImage()
        await model.perform(.copy)
        #expect(!model.isImageEnlarged && model.copyProblem == .copyFailed)

        // Another item, a new opening and a text.
        model.enlargeImage()
        await model.prepareForOpening(targetIsTerminal: false)
        #expect(!model.isImageEnlarged)
        model.enlargeImage()
        await model.perform(.move(1))
        await model.waitForPreview()
        #expect(!model.isImageEnlarged)
        model.enlargeImage()
        #expect(!model.isImageEnlarged)

        // The menu of a row works also for an item that is not selected.
        let image = try #require(model.list.items.first { $0.type.kind == .image })
        let text = try #require(model.list.items.first { $0.type.kind == .text })
        #expect(model.selection == text.id)
        await model.enlargeImage(of: image.id)
        #expect(model.isImageEnlarged && model.selection == image.id)
        await model.perform(.closeImage)
        await model.enlargeImage(of: text.id)
        #expect(!model.isImageEnlarged)
    }

    // MARK: Titles

    /// The thumbnail of an image stands right after the title.
    @Test func longTitleStaysInItsPlace() async throws {
        let text = "Refund approved on December 12 for the garden order"
        let secret = NSRange(location: 7, length: 8)
        for (query, secrets) in [("", []), ("refund", []), ("order", []), ("", [secret])] as [(String, [NSRange])] {
            let title = MarkedText(text: text, secrets: secrets, words: FoundWords(query), font: .systemFont(ofSize: 13.5))
                .lineLimit(1).frame(height: 17).frame(width: 200, alignment: .leading).padding(.trailing, 60).foregroundStyle(.black)
            let host = NSHostingView(rootView: title)
            let size = NSSize(width: 260, height: 17)
            let window = NSWindow(
                contentRect: NSRect(origin: NSPoint(x: -3000, y: 0), size: size),
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.contentView = host
            window.orderFrontRegardless()
            try await settle()
            let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: image)
            let scale = CGFloat(image.pixelsWide) / size.width
            let drawn = (0..<image.pixelsWide).filter { x in
                (0..<image.pixelsHigh).contains { (image.colorAt(x: x, y: $0)?.alphaComponent ?? 0) > 0.3 }
            }
            let end = CGFloat(try #require(drawn.last)) / scale
            #expect(end > 150 && end <= 200, "\(query) \(secrets.count)")
        }
    }
}
