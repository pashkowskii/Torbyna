import Foundation

/// Finds passwords, tokens and keys, only to blur them on the screen. Saving, search and pasting do not change.
public enum SecretFinder {
    /// The places to hide as UTF-16 ranges, in order and without overlaps. `isConcealed`: the source app marked the whole copy as confidential.
    /// `isRecognized`: the text was read from an image, so a password may have stray spaces.
    public static func ranges(in text: String, isConcealed: Bool = false, isRecognized: Bool = false) -> [NSRange] {
        let string = text as NSString
        let all = NSRange(location: 0, length: string.length)
        if isConcealed { return trimmed(all, string).map { [$0] } ?? [] }
        var found: [NSRange] = []
        for (rule, group) in tokens {
            rule.enumerateMatches(in: text, range: all) { match, _, _ in
                if let range = match?.range(at: group), range.length > 0, let range = trimmed(range, string) { found.append(range) }
            }
        }
        (isRecognized ? misreadNamed : named).enumerateMatches(in: text, range: all) { match, _, _ in
            if let match, let range = (isRecognized ? brokenValue(match, string) : nil) ?? namedValue(match, string, isRecognized) {
                found.append(range)
            }
        }
        pairs.enumerateMatches(in: text, range: all) { match, _, _ in
            if let range = match.flatMap({ namedValue($0, string, isRecognized) }) { found.append(range) }
        }
        cookies.enumerateMatches(in: text, range: all) { match, _, _ in
            guard let match, let line = [1, 2].map(match.range(at:)).first(where: { $0.location != NSNotFound }) else { return }
            cookie.enumerateMatches(in: text, range: line) { match, _, _ in if let range = match?.range(at: 1) { found.append(range) } }
        }
        labeled.enumerateMatches(in: text, range: all) { match, _, _ in
            if let range = match?.range(at: 1), !isReference(string.substring(with: range)) { found.append(range) }
        }
        cards.enumerateMatches(in: text, range: all) { match, _, _ in
            if let range = match?.range, let hidden = card(range, string) { found.append(hidden) }
        }
        found += lonelyWords(string)
        if isRecognized { found += misreadLines(string) }
        return merged(found)
    }

    // MARK: Known tokens

    private static func rule(_ pattern: String) -> NSRegularExpression { NSRegularExpression.constant(pattern) }

    /// Every one is a rule of its own: a search for a fixed beginning is many times faster than one for all of them.
    private static let prefixes: [String] = [
        #"gh[pousr]_[A-Za-z0-9]{20,}"#, #"github_pat_\w{20,}"#, #"gl(?:pat|dt|rt|cbt|ptt|ft|soat)-[\w-]{16,}"#,  // GitHub, GitLab
        #"(?:AKIA|ASIA)[A-Z0-9]{16}\b"#, #"AIza[\w-]{30,}"#, #"ya29\.[\w-]{20,}"#, #"GOCSPX-[\w-]{20,}"#,  // AWS, Google
        #"xox[a-z]-[\w-]{10,}"#, #"xapp-[\w-]{20,}"#, #"[sr]k_(?:live|test)_\w{10,}"#, #"whsec_[\w+/=]{16,}"#,  // Slack, Stripe
        #"sk-(?=[\w-]{0,200}\d)[\w-]{20,}"#, #"\d{8,10}:AA[\w-]{33}"#, #"npm_\w{30,}"#, #"pypi-[\w-]{40,}"#,  // `sk-`, Telegram, npm, PyPI
        #"SG\.[\w-]{16,}\.[\w-]{16,}"#, #"hf_[A-Za-z0-9]{30,}"#, #"do[opr]_v1_[a-f0-9]{40,}"#, #"shp(?:at|ca|pa|ss)_[a-fA-F0-9]{30,}"#,
        #"dckr_pat_[\w-]{20,}"#, #"lin_api_\w{30,}"#, #"ntn_\w{30,}"#, #"hv[sb]\.[\w-]{24,}"#, #"AGE-SECRET-KEY-1[A-Z0-9]{50,}"#,
        #"eyJ[\w-]{10,}(?:\.[\w-]+)*"#  // JSON Web Token
    ]

    /// A pattern and the group to hide. The type is written, otherwise older compilers give up on so long a list.
    private static let shapes: [(String, Int)] = [
        (#"-----BEGIN [A-Z ]*PRIVATE KEY(?: BLOCK)?-----([\s\S]+?)(?:-----END|\z)"#, 1),
        (#"hooks\.slack\.com/services/([\w/]+)"#, 1),
        (#"discord(?:app)?\.com/api/webhooks/\d+/([\w-]+)"#, 1),
        // postgres://user:password@host
        (#"://[^\s/:@"'<>]{0,100}:([^\s/@"'<>${}\[\]]+(?:@[^\s/@?#"'<>${}\[\]]+)*)@"#, 1),
        (
            #"(?i)[?&](?:access_token|refresh_token|id_token|auth_token|token|api_?key|key|sig|signature|password|secret|client_secret)=([^&\s#"'<>${}]{6,})"#,
            1
        ),
        (#"(?i)\bauthorization["']?\s{0,4}[:=,]\s{0,4}["']?(?:bearer|basic|token|apikey)\s+([\w.~+/=:-]{6,})"#, 1),
        (#"\b[Bb]earer\s+((?=[\w.~+/=-]*\d)[\w.~+/=-]{16,})"#, 1),
        (#"(?i)<[\w:.-]{0,40}(?:password|passwd|secret|token|apikey)>([^<\n${}]{4,})<"#, 1),
        // The key of a storage in Azure
        (#"(?i)\baccount_?key["']?\s{0,4}[:=]\s{0,4}["']?([\w+/]{40,}={0,2})"#, 1),
        // Command lines
        (#"(?i)\s--?(?:password|passwd|pass|token|secret|api-?key|access-?key)\s+["']?([^\s"'$<\-][^\s"'<>]{3,})"#, 1),
        (#"\b(?:mysql|mysqldump|mysqladmin|mariadb)\b[^\n|]{0,200}\s-p([^\s"'$]{4,})"#, 1),
        (#"\b(?:mysql|mysqldump|mysqladmin|mariadb)\b[^\n|]{0,200}\s-p["']([^"'\n]{4,})["']"#, 1),
        (#"\b(?:(?:docker|podman)\s+login\b[^\n|]{0,200}\s-p|redis-cli\b[^\n|]{0,200}\s-a)\s+["']?([^\s"'$]{4,})"#, 1),
        (#"\bsshpass\s+-p\s*["']?([^\s"'$]+)"#, 1),
        (#"\bcurl\b[^\n|]{0,300}\s(?:-u|--user)\s+["']?[^\s:"']+:([^\s"'$]+)"#, 1)
    ]

    private static let tokens: [(NSRegularExpression, Int)] = {
        let beginnings: [(String, Int)] = prefixes.map { (#"(?<![A-Za-z0-9_])"# + $0, 0) }
        return (beginnings + shapes).map { (rule($0.0), $0.1) }
    }()

    /// The header `Cookie: a=1; b=2` and the same in a cURL command
    private static let cookies = rule(#"(?i)\bcookie["']?\s{0,4}:\s{0,4}["']?([^\n"']*)|(?<!\S)(?:-b|--cookie)\s+\$?["']([^\n"']*)"#)

    /// Settings like `theme=dark` stay visible.
    private static let cookie = rule(
        #"(?i)(?:^|[\s;])(?!(?:domain|path|expires)=)[^\s=;]+=((?=[^\s;]*\d)(?=[^\s;]*[a-z])[^\s;\\]{8,}|[^\s;\\]{16,})"#
    )

    // MARK: Values with a telling name

    /// The name has to end with the word: "token" and "API_KEY", but not "tokenCount" or "password_field".
    private static let name =
        #"(password|passwd|passphrase|passcode|pwd|(?<![a-z])pass|secret|token|пароль|(?:api|access|secret|private|auth|signing|encryption|master|license)[ _-]?key)"#
        + #"(?:[_-]?(?:base|value|confirmation|\d{1,2}))?"#

    private static let named = rule(namedPattern(name)), misreadNamed = rule(namedPattern(misreadName))

    private static func namedPattern(_ name: String) -> String {
        "(?i)" + name + #"["'`\]]{0,2}(?:[ \t]?:[ \t]?[\w.?]+(?=[ \t]{0,8}=))?([ \t]{0,8}(?::=|=>|[:=]{1,3}|!==?)[ \t]{0,8})"#
            + value
    }

    /// `name: DB_PASSWORD` and `value: …` after it, in YAML, JSON and XML
    private static let pairs = rule(
        #"(?i)\b(?:name|key)["']?\s{0,3}[:=]\s{0,3}["']?[\w.:-]{0,60}?"# + name + #"["']?[,;]?\s{1,40}["']?value["']?(\s{0,3}[:=]\s{0,3})"#
            + value
    )

    /// A quote after `\` does not end the value. The number of such signs has a limit, because the search runs out of memory on too many.
    private static let value: String = {
        let quoted = ["\"", "'", "`"].map { quote in #"Q([^Q\\\n]*+(?:\\.[^Q\\\n]*+){0,5000}+)"#.replacingOccurrences(of: "Q", with: quote)
        }
        return "(?:" + quoted.joined(separator: "|") + #"|([^\s"'`,;]+))"#
    }()

    /// Small letters or a wavy underline in an editor may change one letter: "Rassword". It is still the same name.
    private static let misreadName: String = {
        let word = Array("password")
        let forms = word.indices.map { String(word[..<$0]) + #"\w?"# + String(word[($0 + 1)...]) }
        return name.replacingOccurrences(of: "(password|", with: "(password|" + forms.joined(separator: "|") + "|t0ken|")
    }()

    /// `password=value` that lost its sign: "password value" or "password -value". The value ends the line.
    private static let unsigned = rule(
        #"(?i)^\W{0,3}(?:\d{1,5}[ \t]+)?(?:export[ \t]+)?[\w.-]*?"# + misreadName + #"["'`]?[ \t]*[-–—~_.,:;=]?[ \t]*(?<=\W|_)(\S{6,256})$"#
    )

    /// The mistakes of recognition that leave no "name = value" in the line. The value has a digit and a letter.
    private static func misreadLines(_ text: NSString) -> [NSRange] {
        var found: [NSRange] = []
        var place = 0
        while place < text.length {
            let whole = text.lineRange(for: NSRange(location: place, length: 0))
            place = NSMaxRange(whole)
            guard let line = trimmed(whole, text), line.length <= 400 else { continue }
            let string = text.substring(with: line)
            if let value = unsigned.firstMatch(in: string, range: NSRange(location: 0, length: line.length))?.range(at: 2),
                value.location != NSNotFound,
                case let word = (string as NSString).substring(with: value), !word.matches(#"[(\[{<>|\\]"#),
                isBareSecret(word, separator: "", rest: "")
            {
                found.append(NSRange(location: line.location + value.location, length: value.length))
            } else if let word = string.range(of: #"^(\d{1,5}[ \t]+)?[=:-]?[ \t]*(?=\S+$)"#, options: .regularExpression),
                isRandom(String(string[word.upperBound...]))
            {
                // The name is lost completely and only the value is left.
                let start = string[..<word.upperBound].utf16.count
                found.append(NSRange(location: line.location + start, length: line.length - start))
            }
        }
        return found
    }

    /// Letters and digits without any order. Hashes and UUID are not secret.
    private static func isRandom(_ word: String) -> Bool {
        guard (16...256).contains(word.count), word.matches(#"^[\p{L}\d_+/-]+={0,2}$"#), word.matches("[A-Za-z]"),
            !word.matches(#"^[0-9a-fA-F-]+$|/.*/"#)
        else { return false }
        let digits = word.map(\.isNumber)
        let changes = zip(digits, digits.dropFirst()).filter { $0 != $1 }.count
        return Double(changes) >= 0.25 * Double(word.count)
    }

    /// A name on a line of its own and the value on the next one: a form on a screenshot or copied from a page.
    /// The value is one word with a digit and a letter.
    private static let labeled = rule(
        #"(?im)^[ \t]*(?:[\p{L}\d]+[ _-]){0,3}(?:password|passwd|passphrase|passcode|secret|token|пароль|(?:api|access|secret|private|auth|signing|encryption|master|license)[ _-]?key)[ \t]*+(?::[ \t]*+)?\r?\n"#
            + #"[ \t]*(?=\S*\d)(?=\S*\p{L})(?!\S*[(\[{<>|\\,;]|\S*=[^=\s]|\S*:$|\S+@\S+\.\w+[ \t]*$)(\S{6,256})[ \t]*$"#
    )

    private static let openName = rule("(?i)" + name + #"["'`\]]{0,2}[ \t]*[:=][ \t]*$"#)
    private static let bareName = rule(#"(?i)^[ \t]*(?:[\p{L}\d]+[ _-]){0,3}"# + name + #"[ \t]*$"#)

    /// What has to stand between a line of an image and the text to the right of it, so that the rules above see a name and its value.
    /// `nil` if the line does not end with a telling name.
    static func separator(after line: String) -> String? {
        let all = NSRange(location: 0, length: line.utf16.count)
        if openName.firstMatch(in: line, range: all) != nil { return " " }
        return bareName.firstMatch(in: line, range: all) != nil ? "\n" : nil
    }

    /// `PASSWORD=Qw7! meadow_92` instead of `Qw7!meadow_92`: the rest of the line belongs to the value too.
    private static func brokenValue(_ match: NSTextCheckingResult, _ text: NSString) -> NSRange? {
        let value = match.range(at: 6)
        guard value.location != NSNotFound else { return nil }
        let line = text.lineRange(for: NSRange(location: match.range.location, length: 0))
        // The name begins the line, otherwise it is a sentence or a command.
        guard
            text.substring(with: NSRange(location: line.location, length: match.range.location - line.location)).matches(
                #"^[ \t]*(export[ \t]+)?[\w.-]*$"#
            )
        else { return nil }
        var rest = text.substring(with: NSRange(location: value.location, length: NSMaxRange(line) - value.location))
        if let comment = rest.range(of: #"[ \t](#|//).*"#, options: .regularExpression) { rest = String(rest[..<comment.lowerBound]) }
        let pieces = rest.split(whereSeparator: \.isWhitespace)
        let separator = text.substring(with: match.range(at: 2))
        guard (2...4).contains(pieces.count),
            !pieces.dropFirst().contains(where: { $0.hasPrefix("-") || $0.contains("=") && !$0.hasSuffix("=") }),
            separator.contains("=") || !rest.matches(#"^[\p{L}\s.,:;!?'’…()-]+$"#),
            !rest.matches(#"[(\[{<>|\\]"#), isBareSecret(pieces.joined(), separator: separator, rest: "")
        else { return nil }
        return trimmed(NSRange(location: value.location, length: rest.utf16.count), text)
    }

    private static func namedValue(_ match: NSTextCheckingResult, _ text: NSString, _ isRecognized: Bool) -> NSRange? {
        for group in 3...5 where match.range(at: group).location != NSNotFound {
            let range = match.range(at: group)
            return isQuotedSecret(text.substring(with: range)) ? range : nil
        }
        if let whole = wholeValue(match, text) { return whole }
        var range = match.range(at: 6)
        var value = text.substring(with: range)
        // The next parameter of an address
        if let next = value.range(of: #"&\w+="#, options: .regularExpression) { value = String(value[..<next.lowerBound]) }
        while let last = value.last, ")]}".contains(last), !value.contains(where: { "([{".contains($0) }) { value.removeLast() }
        range.length = value.utf16.count
        guard range.length > 0 else { return nil }
        let rest = text.substring(with: NSRange(location: NSMaxRange(range), length: min(text.length - NSMaxRange(range), 40)))
        var separator = text.substring(with: match.range(at: 2))
        // "Password : value" is a type in code, but in an image the space is often a mistake.
        if isRecognized { separator = String(separator.drop(while: \.isWhitespace)) }
        return !value.matches(#"[(\[{<>|\\]"#) && isBareSecret(value, separator: separator, rest: rest) ? range : nil
    }

    /// In `DB_PASSWORD=value` and `Password: value` the value lasts to the next space, whatever signs it has.
    /// In a connection string it ends before the next `;name=`.
    private static func wholeValue(_ match: NSTextCheckingResult, _ text: NSString) -> NSRange? {
        let separator = text.substring(with: match.range(at: 2))
        let start = match.range(at: 6).location
        guard ["=", ": ", " = "].contains(separator) else { return nil }
        // Not the whole line: it may have a million characters.
        let place = max(0, match.range.location - 100)
        let before = text.substring(with: NSRange(location: place, length: match.range.location - place))
        guard let name = before.range(of: #"(^|[\n;"'`])[ \t]*([\p{L}\d_.-]+[ \t]+){0,3}[\w.-]*$"#, options: .regularExpression),
            place == 0 || name.lowerBound > before.startIndex
        else { return nil }
        let near = NSRange(location: start, length: min(text.length - start, 1000))
        let end = text.rangeOfCharacter(from: .newlines, range: near).location
        let whole = text.substring(with: end == NSNotFound ? near : NSRange(location: start, length: end - start))
        var line = whole
        // Inside quotes it ends with them or with a line break of the string.
        if let first = before[name].first, ";\"'`".contains(first),
            let end = line.range(of: first == ";" ? #"\\*["'`]|\\+[nrt]"# : #"\\+[nrt"'`]|"# + String(first), options: .regularExpression)
        {
            line = String(line[..<end.lowerBound])
        }
        if let next = line.range(of: #"[;,&][ \t]*\w[\w \t]*=(?![=\s]|$)"#, options: .regularExpression) {
            line = String(line[..<next.lowerBound])
        }
        var value = String(line.prefix { !$0.isWhitespace })
        while let last = value.last, ",;".contains(last) || ")]}".contains(last) && !value.contains(where: { "([{".contains($0) }) {
            value.removeLast()
        }
        let length = value.utf16.count
        guard length < 1000, !isExpression(value, line),
            isBareSecret(value, separator: separator, rest: String(whole.dropFirst(value.count)))
        else { return nil }
        return NSRange(location: start, length: length)
    }

    /// A call, a type, a list or a condition in code.
    private static func isExpression(_ value: String, _ line: String) -> Bool {
        value.matches(
            #"^-?[()\[{<>|\\]|=>|->|&&|\|\||[=!]=.|^[A-Za-z]:\\|^[A-Z][a-z]+(\\[A-Z][A-Za-z]+)+$|(^[A-Za-z]{1,2}|[+(\[=:?|])["'`]"#
        ) || value.matches(alternatives)
            || line.matches(#"^[A-Za-z_$][\w.$:?!]*(\(.*\)|\[.*\]|\{.*\}|<.*>)($|[\s.,;:)\]}?!+|&<(\[-])"#)
            || line.matches(#"^[A-Za-z_$][\w.$:]*(?=[(\[{<])[\w\s.,:"'()\[\]{}<>=&-]*[(\[{,]\s*$"#)
    }

    /// `string|null`, `required|min:8`
    private static let alternatives = #"^[A-Za-z_]+(\[\])?(\|[A-Za-z_]+(:[\w,]+)?(\[\])?)+$"#

    private static func isQuotedSecret(_ value: String) -> Bool {
        // `"\"$token\""` has quotes of its own.
        let value = value.trimmingCharacters(in: CharacterSet(charactersIn: #"\"'"#))
        guard value.count >= 4, !isReference(value), !value.matches(typeOrState), !value.matches(alternatives) else { return false }
        // "Enter your password" is a label. A passphrase usually has something else than words.
        // "Must contain at least 8 characters" has a number between the words.
        if value.contains(" ") {
            return !value.matches(#"^[\p{L}\s.,:;!?'’…()-]+$|^(\p{L}+,?\s+){2,}\d{1,3}\+?\s+[\p{L}\s.,:;!?'’…()-]+$"#)
                && !value.matches(#"[<>{}%]"#) && value.count <= 100
        }
        return !value.matches(#"(?i)^[\p{L}_-]*(password|passwd|token|secret|key|пароль)[\p{L}_-]*$"#)
    }

    /// A type in code, or what a form and a log say about a password.
    private static let typeOrState =
        #"(?i)^(string|str|text|varchar|char|number|int|integer|bool|boolean|bytes?|data|any|object|optional|undefined|required|none|null|true|false|self|this|void|uuid|secretstr|unknown|default|include|omit"#
        + #"|valid|invalid|expired|revoked|missing|incorrect|wrong|changed|updated|disabled|enabled|змінено|оновлено|невірний|неправильний|недійсний|прострочений|відсутній|обов['’ʼ]язковий)[?!.]?$"#

    /// Without quotes the value may be an expression or a type, so it has to look like a literal.
    private static func isBareSecret(_ value: String, separator: String, rest: String) -> Bool {
        guard value.count >= 4, !isReference(value),
            !value.matches(typeOrState),
            !value.matches(#"(?i)^[\p{L}_.-]*(password|passwd|token|secret|key|пароль)[\p{L}_.-]*$"#)
        else { return false }
        let endsLine = rest.matches(#"^[ \t]*(#.*|//.*)?(\r?\n|$)"#)
        // PASSWORD=value in settings and commands
        if separator == "=" { return !value.matches(#"^[A-Za-z_]\w*(\.\w+)+$"#) }
        if value.matches(#"^\d+$"#) { return value.count >= 6 }
        if separator.hasPrefix(":"), separator.hasSuffix(" ") || separator.hasSuffix("\t"),
            separator.trimmingCharacters(in: .whitespaces) == ":",
            endsLine, !value.matches(#"^\w+(\.\w+)+$"#)
        {
            return true
        }
        return value.count >= 6 && value.matches(#"\d"#) && value.matches(#"\p{L}"#) && !value.matches(#"^[A-Za-z_]+\d{1,2}$"#)
            && !value.matches(#"^[A-Za-z_]\w*(\.\w+)+$"#)
    }

    /// A variable, a path, an address or a placeholder instead of a value.
    private static func isReference(_ value: String) -> Bool {
        value.matches(
            #"^(\$(?!\w*[!@#%^*~]\w|(?=\w*[a-z])(?=\w*[A-Z])\w*\d\w*\d\w*$)|%\w+%$|%[sdv@({]|%[a-z][({\[]|\{\{|<|\*+$|\.{3}|…|[xX]+$|#\{|[@&]([{(]|\w+[./(\[]|[A-Za-z_]+\d{0,2}$)|(~|\.{1,2})?/[\w./-]*$|https?://)"#
        )
            || value.matches(#"(?i)^(your|my|the|insert|enter|replace)[ _-]"#)
            || value.matches(#"(process\.env|os\.environ|import\.meta|secrets\.|vars\.)"#)
    }

    // MARK: Bank cards

    private static let cards = rule(
        #"(?<![\d.\-+#])(?:3[47]\d{2}([ -]?)\d{6}\1\d{5}|(?:4\d{3}|5[1-5]\d{2}|2[2-7]\d{2}|6\d{3})([ -]?)\d{4}\2\d{4}\2\d{4})(?![\d.\-])"#
    )

    /// The last four digits stay visible.
    private static func card(_ range: NSRange, _ text: NSString) -> NSRange? {
        let digits = text.substring(with: range).compactMap(\.wholeNumberValue)
        let sum = digits.reversed().enumerated().reduce(0) { sum, digit in
            let value = digit.offset % 2 == 1 ? digit.element * 2 : digit.element
            return sum + (value > 9 ? value - 9 : value)
        }
        guard sum.isMultiple(of: 10), Set(digits).count > 1 else { return nil }
        return trimmed(NSRange(location: range.location, length: range.length - 4), text)
    }

    // MARK: A password copied alone

    /// The first line is the one that the list shows. In a longer text a line of one word is rarely a password.
    private static func lonelyWords(_ text: NSString) -> [NSRange] {
        var lines: [NSRange] = []
        var place = 0
        while place < text.length, lines.count <= 5 {
            let line = text.lineRange(for: NSRange(location: place, length: 0))
            if let line = trimmed(line, text) { lines.append(line) }
            place = NSMaxRange(line)
        }
        if lines.count > 5 { lines = [lines[0]] }
        return lines.filter { (8...256).contains($0.length) && isPassword(text.substring(with: $0)) }
    }

    static func isPassword(_ word: String) -> Bool {
        guard word.matches(#"^[!-~]+$"#), word.matches(#"[A-Za-z]"#) else { return false }
        // Passwords suggested by macOS and Safari
        if word.matches(#"^[A-Za-z0-9]{6}(-[A-Za-z0-9]{6}){2,3}$"#) { return word.matches("[A-Z]") && word.matches("[a-z]") }
        guard !word.matches(#"^[0-9a-fA-F-]+$"#),  // hashes and UUID
            !word.matches(
                #"^\S+@[\w-]+(\.[\w-]+)+[.,;:]?$|^[a-z_][a-z\d_.-]+@[a-z][a-z-]*\d{0,3}$|\w@[\^~]?v?\d|://|^v?\d+\.\d+|%[0-9A-F]{2}|&\w+;|&&|\|\||[=!<>+*|]="#
            ),  // addresses, versions, code
            !word.matches(#"^[$&#%*!~+.\-/@\\]\w+[;,]?$|^\$\w+[/.:]|^[@.#]|\w\(|\w\[|\]|[;{}<>"'`\\]|\)[.,;:]?$|->|::"#),
            !word.matches(#"/.*[/.]|[./].*/|\.[A-Za-z]{2,4}\d?$|\w=\S*$(?<!=)"#)
        else { return false }  // paths, files, assignments
        let kinds = word.unicodeScalars.map { scalar -> Int in
            switch scalar {
            case "a"..."z": 0
            case "A"..."Z": 1
            case "0"..."9": 2
            default: 3
            }
        }
        let changes = zip(kinds, kinds.dropFirst()).filter { $0 != $1 }.count
        let marks = word.filter { "!@#$%^&*?~".contains($0) }.count
        if marks > 0, word.count <= 64 {
            if kinds.contains(2) { return changes >= 2 }
            return marks > 1 && kinds.contains(0) && kinds.contains(1) && changes >= 4
        }
        // Random letters and digits change their kind much more often than names in code.
        let isMixed = kinds.contains(0) && kinds.contains(1) && kinds.filter { $0 == 2 }.count >= 2
        guard isMixed, word.count >= 10, word.matches(#"^[A-Za-z0-9_+/-]+={0,2}$"#) else { return false }
        if word.count >= 14 { return Double(changes) >= 0.42 * Double(word.count) }
        return changes * 2 >= word.count
            && zip(kinds, kinds.dropFirst()).filter { $0 == 2 && $1 != 2 }.count + (kinds.last == 2 ? 1 : 0) > 1
    }

    // MARK: Ranges

    private static func trimmed(_ range: NSRange, _ text: NSString) -> NSRange? {
        var start = range.location
        var end = NSMaxRange(range)
        func isBlank(_ place: Int) -> Bool {
            Unicode.Scalar(text.character(at: place)).map(CharacterSet.whitespacesAndNewlines.contains) ?? false
        }
        while start < end, isBlank(start) { start += 1 }
        while end > start, isBlank(end - 1) { end -= 1 }
        return start < end ? NSRange(location: start, length: end - start) : nil
    }

    static func merged(_ ranges: [NSRange]) -> [NSRange] {
        ranges.sorted { $0.location < $1.location }.reduce(into: []) { result, range in
            if let last = result.last, NSMaxRange(last) >= range.location {
                result[result.count - 1] = NSUnionRange(last, range)
            } else {
                result.append(range)
            }
        }
    }
}
