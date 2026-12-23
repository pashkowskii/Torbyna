import AppKit
import Foundation
import TorbynaCore
import SwiftUI
import Testing
@testable import Torbyna

@MainActor
struct SyntaxHighlighterTests {
    /// The made-up samples of the package: "=== yaml", then the text.
    nonisolated static let samples: [(type: ClipType, text: String)] = ["types", "unseen"].flatMap { file in
        let folder = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let url = folder.appending(path: "Packages/TorbynaCore/Tests/TorbynaCoreTests/Samples/\(file).txt")
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        return "\n\(text)".components(separatedBy: "\n=== ").dropFirst().compactMap { part -> (type: ClipType, text: String)? in
            let label = String(part.prefix { $0 != "\n" })
            return ClipLanguage(rawValue: label).map { (ClipType.code($0), String(part.dropFirst(label.count + 1))) }
        }
    }

    @Test func everyLanguageHasColorsAndKeepsText() throws {
        var colored: Set<ClipLanguage> = []
        for (index, sample) in Self.samples.enumerated() {
            let type = sample.type.language!
            guard let name = SyntaxHighlighter.language(of: sample.type) else { #expect(type == .csv); continue }
            let html = try #require(SyntaxHighlighter.html(of: sample.text, language: name), "\(name)")
            // `nil` would mean that the text has changed.
            let runs = try #require(SyntaxHighlighter.runs(in: html, of: sample.text), "\(index) \(name)")
            if !runs.isEmpty { colored.insert(type) }
            #expect(zip(runs, runs.dropFirst()).allSatisfy { NSMaxRange($0.range) <= $1.range.location })
        }
        #expect(Set(ClipLanguage.allCases).subtracting(colored) == [.csv])
    }

    @Test func partsAreExact() throws {
        let text = "let a = \"<b>&'ї🙂\\n\"\t// ok 🙂\r\nreturn 1"
        let html = try #require(SyntaxHighlighter.html(of: text, language: "swift"))
        let parts = try #require(SyntaxHighlighter.runs(in: html, of: text)).map { ((text as NSString).substring(with: $0.range), $0.role) }
        #expect(parts.contains { $0 == ("let", .keyword) } && parts.contains { $0 == ("// ok 🙂", .comment) } && parts.contains { $0 == ("1", .number) })
        #expect(parts.contains { $0.0.hasPrefix("\"<b>&'ї🙂") && $0.1 == .string })
        #expect(SyntaxHighlighter.runs(in: "<span class=\"hljs-keyword\">let</span> b", of: "let a") == nil)
        #expect(SyntaxHighlighter.runs(in: "a &unknown; b", of: "a b") == nil)
        #expect(SyntaxHighlighter.runs(in: "<span", of: "") == nil && SyntaxHighlighter.runs(in: "", of: "") == [])
    }

    /// Code that has only calls and fields: highlight.js finds nothing in it.
    @Test func callsAndFieldsHaveColors() async throws {
        let text = "\tgarden, err := flowers.NewGarden(flowers.Options{\n\t\tSeeds:    seeds,\n\t\tOwnerName: cfg.Garden.OwnerName,\n\t}, svc, logger)\n"
        let runs = await SyntaxHighlighter.runs(of: text, type: .code(.go))
        #expect(runs.map { (text as NSString).substring(with: $0.range) } == ["NewGarden", "Options", "Seeds", "OwnerName"])
        #expect(runs.map(\.role) == [.function, .name, .name, .name])
        // What already has a color keeps it.
        let other = "if (ready) { grow(\"seed(1)\") } // water(2)"
        let parts = await SyntaxHighlighter.runs(of: other, type: .code(.java))
        #expect(parts.map { (other as NSString).substring(with: $0.range) } == ["if", "grow", "\"seed(1)\"", "// water(2)"])
        #expect(parts.map(\.role) == [.keyword, .function, .string, .comment])
        #expect(SyntaxHighlighter.withCalls([], in: "grow(1)", language: "yaml").isEmpty)
        for sample in Self.samples {
            let runs = await SyntaxHighlighter.runs(of: sample.text, type: sample.type)
            #expect(zip(runs, runs.dropFirst()).allSatisfy { NSMaxRange($0.range) <= $1.range.location })
        }
    }

    @Test func unfinishedCodeIsFine() throws {
        for (text, name) in [("let a = \"no end", "swift"), ("/* no end\nx", "c"), ("<div class=\"", "xml"), ("", "go"), ("}\n)", "javascript"), ("\u{0}\u{FEFF}", "json")] {
            let html = try #require(SyntaxHighlighter.html(of: text, language: name))
            #expect(SyntaxHighlighter.runs(in: html, of: text) != nil, "\(name)")
        }
    }

    @Test func plainTypesHaveNoColors() async {
        for type in [ClipType(.text), ClipType(.url), .code(nil), .code(.csv)] {
            #expect(SyntaxHighlighter.language(of: type) == nil)
            #expect(await SyntaxHighlighter.runs(of: "let a = 1", type: type).isEmpty)
        }
        let long = String(repeating: "let a = 1\n", count: SyntaxHighlighter.sizeLimit / 10 + 1)
        #expect(await SyntaxHighlighter.runs(of: long, type: .code(.swift)).isEmpty)
    }

    /// Through the real short process.
    @Test func processAnswersAndIsStoppedInTime() async {
        #expect(await SyntaxHighlighter.runs(of: "{\"a\": 1, \"b\": null}", type: ClipType(.json)).map(\.role) == [.name, .number, .name, .number])
        let big = String(repeating: "let total = 1 // ok\n", count: SyntaxHighlighter.sizeLimit / 20)
        #expect(await SyntaxHighlighter.runs(of: big, type: .code(.swift)).count >= SyntaxHighlighter.sizeLimit / 20 * 3)
        let start = ContinuousClock.now
        #expect(await SyntaxHighlighter.runs(of: String(repeating: "a", count: SyntaxHighlighter.sizeLimit), type: .code(.cpp)).isEmpty)
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test func copyFromPreviewIsPlainAndSelectionStays() async throws {
        let text = "\tlet a = \"ї🙂\"\n", run = SyntaxRun(range: NSRange(location: 1, length: 3), role: .keyword)
        func view(_ runs: [SyntaxRun]) -> ExactTextView { ExactTextView(text: text, runs: runs, isMonospaced: true, label: "") }
        let host = NSHostingView(rootView: view([]))
        host.frame = NSRect(x: 0, y: 0, width: 300, height: 200)
        host.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> NSTextView? { view as? NSTextView ?? view.subviews.lazy.compactMap(find).first }
        let field = try #require(find(host))
        field.setSelectedRange(NSRange(location: 0, length: 9))
        host.rootView = view([run])
        host.layoutSubtreeIfNeeded()
        let colors = [1, 5].map { field.textStorage?.attribute(.foregroundColor, at: $0, effectiveRange: nil) as? NSColor }
        #expect(colors == [NSColor(named: "typeCode"), NSColor(named: "text")])
        #expect(field.selectedRange() == NSRange(location: 0, length: 9) && field.string == text)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        #expect(field.writeSelection(to: pasteboard, types: field.writablePasteboardTypes))
        #expect(pasteboard.string(forType: .string) == "\tlet a = ")
        #expect(pasteboard.data(forType: .rtf) == nil)
    }

    @Test func colorsAreReadableInBothThemes() throws {
        func luminance(_ color: NSColor) throws -> Double {
            let color = try #require(color.usingColorSpace(.sRGB))
            let parts = [color.redComponent, color.greenComponent, color.blueComponent].map { $0 <= 0.03928 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]
        }
        for theme in [NSAppearance.Name.aqua, .darkAqua] {
            func color(_ name: String) throws -> Double {
                var color: NSColor?
                NSAppearance(named: theme)!.performAsCurrentDrawingAppearance { color = NSColor(named: name)?.usingColorSpace(.sRGB) }
                return try luminance(#require(color))
            }
            let back = try color("field")
            for role in SyntaxRun.Role.allCases {
                let front = try color(role.colorName)
                #expect((max(front, back) + 0.05) / (min(front, back) + 0.05) >= 4.5, "\(role) \(theme.rawValue)")
            }
        }
        #expect(Set(SyntaxRun.Role.allCases.map(\.colorName)).count == SyntaxRun.Role.allCases.count)
    }
}
