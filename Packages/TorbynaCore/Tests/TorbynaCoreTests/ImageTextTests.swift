import AppKit
import Foundation
import GRDB
import Testing

@testable import TorbynaCore

/// A made-up screenshot.
private func screenshot(_ lines: [String], dark: Bool = false) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: 1200,
        pixelsHigh: 90 * lines.count + 60,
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
    (dark ? NSColor(white: 0.12, alpha: 1) : .white).setFill()
    NSRect(x: 0, y: 0, width: rep.pixelsWide, height: rep.pixelsHigh).fill()
    let columns = NSMutableParagraphStyle()
    columns.tabStops = [NSTextTab(textAlignment: .left, location: 480)]
    for (index, line) in lines.reversed().enumerated() {
        (line as NSString).draw(
            at: NSPoint(x: 40, y: 40 + 90 * index),
            withAttributes: [
                .font: NSFont.systemFont(ofSize: 28), .foregroundColor: dark ? NSColor.white : .black, .paragraphStyle: columns
            ]
        )
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

/// One by one, as in the app: every recognition waits for threads that many of them at once would take from each other.
@Suite(.serialized, .readsImages) struct ImageTextTests {
    private func add(_ data: Data, to repository: DatabaseClipRepository, source: String? = nil) async throws -> UUID {
        try #require(await repository.add(ClipCapture(.image(data), sourceName: source, date: noon), limits: .unlimited))
    }

    private func found(_ text: String, _ repository: DatabaseClipRepository) async throws -> [ClipSummary] {
        try await repository.list(ClipQuery(text: text)).items
    }

    @Test(arguments: [false, true]) func recognizesUkrainianAndEnglish(dark: Bool) throws {
        let text = try TextRecognizer.recognize(screenshot(["Failed to update deal", "Не вдалося оновити угоду: їжак, ґанок"], dark: dark))
            .text
        #expect(text == "Failed to update deal\nНе вдалося оновити угоду: їжак, ґанок")
        #expect(try TextRecognizer.recognize(pngData(width: 300, height: 300)).text.isEmpty)
        #expect(throws: (any Error).self) { try TextRecognizer.recognize(Data("not an image".utf8)) }
    }

    @Test func screenshotIsFoundByItsText() async throws {
        let repository = try DatabaseClipRepository.temporary()
        let id = try await add(screenshot(["Failed to update deal", "Не вдалося оновити УГОДУ"]), to: repository, source: "Browser")
        #expect(try await found("update deal", repository).isEmpty)
        let image = try #require(await repository.nextUnreadImage())
        try await repository.saveImageText(TextRecognizer.recognize(image.data).text, for: image)
        #expect(try await repository.nextUnreadImage() == nil)

        let match = try #require(await found("UPDATE deal", repository).first)
        #expect(match.id == id && match.match == "Failed to update deal" && match.snippet == "Failed to update deal")
        #expect(try await found("угоду", repository).first?.match == "Не вдалося оновити УГОДУ")
        #expect(try await found("browser", repository).first?.match == nil)
        #expect(try await repository.item(id).imageText?.contains("Failed") == true)
        #expect(try await repository.list(ClipQuery()).items.first?.match == nil)

        // The same screenshot from another app keeps its text and is not read again.
        #expect(try await add(screenshot(["Failed to update deal", "Не вдалося оновити УГОДУ"]), to: repository, source: "Slack") == id)
        #expect(try await repository.nextUnreadImage() == nil)
        #expect(try await found("update deal", repository).count == 1)
        #expect(try await found("slack", repository).count == 1)

        try await repository.removeImageTexts()
        #expect(try await found("update deal", repository).isEmpty)
        #expect(try await repository.item(id).imageText == nil)
        #expect(try await found("slack", repository).count == 1)
        #expect(try await repository.nextUnreadImage() != nil)
    }

    @Test func deletedImageLeavesNoText() async throws {
        let database = try DatabaseManager.temporary()
        let repository = try DatabaseClipRepository(database)
        let first = try await add(pngData(), to: repository)
        let second = try await add(pngData(gray: 0.9), to: repository)
        let image = try #require(await repository.nextUnreadImage())
        // Deleted while it was being read.
        try await repository.delete(first)
        try await repository.delete(second)
        try await repository.saveImageText("late text", for: image)
        #expect(try await found("late", repository).isEmpty)

        let third = try await add(pngData(gray: 0.2), to: repository)
        try await repository.saveImageText("third text", for: #require(await repository.nextUnreadImage()))
        #expect(try await found("third", repository).count == 1)
        try await repository.delete(third)
        #expect(try await database.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM content_analysis") } == 0)
        #expect(try await found("third", repository).isEmpty)
    }

    @Test func lostOriginalIsSkippedAndReadAfterNextCopy() async throws {
        try await withFolder { folder in
            let repository = try DatabaseClipRepository(folder: folder, keys: keys)
            let id = try await add(pngData(), to: repository)
            try FileManager.default.removeItem(at: folder.appending(path: "Storage"))
            #expect(try await repository.nextUnreadImage() == nil)
            #expect(try await add(pngData(), to: repository) == id)
            #expect(try await repository.nextUnreadImage()?.data == pngData())
        }
    }

    /// Better rules for passwords do not need all images to be read again.
    @Test func onlyImagesThatMayHaveAPasswordAreReadAgain() async throws {
        let database = try DatabaseManager.temporary()
        let repository = try DatabaseClipRepository(database)
        let area = ImageArea(x: 0.1, y: 0.2, width: 0.3, height: 0.1)
        for (gray, text, areas) in [
            (0.1, "usual words", []), (0.2, "DB_PASSWORD=Qw7(x9!kLm", []), (0.3, "hidden by the old rules", [area]),
            (0.4, "other words", [])
        ] {
            _ = try await add(pngData(gray: gray), to: repository)
            try await repository.saveImageText(text, secretAreas: areas, for: #require(await repository.nextUnreadImage()))
        }
        try await repository.keepImageTexts()
        #expect(try await repository.nextUnreadImage() == nil)
        try await database.writer.write {
            try $0.execute(sql: "UPDATE content_analysis SET version = ?", arguments: [TextRecognizer.textVersion])
        }
        try await repository.keepImageTexts()
        let unread = try await database.writer.read {
            try String.fetchSet($0, sql: "SELECT text FROM content_analysis WHERE version < ?", arguments: [TextRecognizer.version])
        }
        #expect(unread == ["DB_PASSWORD=Qw7(x9!kLm", "hidden by the old rules"])
        #expect(try await found("usual", repository).count == 1)
        // The recognition itself was worse before.
        try await database.writer.write {
            try $0.execute(sql: "UPDATE content_analysis SET version = ?", arguments: [TextRecognizer.textVersion - 1])
        }
        try await repository.keepImageTexts()
        #expect(
            try await database.writer.read {
                try Int.fetchOne(
                    $0,
                    sql: "SELECT COUNT(*) FROM content_analysis WHERE version < ?",
                    arguments: [TextRecognizer.textVersion]
                )
            } == 4
        )
    }

    @Test func newVersionReadsImagesAgain() async throws {
        let database = try DatabaseManager.temporary()
        let repository = try DatabaseClipRepository(database)
        _ = try await add(pngData(), to: repository)
        try await repository.saveImageText("old text", for: #require(await repository.nextUnreadImage()))
        try await database.writer.write { try $0.execute(sql: "UPDATE content_analysis SET version = 0") }
        let image = try #require(await repository.nextUnreadImage())
        // The old text works until the new one is ready.
        #expect(try await found("old text", repository).count == 1)
        try await repository.saveImageText("new text", for: image)
        #expect(try await found("old text", repository).isEmpty)
        #expect(try await found("new text", repository).count == 1)
    }

    // MARK: Passwords in images

    @Test(arguments: [false, true]) func placesOfSecrets(dark: Bool) throws {
        let result = try TextRecognizer.recognize(
            screenshot(["DB_HOST=localhost", "DB_PASSWORD=sunflower-2468", "Password", "tulip7531x"], dark: dark)
        )
        try #require(result.secretAreas.count == 2)
        let (named, labeled) = (result.secretAreas[0], result.secretAreas[1])
        // The name stays visible, the value is covered. The picture is 1200 × 420.
        let start = 40 + ("DB_PASSWORD=" as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 28)]).width
        let end = 40 + ("DB_PASSWORD=sunflower-2468" as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 28)]).width
        #expect((start - 60...start + 3).contains(named.x * 1200) && abs((named.x + named.width) * 1200 - end) < 14)
        #expect((165...200).contains((named.y + named.height / 2) * 420))
        #expect(abs(labeled.x * 1200 - 40) < 14 && (290...380).contains((labeled.y + labeled.height / 2) * 420))
        #expect(try TextRecognizer.recognize(screenshot(["DB_HOST=localhost", "Enter your password"], dark: dark)).secretAreas.isEmpty)
    }

    /// Vision reads the names first and then the values. The password still belongs to its name.
    @Test(arguments: ["Password:", "Password"]) func passwordInTheSecondColumn(name: String) throws {
        let result = try TextRecognizer.recognize(screenshot(["Network\tDaisy", "\(name)\ttulip7531x", "Channel\t11"]))
        #expect(result.text.contains(name == "Password" ? "Password\ntulip7531x" : "Password: tulip7531x"))
        let area = try #require(result.secretAreas.first)
        #expect(result.secretAreas.count == 1 && area.x * 1200 > 400 && (130...200).contains((area.y + area.height / 2) * 330))
    }

    @Test func neighborsInARow() {
        let name = CGRect(x: 0.1, y: 0.5, width: 0.1, height: 0.05)
        func neighbor(_ boxes: CGRect...) -> Int? { TextRecognizer.neighbor(of: name, in: boxes) }
        #expect(neighbor(CGRect(x: 0.6, y: 0.5, width: 0.1, height: 0.05), CGRect(x: 0.3, y: 0.51, width: 0.1, height: 0.04)) == 1)
        // Another row, another column on the left
        #expect(neighbor(CGRect(x: 0.3, y: 0.44, width: 0.1, height: 0.05), CGRect(x: 0, y: 0.5, width: 0.05, height: 0.05)) == nil)
    }

    /// Recognition may put spaces into a password. The rest of it must not stay visible.
    /// Small letters, and a wavy line of a spell checker under the name: recognition loses the sign, a letter or the whole name.
    @Test(arguments: [false, true]) func smallTextOfAnEditor(isLight: Bool) throws {
        let size = CGSize(width: 640, height: 210)
        let rows = [
            "SERVER_PORT=8080", "LOG_LEVEL=info", "password=tul7ip3gfh4daisy5h2gf9k", "# Checks of garden.v2 calls", "CHECKS_OFF=true"
        ]
        let context = CGContext(
            data: nil,
            width: Int(size.width),
            height: Int(size.height),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        defer { NSGraphicsContext.current = nil }
        (isLight ? NSColor.white : NSColor(white: 0.12, alpha: 1)).setFill()
        NSRect(origin: .zero, size: size).fill()
        let font = NSFont(name: "Menlo", size: 10.8)!
        let color = isLight ? NSColor(red: 0.6, green: 0.35, blue: 0.2, alpha: 1) : NSColor(red: 0.8, green: 0.5, blue: 0.35, alpha: 1)
        for (index, row) in rows.enumerated() {
            (row as NSString).draw(at: NSPoint(x: 60, y: 170 - index * 30), withAttributes: [.font: font, .foregroundColor: color])
            ("\(index + 1)" as NSString).draw(
                at: NSPoint(x: 12, y: 170 - index * 30),
                withAttributes: [.font: font, .foregroundColor: NSColor.gray]
            )
        }
        let wave = NSBezierPath()
        wave.move(to: NSPoint(x: 60, y: 110))
        for step in 1...26 { wave.line(to: NSPoint(x: 60 + step * 2, y: 110 + step % 2 * 2)) }
        NSColor.orange.setStroke()
        wave.stroke()
        let png = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!

        let found = try TextRecognizer.recognize(png)
        let secrets = SecretFinder.ranges(in: found.text, isRecognized: true)
        #expect(secrets.count == 1 && (found.text as NSString).substring(with: secrets[0]).contains("daisy"))
        let area = try #require(found.secretAreas.first)
        // The third row, from the value to its end.
        #expect(found.secretAreas.count == 1 && area.y > 0.38 && area.y + area.height < 0.52)
        #expect(area.x > 60 / 640 && area.x < 121 / 640 && area.x + area.width > 260 / 640)
    }

    @Test(arguments: [
        ("password tul7ip3gfh4daisy", "tul7ip3gfh4daisy"), ("8 password -tul7ip3gfh4daisy", "tul7ip3gfh4daisy"),
        ("DB_PASSWORD-Qw7!meadow", "Qw7!meadow"),
        ("Rassword=meadow", "meadow"), ("passwond=meadow", "meadow"), ("API_TOKEN 8daisy42meadow", "8daisy42meadow"),
        ("tul7ip3gfh4daisy5h2gf9k", "tul7ip3gfh4daisy5h2gf9k"), ("8 =tul7ip3gfh4daisy5h2gf9k", "tul7ip3gfh4daisy5h2gf9k")
    ]) func misreadLineIsHidden(line: String, value: String) {
        let text = "SERVER_PORT=8080\n1\n2\n3\n4\n5\n\(line)\nCHECKS_OFF=true"
        #expect(SecretFinder.ranges(in: text, isRecognized: true).map { (text as NSString).substring(with: $0) } == [value])
    }

    @Test(arguments: [
        "Password reset", "password rules v2", "Token checks for garden.v2 calls", "password must have 8 letters", "Reset password2",
        "Forgot password?",
        "3f2504e0-4f89-11d3-9a0c-0305e82c3301", "9f86d081884c7d659a2feaa0c55ad015a3bf4f1b", "GardenServiceFactoryBuilder2",
        "2026-12-23T12:30:00", "+380441234567890123", "src/garden/v2/tulip.swift"
    ]) func usualLinesOfAnImageStayVisible(line: String) {
        let text = "Garden\n1\n2\n3\n4\n5\n\(line)\nThe end"
        #expect(SecretFinder.ranges(in: text, isRecognized: true).isEmpty)
    }

    @Test func brokenPasswordIsHiddenWhole() {
        func hidden(_ text: String, isRecognized: Bool = true) -> [String] {
            SecretFinder.ranges(in: text, isRecognized: isRecognized).map { (text as NSString).substring(with: $0) }
        }
        #expect(hidden("DB_HOST=db\nDB_PASSWORD=Qw7! meadow _92\nPORT=1") == ["Qw7! meadow _92"])
        #expect(hidden("password=wejq dnkqj") == ["wejq dnkqj"] && hidden("Password: Qw7! meadow_92") == ["Qw7! meadow_92"])
        #expect(hidden("Пароль : tulips") == ["tulips"])
        #expect(hidden("DB_PASSWORD=tulip7531x # for tests") == ["tulip7531x"])
        #expect(hidden("DB_PASSWORD=tulip7531x psql --host=db") == ["tulip7531x"])
        #expect(hidden("Password: must be at least 8 characters").isEmpty && hidden("Password: not set yet").isEmpty)
        // A usual text has no such mistakes.
        #expect(hidden("DB_PASSWORD=tulip7531x psql", isRecognized: false) == ["tulip7531x"])
    }

    /// The whole value is covered in fonts of different widths, also when the name is much wider or narrower.
    @Test(arguments: ["Menlo", "Helvetica", "Times New Roman", "Arial Narrow", "Verdana", "Courier New"])
    func calculatedPlaceCoversTheValue(font: String) throws {
        let font = try #require(NSFont(name: font, size: 20))
        func width(_ text: String) -> Double { (text as NSString).size(withAttributes: [.font: font]).width }
        for (before, value, after) in [
            ("DB_PASSWORD=", "sunflower", ""), ("api_token=", "\"abcd-1234\"", ","), ("postgres://shop:", "tulip7531x", "@db.example.org"),
            ("PASSWORD=", "WMWMWM88", ";")
        ] {
            let all = width(before + value + after)
            let part = TextRecognizer.part(before, value, after)
            #expect(part.left <= width(before) / all && part.right >= width(before + value) / all)
            #expect(part.left > 0.5 * width(before) / all)
        }
    }

    /// A photo from a phone lies on its side and has a note how to turn it. The interface shows it turned.
    @Test func placesInTurnedPhoto() throws {
        let upright = screenshot(["Wi-Fi", "Password: tulip7531x"])
        let image = try #require(NSBitmapImageRep(data: upright)?.cgImage)
        let context = try #require(
            CGContext(
                data: nil,
                width: image.height,
                height: image.width,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        // A quarter turn to the left. Orientation 6 turns it back.
        context.translateBy(x: CGFloat(image.height), y: 0)
        context.rotate(by: .pi / 2)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let data = NSMutableData()
        let turned = try #require(context.makeImage())
        let destination = try #require(CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, turned, [kCGImagePropertyOrientation: 6] as CFDictionary)
        CGImageDestinationFinalize(destination)
        let shown = try #require(AttachmentStorage.thumbnail(of: data as Data, maxPixelSize: 1200))
        #expect(shown.width == image.width && shown.height == image.height)

        let expected = try #require(TextRecognizer.recognize(upright).secretAreas.first)
        let found = try #require(TextRecognizer.recognize(data as Data).secretAreas.first)
        #expect(abs(found.x - expected.x) < 0.02 && abs(found.y - expected.y) < 0.05 && abs(found.width - expected.width) < 0.03)
    }

    @Test func placesAreSavedAndStayWithoutSearch() async throws {
        let repository = try DatabaseClipRepository.temporary()
        let area = ImageArea(x: 0.1, y: 0.2, width: 0.3, height: 0.05)
        let id = try await add(pngData(), to: repository)
        #expect(try await repository.list(ClipQuery()).items.first?.hasSecrets == false)
        try await repository.saveImageText("password: tulip7", secretAreas: [area], for: #require(await repository.nextUnreadImage()))
        #expect(try await repository.item(id).hiddenAreas == [area])
        #expect(try await repository.list(ClipQuery()).items.first?.hiddenAreas == [area])

        try await repository.removeImageTexts()
        #expect(try await repository.item(id).imageText == nil)
        #expect(try await found("tulip", repository).isEmpty)
        // The same image copied again is still hidden.
        #expect(try await add(pngData(), to: repository) == id)
        #expect(try await repository.item(id).hiddenAreas == [area])
        #expect(try await repository.nextUnreadImage() != nil)
    }

    @Test func confidentialImageIsHiddenWhole() async throws {
        let repository = try DatabaseClipRepository.temporary()
        let id = try #require(await repository.add(ClipCapture(.image(pngData()), isConcealed: true), limits: .unlimited))
        #expect(try await repository.item(id).hiddenAreas == [.whole])
        #expect(try await repository.payload(id) == .image(pngData()))
    }

    @Test func migrationKeepsRecognizedText() throws {
        let queue = try DatabaseQueue()
        try Migrations.migrator.migrate(queue, upTo: "7-concealed")
        try queue.write {
            try $0.execute(
                sql: """
                    INSERT INTO attachments (id, hash, relativePath, contentType, byteCount, width, height, createdAt) VALUES ('a', 'h', 'p', 'public.png', 1, 1, 1, '2026-12-01');
                    INSERT INTO content_analysis (attachmentID, kind, version, text) VALUES ('a', 'text', 1, 'made up');
                    """
            )
        }
        for _ in 0..<2 { try Migrations.migrator.migrate(queue) }
        let row = try #require(try queue.read { try Row.fetchOne($0, sql: "SELECT text, secretAreas FROM content_analysis") })
        #expect(row["text"] == "made up" && row["secretAreas"] == nil as String?)
    }
}
