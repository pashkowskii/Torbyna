import Foundation

/// Where every visible letter stands in the bytes of an RTF file. Nothing is changed or shown by it.
struct RTFPlaces {
    struct Letter {
        let sign: Unicode.Scalar, place: Range<Int>
        /// Text programs write this sign after a picture.
        var isPicture = false
    }

    private(set) var letters: [Letter] = []
    /// The signs of lists that are written as text, with their groups
    private(set) var marks: [(letters: Range<Int>, group: Range<Int>)] = []

    private struct State {
        var isSkipped = false, uc = 1, font = 0
        /// What stands at the beginning of the group
        var isStart = true, isMark = false, start = 0, letters = 0
    }

    private static let skipped: Set<String> = [
        "fonttbl", "colortbl", "stylesheet", "info", "pict", "object", "header", "headerl", "headerr", "headerf", "footer", "footerl",
        "footerr", "footerf", "fldinst", "listtable",
        "listoverridetable", "revtbl", "rsidtbl", "generator", "themedata", "colorschememapping", "latentstyles", "datastore", "xmlnstbl",
        "footnote", "annotation", "bkmkstart", "bkmkend",
        "nonshppict", "shpinst", "filetbl", "mmathPr", "wgrffmtfilter", "NeXTGraphic"
    ]
    private static let signs: [String: Unicode.Scalar] = [
        "par": "\n", "line": "\u{2028}", "tab": "\t", "cell": "\u{7}", "nestcell": "\u{7}", "row": "\u{8}", "emdash": "—", "endash": "–",
        "bullet": "•", "lquote": "‘", "rquote": "’",
        "ldblquote": "“", "rdblquote": "”", "emspace": "\u{2003}", "enspace": "\u{2002}", "page": "\u{C}", "sect": "\n"
    ]
    /// The encodings of fonts
    private static let pages: [Int: UInt32] = [
        0: 1252, 77: 10000, 161: 1253, 162: 1254, 177: 1255, 178: 1256, 186: 1257, 204: 1251, 238: 1250
    ]

    init?(_ data: Data) {
        let bytes = [UInt8](data)
        guard bytes.starts(with: Array("{\\rtf".utf8)) else { return nil }
        func isLetter(_ byte: UInt8) -> Bool { (97...122).contains(byte | 32) }
        func isDigit(_ byte: UInt8) -> Bool { (48...57).contains(byte) }
        func hex(_ place: Int) -> UInt8? {
            place + 1 < bytes.count ? UInt8(String(decoding: bytes[place...(place + 1)], as: UTF8.self), radix: 16) : nil
        }
        var state = State()
        var stack: [State] = []
        var place = 0
        var page: UInt32 = 1252
        var fonts: [Int: Int] = [:]
        var isInFonts = false
        var fontDepth = 0
        var defining = 0
        var skipping = 0
        var high: (UInt16, Int)?
        var isAfterPicture = false
        func decoded(_ byte: UInt8, _ page: UInt32) -> Unicode.Scalar? {
            if byte < 128 { return Unicode.Scalar(byte) }
            let encoding = CFStringConvertEncodingToNSStringEncoding(CFStringConvertWindowsCodepageToEncoding(page))
            return String(data: Data([byte]), encoding: page == 10000 ? .macOSRoman : .init(rawValue: encoding))?.unicodeScalars.first
        }
        func add(_ sign: Unicode.Scalar, _ range: Range<Int>) {
            // The spare signs after a letter in Unicode are for old programs.
            if skipping > 0 {
                skipping -= 1
                if !letters.isEmpty, !state.isSkipped, high == nil {
                    let last = letters.removeLast()
                    letters.append(.init(sign: last.sign, place: last.place.lowerBound..<range.upperBound, isPicture: last.isPicture))
                }
                return
            }
            guard !state.isSkipped else { return }
            letters.append(.init(sign: sign, place: range, isPicture: isAfterPicture))
            isAfterPicture = false
        }
        while place < bytes.count {
            let start = place
            switch bytes[place] {
            case UInt8(ascii: "{"):
                stack.append(state)
                guard stack.count < 500 else { return nil }
                (state.isStart, state.isMark, state.start, state.letters, skipping) = (true, false, place, letters.count, 0)
                place += 1
                continue
            case UInt8(ascii: "}"):
                place += 1
                if state.isMark { marks.append((state.letters..<letters.count, state.start..<place)) }
                guard let last = stack.popLast() else { return nil }
                if isInFonts, stack.count < fontDepth { isInFonts = false }
                (state, skipping) = (last, 0)
                state.isStart = false
                if stack.isEmpty { return }
                continue
            case 10, 13:
                place += 1
                continue
            case UInt8(ascii: "\\"):
                guard place + 1 < bytes.count else { return nil }
                let next = bytes[place + 1]
                if next == UInt8(ascii: "'") {
                    guard let byte = hex(place + 2) else { return nil }
                    place += 4
                    guard let sign = decoded(byte, fonts[state.font].flatMap { Self.pages[$0] } ?? page) else {
                        if state.isSkipped { continue }
                        return nil
                    }
                    add(sign, start..<place)
                } else if !isLetter(next) {
                    place += 2
                    switch next {
                    case UInt8(ascii: "*"): state.isSkipped = true
                    case UInt8(ascii: "~"): add("\u{A0}", start..<place)
                    case UInt8(ascii: "_"): add("\u{2011}", start..<place)
                    case UInt8(ascii: "-"): add("\u{AD}", start..<place)
                    case 10, 13: add("\n", start..<place)
                    case UInt8(ascii: "\\"), UInt8(ascii: "{"), UInt8(ascii: "}"): add(Unicode.Scalar(next), start..<place)
                    default: break
                    }
                } else {
                    var end = place + 1
                    while end < bytes.count, isLetter(bytes[end]) { end += 1 }
                    let word = String(decoding: bytes[(place + 1)..<end], as: UTF8.self)
                    let numberStart = end
                    if end < bytes.count, bytes[end] == UInt8(ascii: "-") { end += 1 }
                    while end < bytes.count, isDigit(bytes[end]) { end += 1 }
                    let number = Int(String(decoding: bytes[numberStart..<end], as: UTF8.self))
                    if end < bytes.count, bytes[end] == 32 { end += 1 }
                    place = end
                    if word == "bin" {
                        place += min(max(number ?? 0, 0), bytes.count - place)
                        continue
                    }
                    if state.isStart, Self.skipped.contains(word) { state.isSkipped = true }
                    if word == "NeXTGraphic" { isAfterPicture = true }
                    switch word {
                    case "fonttbl": (isInFonts, fontDepth) = (true, stack.count)
                    case "ansicpg": page = number.flatMap(UInt32.init(exactly:)).flatMap { $0 == 0 ? nil : $0 } ?? 1252
                    case "f" where isInFonts: defining = number ?? 0
                    case "fcharset" where isInFonts: fonts[defining] = number ?? 0
                    case "f": state.font = number ?? 0
                    case "uc": state.uc = max(number ?? 1, 0)
                    case "listtext", "pntext": state.isMark = true
                    case "u":
                        guard let number else { return nil }
                        let unit = UInt16(truncatingIfNeeded: number)
                        if (0xD800..<0xDC00).contains(unit) {
                            high = (unit, start)
                        } else if let first = high, (0xDC00..<0xE000).contains(unit) {
                            guard let sign = String(decoding: [first.0, unit], as: UTF16.self).unicodeScalars.first else { return nil }
                            add(sign, first.1..<end)
                            high = nil
                        } else if let sign = Unicode.Scalar(unit) {
                            add(sign, start..<end)
                        }
                        skipping = state.uc
                        state.isStart = false
                        continue
                    default:
                        if let sign = Self.signs[word] {
                            skipping = 0
                            add(sign, start..<end)
                        }
                    }
                }
            default:
                place += 1
                guard let sign = decoded(bytes[start], page) else { return nil }
                add(sign, start..<place)
            }
            state.isStart = false
        }
    }

    // MARK: Writing

    static func escaped(_ text: some Sequence<Unicode.Scalar>) -> String {
        var result = ""
        var isPlain = true
        for sign in text {
            switch sign {
            case "\\", "{", "}": result += "\\" + String(sign)
            case "\t": result += "\\tab "
            case " "..."~": result.unicodeScalars.append(sign)
            default:
                isPlain = false
                for unit in String(sign).utf16 { result += "\\u\(Int16(bitPattern: unit)) " }
            }
        }
        // The group ends the word of a command before it and keeps the number of spare signs for the rest.
        return isPlain ? "{\(result)}" : "{\\uc0 \(result)}"
    }

    static func applying(_ patches: [(range: Range<Int>, text: String)], to data: Data) -> Data {
        let bytes = [UInt8](data)
        var result: [UInt8] = []
        var place = 0
        func isLetter(_ byte: UInt8) -> Bool { (97...122).contains(byte | 32) }
        for (_, patch) in patches.enumerated().sorted(by: {
            ($0.element.range.lowerBound, $0.element.range.upperBound, $0.offset) < (
                $1.element.range.lowerBound, $1.element.range.upperBound, $1.offset
            )
        }) {
            result += bytes[place..<patch.range.lowerBound] + Array(patch.text.utf8)
            place = patch.range.upperBound
            // Without the letters between them a command and the next letters would be one word.
            func isWord(_ byte: UInt8) -> Bool { isLetter(byte) || (48...57).contains(byte) }
            if patch.text.isEmpty, let last = result.last, place < bytes.count, isWord(last),
                isWord(bytes[place]) || bytes[place] == 32 || bytes[place] == 45,
                let sign = result.suffix(40).lastIndex(of: UInt8(ascii: "\\")),
                result[sign...].dropFirst().allSatisfy({ isWord($0) || $0 == 45 })
            {
                result += Array("{}".utf8)
            }
        }
        return Data(result + bytes[place...])
    }
}
