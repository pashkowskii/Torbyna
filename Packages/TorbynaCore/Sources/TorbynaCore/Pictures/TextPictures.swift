import CryptoKit
import Foundation

/// A picture that lies in the copy itself
public struct EmbeddedPicture: Sendable {
    public let data: Data
    /// Its size where the text does not tell another one
    public let size: CGSize
}

/// A picture of a text that is on the internet
public struct PictureLink: Hashable, Sendable {
    public let key: String
    public let url: URL
}

/// A picture that was not checked for passwords yet
public struct UnreadPicture: Sendable {
    let itemID: UUID
    let key: String
    public let data: Data
}

/// Collects the pictures of one copy while its text is read.
final class PictureCollector {
    static let limits = (count: 200, bytes: 100_000_000)

    private(set) var embedded: [String: EmbeddedPicture] = [:]
    private var bytes = 0
    private let archives: () -> [Data]
    private lazy var archived = archives().reduce(into: [String: Data]()) { result, archive in
        result.merge(WebArchive.pictures(archive)) { first, _ in first }
    }

    /// - Parameter archives: the web archives that Safari puts next to a text. They have the pictures of the page by their addresses.
    init(archives: @escaping () -> [Data] = { [] }) { self.archives = archives }

    /// The same picture has the same key in every copy.
    static func key(_ data: some DataProtocol) -> String { AttachmentStorage.hash(data) }

    /// `nil` if it cannot be shown.
    func add(_ data: Data, inPoints: Bool = false) -> String? {
        guard data.count <= PictureDecoder.largestFile else { return nil }
        let key = Self.key(data)
        if embedded[key] != nil { return key }
        guard embedded.count < Self.limits.count, bytes + data.count <= Self.limits.bytes,
            let size = inPoints ? PictureDecoder.sizeInPoints(of: data) : PictureDecoder.size(of: data)
        else { return nil }
        embedded[key] = EmbeddedPicture(data: data, size: size)
        bytes += data.count
        return key
    }

    /// Where the picture of an HTML tag is
    func find(_ source: String) -> (key: String, link: URL?)? {
        if source.prefix(5).lowercased() == "data:" { return Self.decoded(source).flatMap { add($0) }.map { ($0, nil) } }
        let address = source.hasPrefix("//") ? "https:" + source : source
        // Mail names pictures with addresses of its own kind.
        if let data = archived[address], let key = add(data) { return (key, nil) }
        guard address.utf8.count <= 8_000, let url = URL(string: address), ["http", "https"].contains(url.scheme?.lowercased()),
            url.host()?.isEmpty == false
        else { return nil }
        return (Self.key(Data(url.absoluteString.utf8)), url)
    }

    /// `data:image/png;base64,…`
    private static func decoded(_ source: String) -> Data? {
        guard source.utf8.count <= PictureDecoder.largestFile / 3 * 4 + 200, let comma = source.firstIndex(of: ",") else { return nil }
        let content = source[source.index(after: comma)...]
        guard source[..<comma].lowercased().hasSuffix(";base64") else { return content.removingPercentEncoding.map { Data($0.utf8) } }
        let text = content.contains("%") ? content.removingPercentEncoding ?? "" : String(content)
        return Data(base64Encoded: text, options: .ignoreUnknownCharacters)
    }
}

/// What Safari and Mail save together with a part of a page
enum WebArchive {
    private static let types = ["com.apple.webarchive", "Apple Web Archive pasteboard type"]

    static func find(_ formats: ClipFormats) -> [Data] {
        formats.items.compactMap { entries in entries.first { types.contains($0.type) }?.data }
    }

    static func pictures(_ archive: Data) -> [String: Data] {
        guard archive.count <= 200_000_000,
            let page = try? PropertyListSerialization.propertyList(from: archive, format: nil) as? [String: Any]
        else { return [:] }
        var result: [String: Data] = [:]
        for resource in page["WebSubresources"] as? [[String: Any]] ?? [] {
            guard let address = resource["WebResourceURL"] as? String, let data = resource["WebResourceData"] as? Data,
                (resource["WebResourceMIMEType"] as? String)?.hasPrefix("image/") != false
            else { continue }
            result[address] = data
        }
        return result
    }
}

/// Word writes the bytes of pictures right into its RTF, and the system skips them.
enum RTFPictures {
    static func read(_ rtf: Data) -> [Data] {
        guard rtf.count <= 100_000_000 else { return [] }
        return rtf.withUnsafeBytes { bytes in
            let bytes = bytes.bindMemory(to: UInt8.self)
            var result: [Data] = []
            var start = 0
            while result.count < PictureCollector.limits.count, let found = next(bytes, from: start) {
                let (data, end) = hex(bytes, from: found)
                if !data.isEmpty { result.append(data) }
                start = end
            }
            return result
        }
    }

    /// The end of the next `\pngblip` or `\jpegblip`. The same picture in the old format of Windows has another word.
    private static func next(_ bytes: UnsafeBufferPointer<UInt8>, from start: Int) -> Int? {
        let words = ["\\pngblip", "\\jpegblip"].map { Array($0.utf8) }
        var place = start
        while place < bytes.count {
            guard let slash = memchr(bytes.baseAddress! + place, 0x5C, bytes.count - place) else { return nil }
            place = bytes.baseAddress!.distance(to: slash.assumingMemoryBound(to: UInt8.self))
            for word in words where place + word.count <= bytes.count && word.indices.allSatisfy({ bytes[place + $0] == word[$0] }) {
                return place + word.count
            }
            place += 1
        }
        return nil
    }

    /// Skips the other words and the groups in front of the digits.
    private static func hex(_ bytes: UnsafeBufferPointer<UInt8>, from start: Int) -> (Data, end: Int) {
        func digit(_ byte: UInt8) -> UInt8? {
            switch byte {
            case 48...57: byte - 48
            case 65...70: byte - 55
            case 97...102: byte - 87
            default: nil
            }
        }
        var data = Data()
        var place = start
        var depth = 0
        var high: UInt8?
        while place < bytes.count {
            let byte = bytes[place]
            place += 1
            switch byte {
            case UInt8(ascii: "{"): depth += 1
            case UInt8(ascii: "}"):
                if depth == 0 { return (data, place) }
                depth -= 1
            case 0x5C:
                while place < bytes.count, ![0x20, 0x0A, 0x0D, 0x5C, 0x7B, 0x7D].contains(bytes[place]) { place += 1 }
            default:
                guard depth == 0, let value = digit(byte) else { continue }
                if let first = high {
                    data.append(first << 4 | value)
                    high = nil
                } else {
                    high = value
                }
            }
            if data.count > PictureDecoder.largestFile { return (Data(), place) }
        }
        return (data, place)
    }
}
