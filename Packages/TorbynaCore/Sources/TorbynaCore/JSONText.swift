/// Changes only the spaces and line breaks between the parts of a JSON text. Keys, their order, numbers and strings stay byte for byte,
/// which `JSONSerialization` cannot promise.
struct JSONText {
    /// It is the same for the result, so that it can always be turned back. Deep nesting of a small text makes a huge one out of spaces.
    static let sizeLimit = 32 << 20
    private static let depthLimit = 512

    enum Look { case indented, oneLine }

    /// The text has a line break between its parts.
    let hasLines: Bool
    /// The object or the array has nothing inside, so there is nothing to lay out.
    let isEmpty: Bool

    /// `nil` if it is not a correct object or array.
    init?(_ text: String) {
        guard let writer = Self.write(text, as: .indented, keepsResult: false) else { return nil }
        (hasLines, isEmpty) = (writer.hasLines, writer.isEmpty)
    }

    static func rewrite(_ text: String, as look: Look) -> String? {
        write(text, as: look, keepsResult: true).map { String(decoding: $0.result, as: UTF8.self) }
    }

    private static func write(_ text: String, as look: Look, keepsResult: Bool) -> Writer? {
        guard text.utf8.count <= sizeLimit else { return nil }
        var text = text
        return text.withUTF8 { bytes in
            var writer = Writer(bytes: bytes, look: look, keepsResult: keepsResult)
            return writer.run() ? writer : nil
        }
    }

    /// One pass that checks the text and writes the new one.
    private struct Writer {
        private enum Next { case value, valueOrEnd, key, keyOrEnd, commaOrEnd }

        let bytes: UnsafeBufferPointer<UInt8>
        let look: Look
        let keepsResult: Bool
        private(set) var result: [UInt8] = []
        private(set) var hasLines = false
        private(set) var isEmpty = true
        private var index = 0
        private var count = 0

        init(bytes: UnsafeBufferPointer<UInt8>, look: Look, keepsResult: Bool) {
            (self.bytes, self.look, self.keepsResult) = (bytes, look, keepsResult)
            if keepsResult { result.reserveCapacity(bytes.count * (look == .indented ? 2 : 1)) }
        }

        mutating func run() -> Bool {
            /// Whether every open part is an object.
            var open: [Bool] = []
            var next = Next.value
            skipSpaces()
            // Line breaks around the whole text are not between its parts.
            hasLines = false
            guard let first = current, first == UInt8(ascii: "{") || first == UInt8(ascii: "[") else { return false }
            repeat {
                guard let byte = current else { return false }
                switch (byte, next) {
                case (UInt8(ascii: "}"), .keyOrEnd), (UInt8(ascii: "]"), .valueOrEnd):
                    open.removeLast()
                    put(byte)
                    index += 1
                    next = .commaOrEnd
                case (UInt8(ascii: "}"), .commaOrEnd), (UInt8(ascii: "]"), .commaOrEnd):
                    guard open.last == (byte == UInt8(ascii: "}")) else { return false }
                    open.removeLast()
                    newLine(open.count)
                    put(byte)
                    index += 1
                case (UInt8(ascii: ","), .commaOrEnd):
                    put(byte)
                    index += 1
                    newLine(open.count)
                    next = open.last == true ? .key : .value
                case (_, .commaOrEnd): return false
                case (_, .key), (_, .keyOrEnd):
                    if next == .keyOrEnd { startContent(open.count) }
                    guard string() else { return false }
                    skipSpaces()
                    guard current == UInt8(ascii: ":") else { return false }
                    index += 1
                    put(UInt8(ascii: ":"))
                    if look == .indented { put(UInt8(ascii: " ")) }
                    next = .value
                case (_, .value), (_, .valueOrEnd):
                    if next == .valueOrEnd { startContent(open.count) }
                    if byte == UInt8(ascii: "{") || byte == UInt8(ascii: "[") {
                        guard open.count < JSONText.depthLimit else { return false }
                        open.append(byte == UInt8(ascii: "{"))
                        put(byte)
                        index += 1
                        next = open.last == true ? .keyOrEnd : .valueOrEnd
                    } else {
                        guard simpleValue(byte) else { return false }
                        next = .commaOrEnd
                    }
                }
                if open.isEmpty { break }
                skipSpaces()
            } while count <= JSONText.sizeLimit
            guard open.isEmpty, count <= JSONText.sizeLimit else { return false }
            let hadLines = hasLines
            skipSpaces()
            hasLines = hadLines
            return index == bytes.count
        }

        private var current: UInt8? { index < bytes.count ? bytes[index] : nil }

        private mutating func skipSpaces() {
            while index < bytes.count {
                switch bytes[index] {
                case 10, 13: hasLines = true
                case 9, 32: break
                default: return
                }
                index += 1
            }
        }

        private mutating func startContent(_ depth: Int) {
            isEmpty = false
            newLine(depth)
        }

        private mutating func newLine(_ depth: Int) {
            guard look == .indented else { return }
            count += 1 + 2 * depth
            guard keepsResult else { return }
            result.append(10)
            result.append(contentsOf: repeatElement(32, count: 2 * depth))
        }

        private mutating func put(_ byte: UInt8) {
            count += 1
            if keepsResult { result.append(byte) }
        }

        private mutating func put(from start: Int) {
            count += index - start
            if keepsResult { result.append(contentsOf: bytes[start..<index]) }
        }

        private mutating func simpleValue(_ byte: UInt8) -> Bool {
            switch byte {
            case UInt8(ascii: "\""): string()
            case UInt8(ascii: "t"): word("true")
            case UInt8(ascii: "f"): word("false")
            case UInt8(ascii: "n"): word("null")
            default: number()
            }
        }

        private mutating func word(_ word: StaticString) -> Bool {
            let start = index, length = word.utf8CodeUnitCount
            guard index + length <= bytes.count, (0..<length).allSatisfy({ bytes[start + $0] == word.utf8Start[$0] }) else { return false }
            index += length
            put(from: start)
            return true
        }

        private mutating func string() -> Bool {
            guard current == UInt8(ascii: "\"") else { return false }
            let start = index
            index += 1
            while let byte = current {
                index += 1
                switch byte {
                case UInt8(ascii: "\""):
                    put(from: start)
                    return true
                case 0..<32: return false
                case UInt8(ascii: "\\"):
                    guard let escaped = current else { return false }
                    index += 1
                    if escaped == UInt8(ascii: "u") {
                        guard index + 4 <= bytes.count, bytes[index..<index + 4].allSatisfy(Self.isHexDigit) else { return false }
                        index += 4
                    } else if !#""\/bfnrt"#.utf8.contains(escaped) {
                        return false
                    }
                default: break
                }
            }
            return false
        }

        private static func isHexDigit(_ byte: UInt8) -> Bool { (48...57).contains(byte) || (97...102).contains(byte | 32) }

        private mutating func number() -> Bool {
            let start = index
            if current == UInt8(ascii: "-") { index += 1 }
            if current == UInt8(ascii: "0") { index += 1 } else if !digits() { return false }
            if current == UInt8(ascii: ".") {
                index += 1
                guard digits() else { return false }
            }
            if let byte = current, byte | 32 == UInt8(ascii: "e") {
                index += 1
                if current == UInt8(ascii: "+") || current == UInt8(ascii: "-") { index += 1 }
                guard digits() else { return false }
            }
            put(from: start)
            return true
        }

        private mutating func digits() -> Bool {
            let start = index
            while let byte = current, (48...57).contains(byte) { index += 1 }
            return index > start
        }
    }
}
