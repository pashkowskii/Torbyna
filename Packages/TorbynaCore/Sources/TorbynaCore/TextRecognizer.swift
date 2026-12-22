import Foundation
import Vision

/// Finds text in a picture with Apple Vision. Works on this Mac without the network.
public enum TextRecognizer {
    /// Increase it when recognition gets better: all images are read again.
    static let version = 1

    /// Lines from top to bottom. An empty string means that the picture has no text.
    public static func recognize(_ image: Data) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["uk-UA", "en-US"]
        request.automaticallyDetectsLanguage = true
        request.usesLanguageCorrection = true
        try VNImageRequestHandler(data: image).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
}

/// An image whose text has not been read yet.
public struct UnreadImage: Sendable {
    let attachmentID: String
    public let data: Data
}
