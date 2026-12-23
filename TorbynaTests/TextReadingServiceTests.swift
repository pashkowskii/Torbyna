import AppKit
import TorbynaCore
import Testing
@testable import Torbyna

@MainActor
struct TextReadingServiceTests {
    /// Made-up pictures that differ by size.
    private func image(_ width: Int) -> Data {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: 10, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )!
        return rep.representation(using: .png, properties: [:])!
    }

    private func wait(_ condition: () async -> Bool) async {
        for _ in 0..<500 where await !condition() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    private func count(_ text: String, _ repository: DatabaseClipRepository) async -> Int {
        (try? await repository.list(ClipQuery(text: text), after: nil, limit: 50).total) ?? -1
    }

    @Test func readsSavedAndNewImagesAndForgetsThem() async throws {
        let repository = try DatabaseClipRepository.temporary()
        for width in 11...13 { try await repository.add(ClipCapture(.image(image(width))), limits: .unlimited) }
        let settings = Settings()
        // One picture cannot be read. The others must not wait for it.
        let broken = image(12)
        let service = TextReadingService(.images { data in
            if data == broken { throw CocoaError(.fileReadCorruptFile) }
            return RecognizedText(text: "made-up words")
        }, isEnabled: { settings.isOn }, onChange: { settings.changes += 1 })

        service.start(repository)
        await wait { settings.isOn = false; return true }
        await service.settingChanged(repository)
        #expect(await count("made-up", repository) == 0)

        settings.isOn = true
        await service.settingChanged(repository)
        await wait { await count("made-up", repository) == 2 }
        #expect(await count("made-up", repository) == 2)
        try await repository.add(ClipCapture(.image(image(14))), limits: .unlimited)
        service.start(repository)
        await wait { await count("made-up", repository) == 3 }
        #expect(await count("made-up", repository) == 3)
        #expect(settings.changes > 0)

        settings.isOn = false
        await service.settingChanged(repository)
        #expect(await count("made-up", repository) == 0)
        service.start(repository)
        try await Task.sleep(for: .milliseconds(50))
        #expect(await count("made-up", repository) == 0)
    }

    @Test func previewShowsTextAndCopiesOnlyIt() async throws {
        let repository = try DatabaseClipRepository.temporary()
        let id = try #require(await repository.add(ClipCapture(.image(image(20))), limits: .unlimited))
        let model = PanelModel(repository: repository, recording: .on)
        await model.prepareForOpening(targetIsTerminal: false)
        await model.open(.preview(id))
        #expect(model.openedItem?.imageText == nil)
        try await repository.saveImageText("made-up words\nsecond line", for: #require(await repository.nextUnreadImage()))
        await model.foundTextChanged()
        let item = try #require(model.openedItem)
        #expect(item.imageText == "made-up words\nsecond line")

        var written: [ClipCapture.Payload] = [], chosen: [PrimaryAction] = []
        model.onWrite = { written.append($0); return .written }
        model.onChoose = { chosen.append($0) }
        await model.copyImageText(item)
        await model.choose(id, .copy)
        #expect(written == [.text("made-up words\nsecond line"), .image(image(20))] && chosen == [.copy, .copy])
    }

    @Test func readsFilesAndForgetsThem() async throws {
        let repository = try DatabaseClipRepository.temporary()
        for name in ["a.txt", "b.png", "c.txt"] { try await repository.add(ClipCapture(.files([URL(filePath: "/made-up/\(name)")])), limits: .unlimited) }
        let settings = Settings()
        let service = TextReadingService(.files { $0.pathExtension == "txt" ? "made-up words\npassword: tulip7" : nil }, isEnabled: { settings.isOn }, onChange: { settings.changes += 1 })
        service.start(repository)
        await wait { await count("words", repository) == 2 && settings.changes == 3 }
        #expect(await count("words", repository) == 2 && settings.changes == 3)

        // The name stays in the title, the found line goes under it.
        let row = try #require(await repository.list(ClipQuery(text: "tulip7 a.txt"), after: nil, limit: 1).items.first)
        #expect(row.title(L10n(.english)) == "a.txt" && row.fileMatch == "password: tulip7")
        #expect(row.spokenTitle(L10n(.english), hidesSecrets: true) == "a.txt, password: hidden")
        #expect(row.spokenTitle(L10n(.english), hidesSecrets: false) == "a.txt, password: tulip7")

        settings.isOn = false
        await service.settingChanged(repository)
        #expect(await count("words", repository) == 0)
        #expect(await count("txt", repository) == 2)
        settings.isOn = true
        await service.settingChanged(repository)
        await wait { await count("words", repository) == 2 }
        #expect(await count("words", repository) == 2)
    }

    private final class Settings {
        var isOn = true
        var changes = 0
    }
}
