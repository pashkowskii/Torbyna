import CryptoKit
import Foundation
import ImageIO

/// Encrypted originals on disk: images, named by the hash of the original bytes, and formats of texts with random names.
struct AttachmentStorage: Sendable {
    let folder: URL
    let key: SymmetricKey
    /// Marks an encrypted file. No image format starts with it.
    private static let marker = Data("SCI1".utf8)

    private var originals: URL { folder.appending(path: "Originals", directoryHint: .isDirectory) }
    private var staging: URL { folder.appending(path: "Staging", directoryHint: .isDirectory) }

    static func hash(_ data: some DataProtocol) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// The hash of a short text could be guessed, so formats have a random name.
    static func randomName() -> String { UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased() }

    static func relativePath(_ hash: String) -> String { "Originals/\(hash.prefix(2))/\(hash)" }
    func url(_ hash: String) -> URL { folder.appending(path: Self.relativePath(hash)) }

    /// Writes to a temporary file first, so an interrupted write never looks like a finished original.
    func write(_ data: Data, hash: String) throws {
        let target = url(hash)
        if let existing = try? read(hash), existing == data { return }
        try replace(target, with: seal(data, hash: hash))
    }

    private func replace(_ target: URL, with data: Data) throws {
        try Self.createPrivateFolder(staging)
        try Self.createPrivateFolder(target.deletingLastPathComponent())
        let temporary = staging.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temporary) }
        try data.write(to: temporary)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporary.path)
        guard rename(temporary.path, target.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    /// The original bytes. Files that are not encrypted yet are read as they are.
    func read(_ hash: String) throws -> Data {
        let file = try Data(contentsOf: url(hash))
        guard file.starts(with: Self.marker) else { return file }
        let box = try AES.GCM.SealedBox(combined: file.dropFirst(Self.marker.count))
        return try AES.GCM.open(box, using: key, authenticating: Data(hash.utf8))
    }

    /// The hash is authenticated too, so one file cannot stand in for another.
    private func seal(_ data: Data, hash: String) throws -> Data {
        Self.marker + (try AES.GCM.seal(data, using: key, authenticating: Data(hash.utf8)).combined!)
    }

    /// Encrypts plain originals one by one. An interrupted run continues at the next opening.
    func encryptRemaining() throws {
        for file in originalFiles() {
            let handle = try FileHandle(forReadingFrom: file)
            let start = try handle.read(upToCount: Self.marker.count)
            try handle.close()
            guard start != Self.marker else { continue }
            let hash = file.lastPathComponent
            let data = try Data(contentsOf: file)
            let sealed = try seal(data, hash: hash)
            let box = try AES.GCM.SealedBox(combined: sealed.dropFirst(Self.marker.count))
            guard try AES.GCM.open(box, using: key, authenticating: Data(hash.utf8)) == data else { throw CocoaError(.fileWriteUnknown) }
            try replace(file, with: sealed)
        }
    }

    private func originalFiles() -> [URL] {
        let files = FileManager.default.enumerator(at: originals, includingPropertiesForKeys: [.isRegularFileKey])?.allObjects as? [URL] ?? []
        return files.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }
    }

    /// The folder of originals if it has any
    var leftovers: [URL] { originalFiles().isEmpty ? [] : [originals] }

    func remove(_ hashes: [String]) {
        for hash in hashes { try? FileManager.default.removeItem(at: url(hash)) }
    }

    /// Removes unfinished writes and originals without references. Call only before new items are saved.
    func cleanUp(keeping hashes: Set<String>) {
        try? FileManager.default.removeItem(at: staging)
        for file in originalFiles() where !hashes.contains(file.lastPathComponent) { try? FileManager.default.removeItem(at: file) }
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

    static func thumbnail(of data: Data, maxPixelSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ] as CFDictionary)
    }
}
