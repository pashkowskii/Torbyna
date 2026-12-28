import Foundation

/// Signs of languages and file formats in a text without a file name.
enum LanguageRules {
    /// The beginning of a text prepared for the rules.
    struct Sample {
        /// Very long lines are cut: one pattern must not take a quadratic time on them.
        let text: String
        /// Lines that are not blank.
        let lines: [Substring]
        fileprivate let object: NSString

        init(_ original: String) {
            text = original.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
                .prefix(400)
                .map { $0.prefix(400) }
                .joined(separator: "\n")
            lines = text.split(separator: "\n").filter { $0.contains { !$0.isWhitespace } }
            object = text as NSString
        }

        func has(_ rule: Rule) -> Bool { rule.regex.firstMatch(in: text, range: NSRange(location: 0, length: object.length)) != nil }
        func has(_ pattern: String) -> Bool { text.matches(pattern) }
        func all(_ pattern: String) -> Bool { lines.allSatisfy { String($0).matches(pattern) } }
        func count(_ pattern: String) -> Int { lines.count { String($0).matches(pattern) } }

        /// Brackets, assignments or other signs that sentences do not have.
        var looksLikeCode: Bool { has(#"[{}\[\]<>=;$\\|&]|\w\(|\w\.\w+\(|(?m)^\s*[\w-]+:( \S+)?$|^\s*[-#/@.]"#) }
    }

    struct Rule {
        let weight: Int
        fileprivate let regex: NSRegularExpression
        init(_ weight: Int, _ pattern: String) {
            self.weight = weight
            // The patterns are constants, the tests build all of them.
            regex = try! NSRegularExpression(pattern: pattern, options: .anchorsMatchLines)
        }
    }

    static func detect(_ sample: Sample) -> ClipType {
        if let format = format(sample) { return .code(format) }
        if isSQL(sample.text.trimmingCharacters(in: .whitespacesAndNewlines)) { return .code(.sql) }
        func score(_ rules: [Rule]) -> Int { rules.reduce(0) { $0 + (sample.has($1) ? $1.weight : 0) } }
        let scores = rules.mapValues(score).sorted { $0.value > $1.value }
        // Two languages with equal scores mean that the text fits both.
        if scores[0].value >= 3, scores[0].value > scores[1].value { return .code(variant(of: scores[0].key, sample)) }
        return max(scores[0].value, score(genericRules)) >= 2 ? .code(nil) : ClipType(.text)
    }

    /// Languages with a common base compete as one, the special signs then choose between them.
    private static func variant(of language: ClipLanguage, _ sample: Sample) -> ClipLanguage {
        func has(_ language: ClipLanguage) -> Bool { variantRules[language]!.contains(where: sample.has) }
        switch language {
        case .javascript:
            let isTyped = has(.typescript)
            return has(.jsx) ? (isTyped ? .tsx : .jsx) : (isTyped ? .typescript : .javascript)
        case .c: return has(.objectivec) ? .objectivec : has(.cpp) ? .cpp : .c
        case .bash: return has(.zsh) ? .zsh : .bash
        case .css: return has(.scss) ? .scss : .css
        default: return language
        }
    }

    // MARK: Formats by structure

    private static func format(_ sample: Sample) -> ClipLanguage? {
        if sample.has(#"(?m)^diff --git |^@@ -\d+(,\d+)? \+\d+(,\d+)? @@|^--- \S.*\n\+\+\+ \S|^Subject: \[PATCH|^ \S+ +\| +\d+ \+*-*$"#) {
            return .diff
        }
        if sample.has(#"(?m)^-(\S|\s\s)"#), sample.has(#"(?m)^\+(\S|\s)"#), sample.all(#"^[ +-]"#) { return .diff }
        if isLog(sample) { return .log }
        if sample.has(#"\\(documentclass|begin|end|usepackage|(sub)*section|textbf|textit|cite|label)\{"#) { return .latex }
        if let markup = markup(sample) { return markup }
        if isIgnoreFile(sample) { return .ignorefile }
        if isMarkdown(sample) { return .markdown }
        if isDockerfile(sample) { return .dockerfile }
        if sample.has(#"(?m)^module \S+\s*\n(.*\n)*go \d"#) || sample.has(#"(?m)^\s*(require )?[\w-]+(\.[\w-]+)+/\S+ v\d+\.\d+\.\d+"#) {
            return .gomod
        }
        if sample.has(#"(?m)^\s*gem ['"][\w-]+['"]"#) { return .gemfile }
        if sample.has(
            #"(?m)^\.PHONY:|^(?!(case|default|else|try|finally|except|do|public|private|protected)\b)[\w./%$()-]+( [\w./%$()-]+)*\s*:(?!=)[^=\n;{,]*\n\t[^\t\n]"#
        ) {
            return .makefile
        }
        if let settings = sections(sample) { return settings }
        if isEnvironment(sample) { return .env }
        if let yaml = yaml(sample) { return yaml }
        if isTable(sample) { return .csv }
        return nil
    }

    private static func isLog(_ sample: Sample) -> Bool {
        if sample.has(#"(?m)^goroutine \d+ \[|^Traceback \(most recent call last\):|^\s+at [\w.$<>]+\([\w.]+(:\d+)?\)\s*$"#) { return true }
        // Traces of JavaScript, .NET and Ruby, and an access log. A document may have them in a block of code.
        if !sample.has("(?m)^\\s*```"),
            sample.has(
                #"(?m)^\s+at (\S.*[ (])?(?=\S*[/.]|node:|<anonymous>)\S+:\d+:\d+\)?\s*$|^\s+at \S.* in \S.*:line \d+\s*$|^\s+from \S+:\d+:in |^\S+ \S+ \S+ \[\d\d/[A-Z][a-z]{2}/\d{4}:\d\d:\d\d:\d\d "#
            )
        {
            return true
        }
        let isSystem = sample.count(#"^[A-Z][a-z]{2} [ \d]\d \d\d:\d\d:\d\d \S+ \S+: "#)
        if isSystem > 0, isSystem * 2 >= sample.lines.count { return true }
        let dated = sample.count(#"^\S{0,8}\d{4}[-/]\d\d[-/]\d\d[T ]\d\d:\d\d|^\[?\d\d:\d\d:\d\d"#)
        return dated > 0 && dated * 2 >= sample.lines.count
            && sample.has(
                #"\b(TRACE|DEBUG|INFO|NOTICE|WARN|WARNING|ERROR|FATAL|CRITICAL)\b|\blevel=\w|\[(trace|debug|info|notice|warn|warning|error|fatal)\]"#
            )
    }

    private static let htmlTags =
        "html|head|body|div|span|dl|dt|dd|center|font|p|a|ul|ol|li|table|thead|tbody|tr|td|th|form|input|button|label|select|option|textarea|section|article|header|footer|main|nav|aside|h[1-6]|img|br|hr|script|style|link|meta|title|strong|em|b|i|small|code|pre|iframe|video|canvas"

    private static func markup(_ sample: Sample) -> ClipLanguage? {
        if sample.has(#"<\?(php\b|=)"#) { return .php }
        if sample.has(#"^\s*<\?xml\b"#) { return .xml }
        if sample.has(#"<%[=#-]? ?\w[^%\n]*%>|<%[=#-]? [^%\n]*\w[^%\n]*%>"#) { return .erb }
        guard sample.has(#"^\s*<[!A-Za-z]"#), sample.has(#"</[\w:.-]+>|/>|<!DOCTYPE|<!--"#) else { return nil }
        if sample.has(#"(?m)^<template\b|<script setup\b|\s(v-(if|for|model|bind|on|show)|@click)\b"#) { return .vue }
        if sample.has(#"\{[#/:](if|each|else|await)\b|\son:\w+="#) { return .svelte }
        guard sample.text.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix(">") else { return nil }
        if sample.has(#"\sclassName=|\s\w+=\{|>\{\w"#) { return .jsx }
        return sample.has("(?i)^\\s*<(!DOCTYPE html|!--|(\(htmlTags))[\\s>/])") ? .html : .xml
    }

    private static func isMarkdown(_ sample: Sample) -> Bool {
        let signs: [(Int, String)] = [
            (3, #"(?m)^\|?\s*:?-{3,}:?\s*(\|\s*:?-{3,}:?\s*)+\|?\s*$"#), (3, #"(?m)\n```\w*\s*$"#), (2, #"(?m)^#{2,6} \S"#),
            (1, #"(?m)^# \S"#),
            (2, #"\[[^\]\n]+\]\((https?:|\.{0,2}/|#|mailto:)[^)\s]*\)"#), (2, #"(?m)^\s*[-*] \[[ x]\] "#), (1, #"\*\*\w[^*\n]*\*\*"#),
            (1, #"(?m)(^|\s)`[^`\n]+`([\s.,:;)]|$)"#), (1, #"(?m)^\s*([-*]|\d+\.) \S"#)
        ]
        return signs.reduce(0) { $0 + (sample.has($1.1) ? $1.0 : 0) } >= 3
    }

    private static func isDockerfile(_ sample: Sample) -> Bool {
        let hasImage = sample.has(#"(?m)^FROM (--platform=\S+ )?[a-z][\w./:${}@-]*( (AS|as) [\w-]+)?\s*$"#)
        let steps = [
            #"(?m)^(RUN|COPY|ADD|WORKDIR|USER|VOLUME|ENTRYPOINT|CMD|SHELL|HEALTHCHECK|ONBUILD) (--\w|[a-z./\[$"{])"#,
            #"(?m)^(ENV|LABEL) [\w.-]+[= ]\S"#, #"(?m)^ARG \w+(=.*)?\s*$"#, #"(?m)^EXPOSE \d"#, #"(?m)^(ENTRYPOINT|CMD) \[""#,
            #"(?m)^WORKDIR /"#, #"(?m)^RUN [a-z].*(&&|\\$|\binstall\b)"#
        ].count(where: sample.has)
        return hasImage && (steps > 0 || sample.has(#"(?m)^FROM \S+([:/]\S+| (AS|as) )"#)) || steps > 1
    }

    /// INI and TOML: names in square brackets with values under them.
    private static func sections(_ sample: Sample) -> ClipLanguage? {
        guard sample.has(#"(?m)^\s*\[{1,2}[\w .:"'/@*{},-]+\]{1,2}\s*$"#) else { return nil }
        let lines = sample.lines.filter { !String($0).matches(#"^\s*([#;]|\[{1,2}[^\]]+\]{1,2}\s*$)"#) }
        // The items of a multi-line array of TOML count as values too.
        let values = lines.filter {
            String($0).matches(#"^\s*("[^"]*"|\]),?\s*(#.*)?$"#)
                || String($0).matches(#"^\s*["\w][\w.\-"@ ]*\s*=[^=]"#) && !$0.hasSuffix(";")
        }
        guard !values.isEmpty, values.count * 10 >= lines.count * 7 else { return nil }
        let isTOML = sample.has(#"(?m)^\s*\[\[|^\s*["\w.-]+ ?= ?(["\[{']|(true|false)\s*$|\d{4}-\d\d-\d\d)"#)
        return isTOML ? .toml : .ini
    }

    private static func isEnvironment(_ sample: Sample) -> Bool {
        // "a=1" in lower case is anything, a name of two words is a setting.
        sample.count(#"^\w+="#) >= 2 && sample.all(#"^([A-Z][A-Z0-9_]*=.*|[a-z][a-z0-9]*_\w+=\S*|#.*)$"#)
    }

    private static func isTable(_ sample: Sample) -> Bool {
        guard sample.lines.count >= 2 else { return false }
        if sample.lines.count >= 4, sample.all(#"^[\w.-]+,[\w.-]+$"#) { return true }
        return [",", ";", "|"].contains { separator in
            let counts = Set(
                sample.lines.map { line in
                    line.replacingOccurrences(of: #""[^"]*""#, with: "", options: .regularExpression).count { String($0) == separator }
                }
            )
            guard counts.count == 1, let count = counts.first, count >= 1, count >= 2 || sample.all(#"^""#) else { return false }
            // After a comma of a sentence there is a space, and code has brackets.
            return !sample.lines.contains {
                $0.contains(separator + " ") || $0.hasSuffix(separator) || String($0).matches(#"^[^"]*[(){}<>=]"#)
            }
        }
    }

    private static func isIgnoreFile(_ sample: Sample) -> Bool {
        let lines = sample.lines.filter { !$0.hasPrefix("#") }
        guard lines.count >= 2, lines.allSatisfy({ !$0.contains(" ") && !$0.contains("://") && !$0.contains("\t") }) else { return false }
        guard lines.allSatisfy({ String($0).matches(#"^[!/.*\w\[][\w./*\[\]?@~+-]*$"#) }) else { return false }
        let signs = lines.count {
            String($0).matches(
                #"^!|^\*\.|^\*\*/|^[\w.-]+/$|^/(?!usr|etc|var|Users|home|opt|tmp|bin|Library|private)[\w./-]+/?$|^\.[\w-]+$|^node_modules$"#
            )
        }
        return signs >= 2 && lines.contains { String($0).matches(#"\*|/$|^!"#) }
    }

    // MARK: YAML

    private static func yaml(_ sample: Sample) -> ClipLanguage? {
        var lines: [(indent: Int, text: String)] = []
        var blockIndent: Int?
        for line in sample.lines {
            let indent = line.prefix { $0 == " " }.count
            // The text of a "key: |" block may be anything.
            if let block = blockIndent, indent > block { continue }
            blockIndent = nil
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("#") || text == "---" { continue }
            if text.matches(#"[:-] [|>][+-]?$"#) { blockIndent = indent }
            lines.append((indent, text))
        }
        guard lines.count >= 2 else { return nil }
        let key = #"^(- )*("[^"\n]+"|'[^'\n]+'|[\p{L}\d_/@.$][^\s:#,;()]*(:[^\s:#,;()]+)*):(\s|$)"#
        guard lines.allSatisfy({ ($0.text.matches(key) || $0.text.matches(#"^- \S"#)) && !$0.text.matches(#"[,;{]$"#) }) else { return nil }
        let keys = lines.filter { $0.text.matches(key) }
        guard !keys.isEmpty else { return nil }
        let isNested = zip(lines, lines.dropFirst()).contains { line, next in
            // A nested value, or the second key of an item of a list.
            next.indent > line.indent && (line.text.matches(#":\s*(#.*)?$"#) || (line.text.matches(#"^- .*: "#) && next.text.matches(key)))
        }
        // "Agenda:" with a list under it is a note. Keys of settings are in lower case, or have keys under them.
        let lower = keys.count { $0.text.matches(#"^(- )*["']?[\p{Ll}\d_/@.$]"#) }
        let hasInnerKeys = zip(lines, lines.dropFirst()).contains {
            $1.indent > $0.indent && $0.text.hasSuffix(":") && $1.text.matches(key)
        }
        // A piece from the middle of a file: only indented keys.
        let isPiece = lines.count >= 3 && keys.count == lines.count && lines.allSatisfy { $0.indent >= 2 }
        // Notes are not written in Latin letters only.
        let isLatin = keys.allSatisfy { $0.text.matches(#"^(- )*["']?[A-Za-z_]"#) }
        guard isLatin ? isPiece || (isNested && (hasInnerKeys || lower * 2 >= keys.count)) : hasInnerKeys && lower * 2 >= keys.count else {
            return nil
        }
        if sample.has(#"(?m)^\s*runs-on: |^\s*(- )?uses: [\w.-]+/[\w./-]+@"#) { return .githubactions }
        if sample.has(#"(?m)^\s*apiVersion: "#), sample.has(#"(?m)^\s*kind: "#) { return .kubernetes }
        let hasImage = sample.has(#"(?m)^\s*(image: \S|build:)"#)
        if hasImage, sample.has(#"(?m)^services:|^\s*(ports|restart|volumes|depends_on|container_name|healthcheck):"#),
            !sample.has(#"(?m)^\s*(containers|stage|script):"#)
        {
            return .dockercompose
        }
        return .yaml
    }

    // MARK: SQL

    private static func isSQL(_ text: String) -> Bool {
        let body = text.replacingOccurrences(of: #"^(\s*--[^\n]*\n)+\s*"#, with: "", options: .regularExpression)
        let statement =
            #"^(select\b.+?\bfrom\s+\S|insert\s+into\s+\S|update\s+\S+\s+set\s+\S|delete\s+from\s+\S|create\s+(or\s+replace\s+)?(unique\s+)?(table|index|view|materialized\s+view|database|schema|function|type|extension|trigger|user|role|sequence)\s+\S|alter\s+table\s+\S|drop\s+(table|index|view)\s+\S|with\s+\w+\s+as\s*\(|(grant|revoke)\s+\S.*\s(on|to|from)\s+\S|truncate\s+(table\s+)?\S+;)"#
        guard body.matches("(?is)" + statement) else { return false }
        // "SELECT a plan from the list" and "Create a table for the guests;" are sentences. SQL has capital keywords, operators or no articles.
        if body.matches(
            #"(?s)^[A-Z]{4,}\s(.*?\s)?(FROM|INTO|SET|AS|ON|TO|TABLE|INDEX|VIEW|DATABASE|SCHEMA|FUNCTION|TYPE|EXTENSION|TRIGGER|USER|ROLE|SEQUENCE)\b"#
        ) || body.matches("[*=]") {
            return true
        }
        return (body.hasSuffix(";") || body.matches(#"(?i)\b(where|join|limit|order by|group by)\b"#))
            && !body.matches(#"(?i)\s(the|an|our|your|my|this|new)\s"#)
    }

    // MARK: Languages by constructs

    /// 3 is enough on its own and hardly exists in the other languages, 1 only supports other signs.
    private static let rules: [ClipLanguage: [Rule]] = [
        .go: [
            // Many of these are enough on their own: short pieces of Go are copied often.
            Rule(
                3,
                #"\bfunc (\(\w* ?\*?\w+(\[.+\])?\) )?\w+(\[[^\]\n]+\])?\([^:\n]*\) +(?!throws|async|rethrows|where)(\(.+\)|[*\[\]\w.]+(\{\})?) *(\{|$)"#
            ),
            Rule(3, #"\bfunc \(\w* ?\*?\w+(\[.+\])?\) \w+\("#),
            Rule(3, #"^\s*(if |for |switch )?[a-z_]\w*(, \w+)* := (-?\d+\s*$|[^$\n]*[("&\[{`][^\n]*[^;\s]\s*$|[^$\n]*[({\[]\s*$)"#),
            Rule(
                3,
                #"^\s*(var )?\w+ +(\*|\[\d*\])+(string|bool|byte|rune|error|any|uintptr|u?int(8|16|32|64)?|float(32|64)|[a-z]\w*\.[A-Z]\w*)\s*(`.*|//.*|/\*.*|= .*)?$"#
            ),
            Rule(
                3,
                #"^\s*var \w+(, \w+)* (string|bool|byte|rune|error|any|uintptr|u?int(8|16|32|64)?|float(32|64)|[a-z]\w*\.[A-Z]\w*)\s*(//.*|= .*)?$"#
            ),
            Rule(
                3,
                #"^[ \t]*\w+ +(\*|\[\d*\])*(string|bool|byte|rune|error|any|uintptr|u?int(8|16|32|64)?|float(32|64)|[a-z]\w*\.[A-Z]\w*)[ \t]*\n[ \t]*\w+ +(\*|\[\d*\])*(string|bool|byte|rune|error|any|uintptr|u?int(8|16|32|64)?|float(32|64)|[a-z]\w*\.[A-Z]\w*)[ \t]*$"#
            ),
            Rule(
                3,
                #"^type \w+(\[.+\])? (\*|\[\d*\]|map\[|func\(|struct\b|interface\b|(string|bool|byte|rune|error|any|uintptr|u?int(8|16|32|64)?|float(32|64)|[a-z]\w*\.[A-Z]\w*)\s*$)"#
            ),
            Rule(3, #"`(json|yaml|xml|db|env|bson|gorm|validate|mapstructure|protobuf):""#),
            Rule(
                3,
                #"\bstruct\{\}|\binterface\{\}|\bmake\((\[\]|map\[|chan )|<-chan\b|\bchan<-|\bchan (struct|string|int|error|bool)\b|\biota\b"#
            ),
            Rule(3, #"\bctx context\.Context\b|\*testing\.[TBMF]\b|\berr [!=]= nil\b|\berrors\.(New|Is|As)\("#),
            Rule(3, #"\b[tb]\.(Errorf|Fatalf|Fatal|Skipf|Logf|Helper|Parallel)\(|\w[fF]\((\w+, )?"[^"\n]*%[+#]?[vwqT]\b"#),
            Rule(3, #"(^|[\s(:,=])&(\w+\.)?[A-Z]\w*\{"#),
            Rule(3, #"^\s*(defer|go) \w+(\.\w+)*\(.*\)\s*$"#),
            Rule(3, #"^\s*(\w+ )?"[a-z][\w-]*(\.[\w-]+)+/[\w./-]+"\s*$"#),
            Rule(3, #"\[\](string|byte|rune|bool|error|any|u?int(8|16|32|64)?|float(32|64))\b"#),
            Rule(2, #"^\s*return (.+, (nil|err)|(nil|false|""|0), .+)\s*$"#),
            Rule(1, #"\b[a-z]\w*\.[A-Z]\w*\("#),
            Rule(3, #"^import \(\s*$"#), Rule(3, #"\bmap\[\w+\][\w*\[]"#), Rule(3, #"^(var|const|type) \(\s*$"#),
            Rule(3, #"\bif (\w+, )?(err|ok) := "#), Rule(2, #"\[\]\w+\.\w+\b"#), Rule(1, #"\bnil\b"#), Rule(1, #"\bfunc\("#),
            Rule(1, #"\b(strings|errors|strconv|time|os|http|json)\.[A-Z]\w+"#),
            Rule(3, #"^package \w+\s*$"#), Rule(3, #"\bfmt\.\w+\("#), Rule(3, #"\bif err != nil\b"#),
            Rule(3, #"^type \w+ (struct|interface) ?\{"#),
            Rule(3, #"\bgo func\("#), Rule(3, #"\bfunc \w+\(\w+(, \w+)* [*\[\]\w.]+[^:]*\) ?[^:>]*(\{|$)"#),
            Rule(3, #"\bfor .*:= range "#), Rule(3, #"\bcase .*<-|:= <-"#), Rule(2, #"\b\w+(, \w+)* := \S"#), Rule(1, #"\bdefer \w"#),
            Rule(1, #"\bfunc \w+\("#)
        ],
        .swift: [
            Rule(3, #"^\s*case let \.\w+"#), Rule(2, #"\btypealias \w+ = "#), Rule(1, #"\w\(\w+: [\w."\[]"#),
            Rule(3, #"^\s*case \.\w+.*:\s*$"#), Rule(3, #"^\s*case \w+\((\w+: )?[A-Z]\w*.*\)\s*$"#), Rule(3, #"\bfunc .+-> [\w\[(]"#),
            Rule(3, #"@(Sendable|escaping|discardableResult)\b|\bprivate\(set\)"#),
            Rule(2, #"^\s*(\w+ )*(var|let) \w+: \[?[A-Z][\w.]*(<.+>)?\]?\??\s*$"#), Rule(2, #"\b(let|var) \w+ = try "#),
            Rule(1, #"^\s*/// "#), Rule(1, #"\breturn nil\b"#), Rule(1, #"\bif [\w.!]+ \{"#), Rule(1, #"\bself\.\w"#),
            Rule(3, #"^import (SwiftUI|UIKit|AppKit|Foundation|Combine|Observation|Testing|XCTest)\s*$"#),
            Rule(3, #"\b(guard|if) (let|var) \w+ ?(=|,|\{|else)"#),
            Rule(3, #"\bguard .+ else \{"#), Rule(3, #"\bsome View\b"#), Rule(3, #"\bfunc \w+(<.+>)?\(.*\)( async)?( throws)? -> "#),
            Rule(3, #"\bfunc \w+\((_ )?\w+( \w+)?: "#),
            Rule(3, #"@(MainActor|State|Published|Observable|main|objc|Binding|Environment)\b"#),
            Rule(3, #"#expect\(|\btry( await|\?|!) \w"#), Rule(2, #"\bextension \w+(: [\w, ]+)? \{"#), Rule(2, #"\$0\b"#),
            Rule(3, #"\bfunc \w+\(.*\) (async|throws)\b"#),
            Rule(2, #"^\s*case \w+\(\w+: \w+\)\s*$"#), Rule(1, #"^\s*case \w+(, \w+)*\s*$"#), Rule(1, #"\b(let|var) \w+: \[?[A-Z]\w*"#),
            Rule(1, #"\bfunc \w+\("#), Rule(1, #"\benum \w+"#)
        ],
        .ruby: [
            Rule(3, #"^\s*module_function\b|\bfrozen_string_literal\b"#),
            Rule(3, #"^\s*(it|describe|context|before|let|subject|shared_examples)\b.* do\s*$"#), Rule(2, #"^\s*unless "#),
            Rule(2, #"^\s*def \w+[?!]? \w+"#), Rule(2, #":\w+ => |\w+: :\w+"#), Rule(2, #"^\s*(include|extend) [A-Z]\w+(::\w+)*\s*$"#),
            Rule(2, #"\.\w+\?( |$|\)|\()"#), Rule(2, #"<<[~-][A-Z]+"#), Rule(2, #"@\w+ (\|\|)?= "#), Rule(2, #"\b(assert|refute)_\w+ "#),
            Rule(1, #"^\s*[A-Z][A-Z_]+ = "#), Rule(1, #"[,(\[] ?:\w+"#), Rule(1, #"\bmodule [A-Z]"#), Rule(1, #"\bdo( \|.+\|)?\s*$"#),
            Rule(3, #"^\s*class [A-Z]\w*(::\w+)* < [A-Z][\w:]*"#), Rule(3, #"^\s*require(_relative)? ['"]"#),
            Rule(3, #"\battr_(accessor|reader|writer) :"#),
            Rule(3, #"^\s*(has_many|has_one|belongs_to|validates|scope) :"#), Rule(3, #"\b(do|\{) ?\|\w+(, \w+)*\|"#),
            Rule(3, #"\bexpect\(.+\)\.(to|not_to) "#),
            Rule(3, #"\(&:\w+\)"#), Rule(2, #"^\s*def [\w.]+[?!]?(\(.*\))?\s*$"#), Rule(2, #"^\s*module [A-Z]\w*\s*$"#),
            Rule(2, #"#\{\w[^}]*\}"#),
            Rule(2, #"\.(where|find_by|order|includes|joins)\((:\w+|\w+: )"#), Rule(1, #"\.(where|find_by|order|includes|joins)\(:\w+"#),
            Rule(2, #"^\s*end\s*$"#), Rule(1, #"^\s*puts "#)
        ],
        .python: [
            Rule(3, #"\bself\.assert\w+\("#), Rule(2, #"\bis (not )?None\b|\bnot in\b"#), Rule(2, #"^\s*(try|else|finally):\s*$"#),
            Rule(2, #"\bf[\'"][^\'"\n]*\{"#), Rule(2, #"^\s*\w*""""#), Rule(1, #"^\s*\w+(, \w+)+ = "#), Rule(1, #"\bself\.\w+ (=|\+=) "#),
            Rule(1, #"^\s*raise [A-Z]\w+\("#), Rule(1, #"^\s*(for|with) .+:\s*$"#), Rule(1, #"\blogger\.\w+\("#),
            Rule(3, #"^\s*(async )?def \w+\(.*\)( -> .+)?:\s*(#.*)?$"#), Rule(3, #"^from [\w.]+ import \S"#),
            Rule(3, #"^\s*class \w+(\(.*\))?:\s*$"#),
            Rule(3, #"\b__(name|init|main|str|repr)__\b"#), Rule(3, #"^\s*with .+ as \w+:\s*$"#),
            Rule(3, #"^\s*for \w+(, \w+)* in .+:\s*$"#), Rule(3, #"\[.+ for \w+ in .+\]"#),
            Rule(3, #"^\s*elif .+:\s*$"#), Rule(2, #"^import \w+ as \w+\s*$"#), Rule(1, #"^import \w+\s*$"#),
            Rule(1, #"^\s*(if|while|else|try|except)\b.*:\s*$"#),
            Rule(1, #"\bself\.\w+"#), Rule(1, #"\b(print|len)\("#), Rule(1, #"\b(None|True|False)\b"#)
        ],
        // The whole family: TypeScript and JSX are chosen by `variantRules`.
        .javascript: [
            Rule(3, #"\bfor (await )?\((const|let|var) \w+ (in|of) "#), Rule(3, #"\bconst \{ ?\w.* \} = "#),
            Rule(3, #"\btypeof \w+ ?[!=]==? "#), Rule(3, #"\.prototype\."#), Rule(2, #"[=(,:] ?(async )?function ?\("#),
            Rule(2, #"`[^`\n]*\$\{"#), Rule(2, #"\bundefined\b"#), Rule(1, #"\bthis\.\w+"#),
            Rule(1, #"\b(var|let|const) \w+(, \w+)*( = |;)"#), Rule(1, #"^\s*(async )?\w+\([\w, ={}]*\) \{\s*$"#),
            Rule(3, #"\s\w+=\{[^}\n]*\}[\s/>]"#), Rule(1, #"\breturn \($"#),
            Rule(3, #"\bmodule\.exports\b"#), Rule(3, #"= require\(['"]"#), Rule(3, #"^\s*['"]use (strict|client|server)['"]"#),
            Rule(3, #"\bconsole\.(log|error|warn|info|debug)\("#),
            Rule(3, #"\bdocument\.(querySelector|getElement|createElement|addEventListener|body\b)"#), Rule(3, #"^\s*export default\b"#),
            Rule(3, #"^\s*import .+ from ['"]"#),
            Rule(3, #"^\s*export (const|function|class|async|let|\{)"#), Rule(3, #"\buse(State|Effect|Ref|Memo|Callback|Context)\b[(<]"#),
            Rule(3, #"\bfetch\(['"`]|\.addEventListener\("#),
            Rule(3, #"\s(className|on[A-Z]\w+)="#), Rule(3, #"^\s*(return )?\(?<[A-Z]\w*(\.\w+)?[\s/>]"#),
            Rule(3, #"\binterface \w+(<.+>)?( extends [\w, ]+)? \{[^}]*\w\??: "#), Rule(3, #"^\s*(export )?type \w+(<.+>)? = "#),
            Rule(3, #"^\s*export (interface|enum|abstract) "#),
            Rule(3, #"\w\??: (string|number|boolean|any|unknown|void|never)(\[\])?\s*([;,)=|{}]|$)"#), Rule(3, #"\bimport type\b"#),
            Rule(3, #"\bfunction \w+<.+>\("#), Rule(3, #": Promise<"#),
            Rule(2, #"\bas const\b"#), Rule(2, #"\b(private|public|readonly) \w+\??: "#), Rule(2, #"\.then\(\(?\w*\)? ?=>"#),
            Rule(2, #" [!=]== "#),
            Rule(2, #"\bfunction\b ?\w*\([\w, ]*\) ?\{"#), Rule(2, #"\b(const|let) [\w{\[][^=\n]* = (async )?\(?[^=\n]*=> ?"#),
            Rule(1, #"\b(let|const|var) \w+: \w"#), Rule(1, #"=> ?[\w({\[]"#), Rule(1, #"\bconst \w+ = "#)
        ],
        .c: [
            Rule(3, #"\bfor ?\(auto [&*]?\w+ ?: "#), Rule(2, #"^\s*struct \w+\s*$"#), Rule(2, #"^\s*[A-Za-z][\w:]* \*\w+;\s*$"#),
            Rule(3, #"^\s*namespace \w+(::\w+)* ?\{"#), Rule(3, #"\busing namespace \w"#), Rule(3, #"^[\w *]+\(void\)"#),
            Rule(3, #"\bcout <<|\bcin >>"#), Rule(2, #"\) const ?(\{|override|$)"#), Rule(2, #"\b\w+_t \*?\w+"#),
            Rule(2, #"(^|[\s(!&*])[a-z]\w*->\w+"#), Rule(2, #"\b[A-Za-z]\w* \*+\w+ = "#),
            Rule(2, #"^\s*(unsigned|signed|long|short) (int |char |long )?\*?\w+"#), Rule(2, #"(?<![\w:])[a-z]\w*::[a-z]\w*[ (<&*]"#),
            Rule(1, #"/\*.*\*/"#), Rule(1, #"^static \w+"#), Rule(1, #"\bsize_t\b"#), Rule(1, #"^[A-Z][A-Z0-9_]+ ?\("#),
            Rule(1, #"^\s*for ?\(.*;.*;.*\)"#),
            Rule(3, #"^\s*#include [<"]"#), Rule(3, #"^\s*#(define|ifdef|ifndef|pragma) "#), Rule(3, #"^\s*typedef \w"#),
            Rule(3, #"\b(malloc|calloc|realloc|sizeof|strlen|memcpy|strcmp)\("#),
            Rule(3, #"\bconst (void|char) ?\*"#), Rule(2, #"\bstruct \w+ \*?\w+"#), Rule(2, #"\b(char|int|float|double) \w+\[\w*\]"#),
            Rule(1, #"\b(printf|free)\("#), Rule(1, #"\bNULL\b"#), Rule(1, #"\w->\w"#),
            Rule(1, #"^(static |const |unsigned |inline )*(int|void|char|float|double|size_t|bool) \*?\w+\("#),
            Rule(1, #"^\s*(int|char|float|double|size_t) \*?\w+( = |;)"#),
            // C++
            Rule(3, #"\bstd::\w"#), Rule(3, #"\btemplate ?<"#), Rule(3, #"^\s*(public|private|protected):\s*$"#), Rule(3, #"\bnullptr\b"#),
            Rule(2, #"\bvirtual \W?\w"#), Rule(2, #"\bcout <<|\bcin >>"#),
            Rule(2, #"\bauto [&\w]+ = "#), Rule(2, #"\bconst \w+& \w+"#),
            // Objective-C
            Rule(3, #"^\s*@(interface|implementation|protocol|property|synthesize|end)\b"#), Rule(3, #"^[-+] ?\([\w *<>]+\)"#),
            Rule(3, #"@selector\("#), Rule(3, #"\bNS(Array|Dictionary|String|Object|Error) \*"#),
            Rule(3, #"^\s*#import [<"]"#), Rule(3, #"\[\[?[\w.]+ \w+(\]+;|:[^\s:])"#), Rule(3, #"\bNSLog\(@"#), Rule(2, #"[\s(,:\[]@""#)
        ],
        .java: [
            Rule(2, #"^\s*(private|protected) (\w+ )+\w+;"#),
            Rule(3, #"\b(public|private|protected) static final [\w<>\[\]]+ \w+ *="#), Rule(3, #"\bthrows [A-Z]\w+(, \w+)* ?(\{|$)"#),
            Rule(
                2,
                #"^\s*(public|private|protected) (static |final |abstract |synchronized )*[A-Z][\w<>\[\], ?]* \w+\([^:]*\)( throws .+)? \{\s*$"#
            ), Rule(1, #"\binstanceof [A-Z]"#), Rule(1, #"^\s*(final )?[A-Z][\w<>]+ \w+ = .*;?$"#), Rule(1, #"^\s*@[A-Z]\w+(\(.*\))?\s*$"#),
            Rule(1, #"\bnew [A-Z]\w*(<.*>)?\("#), Rule(1, #"\bpublic (static )?(final )?class \w+ (extends|implements) "#),
            Rule(3, #"\bpublic static void main\(String"#), Rule(3, #"^import (static )?(java|javax|jakarta|org|com)\.[\w.]+(\.\*)?;"#),
            Rule(3, #"\bSystem\.(out|err)\."#), Rule(3, #"^\s*@Override\s*$"#),
            Rule(3, #"\bprivate (static )?final [\w<>\[\], ]+ \w+( =|;)"#), Rule(3, #"\bnew \w+<>\("#), Rule(2, #"^package [\w.]+;"#),
            Rule(3, #"\bfor \((final )?\w+ \w+ : \w+"#),
            Rule(2, #"\bcatch \((final )?\w+(Exception|Error) \w+\)"#), Rule(2, #"\bthrows \w+"#),
            Rule(2, #"\b(List|Map|Set|Optional)<[\w, <>]+> \w+( =|;|\(|\))"#),
            Rule(1, #"\bString \w+( =|;|,|\))"#),
            Rule(1, #"\bpublic (static |final |abstract )*(class|interface|enum|record|void|String|int|boolean) \w+"#),
            Rule(1, #"\bthrow new \w+"#)
        ],
        .kotlin: [
            Rule(3, #"\bdata class \w+\("#), Rule(3, #"\bfun (<.+> )?([\w.<>?]+\.)?\w+\("#),
            Rule(3, #"\b(mutable)?(listOf|mapOf|setOf|ListOf|MapOf|SetOf)(<.+>)?\("#), Rule(3, #"\bwhen ?\(.*\) \{"#),
            Rule(3, #"\bcompanion object\b"#), Rule(3, #"\?\.(let|also|run|apply) \{"#), Rule(2, #"\bval \w+(: [\w<>?, ]+)? (=|by)"#),
            Rule(2, #"^\s*(is \w[\w.]*|else) -> "#), Rule(1, #"\{ it\."#), Rule(1, #"\boverride "#)
        ],
        .csharp: [
            Rule(3, #"^\s*using (static )?[A-Z][\w.]+;"#), Rule(3, #"\{ get; ?((private |protected |internal )?(set|init);)? ?\}"#),
            Rule(3, #"\bConsole\.(Write|Read)"#), Rule(3, #"\basync Task\b"#),
            Rule(3, #"\bI?ActionResult\b"#), Rule(2, #"^\s*namespace [\w.]+;?\s*$"#),
            Rule(2, #"\.(Where|Select|ToList|FirstOrDefault|OrderBy|Any)\((\w+ =>|\))"#), Rule(2, #"^\s*\[\w+(\(.*\))?\]\s*$"#),
            Rule(1, #"\bvar \w+ = .*;"#), Rule(1, #"\bpublic (static |override |sealed |partial )*(class|string|int|void|async) "#),
            Rule(1, #"\bstring \w+"#)
        ],
        .rust: [
            Rule(3, #"\bfn \w+(<.*>)?\("#), Rule(3, #"\blet mut \w"#),
            Rule(3, #"\b(println|eprintln|format|vec|panic|assert_eq|assert|todo)!\(|\bvec!\["#), Rule(3, #"^\s*#!?\[\w+"#),
            Rule(3, #"\bimpl(<.*>)? \w+"#), Rule(3, #"&(mut \w|str\b|self\b|'\w)"#), Rule(3, #"\bpub (fn|struct|enum|mod|use|trait)\b"#),
            Rule(3, #"\b(Ok|Err|Some)\(.*\) => "#), Rule(3, #"\blet \w+: Vec<"#),
            Rule(2, #"\bif let (Some|Ok|Err)\("#), Rule(2, #"\bVec<"#), Rule(2, #": ?(u|i)(8|16|32|64|size)\b"#),
            Rule(2, #"\((mut )?\|[&\w, ]+\| "#), Rule(1, #"\bmatch .+ \{"#), Rule(1, #"\.unwrap\(\)|\.collect\(\)"#),
            Rule(1, #"^use [\w:]+"#)
        ],
        .php: [
            Rule(3, #"\$this->\w"#), Rule(3, #"\bfunction \w*\(.*\$\w+"#), Rule(3, #"\bforeach \(\$\w+ as \$"#),
            Rule(3, #"^use [A-Z]\w*\\"#), Rule(3, #"\bnamespace [A-Z]\w*(\\\w+)*;"#), Rule(3, #"\becho \$\w.*;\s*$"#),
            Rule(1, #"\becho \$\w"#),
            Rule(2, #"\$\w+->\w"#), Rule(2, #"\$\w+ = (array_|new [A-Z]|\[)"#), Rule(2, #"\$\w+\['"#), Rule(1, #"\$\w+ = .*;\s*$"#),
            Rule(1, #"\bpublic function\b"#)
        ],
        .perl: [
            Rule(3, #"^use [A-Z]\w*::\w"#), Rule(3, #"[@$]ARGV\b|<STDIN>"#),
            Rule(3, #"\$\w+->[{\[]"#), Rule(3, #"\b(unshift|push|shift|pop) @\w"#), Rule(3, #"\bif \(/"#), Rule(2, #"\bundef\b"#),
            Rule(2, #"\bdefined\(\$"#), Rule(1, #"\$self\b"#), Rule(1, #"^\s*(print|warn|die)\b.*;"#),
            Rule(3, #"\bmy [$@%(]"#), Rule(3, #"^\s*use (strict|warnings)\b"#), Rule(3, #"\$\w+ =~ "#), Rule(3, #"@_\b"#),
            Rule(3, #"\bsub \w+ \{"#), Rule(3, #"\bchomp\b"#), Rule(3, #"\bforeach my \$"#), Rule(2, #"\bor die\b"#), Rule(1, #"\$\w+\{"#)
        ],
        .powershell: [
            Rule(3, #"^\s*\.(Synopsis|Description|Parameter|Example)\b"#), Rule(3, #"\s-\w+ \$\w+ -\w+"#), Rule(3, #"\]::\w+\("#),
            Rule(2, #"\$\w+ -(eq|ne|gt|lt|like|match|and|or)\b"#), Rule(1, #"\bif ?\(\$"#),
            Rule(
                3,
                #"\b(Get|Set|New|Remove|Write|Import|Export|Invoke|Where|ForEach|Select|Start|Stop|Add|Test|Out|ConvertTo|ConvertFrom)-[A-Z]\w+"#
            ), Rule(3, #"^\s*\[(string|int|switch|bool|array)\]\$"#),
            Rule(3, #"\bforeach \(\$\w+ in \$"#), Rule(2, #"\$_\."#), Rule(1, #"\s-(eq|ne|gt|lt|like|match)\b"#),
            Rule(1, #"(?i)^\s*param\s*\("#)
        ],
        .dart: [
            Rule(3, #"^import 'package:"#), Rule(3, #"\bWidget build\("#), Rule(3, #"\bState(less|ful)Widget\b"#),
            Rule(3, #"\bsetState\(\(\) (=>|\{)"#), Rule(3, #"^\s*@override\s*$"#), Rule(3, #"\brequired this\."#),
            Rule(2, #"\bvoid main\(\) (=>|async|\{)"#), Rule(2, #"\bfinal \w+ = "#), Rule(2, #"\blate (final )?\w"#),
            Rule(1, #"\bsuper\.initState\("#)
        ],
        .scala: [
            Rule(3, #"\bcase class\b"#), Rule(3, #"\bdef \w+(\[.*\])?(\(.*\))*(: [\w\[\], ]+)? = "#),
            Rule(3, #"\bdef \w+(\[.*\])?\(\w+: .*\): [\w\[\], ]+\s*$"#), Rule(3, #"\bimplicit (val|def|class)\b"#),
            Rule(2, #"^\s*object \w+"#),
            Rule(2, #"\btrait \w+(\[.*\])? \{"#), Rule(1, #"\bval \w+(: [\w\[\], ]+)? ="#), Rule(1, #"\b(List|Option|Seq|Map|Future)\["#)
        ],
        .lua: [
            Rule(3, #"\w ~= \w"#), Rule(3, #"^\s*elseif .+ then\s*$"#), Rule(1, #"\bnil\b"#), Rule(1, #"\bthen\s*$"#),
            Rule(3, #"\blocal function\b"#), Rule(3, #"\blocal \w+(, \w+)* = "#), Rule(3, #"\bi?pairs\("#),
            Rule(3, #"^\s*function \w+[.:]\w+\("#), Rule(3, #"^\s*for \w+ ?= ?[^,\n]+, ?.+ do\s*$"#),
            Rule(2, #"^\s*if [^\[;]+ then\s*$"#), Rule(2, #"" \.\. |\w \.\. ["\w]"#), Rule(1, #"^\s*\w+:\w+\(.*\)\s*$"#),
            Rule(1, #"^\s*end\s*$"#), Rule(1, #"^\s*--"#)
        ],
        .r: [
            Rule(3, #"^\s*[\w.]+ <- (function|c|read|data|library|\w+\()"#), Rule(3, #"%>%"#), Rule(3, #"^\s*library\([\w.]+\)"#),
            Rule(3, #"\bggplot\("#), Rule(3, #"\bna\.rm\b"#),
            Rule(2, #"^\s*[\w.]+ <- "#), Rule(1, #"\b(TRUE|FALSE)\b"#)
        ],
        .elixir: [
            Rule(3, #"\bdefmodule \w"#), Rule(3, #"^\s*\|> "#), Rule(3, #"\bdefp? \w+[?!]?.* do\s*$"#),
            Rule(3, #"\{:(ok|error|noreply|reply), "#), Rule(3, #"@(doc|moduledoc|spec|impl)\b"#), Rule(2, #"\bfn .* ->"#),
            Rule(1, #" do\s*$"#), Rule(1, #"^\s*end\s*$"#)
        ],
        .erlang: [
            Rule(3, #"^-(module|export|include|record|behaviou?r)\("#), Rule(2, #"^\w+\(.*\) ->"#), Rule(1, #"\b\w+:\w+\(.*\)[.,]\s*$"#),
            Rule(1, #"->\s*$"#)
        ],
        .haskell: [
            Rule(3, #"^\s*\w+'? :: "#), Rule(3, #"^import qualified "#), Rule(3, #"^module [\w.]+ (\(.*\) )?where"#),
            Rule(3, #"\bderiving\b ?\(?[A-Z]"#), Rule(3, #"\bputStrLn\b"#), Rule(2, #"^data \w+.* = "#), Rule(1, #"^\s*where\s*$"#)
        ],
        .clojure: [
            Rule(3, #"^\s*\((defn-?|ns|defmacro|deftest|doseq|def) [\[\w^]"#), Rule(3, #"\(:(require|import|use) "#), Rule(3, #"\(let \["#),
            Rule(1, #"\(:[\w-]+ \w"#), Rule(1, #"\(map |\(reduce "#)
        ],
        .groovy: [
            Rule(3, #"^\s*pipeline \{"#), Rule(3, #"\bstage\(['"]"#), Rule(3, #"\bagent any\b"#),
            Rule(3, #"^\s*(implementation|testImplementation|api|compileOnly|runtimeOnly) ?['"(]"#), Rule(3, #"^\s*id ['"][\w.-]+['"]"#),
            Rule(3, #"\bprintln ["']"#), Rule(2, #"\bdef \w+ = "#), Rule(2, #"^\s*(plugins|dependencies|repositories) \{"#),
            Rule(2, #"\.(collect|each|findAll) \{"#)
        ],
        .julia: [
            Rule(3, #"^using [A-Z]\w+(, \w+)*\s*$"#), Rule(3, #"::(Int|Int64|Float64|String|Vector|Matrix|Bool)\b"#),
            Rule(2, #"^\s*function \w+\(.*\)\s*$"#), Rule(2, #"^\s*for \w+ in [^:{]+\s*$"#), Rule(1, #"^\s*end\s*$"#),
            Rule(1, #"\bprintln\("#)
        ],
        .zig: [
            Rule(3, #"@import\(""#), Rule(3, #"\bstd\.(debug|mem|heap|testing)\."#), Rule(3, #"\bpub fn \w+\(.*\) !?\w+ \{"#),
            Rule(3, #"\) !void \{"#)
        ],
        // The shells: zsh is chosen by `variantRules`.
        .bash: [
            Rule(3, #"\[\[? (! )?-[a-z] "?\$"#), Rule(3, #"^\s*declare -\w"#), Rule(2, #"2>&1|&>|>/dev/null"#),
            Rule(2, #"\| (tee|grep|sed|awk|xargs|head|tail|sort|cut|wc|tr|jq)\b"#), Rule(2, #";;\s*$"#), Rule(2, #"^\s*case .+ in\s*$"#),
            Rule(1, #"\$\(\w+ "#), Rule(1, #"\|\| (exit|return|\{|true)"#), Rule(1, #"^\s*local \w+(=|$)"#), Rule(1, #"\$\{\w+"#),
            Rule(3, #"^\s*(shopt|mapfile|readarray)\b"#), Rule(3, #"\bBASH_(SOURCE|REMATCH|VERSION)\b"#), Rule(3, #"^\s*(fi|esac)\s*$"#),
            Rule(3, #"^\s*done( <.*)?\s*$"#), Rule(3, #";\s*(do|then)\s*$|\bfor \w+ in .+; ?do "#),
            Rule(3, #"^set -[euxo]"#), Rule(3, #"^\s*alias [\w.-]+=['"]"#), Rule(3, #"\$\{\w+[%#:/^]"#), Rule(3, #"\bif \[\[? .+ \]"#),
            Rule(3, #"^\s*(setopt|unsetopt|zstyle|bindkey|compinit|autoload -U\w*)\b"#), Rule(3, #"\bZSH(_\w+)?="#),
            Rule(2, #"^\s*export \w+="#), Rule(2, #""\$[({]?\w+"#), Rule(1, #"^\s*echo ["$]"#), Rule(1, #">&2"#),
            Rule(1, #"^[A-Za-z_]\w*=\S"#), Rule(2, #"^\w+\(\) \{\s*$"#)
        ],
        .batch: [
            Rule(3, #"(?i)^\s*@?if (not )?(defined|exist|errorlevel) "#), Rule(3, #"(?i)^@rem\b"#), Rule(2, #"%~\w|%\*|%[1-9]"#),
            Rule(2, #"(?i)\bgoto :?\w+\s*$"#), Rule(2, #"^:\w+\s*$"#), Rule(1, #"(?i)^\s*(rem|call|setlocal|exit /b)\b"#),
            Rule(3, #"(?i)^\s*@echo (off|on)\b"#), Rule(2, #"%\w+%"#), Rule(2, #"(?i)^\s*set (/\w )?"?\w+="#)
        ],
        .html: [
            Rule(
                3,
                #"(?i)</(p|div|span|ul|ol|li|dl|dd|dt|table|tr|td|th|h[1-6]|a|section|body|head|html|button|form|label|nav|header|footer|script|style)>"#
            ),
            Rule(
                1,
                #"(?i)^\s*</?(p|div|span|ul|ol|li|dl|dd|dt|table|tr|td|th|h[1-6]|a|section|body|head|html|button|form|label|nav|link|meta|img|br)(\s|>|/)"#
            )
        ],
        .makefile: [
            Rule(3, #"^[\w.-]+\s+[:?+]?=\s.*\$\([\w.]+\)"#), Rule(3, #"^\.[A-Z]+:|^\.\w+\.\w+:\s*$"#),
            Rule(1, #"^[A-Z_]+\s+[:?+]?=(\s|$)"#), Rule(1, #"\$\([A-Z_]+\)|\$[@<^]"#)
        ],
        // The whole family: SCSS is chosen by `variantRules`.
        .css: [
            Rule(
                3,
                #"(?<!["'])\b(color|display|margin|padding|width|height|background|font|border|position|text|flex|grid|transition|opacity|overflow|cursor|gap|top|left|right|bottom|z-index)(-[a-z]+)*:\s*(?!string|number|boolean)[^;{}\n]+;"#
            ),
            Rule(3, #"^\s*@(media|keyframes|font-face|supports|import url)\b"#), Rule(3, #"^\s*--[\w-]+:\s*[^;\n]+;"#),
            Rule(3, #"^\s*@(include|mixin|extend|use|forward) "#), Rule(3, #"^\s*&(:|\.|__|--)[\w-]"#),
            Rule(1, #"^\s*[.#&:a-z*][\w.#:&\s>*()-]*,?\s*\{?\s*$"#), Rule(2, #"^\s*\$[\w-]+:\s"#)
        ],
        .graphql: [
            Rule(3, #"^\s*(query|mutation|subscription|fragment) \w+ ?(\(.*\)|on \w+)? ?\{"#),
            Rule(3, #"^\s*(query|mutation|subscription) ?\w*\(\$\w+: "#),
            Rule(3, #"^\s*\w+(\(.*\))?: \[?(ID|String|Int|Float|Boolean)!?\]?!?\s*$"#),
            Rule(1, #"^\s*(type|input|interface) \w+( implements \w+)? \{"#)
        ],
        .nginx: [
            Rule(3, #"^\s*(location (= |~\*? )?[/\\^@]\S* \{|server \{|upstream \w+ \{)"#),
            Rule(
                3,
                #"^\s*(proxy_pass|server_name|proxy_set_header|try_files|fastcgi_pass|ssl_certificate\w*|access_log|add_header) [^;]+;"#
            ),
            Rule(2, #"^\s*(listen|root|expires|index|server|rewrite) [^;=]+;"#)
        ],
        .terraform: [
            Rule(3, #"^\s*(resource|data) "\w+" "[\w-]+" \{"#), Rule(3, #"^\s*(variable|module|provider|output) "[\w-]+" \{"#),
            Rule(3, #"^\s*(terraform|locals) \{"#), Rule(1, #"\b(var|local|module|data)\.\w+"#)
        ],
        .cmake: [
            Rule(3, #"\bset(_target)?_propert(y|ies) ?\("#),
            Rule(3, #"^\s*(?i:set|list|option|macro|foreach|message|string) ?\([A-Z_$]\S*(\s|\)\s*$)"#),
            Rule(3, #"^\s*(?i:endif|endmacro|endforeach|endfunction) ?\("#), Rule(1, #"\$\{[A-Z_]+\}"#),
            Rule(1, #"^\s*(?i:if) ?\((NOT )?[A-Z$]"#),
            Rule(
                3,
                #"(?i)^\s*(cmake_minimum_required|add_executable|add_library|target_link_libraries|target_include_directories|find_package|target_sources) ?\("#
            ), Rule(2, #"(?i)^\s*(project|include) ?\([A-Za-z_]+"#)
        ],
        .protobuf: [
            Rule(3, #"^\s*map<\w+, [\w.]+> \w+ = \d+"#), Rule(3, #"^\s*option [\w().]+ = .*;"#), Rule(3, #"^edition = ""#),
            Rule(2, #"^\s*(string|bool|bytes|float|double|[su]?int(32|64)|s?fixed(32|64)) \w+ = \d+ ?[;\[]"#),
            Rule(3, #"^\s*syntax = "proto\d""#), Rule(3, #"^\s*message \w+ \{"#), Rule(3, #"^\s*rpc \w+ ?\("#),
            Rule(3, #"^\s*(repeated|optional|required) [\w.]+ \w+ = \d+ ?[;\[]"#), Rule(3, #"^\s*[A-Z][A-Z0-9_]+ = \d+;"#),
            Rule(1, #"^\s*(string|bool|u?int(32|64)|bytes) \w+ = \d+;"#)
        ]
    ]

    private static let variantRules: [ClipLanguage: [Rule]] = [
        .typescript: [
            Rule(1, #"\binterface \w+(<.+>)?( extends [\w, ]+)? \{"#),
            Rule(1, #"^\s*(export )?(declare )?(type \w+(<.+>)? = |enum \w|abstract class)"#),
            Rule(1, #"[\w)\]}]\??: (string|number|boolean|any|unknown|void|never|Promise<.+>|React\.\w+)(\[\])?\s*([;,)=|{}]|$)"#),
            Rule(1, #"\bimport type\b|\bas const\b|\bimplements \w"#), Rule(1, #"\b(private|public|readonly) \w+\??: "#),
            Rule(1, #"\b(let|const|var) \w+: \w"#), Rule(1, #"\buse(State|Ref)<"#), Rule(1, #"\bfunction \w+<.+>\("#),
            Rule(1, #"\}: (\{|[A-Z])"#), Rule(1, #"^\s*@(Injectable|Component|Input|Output|NgModule|Controller)\("#)
        ],
        .jsx: [
            Rule(1, #"\s(className|on[A-Z]\w+)="#), Rule(1, #"<[A-Z]\w*(\.\w+)?(\s[^>]*)?/?>\s*[;)}]?\s*$"#),
            Rule(1, #"(return|\(|=>)\s*<\w[^>]*>"#)
        ],
        .cpp: [
            Rule(1, #"\bstd::\w|\btemplate ?<|\bnullptr\b|\bcout <<|\bcin >>|\bvirtual \W?\w|\bauto [&\w]+ = "#),
            Rule(1, #"^\s*(public|private|protected):\s*$"#),
            Rule(1, #"^\s*#include <(iostream|vector|string|map|memory|algorithm|utility|functional|set)>"#),
            Rule(1, #"\bconst \w+& \w+|^\s*class \w+"#)
        ],
        .objectivec: [
            Rule(
                1,
                #"^\s*@(interface|implementation|protocol|property|synthesize|end)\b|^[-+] ?\([\w *<>]+\)|@selector\(|^\s*#import |\[\[?[\w.]+ \w+(\]+;|:[^\s:])|\bNSLog\(|[\s(,:\[]@""#
            )
        ],
        .zsh: [Rule(1, #"^\s*(setopt|unsetopt|zstyle|bindkey|compinit|autoload -U\w*)\b|\bZSH(_\w+)?="#)],
        .scss: [
            Rule(1, #"^\s*\$[\w-]+:\s|^\s*@(include|mixin|extend|use|forward) |^\s*&(:|\.|__|--)[\w-]"#),
            Rule(1, #"^\s*[.&#\w][^@{}\n]*\{[^{}]*\n\s+[.&#][\w-]+[^;{}\n]* \{"#)
        ]
    ]

    /// Clearly code, but the language is not certain.
    private static let genericRules = [
        Rule(2, #"\b(const|let|var) \w+ ?= ?\S"#), Rule(2, #"\bfunction\b ?\w*\(.*\) ?\{"#),
        Rule(
            2,
            #"([)\w"'}\]]|#) ?=>(?! )[\w({\[]|\) => [\w({\[]|# ?=> ?[\w({\[]|(\brescue\b.*|:\w+|["'\]]) => [\w({\[]|=> ?[({\[]|=> \w+(\.\w|[(\[]| ?(?!=>)[-+*/%<>=!?&|])"#
        ), Rule(1, #"=> ?[\w({\[]"#), Rule(2, #"\bconsole\.\w+\("#),
        Rule(2, #"\b(public|private|protected|static) (static |final )?(class|void|int|String|func|fn|var|let)\b"#),
        Rule(1, #";\s*$"#), Rule(1, #"\{\s*$"#), Rule(1, #"^\s*\}[;,)]?\s*$"#), Rule(1, #" (===?|!==?|&&|\|\|) "#),
        Rule(1, #"\b(class|struct|enum|func|fn|def) \w+"#),
        Rule(1, #"\b\w+\([^)\n]{0,200}\)\s*[;{]"#), Rule(1, #"^\s*return\b.*;?$"#)
    ]
}
