import Foundation

/// Detects the type and language of a text on this Mac. Never runs the text.
enum ClipClassifier {
    private static let jsonLimit = 5 << 20
    private static let codeLimit = 16 << 10

    /// Raise it when the rules change, so that saved items are detected again.
    static let version = 3

    static func classify(_ original: String, hint: ClipSourceHint? = nil) -> ClipType {
        let text = original.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return ClipType(.text) }
        if isJSON(text) { return ClipType(.json) }
        if let type = singleValue(text) { return type }
        // The beginning is enough to recognize a language, even in a huge file.
        let start = text.utf8.count > codeLimit ? String(decoding: text.utf8.prefix(codeLimit), as: UTF8.self) : text
        if let type = explicitLanguage(start) { return type }
        // The indent of the first line matters for YAML and Makefile.
        let indent = original.prefix { $0.isWhitespace }.reversed().prefix { !$0.isNewline }.reversed()
        let sample = LanguageRules.Sample(String(indent) + start)
        guard let hint else { return isCommand(text) ? ClipType(.command) : isCommandList(sample) ? .code(.bash) : LanguageRules.detect(sample) }
        if !hint.isExact, isCommand(text) { return ClipType(.command) }
        return combine(LanguageRules.detect(sample), with: hint, sample)
    }

    /// The editor knows the language of the text. The file in the window only helps when the text itself does not say otherwise.
    private static func combine(_ found: ClipType, with hint: ClipSourceHint, _ sample: LanguageRules.Sample) -> ClipType {
        guard let expected = hint.type.language else { return found.kind == .text || found == .code(nil) ? hint.type : found }
        if let language = found.language {
            // "docker-compose.yml" is known more exactly from its content than from the word YAML.
            if language.family == expected.family { return expected == .yaml || expected == .html ? found : hint.type }
            return hint.isExact ? hint.type : found
        }
        if found == .code(nil) { return hint.type }
        // A paragraph of a document or a comment is just text.
        let isDocument = [.markdown, .log, .latex].contains(expected)
        return !isDocument && (hint.isExact || sample.looksLikeCode) ? hint.type : found
    }

    // MARK: Values

    private static func isJSON(_ text: String) -> Bool {
        guard ["{}", "[]"].contains("\(text.first!)\(text.last!)") else { return false }
        // Foundation makes objects out of the whole text, this only looks through it.
        if text.utf8.count > jsonLimit { return JSONText(text) != nil }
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

    /// A Markdown code block with a language tag or a script header.
    private static func explicitLanguage(_ text: String) -> ClipType? {
        let firstLine = String(text.prefix { !$0.isNewline })
        // A document that only begins with a code block is Markdown.
        if firstLine.hasPrefix("```"), !text.matches(#"\n```\s*\n\s*\S"#) {
            let tag = firstLine.dropFirst(3).trimmingCharacters(in: .whitespaces).lowercased()
            return tag.isEmpty || tag == "text" ? nil : FileTypes.named(tag) ?? .code(nil)
        }
        if firstLine.hasPrefix("#!") {
            // Both "#!/bin/bash -e" and "#!/usr/bin/env python3".
            let words = firstLine.dropFirst(2).split(whereSeparator: { $0 == " " || $0 == "/" }).map(String.init)
            return words.lazy.compactMap(FileTypes.named).first ?? .code(nil)
        }
        return nil
    }

    // MARK: Commands

    private static let subcommands: [String: Set<String>] = [
        "git": ["status", "add", "commit", "push", "pull", "fetch", "checkout", "switch", "branch", "merge", "rebase", "log", "diff", "show", "stash", "clone", "init", "reset", "restore", "revert", "remote", "tag", "cherry-pick", "blame", "config", "rm", "mv", "clean", "worktree", "submodule", "reflog", "bisect", "apply"],
        "docker": ["compose", "ps", "run", "build", "exec", "logs", "images", "pull", "push", "stop", "start", "restart", "rm", "rmi", "inspect", "network", "volume", "system", "login", "tag", "cp", "stats", "image", "container", "buildx"],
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
        "flutter": ["run", "build", "test", "pub", "doctor", "clean", "create", "analyze"], "composer": ["install", "update", "require", "remove", "dump-autoload"],
        "mvn": ["clean", "install", "package", "test", "verify", "compile"], "gradle": ["build", "test", "clean", "run"],
        "dotnet": ["build", "run", "test", "publish", "restore", "add", "new"], "bun": ["install", "add", "remove", "run", "test", "dev", "build"],
        "poetry": ["install", "add", "remove", "run", "update"], "uv": ["pip", "sync", "add", "run", "venv"], "pod": ["install", "update"],
        "aws": ["s3", "ec2", "ecs", "sts", "iam", "lambda", "logs", "sso", "configure"], "launchctl": ["list", "load", "unload", "bootstrap", "bootout", "kickstart", "print"],
        "make": ["build", "test", "clean", "install", "run", "all", "lint", "fmt", "format", "dev", "deploy", "release", "check", "docs"],
    ]
    /// These need an argument that looks like an option, a path or a quoted value.
    private static let tools: Set<String> = [
        "ls", "cat", "grep", "rg", "curl", "wget", "ssh", "scp", "rsync", "rm", "cp", "mv", "chmod", "chown", "tail", "head", "less", "find",
        "sed", "awk", "tar", "zip", "unzip", "open", "touch", "ps", "kill", "killall", "lsof", "du", "df", "echo", "export", "source",
        "which", "man", "defaults", "xcodebuild", "psql", "mysql", "sqlite3", "redis-cli", "node", "python", "python3", "ruby", "java",
        "make", "cd", "mkdir", "go", "gcloud", "openssl", "ping", "dig", "code",
        "ffmpeg", "jq", "vim", "nano", "ln", "xargs", "tmux", "pbcopy", "pbpaste", "xcode-select", "codesign",
    ]
    /// Words that are not names of files, branches or packages, so the line is a sentence.
    private static let sentenceWords: Set<String> = [
        "the", "of", "for", "to", "in", "on", "is", "are", "was", "were", "be", "not", "and", "or", "with", "my", "our", "your", "this", "that", "it", "its",
        "from", "by", "at", "as", "when", "then", "because", "isn't", "doesn't", "don't", "can't", "about", "fails", "failed", "takes", "works",
    ]
    /// Any number of names may follow these.
    private static let listSubcommands: Set<String> = [
        "install", "i", "add", "require", "remove", "uninstall", "rm", "run", "exec", "up", "down", "start", "stop", "restart", "logs", "get", "describe", "delete",
        "create", "update", "upgrade", "generate", "g", "new", "config", "remote", "compose", "simctl", "pull", "pub", "pip",
    ]

    /// Several commands one under another make a script.
    private static func isCommandList(_ sample: LanguageRules.Sample) -> Bool {
        let text = sample.text.replacingOccurrences(of: "\\\\\\n", with: " ", options: .regularExpression)
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("#") }
        return lines.count >= 2 && lines.count <= 100 && lines.allSatisfy(isCommand)
    }

    private static func isCommand(_ text: String) -> Bool {
        // "go worker.Run(ctx)" starts a goroutine, it does not call the tool.
        if text.matches(#"^go (func|\w+(\.\w+)*)\("#) { return false }
        // A backslash at the end of a line continues the same command.
        guard text.utf8.count <= 4096 else { return false }
        let line = text.replacingOccurrences(of: "\\\\\\r?\\n", with: " ", options: .regularExpression)
            // Anything may be in quotes, even several lines.
            .replacingOccurrences(of: #"(?<![\p{L}\d])("(\\[\s\S]|[^"\\])*+"|'[^']*+')"#, with: "\"\"", options: .regularExpression)
            .replacingOccurrences(of: #"\s#\s[^\n]*$"#, with: "", options: .regularExpression)
        guard !line.contains(where: \.isNewline) else { return false }
        var words = line.split(separator: " ").map(String.init)
        if ["$", "%"].contains(words.first) { words.removeFirst() }
        while let word = words.first, word == "sudo" || word.matches(#"^[A-Za-z_]\w*=\S*$"#) { words.removeFirst() }
        guard let name = words.first, let last = words.last else { return false }
        if isScript(name, words.dropFirst().first), !isSentence(words) { return true }
        let arguments = words.dropFirst()
        // A sentence that starts with the name of a tool stays text.
        if last.count > 1, last != "..", !last.contains("/"), ".?!,:".contains(last.last!) { return false }
        if name == "ls" || name == "pwd", arguments.isEmpty { return true }
        guard let first = arguments.first else { return false }
        if name == "cd" || name == "mkdir", arguments.count == 1 { return true }
        // "echo" may have any words.
        if name != "echo", isSentence(words) { return false }
        if let known = subcommands[name], known.contains(first) {
            // "swift test results look good" and "make docs better"
            return listSubcommands.contains(first) && name != "make" || arguments.count <= (name == "make" ? 1 : 3) || arguments.contains { !$0.matches(#"^[A-Za-z]+$"#) } || arguments.allSatisfy(known.contains)
        }
        if subcommands[name] != nil, first.matches(#"^--?[A-Za-z]"#) { return true }
        if name == "npx", first.matches(#"^@?[a-z][\w./@-]*$"#) { return true }
        if name == "go", first == "mod" || arguments.count == 1, ["build", "test", "vet", "fmt", "version", "env"].contains(first) { return true }
        if name == "export" { return first.matches(#"^\w+="#) }
        guard tools.contains(name) else { return false }
        return arguments.contains { $0.matches(#"^(-{1,2}\w|[~.$/"'|>]|&&|\w+=)|\w/|\w\.\w|^\w+@\w|^:?\d+$"#) }
    }

    /// "./install.sh", "~/bin/deploy -v" and "./gradlew build", but not the path of any other file.
    private static func isScript(_ name: String, _ argument: String?) -> Bool {
        guard name.matches(#"^(\.{1,2}|~)/[\w./-]*\w$"#) else { return false }
        if name.matches(#"(\.(sh|bash|zsh|command)|/(gradlew|mvnw|configure))$"#) { return true }
        guard let argument else { return false }
        return argument.matches(#"^--?[A-Za-z]"#) || name.matches(#"/bin/[\w-]+$|\.(py|rb|js|pl|php)$"#)
    }

    /// The words are without the texts in quotes.
    private static func isSentence(_ words: [String]) -> Bool {
        if words.contains(where: { ["|", "||", "&&", ">", ">>", "<"].contains($0) }) { return false }
        return words.contains { sentenceWords.contains($0) || $0.matches(#"^\p{Cyrillic}[\p{Cyrillic}'’-]*[,.:;!?]*$"#) }
    }
}
