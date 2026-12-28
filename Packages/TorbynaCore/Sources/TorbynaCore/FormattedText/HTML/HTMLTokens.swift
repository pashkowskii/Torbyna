import Foundation

/// Splits HTML into tags and texts in one pass. Broken and endless markup is only text or is skipped, scripts never run.
enum HTMLTokens {
    enum Token {
        case text(String)
        /// The same with the place of every Unicode scalar. Only when the places are asked for.
        case placedText(String, [Range<Int>])
        case open(String, [String: String])
        case close(String)
        /// The content of `<style>`
        case css(String)
    }

    /// The content of these is not a text for people.
    private static let raw: Set<String> = [
        "script", "style", "title", "textarea", "xml", "noscript", "template", "iframe", "svg", "math", "object", "select"
    ]

    static func read(_ html: String, _ emit: (Token) throws -> Void) rethrows {
        try read(html, withPlaces: false) { token, _ in try emit(token) }
    }

    /// - Parameter emit: gets every token with its place in the UTF-8 form of the page.
    static func read(_ html: String, withPlaces: Bool, _ emit: (Token, Range<Int>) throws -> Void) rethrows {
        let bytes = Array(html.utf8)
        let count = bytes.count
        var place = 0
        var text = 0

        func isLetter(_ byte: UInt8) -> Bool { (97...122).contains(byte | 32) }
        func isSpace(_ byte: UInt8) -> Bool { byte == 32 || (9...13).contains(byte) }
        func find(_ wanted: [UInt8], from start: Int, ignoringCase: Bool = false) -> Int? {
            var index = start
            while index + wanted.count <= count {
                if wanted.indices.allSatisfy({
                    bytes[index + $0] == wanted[$0] || (ignoringCase && isLetter(bytes[index + $0]) && bytes[index + $0] | 32 == wanted[$0])
                }) {
                    return index
                }
                index += 1
            }
            return nil
        }
        func finishText(at end: Int) throws {
            guard end > text else { return }
            guard withPlaces else { return try emit(.text(decoded(bytes[text..<end])), text..<end) }
            let (string, places) = placed(bytes[text..<end])
            try emit(.placedText(string, places), text..<end)
        }

        while place < count {
            guard bytes[place] == UInt8(ascii: "<"), place + 1 < count else {
                place += 1
                continue
            }
            let next = bytes[place + 1]
            if next == UInt8(ascii: "!") || next == UInt8(ascii: "?") {
                try finishText(at: place)
                let isComment = place + 3 < count && bytes[place + 2] == UInt8(ascii: "-") && bytes[place + 3] == UInt8(ascii: "-")
                place =
                    isComment
                    ? find(Array("-->".utf8), from: place + 2).map { $0 + 3 } ?? count
                    : find([UInt8(ascii: ">")], from: place).map { $0 + 1 } ?? count
                text = place
                continue
            }
            let isClosing = next == UInt8(ascii: "/")
            var index = place + (isClosing ? 2 : 1)
            guard index < count, isLetter(bytes[index]) else {
                place += 1
                continue
            }
            try finishText(at: place)
            let nameStart = index
            while index < count, !isSpace(bytes[index]), bytes[index] != UInt8(ascii: ">"), bytes[index] != UInt8(ascii: "/") { index += 1 }
            let name = String(decoding: bytes[nameStart..<index], as: UTF8.self).lowercased()
            var attributes: [String: String] = [:]
            while index < count, bytes[index] != UInt8(ascii: ">") {
                if isSpace(bytes[index]) || bytes[index] == UInt8(ascii: "/") {
                    index += 1
                    continue
                }
                let keyStart = index
                // The first character may be anything, so that the reading always moves on.
                index += 1
                while index < count, !isSpace(bytes[index]),
                    ![UInt8(ascii: "="), UInt8(ascii: ">"), UInt8(ascii: "/")].contains(bytes[index])
                { index += 1 }
                let key = String(decoding: bytes[keyStart..<index], as: UTF8.self).lowercased()
                while index < count, isSpace(bytes[index]) { index += 1 }
                var value = ""
                if index < count, bytes[index] == UInt8(ascii: "=") {
                    index += 1
                    while index < count, isSpace(bytes[index]) { index += 1 }
                    if index < count, bytes[index] == UInt8(ascii: "\"") || bytes[index] == UInt8(ascii: "'") {
                        let quote = bytes[index]
                        let start = index + 1
                        index = start
                        while index < count, bytes[index] != quote { index += 1 }
                        value = decoded(bytes[start..<index])
                        index = min(index + 1, count)
                    } else {
                        let start = index
                        while index < count, !isSpace(bytes[index]), bytes[index] != UInt8(ascii: ">") { index += 1 }
                        value = decoded(bytes[start..<index])
                    }
                }
                if attributes[key] == nil { attributes[key] = value }
            }
            let start = place
            place = min(index + 1, count)
            text = place
            guard !isClosing else {
                try emit(.close(name), start..<place)
                continue
            }
            guard raw.contains(name) else {
                try emit(.open(name, attributes), start..<place)
                continue
            }
            let isSelfClosed = place >= 2 && bytes[place - 2] == UInt8(ascii: "/") && ["svg", "math"].contains(name)
            guard !isSelfClosed else { continue }
            let end = find(Array("</\(name)".utf8), from: place, ignoringCase: true) ?? count
            if name == "style" { try emit(.css(String(decoding: bytes[place..<end], as: UTF8.self)), place..<end) }
            place = end
            text = end
        }
        try finishText(at: count)
    }

    // MARK: Signs

    private static let names: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}", "ensp": "\u{2002}", "emsp": "\u{2003}",
        "thinsp": "\u{2009}", "shy": "\u{AD}",
        "zwnj": "\u{200C}", "zwj": "\u{200D}", "copy": "©", "reg": "®", "trade": "™", "sect": "§", "para": "¶", "middot": "·", "bull": "•",
        "hellip": "…", "prime": "′",
        "mdash": "—", "ndash": "–", "laquo": "«", "raquo": "»", "lsaquo": "‹", "rsaquo": "›", "lsquo": "‘", "rsquo": "’", "sbquo": "‚",
        "ldquo": "“", "rdquo": "”",
        "bdquo": "„", "deg": "°", "plusmn": "±", "times": "×", "divide": "÷", "minus": "−", "ne": "≠", "le": "≤", "ge": "≥", "asymp": "≈",
        "infin": "∞", "sum": "∑",
        "radic": "√", "micro": "µ", "frac12": "½", "frac14": "¼", "frac34": "¾", "sup2": "²", "sup3": "³", "euro": "€", "pound": "£",
        "yen": "¥", "cent": "¢",
        "larr": "←", "rarr": "→", "uarr": "↑", "darr": "↓", "harr": "↔", "rArr": "⇒", "check": "✓", "iexcl": "¡", "iquest": "¿",
        "curren": "¤", "brvbar": "¦", "uml": "¨", "ordf": "ª", "not": "¬", "macr": "¯", "acute": "´", "cedil": "¸", "sup1": "¹",
        "ordm": "º", "Agrave": "À", "Aacute": "Á",
        "Acirc": "Â", "Atilde": "Ã", "Auml": "Ä", "Aring": "Å", "AElig": "Æ", "Ccedil": "Ç", "Egrave": "È", "Eacute": "É", "Ecirc": "Ê",
        "Euml": "Ë", "Igrave": "Ì",
        "Iacute": "Í", "Icirc": "Î", "Iuml": "Ï", "ETH": "Ð", "Ntilde": "Ñ", "Ograve": "Ò", "Oacute": "Ó", "Ocirc": "Ô", "Otilde": "Õ",
        "Ouml": "Ö", "Oslash": "Ø",
        "Ugrave": "Ù", "Uacute": "Ú", "Ucirc": "Û", "Uuml": "Ü", "Yacute": "Ý", "THORN": "Þ", "szlig": "ß", "agrave": "à", "aacute": "á",
        "acirc": "â", "atilde": "ã",
        "auml": "ä", "aring": "å", "aelig": "æ", "ccedil": "ç", "egrave": "è", "eacute": "é", "ecirc": "ê", "euml": "ë", "igrave": "ì",
        "iacute": "í", "icirc": "î",
        "iuml": "ï", "eth": "ð", "ntilde": "ñ", "ograve": "ò", "oacute": "ó", "ocirc": "ô", "otilde": "õ", "ouml": "ö", "oslash": "ø",
        "ugrave": "ù", "uacute": "ú",
        "ucirc": "û", "uuml": "ü", "yacute": "ý", "thorn": "þ", "yuml": "ÿ", "OElig": "Œ", "oelig": "œ", "Scaron": "Š", "scaron": "š",
        "Yuml": "Ÿ", "fnof": "ƒ",
        "circ": "ˆ", "tilde": "˜", "Alpha": "Α", "Beta": "Β", "Gamma": "Γ", "Delta": "Δ", "Epsilon": "Ε", "Zeta": "Ζ", "Eta": "Η",
        "Theta": "Θ", "Iota": "Ι", "Kappa": "Κ",
        "Lambda": "Λ", "Mu": "Μ", "Nu": "Ν", "Xi": "Ξ", "Omicron": "Ο", "Pi": "Π", "Rho": "Ρ", "Sigma": "Σ", "Tau": "Τ", "Upsilon": "Υ",
        "Phi": "Φ", "Chi": "Χ", "Psi": "Ψ",
        "Omega": "Ω", "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ε", "zeta": "ζ", "eta": "η", "theta": "θ",
        "iota": "ι", "kappa": "κ",
        "lambda": "λ", "mu": "μ", "nu": "ν", "xi": "ξ", "omicron": "ο", "pi": "π", "rho": "ρ", "sigmaf": "ς", "sigma": "σ", "tau": "τ",
        "upsilon": "υ", "phi": "φ",
        "chi": "χ", "psi": "ψ", "omega": "ω", "thetasym": "ϑ", "upsih": "ϒ", "piv": "ϖ", "lrm": "\u{200E}", "rlm": "\u{200F}",
        "dagger": "†", "Dagger": "‡", "permil": "‰",
        "Prime": "″", "oline": "‾", "frasl": "⁄", "image": "ℑ", "weierp": "℘", "real": "ℜ", "alefsym": "ℵ", "crarr": "↵", "lArr": "⇐",
        "uArr": "⇑", "dArr": "⇓",
        "hArr": "⇔", "forall": "∀", "part": "∂", "exist": "∃", "empty": "∅", "nabla": "∇", "isin": "∈", "notin": "∉", "ni": "∋",
        "prod": "∏", "lowast": "∗", "prop": "∝",
        "ang": "∠", "and": "∧", "or": "∨", "cap": "∩", "cup": "∪", "int": "∫", "there4": "∴", "sim": "∼", "cong": "≅", "equiv": "≡",
        "sub": "⊂", "sup": "⊃", "nsub": "⊄",
        "sube": "⊆", "supe": "⊇", "oplus": "⊕", "otimes": "⊗", "perp": "⊥", "sdot": "⋅", "lceil": "⌈", "rceil": "⌉", "lfloor": "⌊",
        "rfloor": "⌋", "lang": "⟨", "rang": "⟩",
        "loz": "◊", "spades": "♠", "clubs": "♣", "hearts": "♥", "diams": "♦"
    ]

    private static func decoded(_ bytes: ArraySlice<UInt8>) -> String {
        guard bytes.contains(UInt8(ascii: "&")) else { return String(decoding: bytes, as: UTF8.self) }
        var result: [UInt8] = []
        var place = bytes.startIndex
        result.reserveCapacity(bytes.count)
        while place < bytes.endIndex {
            if bytes[place] == UInt8(ascii: "&"), let end = bytes[place...].prefix(12).firstIndex(of: UInt8(ascii: ";")),
                let sign = sign(String(decoding: bytes[(place + 1)..<end], as: UTF8.self))
            {
                result += Array(sign.utf8)
                place = end + 1
            } else {
                result.append(bytes[place])
                place += 1
            }
        }
        return String(decoding: result, as: UTF8.self)
    }

    /// The same as `decoded`, but slower and with the places.
    private static func placed(_ bytes: ArraySlice<UInt8>) -> (String, [Range<Int>]) {
        var result = String.UnicodeScalarView()
        var places: [Range<Int>] = []
        var place = bytes.startIndex
        places.reserveCapacity(bytes.count)
        while place < bytes.endIndex {
            let first = bytes[place]
            var end = place + 1
            var letters: String?
            if first == UInt8(ascii: "&"), let stop = bytes[place...].prefix(12).firstIndex(of: UInt8(ascii: ";")),
                let sign = sign(String(decoding: bytes[(place + 1)..<stop], as: UTF8.self))
            {
                (end, letters) = (stop + 1, sign)
            } else if first < 0x80 {
                result.append(Unicode.Scalar(first))
                places.append(place..<end)
            } else {
                end = min(place + (first < 0xE0 ? 2 : first < 0xF0 ? 3 : 4), bytes.endIndex)
                letters = String(decoding: bytes[place..<end], as: UTF8.self)
            }
            for sign in (letters ?? "").unicodeScalars {
                result.append(sign)
                places.append(place..<end)
            }
            place = end
        }
        return (String(result), places)
    }

    private static func sign(_ name: String) -> String? {
        guard name.hasPrefix("#") else { return names[name] }
        let digits = name.dropFirst()
        guard let number = digits.first.map({ "xX".contains($0) }) == true ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits) else {
            return nil
        }
        // Old programs write the numbers of Windows signs.
        if (128...159).contains(number) { return String(data: Data([UInt8(number)]), encoding: .windowsCP1252) }
        guard number >= 32 || [9, 10, 13].contains(number) else { return "" }
        return Unicode.Scalar(number).map { String(Character($0)) }
    }
}
