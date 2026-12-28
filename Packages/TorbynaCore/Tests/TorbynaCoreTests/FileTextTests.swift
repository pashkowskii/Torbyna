import AppKit
import CoreText
import GRDB
import PDFKit
import Testing

@testable import TorbynaCore

/// All files are made up and lie in a temporary folder.
struct FileTextTests {
    private func write(_ text: String, _ name: String, in folder: URL, _ encoding: String.Encoding = .utf8) throws -> URL {
        let url = folder.appending(path: name)
        try #require(text.data(using: encoding)).write(to: url)
        return url
    }

    /// A PDF with one line of text on every page.
    private func pdf(_ pages: [String], _ name: String, in folder: URL, password: String? = nil) throws -> URL {
        let url = folder.appending(path: name)
        var box = CGRect(x: 0, y: 0, width: 600, height: 200)
        let options = password.map { [kCGPDFContextUserPassword: $0, kCGPDFContextOwnerPassword: $0] as CFDictionary }
        let context = try #require(CGContext(url as CFURL, mediaBox: &box, options))
        for page in pages {
            context.beginPDFPage(nil)
            context.textPosition = CGPoint(x: 40, y: 100)
            let text = NSAttributedString(
                string: page,
                attributes: [NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 20, nil)]
            )
            CTLineDraw(CTLineCreateWithAttributedString(text), context)
            context.endPDFPage()
        }
        context.closePDF()
        return url
    }

    private func add(_ urls: [URL], to repository: DatabaseClipRepository, source: String? = "Finder") async throws -> UUID {
        try #require(await repository.add(ClipCapture(.files(urls), sourceName: source, date: noon), limits: .unlimited))
    }

    private func readAll(_ repository: DatabaseClipRepository) async throws {
        while let file = try await repository.nextUnreadFile() {
            try await repository.saveFileText(FileTextReader.read(file.url), for: file)
        }
    }

    private func found(_ text: String, _ repository: DatabaseClipRepository) async throws -> [ClipSummary] {
        try await repository.list(ClipQuery(text: text)).items
    }

    // MARK: Reading

    @Test func readsTextsAndDocuments() async throws {
        try await withFolder { folder in
            #expect(try FileTextReader.read(write("made up\r\nїжак\rend", "note.txt", in: folder)) == "made up\nїжак\nend")
            #expect(try FileTextReader.read(write("KEY=1", ".env", in: folder)) == "KEY=1")
            #expect(try FileTextReader.read(write("func a() {}", "main.go", in: folder)) == "func a() {}")
            #expect(try FileTextReader.read(write("їжак", "wide.csv", in: folder, .utf16)) == "їжак")
            #expect(try FileTextReader.read(write("Їжак у лісі", "old.txt", in: folder, .windowsCP1251)) == "Їжак у лісі")
            #expect(
                try FileTextReader.read(pdf(["first page", "сторінка друга"], "report.PDF", in: folder)) == "first page\nсторінка друга"
            )

            let text = NSAttributedString(string: "Made-up contract\nдруга сторона")
            for (name, type) in [
                ("a.docx", NSAttributedString.DocumentType.officeOpenXML), ("a.doc", .docFormat), ("a.rtf", .rtf), ("a.odt", .openDocument)
            ] {
                let url = folder.appending(path: name)
                try text.data(from: NSRange(location: 0, length: text.length), documentAttributes: [.documentType: type]).write(to: url)
                #expect(FileTextReader.read(url)?.contains("Made-up contract\nдруга сторона") == true, "\(name)")
            }
            let damaged = try write(#"{\rtf1\ansi{\*\expandedcolortbl;\cssrgb\c0}one}"#, "damaged.rtf", in: folder)
            #expect(finished { FileTextReader.read(damaged) ?? "" } == "one")
            let link = folder.appending(path: "link.txt")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder.appending(path: "main.go"))
            #expect(FileTextReader.read(link) == "func a() {}")
        }
    }

    /// Pages that are only pictures. A page with a text is not recognized.
    @Test(.readsImages) func readsScannedPages() async throws {
        try await withFolder { folder in
            func scan(_ lines: [String]) throws -> PDFPage {
                let picture = NSImage(size: NSSize(width: 595, height: 842), flipped: false) { frame in
                    NSColor.white.setFill()
                    frame.fill()
                    for (index, line) in lines.enumerated() {
                        (line as NSString).draw(
                            at: NSPoint(x: 60, y: 740 - 30 * index),
                            withAttributes: [.font: NSFont.systemFont(ofSize: 14)]
                        )
                    }
                    return true
                }
                let tiff = try #require(picture.tiffRepresentation)
                let data = try #require(NSBitmapImageRep(data: tiff)?.representation(using: .jpeg, properties: [:]))
                let image = try #require(NSImage(data: data))
                return try #require(PDFPage(image: image))
            }
            let document = try #require(PDFDocument(url: pdf(["typed page"], "typed.pdf", in: folder)))
            document.insert(try scan(["Договір про садові роботи", "The garden of tulips"]), at: 1)
            document.insert(try scan([]), at: 2)
            document.insert(try scan(["The last page"]), at: 3)
            // A turned page is read as sharp as a straight one.
            let straight = try #require(document.page(at: 1))
            let size = try #require(FileTextReader.picture(of: straight))
            let turned = try scan(["The last page"])
            turned.rotation = 90
            let turnedSize = try #require(FileTextReader.picture(of: turned))
            #expect((turnedSize.width, turnedSize.height) == (size.height, size.width))
            let url = folder.appending(path: "scan.pdf")
            try #require(document.write(to: url))
            #expect(FileTextReader.read(url) == "typed page\nДоговір про садові роботи\nThe garden of tulips\nThe last page")
        }
    }

    @Test func filesWithoutTextAreSkipped() async throws {
        try await withFolder { folder in
            #expect(FileTextReader.read(folder) == nil)
            #expect(FileTextReader.read(folder.appending(path: "missing.txt")) == nil)
            #expect(try FileTextReader.read(write("", "empty.txt", in: folder)) == nil)
            #expect(try FileTextReader.read(write(" \n\n", "blank.txt", in: folder)) == nil)
            #expect(try FileTextReader.read(write("text\u{1}\0", "program", in: folder)) == nil)
            #expect(try FileTextReader.read(write("not really", "picture.png", in: folder)) == nil)
            #expect(try FileTextReader.read(write("not really", "broken.pdf", in: folder)) == nil)
            #expect(try FileTextReader.read(write("not really", "broken.docx", in: folder)) == nil)
            #expect(try FileTextReader.read(pdf(["closed"], "locked.pdf", in: folder, password: "made-up")) == nil)
            let closed = try write("no access", "closed.txt", in: folder)
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: closed.path)
            #expect(FileTextReader.read(closed) == nil)
        }
    }

    @Test func longFileIsReadToTheLimit() async throws {
        try await withFolder { folder in
            // The cut goes through the middle of a letter.
            let url = try write("a" + String(repeating: "ї", count: 500), "long.txt", in: folder)
            #expect(FileTextReader.read(url, limit: 100) == "a" + String(repeating: "ї", count: 99))
            #expect(
                try FileTextReader.read(write(String(repeating: "👍🏽", count: 300), "emoji.txt", in: folder), limit: 100)?.isEmpty == false
            )
        }
    }

    // MARK: Search

    @Test func fileIsFoundByItsContent() async throws {
        try await withFolder { folder in
            let repository = try DatabaseClipRepository.temporary()
            let id = try await add([pdf(["Quarterly numbers", "  Загальна СУМА: 1200  "], "звіт.pdf", in: folder)], to: repository)
            #expect(try await found("сума", repository).isEmpty)
            try await readAll(repository)

            let match = try #require(await found("сума", repository).first)
            #expect(match.id == id && match.match == "Загальна СУМА: 1200" && match.snippet == "звіт.pdf")
            #expect(try await found("pdf сума", repository).first?.match == "Загальна СУМА: 1200")
            // Found by the name or the app: there is nothing to explain.
            #expect(try await found("звіт pdf", repository).map(\.match) == [nil])
            #expect(try await found("finder", repository).map(\.match) == [nil])
            #expect(try await found("сума missing", repository).isEmpty)
            #expect(try await repository.list(ClipQuery()).items.first?.match == nil)

            try await repository.removeFileTexts()
            #expect(try await found("сума", repository).isEmpty)
            #expect(try await found("звіт finder", repository).count == 1)
            #expect(try await repository.nextUnreadFile() != nil)
        }
    }

    @Test func sourceMayBeUnknown() async throws {
        try await withFolder { folder in
            let repository = try DatabaseClipRepository.temporary()
            _ = try await add([write("tulip", "note.txt", in: folder)], to: repository, source: nil)
            try await readAll(repository)
            #expect(try await found("tulip note", repository).first?.match == "tulip")
            try await repository.removeFileTexts()
            #expect(try await found("note", repository).count == 1)
        }
    }

    @Test func changedFileIsReadAfterNextCopy() async throws {
        try await withFolder { folder in
            let repository = try DatabaseClipRepository.temporary()
            let url = try write("tulip", "note.txt", in: folder)
            let id = try await add([url], to: repository)
            try await readAll(repository)
            _ = try write("sunflower", "note.txt", in: folder)
            #expect(try await add([url], to: repository, source: "Path Finder") == id)
            // The old text works until the new one is read.
            #expect(try await found("tulip", repository).count == 1)
            try await readAll(repository)
            #expect(try await found("tulip", repository).isEmpty)
            #expect(try await found("sunflower path", repository).count == 1)
        }
    }

    @Test func severalFilesAndLostOnes() async throws {
        try await withFolder { folder in
            let database = try DatabaseManager.temporary()
            let repository = try DatabaseClipRepository(database)
            let urls = [
                try write("tulip", "a.txt", in: folder), folder.appending(path: "gone.txt"),
                try write("one\nsunflower", "b.txt", in: folder)
            ]
            let id = try await add(urls, to: repository)
            try await readAll(repository)
            #expect(try await found("sunflower", repository).first?.match == "sunflower")
            #expect(try await found("sunflower tulip", repository).count == 1)
            #expect(try await repository.item(id).content == .files(urls))

            // Deleted while a file was being read.
            _ = try await add(urls, to: repository)
            let file = try #require(await repository.nextUnreadFile())
            try await repository.delete(id)
            try await repository.saveFileText("late", for: file)
            #expect(try await found("late", repository).isEmpty)
            #expect(try await database.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM file_texts") } == 0)
        }
    }

    @Test func passwordsInTheMatchAreKnown() async throws {
        try await withFolder { folder in
            let repository = try DatabaseClipRepository.temporary()
            let key = (0..<30).map { "madeupline\($0)MADEUP" }.joined(separator: "\n")
            _ = try await add(
                [
                    write(
                        "HOST=local\nDB_PASSWORD=sunflower\nPassword\ntulip7531x\n-----BEGIN PRIVATE KEY-----\n\(key)\n-----END PRIVATE KEY-----",
                        ".env",
                        in: folder
                    )
                ],
                to: repository
            )
            try await readAll(repository)
            func hidden(_ query: String) async throws -> [String] {
                let item = try #require(await found(query, repository).first)
                let match = try #require(item.match)
                return item.secrets.map { (match as NSString).substring(with: $0) }
            }
            #expect(try await hidden("db_pass") == ["sunflower"])
            #expect(try await hidden("tulip7531x") == ["tulip7531x"])
            #expect(try await hidden("line17made") == ["madeupline17MADEUP"])
            #expect(try await hidden("host=") == [])
        }
    }

    // MARK: Words

    @Test(arguments: [
        ("report pdf", ["report", "pdf"]), ("  a\tb\n a ", ["a", "b"]), ("\"func total\" go", ["func total", "go"]),
        ("“func total”", ["func total"]),
        ("\"func to", ["func to"]), ("\"id\": 5", ["id\": 5"]), ("say\"hi\"", ["say\"hi\""]), ("\"", ["\""]), ("  ", ["  "]),
        ("\"\" x", ["x"]), ("*", ["*"])
    ])
    func words(_ query: String, _ expected: [String]) {
        #expect(SearchWords.words(query) == expected)
    }

    @Test func allWordsInAnyOrder() async throws {
        let repository = try DatabaseClipRepository.temporary()
        for (index, text) in ["func total(a int)\nreturn a", "total of the func", "only total", "МІЙ ЇЖАК\nу лісі"].enumerated() {
            try await repository.add(capture(text, minutesAgo: Double(index), source: "GoLand"), limits: .unlimited)
        }
        func count(_ query: String) async throws -> Int { try await found(query, repository).count }
        #expect(try await count("total func") == 2)
        #expect(try await count("\"func total\"") == 1)
        #expect(try await count("func a goland") == 2)
        #expect(try await count("лісі їж") == 1)
        #expect(try await count("total missing") == 0)
        #expect(try await count(String(repeating: "word ", count: 5_000) + "x") == 0)
        #expect(try await count((0..<5_000).map { "w\($0)" }.joined(separator: " ")) == 0)
    }

    // MARK: Lines

    @Test func bestLineIsChosen() {
        func line(_ words: [String], _ text: String, skipping: Int = 0) -> String? {
            let names = String(repeating: "name total\n", count: skipping)
            return TextMatch.find(words, in: names + text.lowercased() + "\ngoland", skipping: skipping, original: text)?.text
        }
        #expect(line(["total", "sum"], "Total\nSum\n  The Sum and Total  \nsum total") == "The Sum and Total")
        #expect(line(["total", "sum"], "one\nTotal\nSum") == "Total")
        #expect(line(["total"], "one\nTotal", skipping: 2) == "Total")
        #expect(line(["goland"], "one\ntwo") == nil && line(["name"], "one", skipping: 1) == nil)
        // A long line is cut around the match.
        let long = String(repeating: "ї ", count: 50_000) + "TARGET" + String(repeating: " b", count: 50_000)
        let shown = line(["target"], "x\n" + long)
        #expect(shown?.hasPrefix("…") == true && shown?.contains("TARGET") == true && shown!.count <= 301)
        // The password is known though its name is cut off.
        let match = TextMatch.find(
            ["7531"],
            in: "password=" + String(repeating: "a", count: 100) + "7531",
            original: "password=" + String(repeating: "a", count: 100) + "7531"
        )
        #expect(match?.secrets == [NSRange(location: 1, length: 34)])
    }

    // MARK: Database

    @Test func migrationKeepsFiles() throws {
        let queue = try DatabaseQueue()
        try Migrations.migrator.migrate(queue, upTo: "8-image-secrets")
        try queue.write {
            try $0.execute(
                sql: """
                    INSERT INTO clipboard_items (id, content, snippet, searchText, contentHash, kind, createdAt, lastCopiedAt, updatedAt)
                    VALUES ('a', NULL, 'x.txt', 'x.txt', 'h', 'file', '2026-12-01', '2026-12-01', '2026-12-01');
                    INSERT INTO item_files (itemID, position, path, name) VALUES ('a', 0, '/made-up/x.txt', 'x.txt');
                    """
            )
        }
        for _ in 0..<2 { try Migrations.migrator.migrate(queue) }
        #expect(
            try queue.read { try Int.fetchOne($0, sql: "SELECT (SELECT COUNT(*) FROM item_files) + (SELECT COUNT(*) FROM file_texts)") }
                == 1
        )
    }

    /// Fifty large files on one page of results.
    @Test func searchInLargeFilesIsFast() async throws {
        let repository = try DatabaseClipRepository.temporary()
        let text = String(repeating: "made up words and numbers 12345\n", count: 6_000) + "The Target line\n"
        for index in 0..<50 {
            _ = try await add([URL(filePath: "/made-up/\(index).txt")], to: repository)
            try await repository.saveFileText(text, for: #require(await repository.nextUnreadFile()))
        }
        for query in ["target", "ta", "line target"] {
            var items: [ClipSummary] = []
            let time = try await ContinuousClock().measure {
                items = try await repository.list(ClipQuery(text: query), after: nil, limit: 50).items
            }
            #expect(items.count == 50 && items.allSatisfy { $0.match == "The Target line" })
            print("TIME", query, time)
            #expect(time < allowed(.seconds(2)), "\(query)")
        }
    }
}
