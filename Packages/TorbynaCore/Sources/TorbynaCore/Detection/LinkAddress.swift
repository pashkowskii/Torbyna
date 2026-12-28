import Foundation

/// What can be the address of a link
public enum LinkAddress {
    /// They run something or hide what they are.
    private static let refused: Set<String> = ["javascript", "data", "vbscript"]

    /// Browsers skip the control signs in front of a scheme and the line breaks inside of it.
    static func isRefused(_ address: String) -> Bool {
        let signs = address.unicodeScalars.lazy.filter { $0.value > 32 && $0.value != 127 }.prefix(12)
        return signs.contains(":") && refused.contains(String(String.UnicodeScalarView(signs.prefix { $0 != ":" })).lowercased())
    }

    /// The address as it goes into the link. Without a scheme it gets one. `nil` if it is not an address.
    public static func normalized(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= 8_000, !text.contains(where: { $0.isWhitespace || $0.isNewline }),
            !text.unicodeScalars.contains(where: { $0.value < 32 || "<>\"".unicodeScalars.contains($0) })
        else { return nil }
        // `example.org:8080` is a place and not a scheme.
        if let scheme = text.firstMatch(of: /^([A-Za-z][A-Za-z0-9+.\-]*):(?!\d+(?:[\/?#]|$))/) {
            let name = scheme.1.lowercased()
            let rest = text[scheme.range.upperBound...]
            guard !refused.contains(name), !rest.isEmpty else { return nil }
            if ["http", "https", "ftp"].contains(name) {
                return rest.hasPrefix("//") && isPlace(rest.dropFirst(2), isStrict: false) ? text : nil
            }
            if name == "mailto" { return rest.contains("@") ? text : nil }
            return rest == "//" ? nil : text
        }
        if text.wholeMatch(of: /[^@\/:?#]+@[^@\/:?#]+\.\p{L}{2,}/) != nil { return "mailto:" + text }
        return isPlace(text[...], isStrict: true) ? "https://" + text : nil
    }

    /// An address that was copied as one. A word with a dot is not enough here.
    public static func pasted(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.firstMatch(of: /^(?i)(?:[a-z][a-z0-9+.\-]*:\/\/|mailto:|www\.)/) != nil else { return nil }
        return normalized(text)
    }

    private static func isPlace(_ text: Substring, isStrict: Bool) -> Bool {
        var place = text.prefix { !"/?#".contains($0) }
        if let user = place.lastIndex(of: "@") { place = isStrict ? "" : place[place.index(after: user)...] }
        if place.hasPrefix("[") { return !isStrict && place.contains("]") }
        let parts = place.split(separator: ":", omittingEmptySubsequences: false)
        guard let host = parts.first, !host.isEmpty, parts.count <= 2, parts.count < 2 || parts[1].allSatisfy(\.isNumber) else {
            return false
        }
        guard host.allSatisfy({ $0.isLetter || $0.isNumber || "-._%".contains($0) }), !host.hasPrefix("."), !host.contains("..") else {
            return false
        }
        if !isStrict || host.lowercased() == "localhost" { return true }
        return host.wholeMatch(of: /.*[^.]\.(?:\p{L}{2,}|xn--[a-z0-9-]+)/) != nil || host.wholeMatch(of: /\d{1,3}(?:\.\d{1,3}){3}/) != nil
    }
}
