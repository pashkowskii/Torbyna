import Foundation

/// The few CSS properties that change how a text looks. Everything else is skipped.
struct HTMLStyle {
    private(set) var values: [Substring: Substring] = [:]
    /// Browsers write hundreds of properties into every tag.
    private static let used: Set<String> = [
        "font", "font-weight", "font-style", "font-size", "font-family", "text-decoration", "text-decoration-line", "vertical-align",
        "color", "background", "background-color",
        "white-space", "white-space-collapse", "text-align", "display", "visibility", "opacity", "margin", "margin-bottom",
        "list-style-type", "width", "height", "mso-hide", "mso-list"
    ]

    init(_ css: Substring = "") {
        for part in css.split(separator: ";") {
            guard let colon = part.firstIndex(of: ":") else { continue }
            let name = Self.trimmed(part[..<colon]).lowercased()
            guard Self.used.contains(name) else { continue }
            let value = Self.trimmed(part[part.index(after: colon)...])
            let pure = value.hasSuffix("!important") ? Self.trimmed(value.dropLast(10)) : value
            // Browsers write these a lot. The text keeps what it has from the tags around it.
            if !["inherit", "unset", "revert", "revert-layer"].contains(pure) { values[Substring(name)] = pure }
        }
    }

    subscript(_ name: Substring) -> String? { values[name].map { $0.lowercased() } }

    mutating func add(_ other: HTMLStyle) { values.merge(other.values) { $1 } }

    /// `font: italic bold 12px/1.5 Menlo` instead of separate properties, like Apple programs write it.
    var withFont: HTMLStyle {
        guard let font = self["font"] else { return self }
        var result = HTMLStyle()
        var family: [Substring] = []
        var hasSize = false
        for part in font.split(separator: " ") {
            if hasSize {
                family.append(part)
            } else if let size = part.split(separator: "/").first, size.first?.isNumber == true || size.first == ".",
                !size.allSatisfy(\.isNumber)
            {
                hasSize = true
                if Self.length(String(size)) != nil { result.values["font-size"] = size }
            } else if part == "italic" || part == "oblique" {
                result.values["font-style"] = part
            } else if part.hasPrefix("bold") || Int(part) != nil {
                result.values["font-weight"] = part
            }
        }
        result.values["font-family"] = Substring(family.joined(separator: " "))
        result.add(self)
        return result
    }

    private static func trimmed(_ text: Substring) -> Substring {
        var text = text.drop(while: \.isWhitespace)
        while text.last?.isWhitespace == true { text.removeLast() }
        return text
    }

    // MARK: Values

    /// In CSS pixels. `nil` for sizes that depend on something else.
    static func length(_ value: String) -> Double? {
        let units: [String: Double] = ["px": 1, "pt": 4 / 3, "cm": 37.8, "mm": 3.78, "in": 96, "rem": 16]
        for (unit, scale) in units where value.hasSuffix(unit) { return Double(value.dropLast(unit.count)).map { $0 * scale } }
        return Double(value) == 0 ? 0 : nil
    }

    private static let names: [String: UInt32] = [
        "red": 0xFF0000, "green": 0x008000, "blue": 0x0000FF, "yellow": 0xFFFF00, "orange": 0xFFA500, "purple": 0x800080, "pink": 0xFFC0CB,
        "brown": 0xA52A2A,
        "teal": 0x008080, "navy": 0x000080, "maroon": 0x800000, "olive": 0x808000, "lime": 0x00FF00, "aqua": 0x00FFFF, "cyan": 0x00FFFF,
        "fuchsia": 0xFF00FF,
        "magenta": 0xFF00FF, "gold": 0xFFD700, "crimson": 0xDC143C, "tomato": 0xFF6347, "coral": 0xFF7F50, "salmon": 0xFA8072,
        "indigo": 0x4B0082, "violet": 0xEE82EE,
        "darkred": 0x8B0000, "darkgreen": 0x006400, "darkblue": 0x00008B, "royalblue": 0x4169E1, "steelblue": 0x4682B4,
        "lightblue": 0xADD8E6, "lightgreen": 0x90EE90,
        "lightyellow": 0xFFFFE0
    ]

    /// `nil` for grays and for see-through colors: the panel has its own ones.
    static func color(_ value: String?, isBack: Bool = false) -> FormattedText.RGB? {
        guard let value, let (color, alpha) = parsed(value), [color.red, color.green, color.blue].allSatisfy(\.isFinite), alpha >= 0.15,
            !(isBack ? color.isGrayBack : color.isGray)
        else { return nil }
        // A see-through color looks like a lighter one on a usual page.
        return FormattedText.RGB(1 - alpha * (1 - color.red), 1 - alpha * (1 - color.green), 1 - alpha * (1 - color.blue))
    }

    private static func parsed(_ value: String) -> (FormattedText.RGB, alpha: Double)? {
        if value.hasPrefix("#") {
            var digits = value.dropFirst()
            if digits.count == 3 || digits.count == 4 { digits = Substring(digits.map { "\($0)\($0)" }.joined()) }
            guard digits.count == 6 || digits.count == 8, let number = UInt32(digits, radix: 16) else { return nil }
            return digits.count == 6 ? (rgb(number), 1) : (rgb(number >> 8), Double(number & 255) / 255)
        }
        guard let open = value.firstIndex(of: "(") else { return names[value].map { (rgb($0), 1) } }
        let name = value[..<open].trimmingCharacters(in: .whitespaces)
        let parts = value[value.index(after: open)...].split { ", /)".contains($0) }.map(String.init)
        func number(_ text: String, percentOf whole: Double) -> Double? {
            let result =
                text.hasSuffix("%")
                ? Double(text.dropLast()).map { $0 / 100 * whole } : Double(text.replacingOccurrences(of: "deg", with: ""))
            return result.flatMap { $0.isFinite ? $0 : nil }
        }
        func alpha(_ index: Int) -> Double { parts.count > index ? min(max(number(parts[index], percentOf: 1) ?? 1, 0), 1) : 1 }
        func unit(_ value: Double) -> Double { min(max(value, 0), 1) }
        switch name {
        case "rgb", "rgba":
            let values = parts.prefix(3).compactMap { number($0, percentOf: 255) }
            return values.count == 3 ? (.init(unit(values[0] / 255), unit(values[1] / 255), unit(values[2] / 255)), alpha(3)) : nil
        case "color" where parts.first == "srgb" || parts.first == "display-p3":
            let values = parts.dropFirst().prefix(3).compactMap { number($0, percentOf: 1) }
            return values.count == 3 ? (.init(unit(values[0]), unit(values[1]), unit(values[2])), alpha(4)) : nil
        case "hsl", "hsla":
            guard parts.count >= 3, let hue = number(parts[0], percentOf: 360), let saturation = number(parts[1], percentOf: 1),
                let light = number(parts[2], percentOf: 1)
            else { return nil }
            func channel(_ shift: Double) -> Double {
                let place = (shift + hue / 30).truncatingRemainder(dividingBy: 12)
                let positive = place < 0 ? place + 12 : place
                return unit(light - saturation * min(light, 1 - light) * max(-1, min(positive - 3, 9 - positive, 1)))
            }
            return (.init(channel(0), channel(8), channel(4)), alpha(3))
        case "oklch":
            guard parts.count >= 3, let light = number(parts[0], percentOf: 1), let chroma = number(parts[1], percentOf: 0.4),
                let hue = number(parts[2], percentOf: 360)
            else { return nil }
            let a = chroma * cos(hue * .pi / 180)
            let b = chroma * sin(hue * .pi / 180)
            let l = pow(light + 0.3963377774 * a + 0.2158037573 * b, 3)
            let m = pow(light - 0.1055613458 * a - 0.0638541728 * b, 3)
            let s = pow(light - 0.0894841775 * a - 1.2914855480 * b, 3)
            func channel(_ linear: Double) -> Double { unit(linear <= 0.0031308 ? 12.92 * linear : 1.055 * pow(linear, 1 / 2.4) - 0.055) }
            return (
                .init(
                    channel(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
                    channel(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
                    channel(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s)
                ), alpha(3)
            )
        default: return nil
        }
    }

    private static func rgb(_ number: UInt32) -> FormattedText.RGB {
        .init(Double(number >> 16 & 255) / 255, Double(number >> 8 & 255) / 255, Double(number & 255) / 255)
    }
}

/// Rules like `td`, `.xl65` and `p.p1`, which office programs write instead of styles in tags.
struct HTMLStyleSheet {
    private var rules: [String: HTMLStyle] = [:]
    /// The same styles are repeated in thousands of tags.
    private var known: [String: HTMLStyle] = [:]
    private static let limit = 5_000

    mutating func add(_ css: String) {
        for (names, style) in Self.rules(css) {
            let style = HTMLStyle(Substring(style))
            for name in names where rules.count < Self.limit { rules[name, default: HTMLStyle()].add(style) }
        }
    }

    /// The rules for a tag, a class or both, in their order.
    static func rules(_ css: String) -> [(names: [String], style: String)] {
        var rest = Substring(css.replacingOccurrences(of: "<!--", with: "").replacingOccurrences(of: "-->", with: ""))
        var result: [(names: [String], style: String)] = []
        while result.count < limit, let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}") {
            var names = rest[..<open]
            while let comment = names.range(of: "*/") { names = names[comment.upperBound...] }
            // These are for printers and for screens of another size.
            if names.drop(while: \.isWhitespace).lowercased().hasPrefix("@media") {
                rest = afterBlock(rest[open...])
                continue
            }
            let simple = names.split(separator: ",").prefix(50).map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { name in !name.isEmpty && !name.contains { " >:#[@*+~".contains($0) } }
            if !simple.isEmpty {
                result.append((simple, rest[rest.index(after: open)..<close].trimmingCharacters(in: .whitespacesAndNewlines)))
            }
            rest = rest[rest.index(after: close)...]
        }
        return result
    }

    /// What follows a block with rules inside. Nothing if it does not end.
    private static func afterBlock(_ css: Substring) -> Substring {
        var depth = 0
        for place in css.indices where css[place] == "{" || css[place] == "}" {
            depth += css[place] == "{" ? 1 : -1
            if depth == 0 { return css[css.index(after: place)...] }
        }
        return ""
    }

    /// The style in the tag itself is the strongest one.
    mutating func style(of name: String, _ attributes: [String: String]) -> HTMLStyle {
        var result = rules.isEmpty ? HTMLStyle() : rules[name] ?? HTMLStyle()
        if !rules.isEmpty, let classes = attributes["class"]?.lowercased().split(whereSeparator: \.isWhitespace).prefix(10) {
            for one in classes { if let style = rules["." + one] { result.add(style) } }
            for one in classes { if let style = rules[name + "." + one] { result.add(style) } }
        }
        if let own = attributes["style"] {
            let style = known[own] ?? HTMLStyle(Substring(own))
            known[own] = style
            result.add(style)
        }
        return result
    }
}
