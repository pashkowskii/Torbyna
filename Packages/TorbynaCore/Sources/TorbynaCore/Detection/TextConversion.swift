import Foundation

/// What a button of the preview can turn a text into. Nothing is offered that would not work.
public enum TextConversion: Equatable, Sendable {
    case formatJSON, compactJSON
    /// Base64 with a readable text in it
    case decodeText
    /// Base64 with an image in it
    case decodeImage
    /// A text with the signs of Markdown
    case formatMarkdown

    public enum Result: Equatable, Sendable {
        /// `isJSON` tells how to show it.
        case text(String, isJSON: Bool)
        case image(Data)
        case styled(FormattedText)
    }

    /// Reads the whole text, so a long one is not for the main thread.
    /// - Parameter isMarkdown: it came as Markdown, so its signs do not have to be looked for.
    public static func offered(for text: String, isMarkdown: Bool = false) -> TextConversion? {
        if let json = JSONText(text) { return json.isEmpty ? nil : json.hasLines ? .compactJSON : .formatJSON }
        guard let data = Base64Text.decode(text) else {
            let hasSigns = isMarkdown || LanguageRules.detect(LanguageRules.Sample(text)) == .code(.markdown)
            return hasSigns && FormattedText.markdown(text) != nil ? .formatMarkdown : nil
        }
        if AttachmentStorage.facts(of: data) != nil { return .decodeImage }
        return Base64Text.readable(data) == nil ? nil : .decodeText
    }

    /// `nil` if the text does not allow it.
    public func result(of text: String) -> Result? {
        switch self {
        case .formatJSON: JSONText.rewrite(text, as: .indented).map { .text($0, isJSON: true) }
        case .compactJSON: JSONText.rewrite(text, as: .oneLine).map { .text($0, isJSON: true) }
        case .decodeText: Base64Text.decode(text).flatMap(Base64Text.readable).map { .text($0, isJSON: JSONText($0) != nil) }
        case .formatMarkdown: FormattedText.markdown(text).map { .styled($0) }
        case .decodeImage: Base64Text.decode(text).map { .image($0) }
        }
    }
}
