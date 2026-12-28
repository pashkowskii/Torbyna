import CoreGraphics
import Foundation
import TorbynaCore

/// The decoded images of the rows and the preview with their hidden parts
@MainActor
final class PreviewImages {
    var history: () throws -> any ClipRepository = { throw CocoaError(.fileReadUnknown) }
    private var lastImage: (key: HiddenImage, images: (image: CGImage, hidden: CGImage))?
    /// Those of the rows, about 0.1 MB each
    private let thumbnails = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = 50_000_000
        return cache
    }()
    /// Pictures of formatted texts in the size of the preview
    private let pictures = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = 150_000_000
        return cache
    }()

    /// The user may change a file while the panel is closed.
    func forget() {
        lastImage = nil
        pictures.removeAllObjects()
    }

    func thumbnail(_ id: UUID, isFile: Bool = false, hiding areas: [ImageArea] = []) async -> CGImage? {
        let key = "\(id) \(areas.hashValue)" as NSString
        // The user may change a file, so it is not remembered after the panel is closed.
        let thumbnails = isFile ? pictures : thumbnails
        if let cached = thumbnails.object(forKey: key) { return cached }
        guard let image = try? await history().thumbnail(id, maxPixelSize: 160), let hidden = await Self.hide(areas, in: image) else {
            return nil
        }
        thumbnails.setObject(hidden, forKey: key, cost: hidden.bytesPerRow * hidden.height)
        return hidden
    }

    /// One of several images or a picture among copied files
    func tile(_ tile: ImageTile, maxPixelSize: Int, hiding areas: [ImageArea]) async -> CGImage? {
        let key = "\(tile.id) \(tile.position ?? -1) \(maxPixelSize) \(areas.hashValue)" as NSString
        if let cached = pictures.object(forKey: key) { return cached }
        let image =
            if let position = tile.position {
                try? await history().fileImage(tile.id, at: position, maxPixelSize: maxPixelSize)
            } else {
                try? await history().thumbnail(tile.id, maxPixelSize: maxPixelSize)
            }
        guard let image, let hidden = await Self.hide(areas, in: image) else { return nil }
        pictures.setObject(hidden, forKey: key, cost: hidden.bytesPerRow * hidden.height)
        return hidden
    }

    /// The image and the same image with the hidden parts.
    func preview(_ id: UUID, hiding areas: [ImageArea]) async -> (image: CGImage, hidden: CGImage)? {
        let key = HiddenImage(id: id, areas: areas)
        // Enlarging shows the image that the preview has just decoded.
        if let lastImage, lastImage.key == key { return lastImage.images }
        guard let image = try? await history().thumbnail(id, maxPixelSize: 2000), let hidden = await Self.hide(areas, in: image) else {
            return nil
        }
        lastImage = (key, (image, hidden))
        return (image, hidden)
    }

    /// A picture of a formatted text. `own` is its data in the text, otherwise one of the items has it.
    func picture(_ key: String, of ids: [UUID], own: Data?, maxPixelSize: Int, hiding areas: [ImageArea]) async -> CGImage? {
        let name = "\(key) \(maxPixelSize) \(areas.hashValue)" as NSString
        if let cached = pictures.object(forKey: name) { return cached }
        var own = own
        if own == nil {
            for id in ids {
                own = try? await history().picture(key, of: id)
                if own != nil { break }
            }
        }
        guard let data = own else { return nil }
        let image = await Task.detached {
            PictureDecoder.image(data, maxPixelSize: maxPixelSize).flatMap { BlurredImage.hide(areas, in: $0) }
        }.value
        guard let image else { return nil }
        pictures.setObject(image, forKey: name, cost: image.bytesPerRow * image.height)
        return image
    }

    private static func hide(_ areas: [ImageArea], in image: CGImage) async -> CGImage? {
        areas.isEmpty ? image : await Task.detached { BlurredImage.hide(areas, in: image) }.value
    }
}
