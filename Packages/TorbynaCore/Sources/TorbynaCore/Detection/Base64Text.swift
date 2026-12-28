import Foundation

/// Base64, also with the letters of web addresses, in lines of equal length or as a `data:` address.
enum Base64Text {
    /// Shorter words are too often correct Base64 by accident.
    private static let shortest = 16
    private static let sizeLimit = 64 << 20

    static func decode(_ text: String) -> Data? {
        guard text.utf8.count <= sizeLimit else { return nil }
        var text = text
        return text.withUTF8 { bytes in
            func isSpace(_ byte: UInt8) -> Bool { byte == 32 || (9...13).contains(byte) }
            guard var start = bytes.firstIndex(where: { !isSpace($0) }), let last = bytes.lastIndex(where: { !isSpace($0) }) else {
                return nil
            }
            let isAddress = last - start >= 5 && bytes[start..<start + 5].elementsEqual("data:".utf8) { $0 | 32 == $1 | 32 }
            if isAddress {
                guard let comma = bytes[start...last].prefix(200).firstIndex(of: UInt8(ascii: ",")),
                    String(decoding: bytes[start..<comma], as: UTF8.self).lowercased().hasSuffix(";base64")
                else { return nil }
                start = comma + 1
            }
            guard start <= last, let letters = letters(bytes[start...last]),
                isAddress || letters.count >= shortest && !looksLikeWord(letters)
            else { return nil }
            return Data(base64Encoded: letters)
        }
    }

    /// A long word or a hash. Real Base64 almost always has both cases.
    private static func looksLikeWord(_ letters: Data) -> Bool {
        letters.count < 64 && !(letters.contains { (65...90).contains($0) } && letters.contains { (97...122).contains($0) })
    }

    /// The text that the bytes mean. Anything else decodes into control or unknown characters.
    static func readable(_ data: Data) -> String? {
        guard let text = String(bytes: data, encoding: .utf8) else { return nil }
        var hasLetters = false
        for scalar in text.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .control where !["\t", "\n", "\r"].contains(scalar): return nil
            case .unassigned, .privateUse, .surrogate: return nil
            case .control, .spaceSeparator, .lineSeparator, .paragraphSeparator: break
            default: hasLetters = true
            }
        }
        return hasLetters ? text : nil
    }

    /// The usual letters of Base64 with full padding, without line breaks. `nil` if something else is there.
    private static func letters(_ bytes: Slice<UnsafeBufferPointer<UInt8>>) -> Data? {
        var result = Data(capacity: bytes.count + 3)
        var padding = 0
        var isForWeb = false
        var isUsual = false
        var line = 0
        var lineLength: Int?
        var previous: UInt8 = 0
        for byte in bytes {
            defer { previous = byte }
            if byte == 10 || byte == 13 {
                if byte == 10, previous == 13 { continue }
                // Only the last line may be shorter. Words in lines are not Base64.
                guard line > 0, line == lineLength ?? line else { return nil }
                (line, lineLength) = (0, line)
                continue
            }
            line += 1
            switch byte {
            case UInt8(ascii: "="):
                padding += 1
                guard padding <= 2 else { return nil }
                continue
            case UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "0")...UInt8(ascii: "9"):
                result.append(byte)
            case UInt8(ascii: "+"), UInt8(ascii: "/"):
                isUsual = true
                result.append(byte)
            case UInt8(ascii: "-"), UInt8(ascii: "_"):
                isForWeb = true
                result.append(byte == UInt8(ascii: "-") ? UInt8(ascii: "+") : UInt8(ascii: "/"))
            default: return nil
            }
            guard padding == 0 else { return nil }
        }
        guard line <= lineLength ?? line, !(isForWeb && isUsual) else { return nil }
        let missing = (4 - result.count % 4) % 4
        guard missing < 3, padding == 0 || padding == missing else { return nil }
        result.append(contentsOf: repeatElement(UInt8(ascii: "="), count: missing))
        return result
    }
}
