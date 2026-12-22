import Foundation

/// Detects the type and language of a text on this Mac. Never runs the text.
enum ClipClassifier {
    private static let jsonLimit = 5 << 20
    private static let codeLimit = 16 << 10

    static func classify(_ original: String) -> ClipType {
        let text = original.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return ClipType(.text) }
        if isJSON(text) { return ClipType(.json) }
        if let type = singleValue(text) { return type }
        // The beginning is enough to recognize a language, even in a huge file.
        let start = text.utf8.count > codeLimit ? String(decoding: text.utf8.prefix(codeLimit), as: UTF8.self) : text
        if let type = explicitLanguage(start) { return type }
        if isCommand(text) { return ClipType(.command) }
        return code(start) ?? ClipType(.text)
    }

    // MARK: Values

    private static func isJSON(_ text: String) -> Bool {
        guard ["{}", "[]"].contains("\(text.first!)\(text.last!)"), text.utf8.count <= jsonLimit else { return false }
        return (try? JSONSerialization.jsonObject(with: Data(text.utf8))) != nil
    }

    private static func singleValue(_ text: String) -> ClipType? {
        guard text.utf8.count <= 8192, !text.contains(where: \.isWhitespace) else { return nil }
        if text.matches(#"^#([0-9A-Fa-f]{3}|[0-9A-Fa-f]{6})$"#) { return ClipType(.color) }
        if text.utf8.count == 36, UUID(uuidString: text) != nil { return ClipType(.uuid) }
        if text.matches(#"^(?i)https?://"#), let host = URLComponents(string: text)?.host, !host.isEmpty { return ClipType(.url) }
        if text.utf8.count <= 254, text.matches(#"^[A-Za-z0-9._%+'-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}$"#) { return ClipType(.email) }
        return nil
    }

    // MARK: Explicit language

    private static let tags: [String: ClipLanguage] = [
        "go": .go, "golang": .go, "ruby": .ruby, "rb": .ruby, "typescript": .typescript, "ts": .typescript, "tsx": .typescript,
        "javascript": .javascript, "js": .javascript, "jsx": .javascript, "node": .javascript, "sql": .sql,
        "python": .python, "py": .python, "python3": .python, "swift": .swift, "bash": .bash, "sh": .bash, "shell": .bash, "zsh": .zsh,
    ]

    /// A Markdown code block with a language tag or a script header.
    private static func explicitLanguage(_ text: String) -> ClipType? {
        let firstLine = String(text.prefix { !$0.isNewline })
        if firstLine.hasPrefix("```") {
            let tag = firstLine.dropFirst(3).trimmingCharacters(in: .whitespaces).lowercased()
            return tag.isEmpty || tag == "text" ? nil : .code(tags[tag])
        }
        if firstLine.hasPrefix("#!") {
            // Both "#!/bin/bash -e" and "#!/usr/bin/env python3".
            let words = firstLine.dropFirst(2).split(whereSeparator: { $0 == " " || $0 == "/" }).map(String.init)
            return .code(words.lazy.compactMap { tags[$0] }.first)
        }
        return nil
    }

    // MARK: Commands

    private static let subcommands: [String: Set<String>] = [
        "git": ["status", "add", "commit", "push", "pull", "fetch", "checkout", "switch", "branch", "merge", "rebase", "log", "diff", "show", "stash", "clone", "init", "reset", "restore", "revert", "remote", "tag", "cherry-pick", "blame", "config", "rm", "mv", "clean", "worktree"],
        "docker": ["compose", "ps", "run", "build", "exec", "logs", "images", "pull", "push", "stop", "start", "restart", "rm", "rmi", "inspect", "network", "volume", "system", "login", "tag"],
        "docker-compose": ["up", "down", "ps", "logs", "build", "run", "exec", "restart", "stop", "start"],
        "npm": ["install", "i", "ci", "run", "test", "start", "publish", "init", "update", "audit", "uninstall", "outdated"],
        "yarn": ["install", "add", "remove", "run", "test", "start", "build", "dev"],
        "pnpm": ["install", "add", "remove", "run", "test", "start", "build", "dev"],
        "brew": ["install", "uninstall", "update", "upgrade", "list", "info", "services", "search", "tap", "cleanup", "doctor"],
        "cargo": ["build", "run", "test", "check", "add", "fmt", "clippy", "new", "install"],
        "kubectl": ["get", "apply", "describe", "logs", "delete", "exec", "config", "rollout", "scale", "port-forward", "create"],
        "helm": ["install", "upgrade", "list", "repo", "template", "uninstall"],
        "terraform": ["init", "plan", "apply", "destroy", "fmt", "validate"],
        "pip": ["install", "uninstall", "list", "freeze", "show"], "pip3": ["install", "uninstall", "list", "freeze", "show"],
        "gem": ["install", "list", "update"], "bundle": ["install", "exec", "update"],
        "rails": ["server", "s", "console", "c", "generate", "g", "new", "routes", "test", "db:migrate"],
        "swift": ["build", "test", "run", "package"], "xcrun": ["simctl", "notarytool", "stapler", "xcstringstool"],
        "gh": ["pr", "issue", "repo", "run", "auth", "api", "release", "workflow"],
        "systemctl": ["status", "start", "stop", "restart", "enable", "disable"],
        "apt": ["install", "update", "upgrade", "remove"], "apt-get": ["install", "update", "upgrade", "remove"],
        "make": ["build", "test", "clean", "install", "run", "all", "lint", "fmt", "format", "dev", "deploy", "release", "check", "docs"],
    ]
    /// These need an argument that looks like an option, a path or a quoted value.
    private static let tools: Set<String> = [
        "ls", "cat", "grep", "rg", "curl", "wget", "ssh", "scp", "rsync", "rm", "cp", "mv", "chmod", "chown", "tail", "head", "less", "find",
        "sed", "awk", "tar", "zip", "unzip", "open", "touch", "ps", "kill", "killall", "lsof", "du", "df", "echo", "export", "source",
        "which", "man", "defaults", "xcodebuild", "psql", "mysql", "sqlite3", "redis-cli", "node", "npx", "python", "python3", "ruby", "java",
        "make", "cd", "mkdir", "go", "aws", "gcloud", "openssl", "ping", "dig", "code",
    ]

    private static func isCommand(_ text: String) -> Bool {
        // A backslash at the end of a line continues the same command.
        guard text.utf8.count <= 4096 else { return false }
        let line = text.replacingOccurrences(of: "\\\\\\r?\\n", with: " ", options: .regularExpression)
        guard !line.contains(where: \.isNewline) else { return false }
        var words = line.split(separator: " ").map(String.init)
        if words.first == "$" { words.removeFirst() }
        while let word = words.first, word == "sudo" || word.matches(#"^[A-Za-z_]\w*=\S*$"#) { words.removeFirst() }
        guard let name = words.first, let last = words.last else { return false }
        let arguments = words.dropFirst()
        // A sentence that starts with the name of a tool stays text.
        if last.count > 1, !last.contains("/"), ".?!,:".contains(last.last!) { return false }
        if name == "ls" || name == "pwd", arguments.isEmpty { return true }
        guard let first = arguments.first else { return false }
        if subcommands[name]?.contains(first) == true { return true }
        if name == "go", arguments.count == 1, ["build", "test", "vet", "fmt", "version", "env"].contains(first) { return true }
        if name == "cd" || name == "mkdir", arguments.count == 1 { return true }
        if name == "export" { return first.matches(#"^\w+="#) }
        guard tools.contains(name) else { return false }
        return arguments.contains { $0.matches(#"^(-{1,2}\w|[~.$/"'|>]|&&|\w+=)|\w/|\w\.\w|^\w+@\w|^:?\d+$"#) }
    }

    // MARK: Languages by constructs

    private struct Clue {
        let pattern: String
        let weight: Int
        init(_ weight: Int, _ pattern: String) { (self.weight, self.pattern) = (weight, pattern) }
    }

    /// 3 is enough on its own and does not exist in the other languages, 1 only supports other clues.
    private static let clues: [ClipLanguage: [Clue]] = [
        .go: [
            Clue(3, #"(?m)^package \w+\s*$"#), Clue(3, #"\bfmt\.\w+\("#), Clue(3, #"\bif err != nil\b"#),
            Clue(3, #"(?m)^type \w+ (struct|interface) ?\{"#), Clue(3, #"\bfunc \(\w+ \*?\w+\) \w+\("#), Clue(3, #"\bgo func\("#),
            Clue(3, #"\bfunc \w+\(\w+(, \w+)* [*\[\]\w.]+[^:]*\) ?[^:>]*\{"#), Clue(2, #"\b\w+(, \w+)* := \S"#),
            Clue(1, #"\bdefer \w"#), Clue(1, #"\bfunc \w+\("#),
        ],
        .swift: [
            Clue(3, #"(?m)^import (SwiftUI|UIKit|AppKit|Foundation|Combine|Observation)\s*$"#), Clue(3, #"\b(guard|if) let \w+"#),
            Clue(3, #"\bguard .+ else \{"#), Clue(3, #"\bsome View\b"#), Clue(3, #"\bfunc \w+(<.+>)?\(.*\)( async)?( throws)? -> "#),
            Clue(3, #"\bfunc \w+\((_ )?\w+( \w+)?: "#), Clue(3, #"@(MainActor|State|Published|Observable|main|objc|Test)\b"#),
            Clue(2, #"\bextension \w+(: [\w, ]+)? \{"#), Clue(1, #"\b(let|var) \w+: \[?[A-Z]\w*"#), Clue(1, #"\bfunc \w+\("#),
        ],
        .ruby: [
            Clue(3, #"(?m)^\s*class [A-Z]\w*(::\w+)* < [A-Z][\w:]*"#), Clue(3, #"(?m)^\s*require(_relative)? ['"]"#),
            Clue(3, #"\battr_(accessor|reader|writer) :"#), Clue(3, #"(?m)^\s*(has_many|has_one|belongs_to|validates|scope) :"#),
            Clue(3, #"\bdo \|\w+(, \w+)*\|"#), Clue(2, #"(?m)^\s*def [\w.]+[?!]?(\(.*\))?\s*$"#), Clue(2, #"(?m)^\s*module [A-Z]\w*\s*$"#),
            Clue(1, #"(?m)^\s*end\s*$"#), Clue(1, #"(?m)^\s*puts "#),
        ],
        .python: [
            Clue(3, #"(?m)^\s*(async )?def \w+\(.*\)( -> .+)?:\s*(#.*)?$"#), Clue(3, #"(?m)^from [\w.]+ import \S"#),
            Clue(3, #"(?m)^\s*class \w+(\(.*\))?:\s*$"#), Clue(3, #"\b__(name|init|main|str|repr)__\b"#),
            Clue(2, #"(?m)^import \w+ as \w+\s*$"#), Clue(1, #"(?m)^import \w+\s*$"#),
            Clue(1, #"(?m)^\s*(if|for|while|elif|else|try|except|with)\b.*:\s*$"#), Clue(1, #"\bself\.\w+"#), Clue(1, #"\bprint\("#),
        ],
        .typescript: [
            Clue(3, #"\binterface \w+(<.+>)?( extends [\w, ]+)? \{[^}]*\w\??: "#), Clue(3, #"(?m)^\s*(export )?type \w+(<.+>)? = "#),
            Clue(3, #"\w\??: (string|number|boolean|any|unknown|void|never)(\[\])?\s*([;,)=|{}]|$)"#), Clue(3, #"\bimport type\b"#),
            Clue(2, #"\bas const\b"#), Clue(2, #"\b(private|public|readonly) \w+\??: "#), Clue(1, #"\b(let|const|var) \w+: \w"#),
        ],
        // Most JavaScript is also valid TypeScript, so only the CommonJS forms are certain.
        .javascript: [
            Clue(3, #"\bmodule\.exports\b"#), Clue(3, #"= require\(['"]"#), Clue(3, #"(?m)^\s*['"]use strict['"]"#),
        ],
        .zsh: [Clue(3, #"(?m)^\s*(setopt|unsetopt|zstyle|bindkey|compinit|autoload -U)\b"#), Clue(3, #"\bZSH(_\w+)?="#)],
        .bash: [Clue(3, #"(?m)^\s*(shopt|mapfile|readarray)\b"#), Clue(3, #"\bBASH_(SOURCE|REMATCH|VERSION)\b"#)],
    ]

    /// Clearly code, but the language is not certain.
    private static let genericClues = [
        Clue(2, #"\b(const|let|var) \w+ ?= ?\S"#), Clue(2, #"\bfunction\b ?\w*\(.*\) ?\{"#), Clue(2, #"=> ?[\w({\[]"#),
        Clue(2, #"(?m)^\s*(import|export) .+ from ['"]"#), Clue(2, #"\bconsole\.\w+\("#), Clue(2, #"(?m)^\s*(fi|done|esac)\s*$"#),
        Clue(2, #"\bif \[{1,2} .+ \]{1,2}"#), Clue(2, #"(?m)^\s*#(include|define|ifdef) "#),
        Clue(2, #"\b(public|private|protected|static) (static |final )?(class|void|int|String|func|fn|var|let)\b"#),
        Clue(2, #"(?s)^<(!DOCTYPE|\?xml|\w+)[^>]*>.*</?\w+/?>\s*$"#), Clue(2, #"(?m)^[.#]?[\w-]+( [.#]?[\w-]+)* \{\s*[\w-]+: ?[^;}]+;"#),
        Clue(1, #"(?m);\s*$"#), Clue(1, #"(?m)\{\s*$"#), Clue(1, #"(?m)^\s*\}[;,)]?\s*$"#), Clue(1, #" (===?|!==?|&&|\|\|) "#),
        Clue(1, #"\b(class|struct|enum|func|fn|def) \w+"#), Clue(1, #"\b\w+\([^)\n]{0,200}\)\s*[;{]"#), Clue(1, #"(?m)^\s*return\b.*;?$"#),
    ]

    private static func code(_ text: String) -> ClipType? {
        if isSQL(text) { return .code(.sql) }
        func score(_ clues: [Clue]) -> Int { clues.reduce(0) { $0 + (text.matches($1.pattern) ? $1.weight : 0) } }
        let scores = clues.mapValues(score).sorted { $0.value > $1.value }
        // Two languages with equal scores mean that the text fits both.
        if scores[0].value >= 3, scores[0].value > scores[1].value { return .code(scores[0].key) }
        return max(scores[0].value, score(genericClues)) >= 2 ? .code(nil) : nil
    }

    private static func isSQL(_ text: String) -> Bool {
        let body = text.replacingOccurrences(of: #"^(\s*--[^\n]*\n)+\s*"#, with: "", options: .regularExpression)
        let statement = #"^(select\b.+?\bfrom\s+\S|insert\s+into\s+\S|update\s+\S+\s+set\s+\S|delete\s+from\s+\S|create\s+(or\s+replace\s+)?(unique\s+)?(table|index|view|database|schema)\s+\S|alter\s+table\s+\S|drop\s+(table|index|view)\s+\S|with\s+\w+\s+as\s*\()"#
        guard body.matches("(?is)" + statement) else { return false }
        // "Select an item from the list" is a sentence. SQL has capital keywords, a semicolon or operators.
        return body.matches(#"^[A-Z]{4,}\s"#) || body.hasSuffix(";") || body.matches(#"(?i)[*=]|\b(where|join|limit|order by|group by)\b"#)
    }
}

private extension String {
    func matches(_ pattern: String) -> Bool { range(of: pattern, options: .regularExpression) != nil }
}
