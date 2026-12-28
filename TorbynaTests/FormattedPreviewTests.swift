import AppKit
import SwiftUI
import Testing
import TorbynaCore

@testable import Torbyna

/// The view of a formatted text. All texts are made up.
@MainActor
struct FormattedPreviewTests {
    private let now = Date()

    private func formats(_ html: String) throws -> ClipFormats {
        try #require(ClipFormats([[.init(type: "public.html", data: Data(html.utf8))]]))
    }

    private func formatted(_ html: String, text: String = "") throws -> FormattedText {
        guard case .formatted(let result) = FormattedText.read(try formats(html), text: text) else { throw CocoaError(.coderInvalidValue) }
        return result
    }

    private func makeView(
        _ text: FormattedText,
        hidden: [NSRange] = [],
        isConcealed: Bool = false,
        words: String = "",
        size: NSSize = NSSize(width: 354, height: 300)
    ) throws -> (window: NSWindow, view: FormattedTextView) {
        let host = NSHostingView(
            rootView: FormattedTextPreview(
                text: text,
                hidden: hidden,
                words: FoundWords(words),
                l10n: L10n(.english),
                pasteboard: .withUniqueName(),
                isConcealed: isConcealed
            )
        )
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> FormattedTextView? { view as? FormattedTextView ?? view.subviews.lazy.compactMap(find).first }
        return (window, try #require(find(host)))
    }

    private func makeModel(_ item: ClipItem, _ html: String) async throws -> PanelModel {
        let repository = try DatabaseClipRepository.temporary([item])
        try await repository.setFormats(try formats(html), id: item.id)
        let model = PanelModel(repository: repository, recording: .on)
        await model.prepareForOpening(targetIsTerminal: false)
        return model
    }

    private func isFormatted(_ model: PanelModel) -> Bool { if case .text = model.formatting { true } else { false } }

    // MARK: The view and what is pasted

    @Test func stylesAreShownAndPasted() async throws {
        let item = ClipItem(content: .text("bold word"), type: ClipType(.text), lastCopiedAt: now)
        let html = "<b>bold</b> word"
        let model = try await makeModel(item, html)
        #expect(isFormatted(model) && model.showsFormatting && model.offersPlain)
        var written: [ClipFormats] = []
        var plain: [ClipCapture.Payload] = []
        model.onWriteFormats = {
            written.append($0)
            return .written
        }
        model.onWrite = {
            plain.append($0)
            return .written
        }
        await model.choose(item.id, .copy)
        #expect(written == [try formats(html)] && plain.isEmpty)
        await model.choose(item.id, .copy, isPlain: true)
        #expect(written.count == 1 && plain == [.text("bold word")])
    }

    /// The choice is not saved. A document must not lose its styles because of it.
    @Test func savedChoiceIsNotUsed() async throws {
        let name = temporarySuite()
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(false, forKey: "showsFormatting")
        let model = try await makeModel(ClipItem(content: .text("bold word"), type: ClipType(.text), lastCopiedAt: now), "<b>bold</b> word")
        model.settings = .load(from: defaults)
        #expect(model.settings == PanelSettings() && model.showsFormatting)
    }

    @Test func editingKeepsTheStyles() async throws {
        let item = ClipItem(content: .text("bold word"), type: ClipType(.text), lastCopiedAt: now)
        let model = try await makeModel(item, "<b>bold</b> word")
        await model.startEditing(item.id)
        #expect(model.showsFormatting && isFormatted(model) && !model.offersPlain)
        // The picker over the text does not change it, and nothing remains of it later.
        await model.openPicker(item.id)
        #expect(model.isEditing && model.showsFormatting)
        await model.perform(.escape)
        #expect(model.focus == .text)
        // "Done" leaves the text like Esc.
        model.leaveText()
        #expect(model.showsFormatting && model.offersPlain && model.focus == .list)
    }

    @Test func codeKeepsItsOwnColors() async throws {
        let code = ClipItem(content: .text("let a = 1"), type: .code(nil), lastCopiedAt: now)
        #expect(try await makeModel(code, "<pre><b>let</b> a = 1</pre>").formatting == .none)
        // A page about code is a document, although its text looks like code.
        guard case .text = try await makeModel(code, "<h1>How to begin</h1><p>Write this in a new file:</p><pre>let a = 1</pre>").formatting
        else {
            Issue.record("not formatted")
            return
        }
        #expect(try await makeModel(code, "<pre>" + String(repeating: "let a = 1\n", count: 7_000) + "</pre>").formatting == .none)
        let text = ClipItem(content: .text("plain"), type: ClipType(.text), lastCopiedAt: now)
        #expect(try await makeModel(text, "<span>plain</span>").formatting == .none)
        #expect(
            try await makeModel(text, "<table>" + String(repeating: "<tr><td>a<td>b", count: 2_000) + "</table>").formatting == .tooLarge
        )
    }

    // MARK: Passwords, words and copying

    @Test func passwordsInFormattedTextAreHidden() async throws {
        let plain = "Password:\ttulip-Garden7"
        let item = ClipItem(content: .text(plain), type: ClipType(.text), lastCopiedAt: now)
        let model = try await makeModel(item, "<table><tr><td>Password:</td><td><b>tulip</b>-Garden7</td></tr></table>")
        guard case .text(let text, let secrets) = model.formatting else {
            Issue.record("not formatted")
            return
        }
        #expect(model.shown?.hasSecrets == true && secrets.map { (text.string as NSString).substring(with: $0) } == ["tulip-Garden7"])
        let (window, view) = try makeView(text, hidden: secrets)
        withExtendedLifetime(window) {}
        #expect(view.hiddenRanges == secrets && view.accessibilityValue() == "Password:\n•••••••••••••\n")
    }

    /// The address of a link is not blurred in its hint, so there is no hint.
    @Test func hintOfALinkNeverShowsAToken() throws {
        let (_, view) = try makeView(
            formatted(#"<a href="https://example.org/a">one</a> <a href="https://example.org/?token=xK4tulip9Zq81mmA0">two</a>"#)
        )
        #expect(view.textStorage?.attribute(.toolTip, at: 0, effectiveRange: nil) as? String == "https://example.org/a")
        #expect(view.textStorage?.attribute(.toolTip, at: 4, effectiveRange: nil) == nil)
        // In a confidential copy the whole address is hidden.
        let (_, concealed) = try makeView(formatted(#"<a href="https://example.org/a">one</a>"#), isConcealed: true)
        #expect(concealed.textStorage?.attribute(.toolTip, at: 0, effectiveRange: nil) == nil)
        // A link is only shown, a click must not open it.
        #expect(view.textStorage?.attribute(.link, at: 0, effectiveRange: nil) == nil)
    }

    @Test func foundWordsAreMarkedAndShown() throws {
        let long = String(repeating: "<p>filler</p>", count: 200)
        let (window, view) = try makeView(
            formatted("<ol><li>one</li></ol>\(long)<table><tr><td>a</td><td>Needle 1</td></tr></table>"),
            words: "needle"
        )
        #expect(view.marks.map { (view.string as NSString).substring(with: $0) } == ["Needle"])
        #expect(view.visibleRect.minY > 500)
        // The width changes with the sidebar. The marks stay.
        window.setContentSize(NSSize(width: 560, height: 300))
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(view.marks.count == 1)
        let color = view.layoutManager?.temporaryAttribute(.foregroundColor, atCharacterIndex: view.marks[0].location, effectiveRange: nil)
        #expect(color != nil)
        // The number of a list item is not a part of the text.
        let (_, numbers) = try makeView(formatted("<ol><li>one 1</li></ol>"), words: "1")
        #expect(numbers.marks == [NSRange(location: 7, length: 1)])
    }

    @Test func selectionIsCopiedAsPlainText() throws {
        let (_, view) = try makeView(
            formatted(
                #"<p>one <b>two</b><img src="https://example.org/a.png" alt="Office"></p><table><tr><td>a</td><td>b</td></tr><tr><td>c</td><td>d</td></tr></table>"#
            )
        )
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        view.selectAll(nil)
        #expect(view.writeSelection(to: pasteboard, types: view.writablePasteboardTypes))
        #expect(pasteboard.string(forType: .string) == "one two\na\tb\nc\td" && pasteboard.data(forType: .rtf) == nil && !view.isEditable)
        #expect(
            view.accessibilityAttributedString(for: NSRange(location: 0, length: 9))?.attribute(
                .accessibilityCustomText,
                at: 7,
                effectiveRange: nil
            ) as? String == "Office · example.org"
        )
    }

    // MARK: Layout

    @Test func wideTableScrollsAndTextStaysInSight() throws {
        let cells = String(repeating: "<td>Internationalization</td>", count: 9)
        let words = String(repeating: "word ", count: 40)
        let (_, view) = try makeView(formatted("<p>\(words)</p><table><tr>\(cells)</tr></table>"))
        #expect(view.frame.width > 1_000)
        let manager = try #require(view.layoutManager)
        manager.ensureLayout(for: try #require(view.textContainer))
        var right: CGFloat = 0
        manager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: 200)) { _, used, _, _, _ in right = max(right, used.maxX)
        }
        #expect(right <= 354)
        let (_, narrow) = try makeView(formatted("<table><tr><td>a</td><td>b</td></tr></table>"))
        #expect(narrow.frame.width <= 354)
    }

    @Test func textTakesTheWholeWidth() throws {
        let (window, view) = try makeView(formatted("<p><b>word</b> " + String(repeating: "word ", count: 200) + "</p>"))
        func right() throws -> CGFloat {
            let manager = try #require(view.layoutManager)
            let container = try #require(view.textContainer)
            manager.ensureLayout(for: container)
            return manager.usedRect(for: container).maxX
        }
        #expect(try (290...354).contains(right()))
        window.setContentSize(NSSize(width: 560, height: 300))
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(try (490...560).contains(right()))
        #expect(view.visibleRect.minY == 0)
    }

    @Test func unusualTextsAreDrawn() throws {
        for html in [
            "<hr>text", "<table><tr><td></td><td>a</td></tr></table>", "<ul><li></li><li><pre>a\n\nb</pre></li></ul>",
            "<blockquote><blockquote>a<table><tr><td>b<td>c</table></blockquote></blockquote>",
            "<table><tr><td rowspan=5 colspan=3>a</td></tr><tr><td>b</td></tr></table><pre>c</pre><table><tr><td><pre>d</pre><td><blockquote>e</blockquote></table>",
            "<h1><img src=a></h1>",
            "<p style='text-align:right'>a <code>b</code> <mark>שלום</mark></p>"
        ] {
            let text = try formatted(html)
            let (_, view) = try makeView(text, words: "a")
            #expect(view.string == text.string)
            let image = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: image)
        }
    }

    // MARK: Network

    /// Everything points at a port of this Mac, and nobody comes there.
    @Test func nothingIsLoaded() async throws {
        let server = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(server) }
        var address = sockaddr_in()
        (address.sin_family, address.sin_addr.s_addr, address.sin_len) = (
            sa_family_t(AF_INET), inet_addr("127.0.0.1"), UInt8(MemoryLayout<sockaddr_in>.size)
        )
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let isReady = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(server, $0, length) == 0 && listen(server, 5) == 0 && getsockname(server, $0, &length) == 0
            }
        }
        try #require(isReady && fcntl(server, F_SETFL, O_NONBLOCK) == 0)
        let site = "http://127.0.0.1:\(UInt16(bigEndian: address.sin_port))"
        let html =
            #"<link rel=stylesheet href="\#(site)/a.css"><style>@import url(\#(site)/b.css); p{background:url(\#(site)/c.png)}</style><script src="\#(site)/d.js"></script><p>text <img src="\#(site)/e.png" srcset="\#(site)/f.png 2x"><iframe src="\#(site)/g"></iframe><a href="\#(site)/h">link</a></p>"#
        let rtf =
            #"{\rtf1 {\b text} {\field{\*\fldinst INCLUDEPICTURE "\#(site)/i.png" \\d}{\fldrslt x}}{\field{\*\fldinst HYPERLINK "\#(site)/j"}{\fldrslt link}}}"#
        for entry in [ClipFormats.Entry(type: "public.html", data: Data(html.utf8)), .init(type: "public.rtf", data: Data(rtf.utf8))] {
            guard case .formatted(let text) = FormattedText.read(try #require(ClipFormats([[entry]])), text: "text") else {
                Issue.record("not formatted")
                continue
            }
            let (window, view) = try makeView(text)
            view.cacheDisplay(in: view.bounds, to: try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds)))
            try await settle(.milliseconds(300))
            withExtendedLifetime(window) {}
        }
        #expect(accept(server, nil, nil) == -1 && errno == EWOULDBLOCK)
    }
}
