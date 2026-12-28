import AppKit
import PDFKit
import UniformTypeIdentifiers

/// Reads the text of a copied file for the search. The file does not change.
public enum FileTextReader {
    /// Increase it when more files can be read: all files are read again.
    static let version = 2
    /// The most characters of one file that can be found. More would make the history too large.
    public static let limit = 1_000_000
    /// A page of a scan takes one or two seconds.
    static let scannedPages = 50

    /// `nil` if the file has no text or cannot be read: a folder, a picture, a locked PDF, a file that is not on this Mac.
    public static func read(_ url: URL, limit: Int = limit) -> String? {
        let url = url.resolvingSymlinksInPath()
        guard isLocalFile(url), let text = text(of: url, limit: limit) else { return nil }
        let clean = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").replacingOccurrences(
            of: "\0",
            with: ""
        )
        return clean.contains { !$0.isWhitespace } ? String(clean.prefix(limit)) : nil
    }

    /// Reading a file that iCloud keeps only online would download it, and a network disk may not answer.
    static func isLocalFile(_ url: URL) -> Bool {
        var info = stat()
        guard stat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_flags & UInt32(SF_DATALESS) == 0 else { return false }
        return (try? url.resourceValues(forKeys: [.volumeIsLocalKey]))?.volumeIsLocal == true
    }

    private static func text(of url: URL, limit: Int) -> String? {
        switch url.pathExtension.lowercased() {
        case "pdf": pdf(url, limit)
        case "docx": document(url, .officeOpenXML)
        case "doc": document(url, .docFormat)
        case "rtf": document(url, .rtf)
        case "odt": document(url, .openDocument)
        default: plain(url, limit)
        }
    }

    private static func pdf(_ url: URL, _ limit: Int) -> String? {
        guard let document = PDFDocument(url: url), !document.isLocked else { return nil }
        var pages: [String] = []
        var count = 0
        var scans = 0
        for index in 0..<document.pageCount where count < limit && !Task.isCancelled {
            autoreleasepool {
                guard let page = document.page(at: index) else { return }
                var text = page.string ?? ""
                if !text.contains(where: { !$0.isWhitespace }), scans < scannedPages {
                    scans += 1
                    text = scan(page) ?? ""
                }
                guard !text.isEmpty else { return }
                pages.append(text)
                count += text.utf16.count
            }
        }
        return pages.joined(separator: "\n")
    }

    /// The text of a page that is only a picture.
    private static func scan(_ page: PDFPage) -> String? {
        picture(of: page).flatMap { try? TextRecognizer.recognize($0).text }
    }

    static func picture(of page: PDFPage) -> CGImage? {
        let box = page.bounds(for: .cropBox).size
        let size = page.rotation.isMultiple(of: 180) ? box : CGSize(width: box.height, height: box.width)
        // 200 dots per inch are enough for small print. A large poster is made smaller.
        let scale = min(200.0 / 72, 3_000 / max(size.width, size.height, 1))
        let picture = page.thumbnail(of: CGSize(width: size.width * scale, height: size.height * scale), for: .cropBox)
        return picture.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    /// The type is given, so that a web page with another extension is not loaded.
    private static func document(_ url: URL, _ type: NSAttributedString.DocumentType) -> String? {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 100_000_000 else { return nil }
        if type == .rtf { return autoreleasepool { (try? Data(contentsOf: url)).flatMap { RTFReader.open($0)?.string } } }
        return try? autoreleasepool { try NSAttributedString(url: url, options: [.documentType: type], documentAttributes: nil).string }
    }

    private static func plain(_ url: URL, _ limit: Int) -> String? {
        if let type = UTType(filenameExtension: url.pathExtension), !type.conforms(to: .text),
            [UTType.image, .audiovisualContent, .archive, .executable, .font].contains(where: type.conforms)
        {
            return nil
        }
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        // Up to four bytes for a character.
        let size = limit * 4
        guard var data = try? file.read(upToCount: size), !data.isEmpty else { return nil }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            return String(data: data.count.isMultiple(of: 2) ? data : data.dropLast(), encoding: .utf16)
        }
        // Other control characters mean that it is not a text.
        guard !data.contains(where: { $0 < 32 && !(7...13).contains($0) && $0 != 27 }) else { return nil }
        if let text = String(data: data, encoding: .utf8) { return text }
        if data.count == size {
            // The last character may be cut.
            for _ in 0..<3 {
                data.removeLast()
                if let text = String(data: data, encoding: .utf8) { return text }
            }
        }
        // Old Ukrainian files
        return String(data: data, encoding: .windowsCP1251)
    }
}

/// A copied file whose text has not been read yet.
public struct UnreadFile: Sendable {
    let itemID: String
    let position: Int
    /// The state of a picture that is about to be read, see `ImageFile.date`.
    var date: Double?
    public let url: URL

    /// `nil` if this picture cannot be opened now.
    public func imageData() -> Data? { ImageFile.data(url) }
}
