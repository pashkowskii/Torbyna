import Foundation
import JavaScriptCore
import TorbynaCore

/// A colored part of a text. The position is in UTF-16 units, as in `NSRange`.
struct SyntaxRun: Equatable, Sendable {
    enum Role: Int, CaseIterable, Sendable {
        case keyword, string, number, comment, name, function, meta, removed

        var colorName: String {
            switch self {
            case .keyword: "typeCode"
            case .string: "typeCommand"
            case .number: "typeJSON"
            case .comment: "textSecondary"
            case .name: "typeGo"
            case .function: "typeTypeScript"
            case .meta: "typeUUID"
            case .removed: "danger"
            }
        }
    }

    let range: NSRange
    let role: Role
}

/// Finds the colors of code with highlight.js, which never runs the code.
/// Some texts keep it busy for minutes and JavaScriptCore cannot be interrupted, so it works in a short process that is stopped after `timeLimit`.
enum SyntaxHighlighter {
    static let argument = "--highlight-syntax"
    /// In UTF-16 units. Longer texts stay without colors.
    static let sizeLimit = 100_000
    /// In seconds.
    static let timeLimit: UInt32 = 2

    private struct Request: Codable {
        let text: String
        let language: String
    }

    /// The rules for a type. `nil` means no colors.
    static func language(of type: ClipType) -> String? {
        switch type.kind {
        case .json: "json"
        case .command: "bash"
        case .code:
            switch type.language {
            case nil, .csv: nil
            case .tsx: "typescript"
            case .jsx: "javascript"
            case .zsh: "bash"
            case .batch: "dos"
            case .gemfile: "ruby"
            case .vue, .svelte, .html: "xml"
            case .dockercompose, .kubernetes, .githubactions: "yaml"
            case .toml, .env: "ini"
            case .ignorefile: "ignore"
            case let language?: language.rawValue
            }
        default: nil
        }
    }

    /// Empty if the text has no colors or they could not be found in time.
    static func runs(of text: String, type: ClipType, limit: UInt32 = timeLimit) async -> [SyntaxRun] {
        guard let language = language(of: type), text.utf16.count <= sizeLimit, let program = Bundle.main.executableURL,
            let request = try? JSONEncoder().encode(Request(text: text, language: language))
        else { return [] }
        let answer = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: ask(program, request, limit)) }
        }
        guard let numbers = try? JSONDecoder().decode([Int].self, from: answer), numbers.count % 3 == 0 else { return [] }
        return stride(from: 0, to: numbers.count, by: 3).compactMap { index in
            SyntaxRun.Role(rawValue: numbers[index + 2]).map {
                SyntaxRun(range: NSRange(location: numbers[index], length: numbers[index + 1]), role: $0)
            }
        }
    }

    private static func ask(_ program: URL, _ request: Data, _ limit: UInt32) -> Data {
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        process.executableURL = program
        process.arguments = [argument, String(limit)]
        process.environment = [:]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        // The process may be stopped before it has read everything. That must not stop the app.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        do {
            try process.run()
            try input.fileHandleForWriting.write(contentsOf: request)
            try input.fileHandleForWriting.close()
            return try output.fileHandleForReading.readToEnd() ?? Data()
        } catch {
            return Data()
        }
    }

    // MARK: Inside the short process

    /// Reads one request, writes start, length and role of every colored part, and ends.
    static func answerAndExit() -> Never {
        // The default action of this signal ends the process even in the middle of a script.
        alarm(CommandLine.arguments.last.flatMap { UInt32($0) } ?? timeLimit)
        if let request = try? JSONDecoder().decode(Request.self, from: FileHandle.standardInput.readDataToEndOfFile()),
            let html = html(of: request.text, language: request.language), let runs = runs(in: html, of: request.text),
            let answer = try? JSONEncoder().encode(
                withCalls(runs, in: request.text, language: request.language).flatMap {
                    [$0.range.location, $0.range.length, $0.role.rawValue]
                }
            )
        {
            FileHandle.standardOutput.write(answer)
        }
        exit(0)
    }

    static func html(of text: String, language: String) -> String? {
        guard let context = JSContext() else { return nil }
        // Nothing about the text may get into the system log.
        context.evaluateScript("var console = { log() {}, warn() {}, error() {} }")
        func load(_ name: String) {
            guard let url = Bundle.main.url(forResource: name, withExtension: "js"),
                let script = try? String(contentsOf: url, encoding: .utf8)
            else { return }
            context.evaluateScript(script)
        }
        func isKnown(_ language: String) -> Bool {
            context.objectForKeyedSubscript("hljs")?.invokeMethod("getLanguage", withArguments: [language])?.isObject == true
        }
        load("highlight.min")
        if !isKnown(language) { load(language + ".min") }
        if !isKnown(language) { load("languages") }
        guard isKnown(language) else { return nil }
        let options: [String: Any] = ["language": language, "ignoreIllegals": true]
        let result = context.objectForKeyedSubscript("hljs")?.invokeMethod("highlight", withArguments: [text, options])?
            .objectForKeyedSubscript("value")
        return result?.isString == true ? result?.toString() : nil
    }

    /// Turns `<span class="hljs-keyword">let</span> a` into colored parts. `nil` if the text inside differs from the original.
    static func runs(in html: String, of text: String) -> [SyntaxRun]? {
        let units = Array(html.utf16)
        let original = Array(text.utf16)
        let (open, close, quote, ampersand, semicolon) = (
            UInt16(ascii: "<"), UInt16(ascii: ">"), UInt16(ascii: "\""), UInt16(ascii: "&"), UInt16(ascii: ";")
        )
        var runs: [SyntaxRun] = []
        var roles: [SyntaxRun.Role?] = []
        var index = 0
        var position = 0
        var start = 0
        func finish() {
            if position > start, let role = roles.last ?? nil {
                runs.append(SyntaxRun(range: NSRange(location: start, length: position - start), role: role))
            }
            start = position
        }
        while index < units.count {
            var unit = units[index]
            if unit == open {
                guard let end = units[index...].firstIndex(of: close) else { return nil }
                finish()
                if units[index + 1] == UInt16(ascii: "/") {
                    guard roles.popLast() != nil else { return nil }
                } else {
                    let parts = units[index..<end].split(separator: quote)
                    let name = parts.count > 1 ? String(decoding: parts[1], as: UTF16.self) : ""
                    roles.append(role(of: name, inside: roles.last ?? nil))
                }
                index = end + 1
                continue
            }
            if unit == ampersand {
                guard let end = units[index...].prefix(8).firstIndex(of: semicolon),
                    let character = entities[String(decoding: units[index...end], as: UTF16.self)]
                else { return nil }
                unit = character
                index = end
            }
            guard position < original.count, original[position] == unit else { return nil }
            position += 1
            index += 1
        }
        finish()
        return position == original.count && roles.isEmpty ? runs : nil
    }

    // MARK: Calls and fields

    private static let languagesWithCalls: Set<String> = [
        "go", "c", "cpp", "csharp", "objectivec", "java", "kotlin", "swift", "javascript", "typescript", "python", "ruby", "php", "rust",
        "dart", "scala",
        "groovy", "lua", "perl", "r", "julia", "zig", "elixir"
    ]
    private static let call = try! NSRegularExpression(pattern: #"\b[\p{L}_]\w*(?=\()"#)
    /// `Name: value` and `Options{` of Go.
    private static let field = try! NSRegularExpression(
        pattern: #"(?m)(?:^[ \t]*|[{,][ \t]*)([\p{L}_]\w*)(?=:(?:[ \t]|$))|\b(\p{Lu}\w*)(?=\{)"#
    )

    /// highlight.js leaves calls of functions plain in many languages. Only the parts that are still plain are colored here.
    static func withCalls(_ runs: [SyntaxRun], in text: String, language: String) -> [SyntaxRun] {
        guard languagesWithCalls.contains(language) else { return runs }
        let all = NSRange(location: 0, length: text.utf16.count)
        var new = call.matches(in: text, range: all).map { SyntaxRun(range: $0.range, role: .function) }
        if language == "go" {
            new += field.matches(in: text, range: all).map {
                SyntaxRun(range: $0.range(at: 1).location == NSNotFound ? $0.range(at: 2) : $0.range(at: 1), role: .name)
            }
        }
        var result: [SyntaxRun] = []
        var index = 0
        for part in new.sorted(by: { $0.range.location < $1.range.location }) {
            while index < runs.count, NSMaxRange(runs[index].range) <= part.range.location {
                result.append(runs[index])
                index += 1
            }
            if index == runs.count || runs[index].range.location >= NSMaxRange(part.range) { result.append(part) }
        }
        return result + runs[index...]
    }

    private static let entities: [String: UInt16] = [
        "&amp;": UInt16(ascii: "&"), "&lt;": UInt16(ascii: "<"), "&gt;": UInt16(ascii: ">"), "&quot;": UInt16(ascii: "\""),
        "&#x27;": UInt16(ascii: "'")
    ]

    private static func role(of name: String, inside outer: SyntaxRun.Role?) -> SyntaxRun.Role? {
        switch name {
        // The words true and null of JSON are keywords inside a value.
        case "hljs-keyword" where outer == .number: .number
        case "hljs-title class_", "hljs-title class_ inherited__", "hljs-type", "hljs-built_in", "hljs-attr", "hljs-attribute",
            "hljs-property",
            "hljs-variable", "hljs-template-variable", "hljs-variable constant_":
            .name
        case "hljs-keyword", "hljs-name", "hljs-selector-tag", "hljs-template-tag", "hljs-variable language_", "hljs-strong",
            "hljs-emphasis":
            .keyword
        case "hljs-string", "hljs-regexp", "hljs-link", "hljs-code", "hljs-formula", "hljs-addition": .string
        case "hljs-number", "hljs-literal", "hljs-symbol", "hljs-bullet", "hljs-char escape_": .number
        case "hljs-comment", "hljs-quote": .comment
        case "hljs-title", "hljs-title function_", "hljs-title function_ invoke__", "hljs-section",
            "hljs-selector-class", "hljs-selector-id", "hljs-selector-pseudo", "hljs-selector-attr":
            .function
        case "hljs-meta": .meta
        case "hljs-deletion": .removed
        // Code inside a string and another language inside a page start from the plain color.
        case "hljs-subst": nil
        case _ where name.hasPrefix("language-"): nil
        default: outer
        }
    }
}

extension UInt16 {
    fileprivate init(ascii: Unicode.Scalar) { self = UInt16(UInt8(ascii: ascii)) }
}
