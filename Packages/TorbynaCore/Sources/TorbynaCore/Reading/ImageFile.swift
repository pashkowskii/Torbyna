import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Pictures among the files that the user copied. The files are only read.
enum ImageFile {
    /// Photos of cameras are larger than pictures of web pages.
    private static let largestFile = 300_000_000, mostPixels = 400_000_000

    /// Known by the name: the list must not open every file.
    static func isImage(_ name: String) -> Bool {
        UTType(filenameExtension: (name as NSString).pathExtension)?.conforms(to: .image) == true
    }

    /// `nil` if it is not a picture or it cannot be read without downloading it.
    static func data(_ url: URL) -> Data? {
        let url = url.resolvingSymlinksInPath()
        guard FileTextReader.isLocalFile(url), let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= largestFile,
            let data = try? Data(contentsOf: url)
        else { return nil }
        if PictureDecoder.isVector(data) { return PictureDecoder.size(of: data) == nil ? nil : data }
        guard let info = AttachmentStorage.facts(of: data)?.info, info.width > 0, info.height > 0, info.width <= mostPixels / info.height
        else { return nil }
        return data
    }

    static func image(_ url: URL, maxPixelSize: Int) -> CGImage? {
        autoreleasepool {
            guard let data = data(url) else { return nil }
            return PictureDecoder.isVector(data)
                ? PictureDecoder.image(data, maxPixelSize: maxPixelSize) : AttachmentStorage.thumbnail(of: data, maxPixelSize: maxPixelSize)
        }
    }

    /// Tells whether the file has changed since its passwords were looked for. `nil` if the file cannot be read now.
    static func date(_ url: URL) -> Double? {
        let url = url.resolvingSymlinksInPath()
        guard FileTextReader.isLocalFile(url) else { return nil }
        return (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate].flatMap {
            ($0 as? Date)?.timeIntervalSinceReferenceDate
        }
    }
}
