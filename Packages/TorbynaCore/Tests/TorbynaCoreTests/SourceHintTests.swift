import Foundation
import Testing

@testable import TorbynaCore

struct SourceHintTests {
    @Test(
        arguments: [
            ("main.go", .code(.go)), ("/a/b/View.TSX", .code(.tsx)), ("docker-compose.prod.yml", .code(.dockercompose)),
            ("compose.yaml", .code(.dockercompose)),
            ("Dockerfile", .code(.dockerfile)), ("Dockerfile.dev", .code(.dockerfile)), (".env.local", .code(.env)),
            (".gitignore", .code(.ignorefile)),
            ("index.html.erb", .code(.erb)), ("Gemfile", .code(.gemfile)), ("CMakeLists.txt", .code(.cmake)),
            ("package.json", ClipType(.json)),
            ("notes.txt", nil), ("photo.png", nil), ("README", nil), ("", nil), (".", nil), ("a.", nil)
        ] as [(String, ClipType?)]
    )
    func fileNames(_ name: String, _ expected: ClipType?) {
        #expect(FileTypes.ofFile(name) == expected)
    }

    @Test(
        arguments: [
            ("shop – main.go", .code(.go)), ("main.go — shop", .code(.go)), ("shop – docker-compose.yml [shop]", .code(.dockercompose)),
            ("● main.rs - shop - Editor", .code(.rust)), ("shop – ~/work/shop/app.py", .code(.python)),
            ("Inbox – Mail", nil), ("example.org", nil), ("https://example.org/a.go", nil), ("", nil)
        ] as [(String, ClipType?)]
    )
    func windowTitles(_ title: String, _ expected: ClipType?) {
        #expect(ClipSourceHint(windowTitle: title)?.type == expected)
    }

    @Test func textWinsOverWindowButNotOverEditor() {
        let window = ClipSourceHint(windowTitle: "main.go")
        let editor = ClipSourceHint(editorLanguage: "go")
        // Too little for the text alone.
        #expect(ClipClassifier.classify("x = 5;") != .code(.go))
        #expect(ClipClassifier.classify("total := sum(a)", hint: window) == .code(.go))
        #expect(ClipClassifier.classify("total", hint: editor) == .code(.go))
        #expect(ClipClassifier.classify("total", hint: window) == ClipType(.text))
        // A command from the terminal of the same window and a query inside the code.
        #expect(ClipClassifier.classify("git status", hint: window) == ClipType(.command))
        #expect(ClipClassifier.classify("SELECT id FROM deals WHERE id = 1;", hint: window) == .code(.sql))
        // Values are the same everywhere.
        for hint in [window, editor] {
            #expect(ClipClassifier.classify("https://example.org", hint: hint) == ClipType(.url))
            #expect(ClipClassifier.classify(#"{"id": 1}"#, hint: hint) == ClipType(.json))
        }
        #expect(ClipSourceHint(editorLanguage: "plaintext") == nil)
    }

    @Test func contentIsMoreExactThanExtension() {
        let compose = "services:\n  web:\n    image: nginx\n    ports:\n      - \"80:80\"\n"
        #expect(ClipClassifier.classify(compose, hint: ClipSourceHint(editorLanguage: "yaml")) == .code(.dockercompose))
        #expect(ClipClassifier.classify("const a = 1;\nconsole.log(a);", hint: ClipSourceHint(windowTitle: "a.ts")) == .code(.typescript))
    }

    @Test func copyFromEditorCorrectsSavedTypeButNotManualOne() async throws {
        let repository = try DatabaseClipRepository.temporary()
        func copy(_ language: String?) async throws -> UUID? {
            try await repository.add(
                ClipCapture(.text("total"), hint: language.flatMap(ClipSourceHint.init(editorLanguage:)), date: noon),
                limits: .unlimited
            )
        }
        let id = try #require(try await copy(nil))
        #expect(try await repository.item(id).type == ClipType(.text))
        #expect(try await copy("go") == id)
        #expect(try await copy(nil) == id)
        #expect(try await repository.item(id).type == .code(.go))
        #expect(try await repository.languages() == [.go])
        try await repository.setManualType(.code(.ruby), id: id)
        #expect(try await copy("go") == id)
        #expect(try await repository.item(id).type == .code(.ruby))
    }

    /// The language came from an editor, and the text alone says something close to it.
    @Test func languageOfEditorStaysWhenTypesAreDetectedAgain() async throws {
        let compose = "services:\n  web:\n    image: nginx\n    ports:\n      - \"80:80\"\n"
        let samples: [(String, String, ClipLanguage)] = [
            ("const fs = require('fs');", "typescript", .typescript), ("int main(void) {\n  return 0;\n}", "cpp", .cpp),
            ("if [ -f a ]; then\n  echo 1\nfi", "zsh", .zsh),
            ("git status", "shellscript", .bash), ("total", "go", .go), (compose, "yaml", .dockercompose)
        ]
        let repository = try DatabaseClipRepository.temporary()
        var ids: [UUID] = []
        for (text, name, language) in samples {
            let id = try #require(
                try await repository.add(
                    ClipCapture(.text(text), hint: ClipSourceHint(editorLanguage: name), date: noon),
                    limits: .unlimited
                )
            )
            #expect(try await repository.item(id).type == .code(language))
            ids.append(id)
        }
        _ = try await repository.detectTypesAgain()
        for (id, sample) in zip(ids, samples) { #expect(try await repository.item(id).type == .code(sample.2)) }
    }

    @Test func savedTypesAreDetectedAgainOnce() async throws {
        let yaml = "name: shop\nversion: 2\nitems:\n  - first\n  - second\n"
        var items = (0..<45).map { makeItem("name: shop\(yaml)\($0)", minutesAgo: Double($0)) }
        items[0] = makeItem(yaml, ClipType(.text))
        items[1] = makeItem(yaml + "\n", .code(.python))
        items[1].isManual = true
        items[2] = makeItem("total", .code(.go))
        items[44] = makeItem(yaml + "\n\n", ClipType(.text))
        let repository = try DatabaseClipRepository.temporary(items)
        #expect(try await repository.detectTypesAgain())
        #expect(try await repository.item(items[0].id).type == .code(.yaml))
        #expect(try await repository.item(items[44].id).type == .code(.yaml))
        #expect(try await repository.item(items[0].id).text == yaml)
        #expect(try await repository.item(items[1].id).type == .code(.python))
        #expect(try await repository.item(items[2].id).type == .code(.go))
        // The second launch does not touch anything.
        try await repository.setManualType(nil, id: items[2].id)
        #expect(try await !repository.detectTypesAgain())
    }
}
