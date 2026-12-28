import CoreImage
import CoreImage.CIFilterBuiltins
import Vision

/// A photographed sheet, page or screen, made straight and evenly lit. Otherwise small letters far from the camera are not read.
struct PhotoSheet {
    let image: CGImage
    private let corners: Corners

    /// In the photo, from 0 to 1 and from the bottom left corner, as in Vision.
    struct Corners {
        let bottomLeft, bottomRight, topRight, topLeft: CGPoint

        /// On a screenshot at least two sides of whatever is found are perfectly straight: a window or the edges of the picture itself.
        /// It stays as it is, otherwise the text around it would be read worse. A photo from a hand has no such sides.
        func isTilted(in size: CGSize) -> Bool {
            func slope(_ start: CGPoint, _ end: CGPoint) -> CGFloat {
                let width = abs(end.x - start.x) * size.width
                let height = abs(end.y - start.y) * size.height
                return min(width, height) / max(width, height, 1)
            }
            let slopes = [(bottomLeft, bottomRight), (topLeft, topRight), (bottomLeft, topLeft), (bottomRight, topRight)].map {
                slope($0, $1)
            }
            return slopes.max()! > 0.025 && slopes.count { $0 > 0.01 } >= 3
        }

        /// A place on the straight sheet as a place in the photo: the smallest box around it.
        func inPhoto(_ box: CGRect) -> CGRect {
            let places = [(box.minX, box.minY), (box.maxX, box.minY), (box.maxX, box.maxY), (box.minX, box.maxY)].map {
                inPhoto(CGPoint(x: $0, y: $1))
            }
            let (x, y) = (places.map(\.x), places.map(\.y))
            return CGRect(x: x.min()!, y: y.min()!, width: x.max()! - x.min()!, height: y.max()! - y.min()!)
        }

        /// The perspective that turns the unit square into these corners.
        func inPhoto(_ point: CGPoint) -> CGPoint {
            let (a, b, c, d) = (bottomLeft, bottomRight, topRight, topLeft)
            let sum = CGPoint(x: a.x - b.x + c.x - d.x, y: a.y - b.y + c.y - d.y)
            let first = CGPoint(x: b.x - c.x, y: b.y - c.y)
            let second = CGPoint(x: d.x - c.x, y: d.y - c.y)
            let all = first.x * second.y - second.x * first.y
            let g = (sum.x * second.y - second.x * sum.y) / all
            let h = (first.x * sum.y - sum.x * first.y) / all
            let scale = g * point.x + h * point.y + 1
            return CGPoint(
                x: ((b.x - a.x + g * b.x) * point.x + (d.x - a.x + h * d.x) * point.y + a.x) / scale,
                y: ((b.y - a.y + g * b.y) * point.x + (d.y - a.y + h * d.y) * point.y + a.y) / scale
            )
        }

        func contains(_ point: CGPoint) -> Bool {
            let path = CGMutablePath()
            path.addLines(between: [bottomLeft, bottomRight, topRight, topLeft])
            path.closeSubpath()
            return path.contains(point)
        }
    }

    /// `nil` if there is no such sheet, as on every screenshot.
    init?(in photo: CGImage) {
        let request = VNDetectDocumentSegmentationRequest()
        try? VNImageRequestHandler(cgImage: photo).perform([request])
        let size = CGSize(width: photo.width, height: photo.height)
        guard let found = request.results?.first, found.confidence > 0.5, found.boundingBox.width * found.boundingBox.height > 0.1 else {
            return nil
        }
        corners = Corners(bottomLeft: found.bottomLeft, bottomRight: found.bottomRight, topRight: found.topRight, topLeft: found.topLeft)
        guard corners.isTilted(in: size) else { return nil }

        func place(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x * size.width, y: point.y * size.height) }
        let filter = CIFilter.perspectiveCorrection()
        filter.inputImage = CIImage(cgImage: photo)
        (filter.bottomLeft, filter.bottomRight) = (place(found.bottomLeft), place(found.bottomRight))
        (filter.topLeft, filter.topRight) = (place(found.topLeft), place(found.topRight))
        let context = CIContext(options: [.cacheIntermediates: false])
        guard let sheet = filter.outputImage, let image = context.createCGImage(Self.evenlyLit(sheet, context), from: sheet.extent.integral)
        else { return nil }
        self.image = image
    }

    func contains(_ box: CGRect) -> Bool { corners.contains(CGPoint(x: box.midX, y: box.midY)) }

    func inPhoto(_ box: CGRect) -> CGRect { corners.inPhoto(box) }

    /// Divides the sheet by its own paper, so that shadows disappear.
    private static func evenlyLit(_ sheet: CIImage, _ context: CIContext) -> CIImage {
        let gray = sheet.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
        // The brightest place around every pixel is the paper between the letters.
        let paper = gray.clampedToExtent().applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: 6])
            .applyingGaussianBlur(sigma: max(sheet.extent.width, sheet.extent.height) / 40).cropped(to: sheet.extent)
        let filter = CIFilter.divideBlendMode()
        (filter.inputImage, filter.backgroundImage) = (paper, gray)
        guard let result = filter.outputImage?.cropped(to: sheet.extent) else { return sheet }
        // Light letters on a dark screen: there is no paper.
        let average = CIFilter.areaAverage()
        (average.inputImage, average.extent) = (result, sheet.extent)
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let one = average.outputImage else { return sheet }
        context.render(one, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
        return pixel[0] > 150 ? result : sheet
    }
}
