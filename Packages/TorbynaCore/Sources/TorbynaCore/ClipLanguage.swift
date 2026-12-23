import Foundation

/// Language or file format of `code` items. The values are stored in the `language` column.
public enum ClipLanguage: String, CaseIterable, Sendable {
    // Languages
    case go, ruby, typescript, tsx, javascript, jsx, sql, python, swift, bash, zsh
    case java, kotlin, c, cpp, csharp, objectivec, rust, php, dart, scala, lua, perl, r, elixir, erlang
    case haskell, clojure, groovy, powershell, batch, julia, zig
    // Web
    case html, css, scss, vue, svelte, erb, graphql
    // Settings and data
    case yaml, dockercompose, kubernetes, githubactions, dockerfile, toml, ini, env, xml, nginx, terraform
    case makefile, cmake, csv, protobuf, gomod, gemfile, ignorefile
    // Documents
    case markdown, latex, diff, log

    /// A format of settings, data or documents. It is not called code in the interface.
    public var isFormat: Bool { Self.formats.contains(self) }

    private static let formats: Set<ClipLanguage> = [
        .yaml, .dockercompose, .kubernetes, .githubactions, .dockerfile, .toml, .ini, .env, .xml, .nginx, .terraform,
        .makefile, .cmake, .csv, .protobuf, .gomod, .gemfile, .ignorefile, .markdown, .latex, .diff, .log,
    ]

    /// Formats that look alike or contain each other. Inside a family the content says more than the name of the file.
    var family: Int {
        Self.families.firstIndex { $0.contains(self) } ?? -1 - Self.allCases.firstIndex(of: self)!
    }

    private static let families: [Set<ClipLanguage>] = [
        [.typescript, .tsx, .javascript, .jsx], [.c, .cpp, .objectivec], [.bash, .zsh, .env], [.css, .scss],
        [.yaml, .dockercompose, .kubernetes, .githubactions], [.ini, .toml], [.ruby, .gemfile], [.html, .xml, .vue, .svelte, .erb],
    ]
}

/// What the source of a copy says about the type of the text.
public struct ClipSourceHint: Equatable, Sendable {
    public let type: ClipType
    /// The editor named the language of this very text. Otherwise it is the file open in the window, and the text may come from elsewhere in it.
    public let isExact: Bool

    /// A language named by an editor, for example "go" or "dockercompose". `nil` for plain text and unknown names.
    public init?(editorLanguage name: String) {
        guard let type = FileTypes.named(name) else { return nil }
        (self.type, isExact) = (type, true)
    }

    /// The title of a window, for example "shop – main.go". Only the type of the file is kept.
    public init?(windowTitle title: String) {
        guard let type = FileTypes.inTitle(title) else { return nil }
        (self.type, isExact) = (type, false)
    }

    /// The type of the text before the user edited it. It helps only when the new text is unclear.
    public init?(edited type: ClipType) {
        guard type.language != nil else { return nil }
        (self.type, isExact) = (type, false)
    }

    public init?(fileName name: String) {
        guard let type = FileTypes.ofFile(name) else { return nil }
        (self.type, isExact) = (type, false)
    }
}

/// Names of languages in editors and code blocks, extensions and names of files.
public enum FileTypes {
    /// The type of a text file by its name. `nil` if the name says nothing.
    public static func ofFile(_ name: String) -> ClipType? {
        let name = (name as NSString).lastPathComponent.lowercased()
        if let type = fileNames[name] { return type }
        if name == "dockerfile" || name.hasPrefix("dockerfile.") || name.hasSuffix(".dockerfile") { return .code(.dockerfile) }
        if name.hasPrefix(".env.") { return .code(.env) }
        if name.matches(#"^(docker-)?compose[\w.-]*\.ya?ml$"#) { return .code(.dockercompose) }
        if name.hasSuffix(".html.erb") { return .code(.erb) }
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count > 1, let last = parts.last else { return nil }
        return extensions[String(last)]
    }

    static func named(_ name: String) -> ClipType? {
        let name = name.lowercased()
        if name == "json" || name == "jsonc" { return ClipType(.json) }
        return names[name].map { .code($0) }
    }

    /// Editors put the name of the file into the title: "shop – main.go", "main.go — shop", "● main.go".
    static func inTitle(_ title: String) -> ClipType? {
        let parts = title.replacingOccurrences(of: #"\s+[-–—|]\s+|[●•*\[\]()]"#, with: "\n", options: .regularExpression)
        for part in parts.split(whereSeparator: \.isNewline) {
            let part = part.trimmingCharacters(in: .whitespaces)
            // A site or a project like "example.org" is not a file, so only known names count.
            if !part.contains("://"), let type = ofFile(part) { return type }
        }
        return nil
    }

    private static let names: [String: ClipLanguage] = table([
        .go: "go golang", .ruby: "ruby rb", .typescript: "typescript ts", .tsx: "typescriptreact tsx", .javascript: "javascript js node mjs",
        .jsx: "javascriptreact jsx", .sql: "sql postgres postgresql mysql plsql", .python: "python py python3", .swift: "swift",
        .bash: "bash sh shell shellscript console", .zsh: "zsh", .java: "java", .kotlin: "kotlin kt kts", .c: "c", .cpp: "cpp c++ cc cxx",
        .csharp: "csharp cs c#", .objectivec: "objective-c objectivec objc objective-cpp", .rust: "rust rs", .php: "php blade", .dart: "dart",
        .scala: "scala", .lua: "lua", .perl: "perl pl", .r: "r rscript", .elixir: "elixir ex", .erlang: "erlang erl", .haskell: "haskell hs",
        .clojure: "clojure clj", .groovy: "groovy gradle jenkinsfile", .powershell: "powershell ps1 pwsh", .batch: "bat batch cmd",
        .julia: "julia jl", .zig: "zig", .html: "html htm", .css: "css", .scss: "scss sass", .vue: "vue", .svelte: "svelte",
        .erb: "erb html.erb", .graphql: "graphql gql", .yaml: "yaml yml", .dockercompose: "dockercompose", .githubactions: "github-actions-workflow",
        .dockerfile: "dockerfile docker", .toml: "toml", .ini: "ini properties systemd", .env: "dotenv", .xml: "xml xsl svg plist",
        .nginx: "nginx", .terraform: "terraform hcl tf", .makefile: "makefile make", .cmake: "cmake", .csv: "csv", .protobuf: "proto proto3 protobuf",
        .gomod: "go.mod gomod", .ignorefile: "ignore gitignore", .markdown: "markdown md mdx", .latex: "latex tex", .diff: "diff patch", .log: "log",
    ])

    private static let extensions: [String: ClipType] = table([
        .go: "go", .ruby: "rb rake gemspec ru", .typescript: "ts mts cts", .tsx: "tsx", .javascript: "js mjs cjs", .jsx: "jsx", .sql: "sql",
        .python: "py pyi pyw", .swift: "swift", .bash: "sh bash", .zsh: "zsh", .java: "java", .kotlin: "kt kts", .c: "c h",
        .cpp: "cpp cc cxx hpp hh hxx", .csharp: "cs", .objectivec: "m mm", .rust: "rs", .php: "php", .dart: "dart", .scala: "scala sc",
        .lua: "lua", .perl: "pl pm", .r: "r", .elixir: "ex exs", .erlang: "erl hrl", .haskell: "hs", .clojure: "clj cljs cljc edn",
        .groovy: "groovy gradle", .powershell: "ps1 psm1", .batch: "bat cmd", .julia: "jl", .zig: "zig", .html: "html htm", .css: "css",
        .scss: "scss", .vue: "vue", .svelte: "svelte", .erb: "erb", .graphql: "graphql gql", .yaml: "yaml yml", .dockerfile: "dockerfile",
        .toml: "toml", .ini: "ini cfg conf service properties", .env: "env", .xml: "xml plist xsd svg csproj storyboard xib", .terraform: "tf tfvars hcl",
        .makefile: "mk", .cmake: "cmake", .csv: "csv tsv", .protobuf: "proto", .markdown: "md mdx markdown", .latex: "tex", .diff: "diff patch", .log: "log",
    ]).mapValues { .code($0) }.merging(["json", "jsonc", "geojson", "webmanifest"].map { ($0, ClipType(.json)) }) { $1 }

    private static let fileNames: [String: ClipType] = table([
        .gemfile: "gemfile", .ruby: "rakefile podfile fastfile brewfile vagrantfile", .makefile: "makefile gnumakefile", .cmake: "cmakelists.txt",
        .gomod: "go.mod go.sum go.work", .bash: ".bashrc .bash_profile .profile", .zsh: ".zshrc .zprofile .zshenv", .env: ".env", .nginx: "nginx.conf",
        .ignorefile: ".gitignore .dockerignore .npmignore .eslintignore .prettierignore", .ini: ".gitconfig .editorconfig .npmrc",
        .groovy: "jenkinsfile", .toml: "pipfile cargo.lock poetry.lock",
    ]).mapValues { .code($0) }

    private static func table(_ words: [ClipLanguage: String]) -> [String: ClipLanguage] {
        Dictionary(uniqueKeysWithValues: words.flatMap { language, words in words.split(separator: " ").map { (String($0), language) } })
    }
}

extension String {
    /// `==` ignores Unicode composition, but the user's text is exact to the byte.
    public func isExactly(_ other: String) -> Bool { utf8.elementsEqual(other.utf8) }

    func matches(_ pattern: String) -> Bool { range(of: pattern, options: .regularExpression) != nil }
}
