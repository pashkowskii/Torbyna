import AppKit
import SwiftUI
import Synchronization
import Testing
import TorbynaCore

@testable import Torbyna

/// Pictures inside a formatted text. All of them are made up, and nothing goes to the internet.
@MainActor
struct PicturesPreviewTests {
    private func png(_ width: Int, _ height: Int, _ color: NSColor = .red, hasAlpha: Bool = true) -> Data {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        color.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!
    }

    private func tag(_ data: Data, _ attributes: String = "") -> String {
        "<img src='data:image/png;base64,\(data.base64EncodedString())' \(attributes)>"
    }
    private func formats(_ html: String) throws -> ClipFormats {
        try #require(ClipFormats([[.init(type: "public.html", data: Data(html.utf8))]]))
    }

    private func formatted(_ html: String) throws -> FormattedText {
        guard case .formatted(let result) = FormattedText.read(try formats(html), text: "") else { throw CocoaError(.coderInvalidValue) }
        return result
    }

    private func facts(_ text: FormattedText) -> [String: PictureFacts] {
        text.embedded.mapValues { PictureFacts(width: $0.size.width, height: $0.size.height) }
    }

    private func pictures(_ text: NSAttributedString) -> [NSSize] {
        var result: [NSSize] = []
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            if let attachment = value as? NSTextAttachment, text.attribute(.pictureID, at: range.location, effectiveRange: nil) != nil {
                result.append(attachment.bounds.size)
            }
        }
        return result
    }

    private func wait(_ condition: () async -> Bool) async {
        for _ in 0..<500 where await !condition() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    private func makeModel(_ html: String, isConcealed: Bool = false) async throws -> (
        model: PanelModel, repository: DatabaseClipRepository, id: UUID
    ) {
        let item = ClipItem(content: .text("words"), type: ClipType(.text), lastCopiedAt: Date(), isConcealed: isConcealed)
        let repository = try DatabaseClipRepository.temporary([item])
        try await repository.setFormats(try formats(html), id: item.id)
        return (PanelModel(repository: repository, recording: .on), repository, item.id)
    }

    /// What the internet has in a test, and what was asked from it
    private final class Site: Sendable {
        private let state: Mutex<(pages: [String: Data], asked: [String])>
        init(_ pages: [String: Data]) { state = Mutex((pages, [])) }
        var asked: [String] { state.withLock(\.asked) }
        func put(_ data: Data, at name: String) { state.withLock { $0.pages[name] = data } }
        @Sendable func download(_ url: URL) async -> Data? {
            state.withLock {
                $0.asked.append(url.lastPathComponent)
                return $0.pages[url.lastPathComponent]
            }
        }
    }

    private func connect(_ model: PanelModel, _ repository: DatabaseClipRepository, _ site: Site, pause: Duration = .seconds(60))
        -> PictureLoadingService
    {
        let service = PictureLoadingService(download: site.download, pause: pause) { id in await model.picturesChanged(of: id) }
        model.onLoadPictures = { ids, downloads, isForced in
            for id in ids { await service.load(id, from: repository, downloads: downloads, isForced: isForced) }
        }
        return service
    }

    // MARK: Places and sizes

    private func layout(of text: FormattedText, width: CGFloat, _ pictures: [String: PictureFacts] = [:]) -> (
        FormattedLayout, NSAttributedString
    ) {
        let paragraphs = EditedText(text).paragraphs
        let layout = FormattedLayout(paragraphs, width: width, l10n: L10n(.english), pictures: pictures)
        return (layout, layout.text(paragraphs.indices, of: paragraphs))
    }

    @Test func sizesAreFromTheDocument() throws {
        let data = png(200, 100)
        let text = try formatted(
            "words \(tag(data))\(tag(data, "width=100"))\(tag(data, "height=20"))\(tag(data, "width=100 height=90"))\(tag(png(900, 300)))\(tag(data, "style='width:1000px'"))"
        )
        let (_, shown) = layout(of: text, width: 304, facts(text))
        #expect(
            pictures(shown) == [
                NSSize(width: 200, height: 100), NSSize(width: 100, height: 50), NSSize(width: 40, height: 20),
                NSSize(width: 100, height: 50), NSSize(width: 300, height: 100), NSSize(width: 300, height: 150)
            ]
        )
        #expect(shown.string == text.string)
        // Without a picture its mark stays.
        #expect(pictures(layout(of: text, width: 304).1).isEmpty)
    }

    @Test func picturesFitListsQuotesAndTables() throws {
        let data = tag(png(900, 300))
        let text = try formatted(
            "<ul><li>a \(data)</li></ul><blockquote>b \(data)</blockquote><table><tr><td>c</td><td>d \(data)</td></tr></table>"
        )
        let (columns, shown) = layout(of: text, width: 354, facts(text))
        let sizes = pictures(shown)
        #expect(
            sizes.count == 3 && sizes.allSatisfy { $0.width <= 354 && $0.width > 100 && abs($0.width / $0.height - 3) < 0.01 }
                && columns.width == 354
        )
        let storage = NSTextStorage(attributedString: shown)
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 364, height: CGFloat.greatestFiniteMagnitude))
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)
        storage.enumerateAttribute(.pictureID, in: NSRange(location: 0, length: storage.length)) { key, range, _ in
            guard key != nil else { return }
            let place = manager.boundingRect(
                forGlyphRange: manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil),
                in: container
            )
            #expect(place.maxX <= 360 && place.minX >= 0, "\(place)")
        }
    }

    @Test func longPicturesStayInMemoryLimits() {
        #expect(FormattedTextView.pixels(NSSize(width: 300, height: 100), scale: 2) == 768)
        let pixels = FormattedTextView.pixels(NSSize(width: 350, height: 12_000), scale: 2)
        #expect(pixels * pixels * 350 / 12_000 < 14_000_000 && pixels > 10_000)
    }

    // MARK: The view

    private func makeView(_ text: FormattedText, _ pictures: PicturesOfText) throws -> (
        window: NSWindow, host: NSHostingView<FormattedTextPreview>, view: FormattedTextView
    ) {
        let host = NSHostingView(rootView: preview(text, pictures))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 354, height: 300),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> FormattedTextView? { view as? FormattedTextView ?? view.subviews.lazy.compactMap(find).first }
        return (window, host, try #require(find(host)))
    }

    private func preview(_ text: FormattedText, _ pictures: PicturesOfText) -> FormattedTextPreview {
        FormattedTextPreview(
            text: text,
            hidden: [],
            words: FoundWords(""),
            l10n: L10n(.english),
            pictures: pictures,
            pasteboard: .withUniqueName()
        )
    }

    private func redness(_ view: NSView) throws -> Int {
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.visibleRect))
        view.cacheDisplay(in: view.visibleRect, to: rep)
        var count = 0
        for x in stride(from: 0, to: rep.pixelsWide, by: 8) {
            for y in stride(from: 0, to: rep.pixelsHigh, by: 8) {
                guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if color.redComponent > 0.8, color.greenComponent < 0.4, color.blueComponent < 0.4 { count += 1 }
            }
        }
        return count
    }

    @Test func onlyPicturesInSightAreDecoded() async throws {
        let far = png(210, 100, .blue)
        let text = try formatted("words \(tag(png(200, 100)))" + String(repeating: "<p>line</p>", count: 100) + tag(far))
        var asked: [String] = []
        var pictures = PicturesOfText(shown: ShownPictures(facts: facts(text)))
        pictures.load = { key, pixels in
            asked.append(key)
            return text.embedded[key].flatMap { PictureDecoder.image($0.data, maxPixelSize: pixels) }
        }
        let (window, host, view) = try makeView(text, pictures)
        defer { window.close() }
        #expect(try redness(view) == 0)
        await wait { !view.drawnPictures.isEmpty }
        #expect(try redness(view) > 50)
        #expect(asked == [try #require(text.pictures.first?.key)])

        // Hidden parts are never drawn again, not even for a moment.
        pictures.shown.facts[asked[0]] = PictureFacts(width: 200, height: 100, secretAreas: [.whole])
        pictures.isHidden = true
        pictures.load = { _, _ in nil }
        host.rootView = preview(text, pictures)
        host.layoutSubtreeIfNeeded()
        #expect(try redness(view) == 0)
        // A picture that cannot be decoded does not stop anything.
        await wait { !view.drawnPictures.isEmpty }
        #expect(try redness(view) == 0)
    }

    @Test func widerTextAsksForSharperPictures() async throws {
        let text = try formatted("words \(tag(png(1600, 400)))")
        var asked: [Int] = []
        var pictures = PicturesOfText(shown: ShownPictures(facts: facts(text)))
        pictures.load = { key, pixels in
            asked.append(pixels)
            return text.embedded[key].flatMap { PictureDecoder.image($0.data, maxPixelSize: pixels) }
        }
        let (window, host, view) = try makeView(text, pictures)
        defer { window.close() }
        #expect(try redness(view) == 0)
        await wait { !view.drawnPictures.isEmpty }
        let narrow = try #require(asked.first)
        // The one that is already there stays until the new one is ready.
        window.setContentSize(NSSize(width: 700, height: 300))
        host.layoutSubtreeIfNeeded()
        #expect(try redness(view) > 50)
        await wait { asked.count == 2 && (view.drawnPictures.values.first??.width ?? 0) > narrow }
        #expect(asked.count == 2 && asked[1] > narrow)
        // It is asked for only once, and a narrow text keeps it.
        for width in [700, 354] {
            window.setContentSize(NSSize(width: width, height: 300))
            host.layoutSubtreeIfNeeded()
            #expect(try redness(view) > 50)
            try await settle()
        }
        #expect(asked.count == 2)
    }

    /// A black drawing without a back would disappear on the dark panel.
    @Test func seeThroughImagesAreOnWhite() async throws {
        let image = png(400, 300, .clear)
        let model = PanelModel(repository: try DatabaseClipRepository.temporary([]), recording: .on)
        let id = try #require(try await model.repository?.add(ClipCapture(.image(image), date: Date()), limits: .unlimited))
        guard case .image(let info) = try await model.repository?.item(id).content else { throw CocoaError(.fileNoSuchFile) }
        func whiteness(_ view: some View) async throws -> CGFloat {
            let host = NSHostingView(rootView: view.frame(width: 44, height: 28))
            let window = NSWindow(
                contentRect: NSRect(x: -3000, y: 0, width: 44, height: 28),
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = host
            window.orderFrontRegardless()
            func middle() throws -> CGFloat {
                let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                return rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)?.usingColorSpace(.sRGB).map {
                    $0.redComponent * $0.alphaComponent
                } ?? 0
            }
            for _ in 0..<60 where try middle() < 0.9 { try await Task.sleep(for: .milliseconds(50)) }
            return try middle()
        }
        #expect(try await whiteness(RowThumbnail(model: model, id: id, hiddenAreas: [])) > 0.9)
        #expect(try await whiteness(ImagePreview(model: model, id: id, info: info, areas: [], isHidden: false)) > 0.9)
    }

    @Test func newPicturesDoNotMoveTheText() async throws {
        let text = try formatted("words \(tag(png(300, 280)))" + (0..<100).map { "<p>line \($0)</p>" }.joined())
        let (window, host, view) = try makeView(text, PicturesOfText())
        defer { window.close() }
        let scroll = try #require(view.enclosingScrollView)
        let manager = try #require(view.layoutManager)
        let word = (view.string as NSString).range(of: "line 40\n")
        func place() -> CGFloat {
            manager.boundingRect(
                forGlyphRange: manager.glyphRange(forCharacterRange: word, actualCharacterRange: nil),
                in: view.textContainer!
            ).minY + view.textContainerOrigin.y - scroll.contentView.bounds.minY
        }
        view.scrollRangeToVisible(NSRange(location: view.string.utf16.count, length: 0))
        view.scrollRangeToVisible(word)
        let before = place()
        let start = scroll.contentView.bounds.minY
        #expect(start > 100)
        host.rootView = preview(text, PicturesOfText(shown: ShownPictures(facts: facts(text))))
        host.layoutSubtreeIfNeeded()
        #expect(abs(place() - before) < 2 && scroll.contentView.bounds.minY > start + 200)
    }

    @Test func textStartsAtItsBeginning() async throws {
        let title = NSMutableAttributedString(string: "Title\n", attributes: [.font: NSFont.boldSystemFont(ofSize: 22)])
        for size in [(900, 500), (480, 240)] {
            let attachment = NSTextAttachment()
            attachment.fileWrapper = FileWrapper(regularFileWithContents: png(size.0, size.1))
            attachment.fileWrapper?.preferredFilename = "picture.png"
            title.append(NSAttributedString(attachment: attachment))
            title.append(NSAttributedString(string: "\nwords\n"))
        }
        let data = try #require(title.rtfd(from: NSRange(location: 0, length: title.length), documentAttributes: [:]))
        guard
            case .formatted(let text) = FormattedText.read(
                try #require(ClipFormats([[.init(type: "com.apple.flat-rtfd", data: data)]])),
                text: ""
            )
        else { throw CocoaError(.coderInvalidValue) }
        // One view shows texts one after another.
        let (window, host, view) = try makeView(try formatted("<b>short</b>"), PicturesOfText())
        defer { window.close() }
        host.rootView = preview(text, PicturesOfText(shown: ShownPictures(facts: facts(text))))
        for _ in 0..<5 {
            host.layoutSubtreeIfNeeded()
            view.layoutManager?.ensureLayout(for: view.textContainer!)
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(view.enclosingScrollView?.contentView.bounds.minY == 0 && view.frame.height > 300)
    }

    // MARK: The model

    @Test func ownPicturesNeedNoInternet() async throws {
        let (model, repository, id) = try await makeModel("words \(tag(png(200, 100)))")
        let site = Site([:])
        let service = connect(model, repository, site)
        await model.prepareForOpening(targetIsTerminal: false)
        #expect(model.shownPictures.facts.count == 1 && model.picturesNote == nil && !model.shownPictures.hasMissing)
        await service.load(id, from: repository, downloads: true)
        await wait { !model.shownPictures.isIncomplete }
        #expect(site.asked.isEmpty && !model.shownPictures.isIncomplete)
        let key = try #require(model.shownPictures.facts.keys.first)
        #expect(await model.picture(key, maxPixelSize: 512)?.width == 200)

        model.enlargePicture("another")
        #expect(!model.isImageEnlarged)
        model.enlargePicture(key)
        #expect(model.isImageEnlarged && model.enlargedPicture == key && model.keyPlace == .image)
        await model.perform(.closeImage)
        #expect(!model.isImageEnlarged)
    }

    @Test func linkedPicturesComeByThemselves() async throws {
        let (model, repository, id) = try await makeModel(
            "words <img src='https://example.org/a.png'><img src='https://example.org/b.png'>"
        )
        let site = Site(["a.png": png(200, 100)])
        let service = connect(model, repository, site)
        await model.prepareForOpening(targetIsTerminal: false)
        #expect(model.picturesNote == nil)
        await wait { model.shownPictures.facts.count == 1 }
        #expect(Set(site.asked) == ["a.png", "b.png"] && model.shownPictures.hasMissing && model.picturesNote == nil)
        // The site is not asked again at once for what it does not have, and never for what is saved.
        await service.load(id, from: repository, downloads: true)
        await model.historyChanged()
        #expect(site.asked.count == 2)
        await service.load(id, from: repository, downloads: true, isForced: true)
        #expect(site.asked.count == 3 && site.asked.last == "b.png")
        // The pasted formats stay as they were.
        #expect(
            try await repository.formats(id) == formats("words <img src='https://example.org/a.png'><img src='https://example.org/b.png'>")
        )
    }

    @Test func buttonLoadsIfTheSettingIsOff() async throws {
        let (model, repository, _) = try await makeModel("words <img src='https://example.org/a.png'>")
        let site = Site([:])
        let service = connect(model, repository, site)
        model.settings.loadsPictures = false
        await model.prepareForOpening(targetIsTerminal: false)
        try await Task.sleep(for: .milliseconds(50))
        #expect(site.asked.isEmpty && model.picturesNote == .offer)
        await model.loadPictures()
        #expect(site.asked.count == 1 && model.picturesNote == .failed)
        site.put(png(200, 100), at: "a.png")
        await model.loadPictures()
        #expect(site.asked.count == 2 && model.picturesNote == nil && model.shownPictures.facts.count == 1)
        withExtendedLifetime(service) {}
    }

    @Test func passwordManagersAreNeverFollowed() async throws {
        let (model, repository, _) = try await makeModel(
            "words <img src='https://example.org/a.png'>\(tag(png(200, 100)))",
            isConcealed: true
        )
        let site = Site(["a.png": png(210, 100)])
        let service = connect(model, repository, site)
        await model.prepareForOpening(targetIsTerminal: false)
        await wait { !model.shownPictures.facts.isEmpty }
        try await Task.sleep(for: .milliseconds(50))
        #expect(site.asked.isEmpty && model.picturesNote == .offer)
        #expect(model.shownPictures.facts.values.map(\.secretAreas) == [[.whole]] && model.shown?.hasSecrets == true)
        withExtendedLifetime(service) {}
    }

    @Test func passwordsOnPicturesAreHidden() async throws {
        let (model, repository, id) = try await makeModel("words \(tag(png(200, 100)))")
        _ = try await repository.findPictures(id)
        let reading = TextReadingService(
            .pictures { _ in RecognizedText(text: "", secretAreas: [.whole]) },
            isEnabled: { true },
            onChange: { await model.picturesChanged() }
        )
        await model.prepareForOpening(targetIsTerminal: false)
        #expect(model.shown?.hasSecrets == false)
        reading.start(repository)
        await wait { model.shown?.hasSecrets == true }
        #expect(model.shown?.hasSecrets == true && model.picturesOfText.isHidden)
        let key = try #require(model.shownPictures.facts.keys.first)
        let hidden = await model.picture(key, maxPixelSize: 512)
        model.showsSecrets = true
        let whole = await model.picture(key, maxPixelSize: 512)
        #expect(hidden != nil && whole != nil && hidden !== whole && !model.picturesOfText.isHidden)
    }

    @Test func severalTextsShowTheirPictures() async throws {
        let first = ClipItem(content: .text("one"), type: ClipType(.text), lastCopiedAt: Date())
        let second = ClipItem(content: .text("two"), type: ClipType(.text), lastCopiedAt: Date() - 5)
        let repository = try DatabaseClipRepository.temporary([first, second])
        try await repository.setFormats(try formats("one \(tag(png(200, 100)))"), id: first.id)
        try await repository.setFormats(try formats("two <img src='https://example.org/a.png'>"), id: second.id)
        let model = PanelModel(repository: repository, recording: .on)
        let service = connect(model, repository, Site(["a.png": png(90, 90)]))
        await model.prepareForOpening(targetIsTerminal: false)
        model.select(first.id)
        model.addToChoice(second.id)
        await model.waitForPreview()
        await wait { model.shownGroup?.pictures.facts.count == 2 }
        #expect(model.shownGroup?.pictures.facts.count == 2)
        for key in model.shownPictures.facts.keys { #expect(await model.picture(key, maxPixelSize: 256) != nil) }
        withExtendedLifetime(service) {}
    }

    @Test func settingIsSavedAndOnAtFirst() throws {
        let name = temporarySuite()
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(PanelSettings.load(from: defaults).loadsPictures)
        PanelSettings(loadsPictures: false).save(to: defaults)
        #expect(!PanelSettings.load(from: defaults).loadsPictures)
    }

    @Test func manyPicturesComeInParts() async throws {
        let html = "words " + (0..<130).map { "<img src='https://example.org/\($0).png'>" }.joined()
        let (model, repository, id) = try await makeModel(html)
        let running = Mutex((now: 0, most: 0, all: 0))
        let data = png(100, 100)
        let service = PictureLoadingService(download: { _ in
            running.withLock {
                ($0.now, $0.all) = ($0.now + 1, $0.all + 1)
                $0.most = max($0.most, $0.now)
            }
            try? await Task.sleep(for: .milliseconds(2))
            running.withLock { $0.now -= 1 }
            return data
        }) { _ in }
        // The same work asked twice is done once.
        async let first: Void = service.load(id, from: repository, downloads: true)
        async let second: Void = service.load(id, from: repository, downloads: true)
        _ = await (first, second)
        #expect(running.withLock(\.all) == 100 && running.withLock(\.most) <= 4)
        #expect(try await repository.pictures(id).count == 100)
        withExtendedLifetime(model) {}
    }
}
