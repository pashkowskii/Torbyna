import AppKit
import SwiftUI
import Testing
import TorbynaCore

@testable import Torbyna

/// All values are made up.
@MainActor
struct SecretsTests {
    private let text = "DB_HOST=localhost\nDB_PASSWORD=sunflower\nAPI_TOKEN=abcd-1234\n"

    private func makeField(_ text: String, _ secrets: ExactTextView.Secrets = .hidden, onEdit: ((String) -> Void)? = { _ in }) throws -> (
        NSHostingView<ExactTextView>, CodeTextView
    ) {
        let host = NSHostingView(
            rootView: ExactTextView(
                text: text,
                isMonospaced: true,
                label: "",
                secrets: secrets,
                onEdit: onEdit,
                pasteboard: .withUniqueName()
            )
        )
        host.frame = NSRect(x: 0, y: 0, width: 400, height: 200)
        host.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> CodeTextView? { view as? CodeTextView ?? view.subviews.lazy.compactMap(find).first }
        return (host, try #require(find(host)))
    }

    private func hidden(_ field: CodeTextView) -> [String] {
        var parts: [String] = []
        field.textStorage?.enumerateAttribute(.secret, in: NSRange(location: 0, length: field.string.utf16.count)) { value, range, _ in
            if value != nil { parts.append((field.string as NSString).substring(with: range)) }
        }
        return parts
    }

    private func picture(_ field: NSView) throws -> Data {
        let image = try #require(field.bitmapImageRepForCachingDisplay(in: field.bounds))
        field.cacheDisplay(in: field.bounds, to: image)
        return try #require(image.tiffRepresentation)
    }

    @Test func onlyThePictureChanges() throws {
        let (host, field) = try makeField(text)
        #expect(hidden(field) == ["sunflower", "abcd-1234"] && field.string == text)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        field.selectAll(nil)
        #expect(field.writeSelection(to: pasteboard, types: field.writablePasteboardTypes) && pasteboard.string(forType: .string) == text)

        host.rootView = ExactTextView(
            text: text,
            isMonospaced: true,
            label: "",
            secrets: .shown,
            onEdit: { _ in },
            pasteboard: .withUniqueName()
        )
        host.layoutSubtreeIfNeeded()
        #expect(hidden(field).isEmpty && field.string == text)
    }

    /// Two passwords of the same length give the same picture, so nothing can be guessed from it.
    @Test func pictureDoesNotDependOnTheSecret() throws {
        let first = try picture(makeField("PASSWORD=sunflower").1)
        let second = try picture(makeField("PASSWORD=wwwwiiii1").1)
        #expect(first == second)
        #expect(try picture(makeField("PASSWORD=sunflower", .shown).1) != first)
    }

    @Test func confidentialCopyIsHiddenWhole() throws {
        #expect(try hidden(makeField("just words", .allHidden).1) == ["just words"])
        #expect(try hidden(makeField("just words").1).isEmpty)
    }

    @Test func screenReadersGetDots() throws {
        let (_, field) = try makeField(text)
        #expect(field.accessibilityValue() == "DB_HOST=localhost\nDB_PASSWORD=•••••••••\nAPI_TOKEN=•••••••••\n")
        #expect(field.accessibilityString(for: NSRange(location: 27, length: 6)) == "RD=•••")
        field.setSelectedRange(NSRange(location: 30, length: 9))
        #expect(field.accessibilitySelectedText() == "•••••••••")
    }

    /// The blurred value in a moved line was not touched.
    @Test func movingLinesOfCodeIsOneStep() throws {
        let text = "a {\n  DB_PASSWORD=made-up-Pa55word\n  b\n}"
        let (host, field) = try makeField(text)
        let before = hidden(field)
        let window = NSWindow(
            contentRect: NSRect(x: -3000, y: 0, width: 300, height: 200),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = host
        #expect(!before.isEmpty)
        let lines = (text as NSString).range(of: "  DB_PASSWORD=made-up-Pa55word\n  b\n")
        field.setSelectedRange(lines)
        field.insertTab(nil)
        #expect(field.string == "a {\n    DB_PASSWORD=made-up-Pa55word\n    b\n}" && hidden(field) == before)
        field.insertTab(nil)
        field.insertBacktab(nil)
        field.insertBacktab(nil)
        #expect(field.string == text && hidden(field) == before)
        field.insertTab(nil)
        let moved = field.selectedRange()
        field.undoManager?.undo()
        #expect(field.string == text && field.selectedRange() == lines)
        field.undoManager?.redo()
        #expect(field.string != text && field.selectedRange() == moved)
        field.undoManager?.undo()
        #expect(field.string == text && field.selectedRange() == lines)
    }

    @Test func editingShowsOnlyThatValue() throws {
        var edited = ""
        let (_, field) = try makeField(text) { edited = $0 }
        field.setSelectedRange(NSRange(location: 3, length: 0))
        field.insertText("x", replacementRange: field.selectedRange())
        #expect(hidden(field) == ["sunflower", "abcd-1234"])
        field.setSelectedRange(NSRange(location: 40, length: 0))
        field.insertText("7", replacementRange: field.selectedRange())
        #expect(hidden(field) == ["abcd-1234"] && edited.contains("DB_PASSWORD=sunflower7\n"))
        field.undoManager?.undo()
        #expect(hidden(field) == ["abcd-1234"])
    }

    /// The panel opens before a very long text is checked, and nothing of it is visible until then.
    @Test func panelDoesNotWaitForALongText() async throws {
        let long = String(repeating: "one more line\n", count: PanelModel.longText / 10) + text
        let items = [long, "a note"].enumerated().map {
            ClipItem(content: .text($1), type: ClipType(.text), lastCopiedAt: Date(timeIntervalSinceNow: Double(-$0)))
        }
        let model = PanelModel(repository: try DatabaseClipRepository.temporary(items), recording: .on)
        await model.prepareForOpening(targetIsTerminal: false)
        #expect(model.selection == items[0].id && model.shown == nil)
        await model.waitForPreview()
        #expect(model.shown?.item.id == items[0].id && model.shown?.secrets.count == 2)
        // Another item takes its place at once, and the late check does not come back.
        model.select(items[1].id)
        await model.waitForPreview()
        model.select(items[0].id)
        // All tests run at the same time, so this may take longer than in the app.
        for _ in 0..<1000 where model.shown?.item.id == items[1].id { try await Task.sleep(for: .milliseconds(5)) }
        #expect(model.shown?.item.id != items[1].id)
        model.select(items[1].id)
        await model.waitForPreview()
        #expect(model.shown?.item.id == items[1].id)
    }

    @Test func modelHidesAgainAfterAnotherSelection() async throws {
        let items = [text, "a note"].map { ClipItem(content: .text($0), type: ClipType(.text), lastCopiedAt: Date()) }
        let model = PanelModel(repository: try DatabaseClipRepository.temporary(items), recording: .on)
        await model.prepareForOpening(targetIsTerminal: false)
        func show(_ index: Int) async {
            model.select(items[index].id)
            await model.waitForPreview()
        }
        await show(0)
        #expect(model.shown?.hasSecrets == true && !model.showsSecrets && model.settings.hidesSecrets)
        model.showsSecrets = true
        // A new copy in the background changes nothing, another selection hides again.
        await model.historyChanged()
        #expect(model.showsSecrets)
        await show(1)
        #expect(model.shown?.hasSecrets == false && !model.showsSecrets)
        await show(0)
        #expect(model.shown?.hasSecrets == true && !model.showsSecrets)
        model.showsSecrets = true
        await model.prepareForOpening(targetIsTerminal: false)
        #expect(!model.showsSecrets)
        await show(0)
        // The real text is pasted.
        var written: [ClipCapture.Payload] = []
        model.onWrite = {
            written.append($0)
            return .written
        }
        await model.perform(.copy)
        #expect(written == [.text(text)])
    }

    @Test func voiceOverTitle() {
        let row = ClipSummary(ClipItem(content: .text("token=abcd-1234 password=q1w2e3r4"), type: ClipType(.text), lastCopiedAt: Date()))
        let l10n = L10n(.english)
        #expect(row.spokenTitle(l10n, hidesSecrets: true) == "token=hidden password=hidden")
        #expect(row.spokenTitle(l10n, hidesSecrets: false) == row.snippet)
    }

    @Test func settingIsOnAtFirstAndIsSaved() throws {
        let name = temporarySuite()
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(PanelSettings.load(from: defaults).hidesSecrets)
        PanelSettings(hidesSecrets: false).save(to: defaults)
        #expect(!PanelSettings.load(from: defaults).hidesSecrets)
    }

    // MARK: Images

    /// Made-up text on a plain background.
    private func screenshot(_ text: String, dark: Bool = false) throws -> CGImage {
        let rep = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: 400,
                pixelsHigh: 100,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            )
        )
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        (dark ? NSColor.black : .white).setFill()
        NSRect(x: 0, y: 0, width: 400, height: 100).fill()
        (text as NSString).draw(
            at: NSPoint(x: 100, y: 40),
            withAttributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 20, weight: .regular), .foregroundColor: dark ? NSColor.white : .black
            ]
        )
        NSGraphicsContext.restoreGraphicsState()
        return try #require(rep.cgImage)
    }

    private func bytes(_ image: CGImage?) throws -> Data {
        let image = try #require(image)
        return try #require(NSBitmapImageRep(cgImage: image).tiffRepresentation)
    }

    /// Different secrets in the same place give the same picture, and the rest of the picture stays.
    @Test(arguments: [false, true]) func hiddenPartOfImageDoesNotDependOnTheSecret(dark: Bool) throws {
        let area = ImageArea(x: 0.24, y: 0.3, width: 0.36, height: 0.32)
        let first = try screenshot("sunflower", dark: dark)
        let second = try screenshot("wwwwiiii1", dark: dark)
        let hidden = BlurredImage.hide([area], in: first)
        #expect(try bytes(hidden) == bytes(BlurredImage.hide([area], in: second)))
        #expect(try bytes(hidden) != bytes(BlurredImage.hide([ImageArea(x: 0, y: 0, width: 0.1, height: 0.1)], in: first)))
        #expect(BlurredImage.hide([], in: first) === first)
        let top = CGRect(x: 0, y: 0, width: 400, height: 20)
        #expect(
            try bytes(hidden?.cropping(to: top))
                == bytes(BlurredImage.hide([ImageArea(x: 0.9, y: 0.9, width: 0.05, height: 0.05)], in: first)?.cropping(to: top))
        )
    }

    @Test func areasAtTheEdgeAndTinyOnesAreSafe() throws {
        let image = try screenshot("sunflower")
        for area in [
            ImageArea.whole, ImageArea(x: 0, y: 0, width: 0.001, height: 0.001), ImageArea(x: 0.99, y: 0.9, width: 0.5, height: 0.5),
            ImageArea(x: 2, y: 2, width: 1, height: 1), ImageArea(x: 0.5, y: 0, width: 0.02, height: 1)
        ] {
            let hidden = try #require(BlurredImage.hide([area], in: image))
            #expect(hidden.width == 400 && hidden.height == 100)
        }
    }

    @Test func openPreviewLearnsAboutSecretsInImage() async throws {
        let repository = try DatabaseClipRepository.temporary()
        let picture = NSBitmapImageRep(cgImage: try screenshot("sunflower"))
        let data = try #require(picture.representation(using: .png, properties: [:]))
        let id = try #require(await repository.add(ClipCapture(.image(data)), limits: .unlimited))
        let model = PanelModel(repository: repository, recording: .on)
        await model.prepareForOpening(targetIsTerminal: false)
        #expect(model.shown?.hasSecrets == false)
        let area = ImageArea(x: 0.24, y: 0.3, width: 0.36, height: 0.32)
        try await repository.saveImageText("made up", secretAreas: [area], for: #require(await repository.nextUnreadImage()))
        await model.foundTextChanged()
        #expect(model.shown?.hasSecrets == true && model.shown?.item.hiddenAreas == [area] && model.list.items.first?.hiddenAreas == [area])
        let images = try #require(await model.images.preview(id, hiding: [area]))
        #expect(try bytes(images.image) != bytes(images.hidden))
        // The original is pasted.
        var written: [ClipCapture.Payload] = []
        model.onWrite = {
            written.append($0)
            return .written
        }
        await model.choose(id, .copy)
        #expect(written == [.image(data)])
    }
}
