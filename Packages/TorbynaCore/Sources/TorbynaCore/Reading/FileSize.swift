import Foundation
import Synchronization

/// How large a copied file is now, as Finder counts it. Nothing is opened or downloaded, only the list of a folder is read.
public enum FileSize: Equatable, Sendable {
    /// Of a folder: everything inside, also hidden files
    case bytes(Int)
    /// It is there, but its size is not known: a folder that may not be read, or that is not on this Mac.
    case unknown
    /// It was deleted.
    case missing

    /// Files come at once and together, folders one by one when they are counted. Ends early if nobody listens any more.
    public static func sizes(of urls: [URL]) -> AsyncStream<[URL: FileSize]> {
        AsyncStream { continuation in
            let stop = StopSign()
            continuation.onTermination = { _ in stop.set() }
            // A network disk may not answer for a while, so no thread of Swift concurrency waits for it.
            DispatchQueue.global(qos: .userInitiated).async {
                var sizes: [URL: FileSize] = [:]
                var folders: [URL] = []
                for url in urls where sizes[url] == nil {
                    guard !stop.isSet else { return }
                    var info = stat()
                    if stat(url.path, &info) != 0 {
                        // Without the right to look at the file it is still there.
                        sizes[url] = [ENOENT, ENOTDIR].contains(errno) ? .missing : .unknown
                    } else if info.st_mode & S_IFMT == S_IFDIR {
                        if !folders.contains(url) { folders.append(url) }
                    } else {
                        sizes[url] = .bytes(Int(info.st_size))
                    }
                }
                if !sizes.isEmpty { continuation.yield(sizes) }
                DispatchQueue.global(qos: .utility).async { [folders] in
                    for url in folders {
                        let size = folder(url, isStopped: { stop.isSet })
                        guard !stop.isSet else { return }
                        continuation.yield([url: size.map(FileSize.bytes) ?? .unknown])
                    }
                    continuation.finish()
                }
            }
        }
    }

    /// The sum of everything together. `nil` until all is counted or if something is not known. Deleted files are left out.
    public static func total(of urls: [URL], in sizes: [URL: FileSize]) -> Int? {
        var total = 0
        var hasFiles = false
        for url in urls {
            switch sizes[url] {
            case .bytes(let count): (total, hasFiles) = (total + count, true)
            case .missing: continue
            case .unknown, nil: return nil
            }
        }
        return hasFiles ? total : nil
    }

    /// `nil` if a part of the folder cannot be read: a smaller number would be wrong.
    static func folder(_ url: URL, home: URL = .homeDirectory, isStopped: () -> Bool = { false }) -> Int? {
        let path = url.resolvingSymlinksInPath().path
        let library = home.resolvingSymlinksInPath().path + "/Library"
        // The home folder or the whole disk. macOS would ask about the data of every other app.
        guard path != "/", path != library, !library.hasPrefix(path + "/") else { return nil }
        guard (try? URL(filePath: path).resourceValues(forKeys: [.volumeIsLocalKey]))?.volumeIsLocal == true, let root = strdup(path) else {
            return nil
        }
        defer { free(root) }
        var roots: [UnsafeMutablePointer<CChar>?] = [root, nil]
        guard let tree = fts_open(&roots, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return nil }
        defer { fts_close(tree) }
        var total = 0
        while let entry = fts_read(tree) {
            guard !isStopped() else { return nil }
            switch Int32(entry.pointee.fts_info) {
            case FTS_D:
                // Looking into a folder that only iCloud has would download its list. Photos has a permission of its own.
                guard entry.pointee.fts_statp.pointee.st_flags & UInt32(SF_DATALESS) == 0,
                    !String(cString: entry.pointee.fts_path).hasSuffix(".photoslibrary")
                else { return nil }
            case FTS_DP: continue
            case FTS_DNR, FTS_ERR, FTS_NS: return nil
            default: total += Int(entry.pointee.fts_statp.pointee.st_size)
            }
        }
        return total
    }
}

private final class StopSign: Sendable {
    private let value = Mutex(false)
    var isSet: Bool { value.withLock { $0 } }
    func set() { value.withLock { $0 = true } }
}
