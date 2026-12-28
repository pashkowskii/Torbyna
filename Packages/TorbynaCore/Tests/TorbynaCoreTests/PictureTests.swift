import AppKit
import GRDB
import Network
import Synchronization
import Testing

@testable import TorbynaCore

/// Pictures of formatted texts. All of them are made up, and the only site is a server inside the test.
struct PictureTests {
    private func entry(_ type: String, _ text: String) -> ClipFormats.Entry { .init(type: type, data: Data(text.utf8)) }

    private func formats(_ html: String, text: String = "words", _ others: ClipFormats.Entry...) throws -> ClipFormats {
        try #require(ClipFormats([[entry("public.utf8-plain-text", text), entry("public.html", html)] + others]))
    }

    private func read(_ formats: ClipFormats, text: String = "words") throws -> FormattedText {
        guard case .formatted(let result) = FormattedText.read(formats, text: text) else { throw CocoaError(.coderInvalidValue) }
        return result
    }

    private func rtfd(_ pictures: [Data], text: String = "words", bounds: CGRect = .zero) throws -> ClipFormats.Entry {
        let result = NSMutableAttributedString(string: text + " ")
        for data in pictures {
            let attachment = NSTextAttachment()
            let file = FileWrapper(regularFileWithContents: data)
            file.preferredFilename = "shot.png"
            (attachment.fileWrapper, attachment.bounds) = (file, bounds)
            result.append(NSAttributedString(attachment: attachment))
            result.append(NSAttributedString(string: "\n"))
        }
        return .init(
            type: "com.apple.flat-rtfd",
            data: try #require(result.rtfd(from: NSRange(location: 0, length: result.length), documentAttributes: [:]))
        )
    }

    private func archive(_ pictures: [String: Data]) throws -> ClipFormats.Entry {
        let page: [String: Any] = [
            "WebSubresources": pictures.map {
                ["WebResourceURL": $0, "WebResourceData": $1, "WebResourceMIMEType": "image/png"] as [String: Any]
            }
        ]
        return .init(
            type: "com.apple.webarchive",
            data: try PropertyListSerialization.data(fromPropertyList: page, format: .binary, options: 0)
        )
    }

    // MARK: In the copy

    @Test func dataAddresses() throws {
        let png = pngData(width: 60, height: 30)
        let svg = "%3Csvg xmlns='http://www.w3.org/2000/svg' width='90' height='40'%3E%3Crect width='9' height='9'/%3E%3C/svg%3E"
        let text = try read(
            try formats(
                """
                <p>words <img src="data:image/png;base64,\(png.base64EncodedString())" width="120"><img alt="drawing" src="data:image/svg+xml,\(svg)"><img src="data:image/png;base64,AAAA"><img src="data:broken"></p>
                """
            )
        )
        let pictures = text.paragraphs[0].runs.compactMap(\.picture)
        #expect(pictures.count == 4 && text.pictures.count == 2 && text.embedded.count == 2)
        #expect(pictures.map { $0.key != nil } == [true, true, false, false] && pictures.allSatisfy { $0.link == nil && $0.host == nil })
        #expect(pictures[0].width == 120 && pictures[0].height == nil)
        let first = try #require(pictures[0].key.flatMap { text.embedded[$0] })
        let second = try #require(pictures[1].key.flatMap { text.embedded[$0] })
        #expect(first.data == png && first.size == CGSize(width: 60, height: 30) && second.size == CGSize(width: 90, height: 40))
        #expect(PictureDecoder.image(second.data, maxPixelSize: 180)?.width == 180)
    }

    @Test func linksKeepTheirAddresses() throws {
        let text = try read(
            try formats(
                """
                words <img src="https://img.example.org/a%20b.png?x=1&amp;y=2"><img src="//cdn.example.org/y.png"><img src="https://img.example.org/a%20b.png?x=1&amp;y=2" width=300>\
                <img src="" data-src="https://late.example.org/z.png"><img src="file:///Users/me/a.png"><img src="ftp://example.org/a.png"><img src="javascript:run()"><img src="relative.png"><img>
                """
            )
        )
        #expect(
            text.pictures.compactMap(\.link?.absoluteString) == [
                "https://img.example.org/a%20b.png?x=1&y=2", "https://cdn.example.org/y.png", "https://late.example.org/z.png"
            ]
        )
        #expect(text.pictures.compactMap(\.host) == ["img.example.org", "cdn.example.org", "late.example.org"])
        #expect(text.paragraphs[0].runs.compactMap(\.picture).count == 9 && text.embedded.isEmpty)
    }

    @Test func countersOfReadersAreNeverLookedFor() throws {
        let sizes = ["width=1 height=1", "width=0 height=0", "height=0", "style='width:1px'", "style='display:none'", "width=2 height=600"]
        let text = try read(
            try formats(
                "<b>words</b> " + sizes.map { "<img src='https://count.example.org/p.gif' \($0)>" }.joined()
                    + "<img src='https://example.org/badge.svg' height=20>"
            )
        )
        #expect(text.pictures.map(\.host) == ["example.org"])
    }

    @Test func safariHasThePicturesOfThePage() throws {
        let png = pngData()
        let link = "https://example.org/a.png?x=1&y=2"
        let text = try read(
            try formats(
                "words <img src=\"https://example.org/a.png?x=1&amp;y=2\"><img src='cid:one@mail'><img src='https://example.org/b.png'>",
                try archive([link: png, "cid:one@mail": pngData(width: 50)])
            )
        )
        #expect(text.pictures.map { $0.link == nil } == [true, true, false] && text.embedded.count == 2)
        #expect(text.pictures[0].key.flatMap { text.embedded[$0]?.data } == png)
        #expect(
            try read(try formats("words <img src='https://example.org/b.png'>", entry("com.apple.webarchive", "broken"))).pictures.count
                == 1
        )
    }

    @Test func richTextHasItsPictures() throws {
        let one = pngData(width: 300, height: 200)
        let two = pngData(width: 300, height: 201)
        let text = try read(
            try #require(
                ClipFormats([[entry("public.utf8-plain-text", "words"), entry("public.rtf", #"{\rtf1 words}"#), try rtfd([one, two, one])]])
            )
        )
        let pictures = text.paragraphs.flatMap(\.runs).compactMap(\.picture)
        #expect(pictures.compactMap { $0.key.flatMap { text.embedded[$0]?.data } } == [one, two, one] && text.embedded.count == 2)
        #expect(pictures.map(\.name) == ["shot.png", "shot.png", "shot.png"])
    }

    /// Word and Notes name files that only they can open, or leave the pictures out.
    @Test func lostPicturesAreInTheRichText() throws {
        let one = pngData(width: 300, height: 200)
        let two = pngData(width: 310, height: 200)
        let html = "words <img src='file:///one.png' width=150><img src='file:///two.png'>"
        func found(_ html: String, _ entry: ClipFormats.Entry) throws -> [Data] {
            let text = try read(try formats(html, entry))
            return text.paragraphs.flatMap(\.runs).compactMap(\.picture).compactMap { $0.key.flatMap { text.embedded[$0]?.data } }
        }
        #expect(try found(html, try rtfd([one, two])) == [one, two])
        // Another number of pictures tells that they are not the same.
        #expect(try found(html, try rtfd([one])).isEmpty)
        #expect(try found("<b>words</b>", try rtfd([one])) == [one])
        // An icon is not worth losing the styles of the page.
        #expect(try found("<b>words</b>", try rtfd([pngData(width: 16, height: 16)])).isEmpty)
        func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
        let word = entry(
            "public.rtf",
            """
            {\\rtf1 words {\\*\\shppict{\\pict{\\*\\picprop{\\sp{\\sn a}{\\sv 0}}}\\picw10\\pich10\\pngblip\\bliptag1234{\\*\\blipuid 0123456789abcdef}
            \(hex(one).prefix(100))
            \(hex(one).dropFirst(100))}}{\\nonshppict{\\pict\\wmetafile8 0102}}{\\pict\\jpegblip \(hex(two))}}
            """
        )
        #expect(try found(html, word) == [one, two])
        #expect(
            RTFPictures.read(Data("\\pngblip".utf8)).isEmpty && RTFPictures.read(Data("{\\pict\\pngblip 0".utf8)).isEmpty
                && RTFPictures.read(Data()).isEmpty
        )
    }

    @Test func joinedTextsKeepTheirPictures() throws {
        let own = pngData(width: 60)
        let saved = pngData(width: 70)
        let link = "https://example.org/a.png"
        let first = JoinedText.Part("words", formats: try formats("words <img src='data:image/png;base64,\(own.base64EncodedString())'>"))
        let second = JoinedText.Part("words", formats: try formats("words <img src='\(link)'>", try archive([link: saved])))
        guard case .formatted(let text) = JoinedText([first, second], separator: .newLine).reading() else {
            throw CocoaError(.coderInvalidValue)
        }
        #expect(Set(text.embedded.values.map(\.data)) == [own, saved])
    }

    @Test func brokenAndEnormousPicturesAreRefused() {
        #expect(
            PictureDecoder.size(of: Data()) == nil && PictureDecoder.size(of: Data("text".utf8)) == nil
                && PictureDecoder.size(of: Data("%PDF-1.4".utf8)) == nil
        )
        var png = pngData()
        // The header promises 60 000 × 60 000.
        png.replaceSubrange(16..<24, with: [0, 0, 0xEA, 0x60, 0, 0, 0xEA, 0x60])
        #expect(PictureDecoder.size(of: png) == nil && PictureDecoder.image(png, maxPixelSize: 100) == nil)
        #expect(
            PictureDecoder.size(
                of: Data("<!DOCTYPE svg [<!ENTITY a \"b\">]><svg xmlns='http://www.w3.org/2000/svg' width='9' height='9'></svg>".utf8)
            ) == nil
        )
        #expect(PictureDecoder.size(of: Data("<html><body>not a picture</body></html>".utf8)) == nil)
        #expect(PictureDecoder.image(pngData(width: 400, height: 100), maxPixelSize: 100)?.width == 100)
        let collector = PictureCollector()
        for width in 1...210 { _ = collector.add(pngData(width: width, height: 1)) }
        #expect(collector.embedded.count == 200)
    }

    // MARK: In the history

    private func files(in repository: URL) -> Int { TorbynaCoreTests.files(in: repository.appending(path: "Storage")).count }

    @Test func downloadedPicturesLiveWithTheItem() async throws {
        try await withFolder { folder in
            var repository = try DatabaseClipRepository(folder: folder, keys: keys)
            let id = try #require(await repository.add(capture("words"), limits: .unlimited))
            let png = pngData(width: 200, height: 100)
            try await repository.setFormats(
                try formats(
                    "words <img src='https://example.org/a.png'><img src='https://example.org/b.png'><img src='data:image/png;base64,\(pngData(width: 90).base64EncodedString())'>"
                ),
                id: id
            )
            let links = try await repository.findPictures(id)
            #expect(links.map(\.url.absoluteString) == ["https://example.org/a.png", "https://example.org/b.png"])
            #expect(try await repository.pictures(id).count == 1)
            #expect(try await repository.savePicture(png, key: links[0].key, of: id))
            #expect(try await !repository.savePicture(Data("<html>".utf8), key: links[1].key, of: id))
            #expect(files(in: folder) == 2)
            let storage = AttachmentStorage(folder: folder.appending(path: "Storage"), key: HistoryKey.random().imageKey)
            for name in TorbynaCoreTests.files(in: storage.folder) {
                let data = try Data(contentsOf: storage.url(name))
                #expect(data.starts(with: Data("SCI1".utf8)) && data.range(of: png.prefix(24)) == nil)
            }
            try await repository.close()

            // The next opening keeps the file.
            repository = try DatabaseClipRepository(folder: folder, keys: keys)
            #expect(try await repository.picture(links[0].key, of: id) == png)
            #expect(try await repository.pictures(id)[links[0].key] == PictureFacts(width: 200, height: 100))
            #expect(try await repository.findPictures(id).map(\.key) == [links[1].key])
            // The same picture again takes the place of the old one.
            #expect(try await repository.savePicture(pngData(width: 210), key: links[0].key, of: id))
            #expect(files(in: folder) == 2)
            // Other formats of the same text have no such picture.
            try await repository.setFormats(try formats("<b>words</b>"), id: id)
            #expect(try await repository.findPictures(id).isEmpty)
            #expect(files(in: folder) == 1)
            #expect(try await repository.pictures(id).isEmpty)
        }
    }

    @Test(arguments: [0, 1, 2]) func deletedWithTheItem(_ way: Int) async throws {
        try await withFolder { folder in
            let repository = try DatabaseClipRepository(folder: folder, keys: keys)
            let id = try #require(await repository.add(capture("words"), limits: .unlimited))
            try await repository.setFormats(try formats("words <img src='https://example.org/a.png'>"), id: id)
            let link = try #require(await repository.findPictures(id).first)
            try await repository.savePicture(pngData(), key: link.key, of: id)
            #expect(files(in: folder) == 2)
            switch way {
            case 0: try await repository.delete(id)
            case 1: try await repository.clear(includingKept: true)
            default: try await repository.enforce(RetentionLimits(count: nil, days: 1), at: noon.addingTimeInterval(3 * 86_400))
            }
            #expect(files(in: folder) == 0)
            // A download that comes too late leaves nothing.
            #expect(try await !repository.savePicture(pngData(), key: link.key, of: id))
            #expect(files(in: folder) == 0)
        }
    }

    @Test func passwordsAreLookedForOnce() async throws {
        let repository = try DatabaseClipRepository.temporary()
        let id = try #require(await repository.add(capture("words"), limits: .unlimited))
        let own = pngData(width: 200, height: 100)
        let other = pngData(width: 300, height: 100)
        try await repository.setFormats(
            try formats(
                "words <img src='data:image/png;base64,\(own.base64EncodedString())'><img src='https://example.org/a.png'><img src='data:image/png;base64,\(pngData(width: 40).base64EncodedString())'>"
            ),
            id: id
        )
        let link = try #require(await repository.findPictures(id).first)
        try await repository.savePicture(other, key: link.key, of: id)
        var found: [Data] = []
        while let picture = try await repository.nextUnreadPicture() {
            found.append(picture.data)
            try await repository.savePictureSecrets(
                picture.key == link.key ? [ImageArea(x: 0, y: 0, width: 0.5, height: 0.5)] : [],
                for: picture
            )
        }
        // An icon has no place for a password.
        #expect(Set(found) == [own, other] && found.count == 2)
        #expect(try await repository.pictures(id)[link.key]?.secretAreas.count == 1)
        _ = try await repository.findPictures(id)
        #expect(try await repository.nextUnreadPicture() == nil)
    }

    @Test func migrationKeepsFormats() throws {
        let queue = try DatabaseQueue()
        try Migrations.migrator.migrate(queue, upTo: "11-formats")
        try queue.write { db in
            try db.execute(
                sql: """
                    INSERT INTO clipboard_items (id, content, snippet, searchText, contentHash, kind, createdAt, lastCopiedAt, updatedAt)
                    VALUES ('a', 'x', 'x', 'x', 'h', 'text', '2026-12-01', '2026-12-01', '2026-12-01');
                    INSERT INTO item_formats (itemID, file, byteCount) VALUES ('a', 'f', 1);
                    """
            )
        }
        for _ in 0..<2 { try Migrations.migrator.migrate(queue) }
        #expect(try queue.read { try String.fetchAll($0, sql: "SELECT file FROM item_formats") } == ["f"])
    }

    // MARK: Internet

    @Test(arguments: [
        "https://localhost/a.png", "https://mac.local/a.png", "https://wiki/a.png", "https://127.0.0.1/a.png", "https://10.1.2.3/a.png",
        "https://192.168.0.1/a.png", "https://172.20.0.1/a.png",
        "https://169.254.169.254/a", "https://[::1]/a.png", "https://[fe80::1]/a.png", "https://[::ffff:10.0.0.1]/a.png", "https://0/a.png",
        "https://2130706433/a.png", "https://127.1/a.png", "file:///etc/hosts", "ftp://example.org/a.png"
    ]) func localAddressesAreNeverOpened(_ address: String) async throws {
        #expect(await PictureDownloader().download(try #require(URL(string: address))) == nil)
        let url = try #require(URL(string: address))
        let host = url.host() ?? ""
        #expect(url.scheme != "https" || !PictureDownloader.isPublicName(host) || !PictureDownloader.hasPublicAddress(host))
    }

    @Test func publicAddresses() {
        #expect(
            PictureDownloader.isPublic([93, 184, 216, 34]) && PictureDownloader.isPublic([172, 32, 0, 1])
                && PictureDownloader.isPublic([0x26, 6] + [UInt8](repeating: 1, count: 14))
        )
        // A network for protocols, and addresses of version 4 that a gateway reaches through version 6
        // Some proxies answer every name with 198.18.x.x, so it is not a local one.
        #expect(PictureDownloader.isPublic([198, 18, 0, 1]))
        let gateway: [UInt8] = [0, 0x64, 0xFF, 0x9B] + [UInt8](repeating: 0, count: 8)
        let rest = [UInt8](repeating: 0, count: 10)
        #expect(!PictureDownloader.isPublic([192, 0, 0, 8]) && PictureDownloader.isPublic([192, 0, 66, 1]))
        #expect(!PictureDownloader.isPublic(gateway + [10, 0, 0, 1]) && PictureDownloader.isPublic(gateway + [93, 184, 216, 34]))
        #expect(
            !PictureDownloader.isPublic([0x20, 2, 192, 168, 0, 1] + rest) && PictureDownloader.isPublic([0x20, 2, 93, 184, 216, 34] + rest)
        )
        #expect(!PictureDownloader.isPublic([]) && PictureDownloader.isPublicName("img.example.org") && !PictureDownloader.isPublicName(""))
    }

    @Test func downloads() async throws {
        let png = pngData(width: 120)
        let server = try await PictureServer { path in
            switch path {
            case "/a.png?x=1": .init(png)
            case "/away": .init(status: "302 Found", headers: "Location: /a.png?x=1\r\nSet-Cookie: a=b\r\n")
            case "/loop": .init(status: "302 Found", headers: "Location: /loop\r\n")
            case "/out": .init(status: "302 Found", headers: "Location: file:///etc/hosts\r\n")
            case "/page": .init(Data("<html>Log in</html>".utf8), headers: "Content-Type: text/html\r\n")
            case "/lie": .init(Data("not a picture".utf8), headers: "Content-Type: image/png\r\n")
            case "/login": .init(status: "401 Unauthorized", headers: "WWW-Authenticate: Basic realm=\"x\"\r\n")
            case "/huge": .init(png + Data(count: 21_000_000), hidesLength: true)
            case "/huge-honest": .init(png + Data(count: 21_000_000))
            default: .init(status: "404 Not Found", png)
            }
        }
        defer { server.stop() }
        // Every path is answered at once, but a busy machine may need many seconds to take the answer.
        let downloader = PictureDownloader(allowsLocal: true, timeout: 60)
        func get(_ path: String) async throws -> Data? {
            await downloader.download(try #require(URL(string: "http://me:secret@127.0.0.1:\(server.port)\(path)")))
        }
        #expect(try await get("/a.png?x=1#part") == png)
        #expect(try await get("/away") == png)
        for path in ["/loop", "/out", "/page", "/lie", "/login", "/huge", "/huge-honest", "/none"] {
            #expect(try await get(path) == nil, "\(path)")
        }
        #expect(try await get("/away") == png)
        let requests = server.requests.lowercased()
        #expect(requests.contains("get /a.png?x=1 ") && requests.contains("accept-language: en\r\n"))
        for word in ["cookie", "referer", "authorization", "secret", "torbyna", "#part"] { #expect(!requests.contains(word), "\(word)") }
    }

    @Test func stoppedAndSilentServers() async throws {
        let server = try await PictureServer { _ in nil }
        defer { server.stop() }
        let url = try #require(URL(string: "http://127.0.0.1:\(server.port)/a.png"))
        let start = ContinuousClock.now
        #expect(await PictureDownloader(allowsLocal: true, timeout: 0.5).download(url) == nil)
        let task = Task { await PictureDownloader(allowsLocal: true, timeout: 30).download(url) }
        try await Task.sleep(for: .milliseconds(100))
        task.cancel()
        #expect(await task.value == nil && start.duration(to: .now) < allowed(.seconds(10)))
    }
}

/// A site inside the test
final class PictureServer: Sendable {
    struct Answer {
        var status = "200 OK", headers = "", body = Data(), hidesLength = false
        init(status: String = "200 OK", _ body: Data = Data(), headers: String = "", hidesLength: Bool = false) {
            (self.status, self.body, self.headers, self.hidesLength) = (status, body, headers, hidesLength)
        }
    }

    private let listener: NWListener
    private let log = Mutex("")
    var requests: String { log.withLock(\.self) }
    var port: UInt16 { listener.port?.rawValue ?? 0 }

    /// - Parameter answer: `nil` never answers.
    init(_ answer: @escaping @Sendable (String) -> Answer?) async throws {
        let settings = NWParameters.tcp
        settings.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: settings)
        let queue = DispatchQueue(label: "PictureServer")
        listener.newConnectionHandler = { [weak self] connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 20_000) { [weak self] data, _, _, _ in
                let text = String(decoding: data ?? Data(), as: UTF8.self)
                self?.log.withLock { $0 += text }
                guard let answer = answer(String(text.split(separator: " ").dropFirst().first ?? "")) else { return }
                let length = answer.hidesLength ? "" : "Content-Length: \(answer.body.count)\r\n"
                connection.send(
                    content: Data("HTTP/1.1 \(answer.status)\r\n\(answer.headers)\(length)Connection: close\r\n\r\n".utf8) + answer.body,
                    contentContext: .finalMessage,
                    isComplete: true,
                    completion: .contentProcessed { _ in connection.cancel() }
                )
            }
        }
        await withCheckedContinuation { continuation in
            listener.stateUpdateHandler = { if case .ready = $0 { continuation.resume() } }
            listener.start(queue: queue)
        }
    }

    func stop() { listener.cancel() }
}
