import AppKit
import Testing
import TorbynaCore
import os

@testable import Torbyna

@MainActor
struct TextReadingServiceTests {
    /// Made-up pictures that differ by size.
    private func image(_ width: Int) -> Data {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: 10,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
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
        let service = TextReadingService(
            .images { data in
                if data == broken { throw CocoaError(.fileReadCorruptFile) }
                return RecognizedText(text: "made-up words")
            },
            isEnabled: { settings.isOn },
            onChange: { settings.changes += 1 }
        )

        service.start(repository)
        await wait {
            settings.isOn = false
            return true
        }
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
        #expect(model.shown?.item.imageText == nil)
        try await repository.saveImageText("made-up words\nsecond line", for: #require(await repository.nextUnreadImage()))
        await model.foundTextChanged()
        let item = try #require(model.shown?.item)
        #expect(item.imageText == "made-up words\nsecond line")

        var written: [ClipCapture.Payload] = []
        var chosen: [PrimaryAction] = []
        model.onWrite = {
            written.append($0)
            return .written
        }
        model.onChoose = { chosen.append($0) }
        await model.copyImageText(item)
        await model.choose(id, .copy)
        #expect(written == [.text("made-up words\nsecond line"), .image(image(20))] && chosen == [.copy, .copy])
    }

    @Test func readsFilesAndForgetsThem() async throws {
        let repository = try DatabaseClipRepository.temporary()
        for name in ["a.txt", "b.png", "c.txt"] {
            try await repository.add(ClipCapture(.files([URL(filePath: "/made-up/\(name)")])), limits: .unlimited)
        }
        let settings = Settings()
        let service = TextReadingService(
            .files { $0.pathExtension == "txt" ? "made-up words\npassword: tulip7" : nil },
            isEnabled: { settings.isOn },
            onChange: { settings.changes += 1 }
        )
        service.start(repository)
        await wait { await count("words", repository) == 2 && settings.changes == 2 }
        #expect(await count("words", repository) == 2 && settings.changes == 2)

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

    /// A long scan must not hold up the setting.
    @Test func turningOffStopsALongFile() async throws {
        let repository = try DatabaseClipRepository.temporary()
        let settings = Settings()
        try await repository.add(ClipCapture(.files([URL(filePath: "/made-up/long.pdf")])), limits: .unlimited)
        let (started, start) = AsyncStream<Void>.makeStream()
        let service = TextReadingService(
            .files { _ in
                start.yield()
                for _ in 0..<1_000 where !Task.isCancelled { Thread.sleep(forTimeInterval: 0.01) }
                return "made-up words"
            },
            isEnabled: { settings.isOn },
            onChange: {}
        )
        service.start(repository)
        for await _ in started { break }
        settings.isOn = false
        let clock = ContinuousClock()
        let time = await clock.measure { await service.settingChanged(repository) }
        #expect(time < .seconds(5))
        #expect(await count("made-up words", repository) == 0)
    }

    /// Vision needs one of the threads that all tasks share. Here the readings wait until all of them have started.
    @Test func readingLeavesTheSharedThreadsFree() async throws {
        let count = ProcessInfo.processInfo.activeProcessorCount + 2
        let started = OSAllocatedUnfairLock(initialState: 0)
        let met = OSAllocatedUnfairLock(initialState: 0)
        var services: [TextReadingService] = []
        for _ in 0..<count {
            let repository = try DatabaseClipRepository.temporary()
            try await repository.add(ClipCapture(.image(image(12))), limits: .unlimited)
            services.append(
                TextReadingService(
                    .images { _ in
                        started.withLock { $0 += 1 }
                        for _ in 0..<500 where started.withLock({ $0 }) < count { Thread.sleep(forTimeInterval: 0.01) }
                        if started.withLock({ $0 }) == count { met.withLock { $0 += 1 } }
                        return RecognizedText(text: "", secretAreas: [])
                    },
                    isEnabled: { true },
                    onChange: {}
                )
            )
            services.last?.start(repository)
        }
        await wait { met.withLock { $0 } == count }
        #expect(met.withLock { $0 } == count)
    }

    @Test func readsPicturesAmongFiles() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "TorbynaTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let urls = ["a.png", "b.txt", "c.png"].map { folder.appending(path: $0) }
        for url in urls.prefix(2) { try image(12).write(to: url) }
        let repository = try DatabaseClipRepository.temporary()
        let id = try #require(await repository.add(ClipCapture(.files(urls)), limits: .unlimited))
        let settings = Settings()
        let area = ImageArea(x: 0, y: 0, width: 0.5, height: 0.5)
        let service = TextReadingService(
            .imageFiles { _ in RecognizedText(text: "password: tulip7", secretAreas: [area]) },
            isEnabled: { settings.isOn },
            onChange: { settings.changes += 1 }
        )
        service.start(repository)
        await wait { settings.changes == 2 }
        // The text file is not for this service, the missing picture stops nothing.
        #expect(try await repository.item(id).filePictures == [0: [area], 2: []])
        #expect(await count("tulip7", repository) == 1)
        settings.isOn = false
        await service.settingChanged(repository)
        #expect(await count("tulip7", repository) == 0)
        #expect(try await repository.item(id).filePictures[0] == [area])
    }

    private final class Settings {
        var isOn = true
        var changes = 0
    }
}
