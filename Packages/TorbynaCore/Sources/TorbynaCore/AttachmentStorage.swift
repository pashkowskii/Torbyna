import CryptoKit
import Foundation
import ImageIO

/// Image originals on disk, named by the hash of their bytes.
struct AttachmentStorage: Sendable {
    let folder: URL
    private var originals: URL { folder.appending(path: "Originals", directoryHint: .isDirectory) }
    private var staging: URL { folder.appending(path: "Staging", directoryHint: .isDirectory) }

    static func hash(_ data: some DataProtocol) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func relativePath(_ hash: String) -> String { "Originals/\(hash.prefix(2))/\(hash)" }
    func url(_ hash: String) -> URL { folder.appending(path: Self.relativePath(hash)) }

    /// Writes to a temporary file first, so an interrupted write never looks like a finished original.
    func write(_ data: Data, hash: String) throws {
        let target = url(hash)
        if let existing = try? Data(contentsOf: target, options: .mappedIfSafe), existing == data { return }
        try Self.createPrivateFolder(staging)
        try Self.createPrivateFolder(target.deletingLastPathComponent())
        let temporary = staging.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temporary) }
        try data.write(to: temporary)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporary.path)
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: temporary, to: target)
    }

    func remove(_ hashes: [String]) {
        for hash in hashes { try? FileManager.default.removeItem(at: url(hash)) }
    }

    /// Removes unfinished writes and originals without references. Call only before new items are saved.
    func cleanUp(keeping hashes: Set<String>) {
        try? FileManager.default.removeItem(at: staging)
        let files = FileManager.default.enumerator(at: originals, includingPropertiesForKeys: [.isRegularFileKey])
        while let file = files?.nextObject() as? URL {
            let isFile = (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
            if isFile, !hashes.contains(file.lastPathComponent) { try? FileManager.default.removeItem(at: file) }
        }
    }

    static func createPrivateFolder(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    // MARK: Reading images

    struct ImageFacts { let info: ImageInfo; let contentType: String }

    static func facts(of data: Data) -> ImageFacts? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        return ImageFacts(info: ImageInfo(width: width, height: height, byteCount: data.count), contentType: type as String)
    }

    static func thumbnail(of url: URL, maxPixelSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ] as CFDictionary)
    }
}
