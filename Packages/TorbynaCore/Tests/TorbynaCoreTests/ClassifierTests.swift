import Foundation
import Testing
@testable import TorbynaCore

struct ClassifierTests {
    static let values: [(String, ClipType)] = [
        ("I’m still working on change history", ClipType(.text)),
        ("{\"id\": 128, \"status\": \"active\"}", ClipType(.json)), ("[1, 2]", ClipType(.json)),
        ("{\n  \"url\": \"https://example.org\"\n}\n", ClipType(.json)),
        ("https://example.org/pull/42", ClipType(.url)), ("  https://example.org/a?b=c#d \n", ClipType(.url)),
        ("dev@example.org", ClipType(.email)), ("550e8400-e29b-41d4-a716-446655440000", ClipType(.uuid)),
        ("#8B5CF6", ClipType(.color)), ("#0A5", ClipType(.color)),
        // Only braces, bare values, sentences and incomplete values stay text.
        ("true", ClipType(.text)), ("123", ClipType(.text)), ("null", ClipType(.text)), ("{not json}", ClipType(.text)),
        ("See https://example.org/pull/42", ClipType(.text)), ("https://", ClipType(.text)), ("ftp://example.org", ClipType(.text)),
        ("dev@example.org, qa@example.org", ClipType(.text)), ("#12345", ClipType(.text)), ("#hashtag", ClipType(.text)),
        ("", ClipType(.text)), (" \n\t ", ClipType(.text)), ("Привіт, як справи?", ClipType(.text)),
    ]

    static let commands: [(String, ClipType)] = [
        ("docker compose up -d", ClipType(.command)), ("git status", ClipType(.command)), ("$ git commit -m \"Fix\"", ClipType(.command)),
        ("git add .", ClipType(.command)), ("ls -la", ClipType(.command)), ("sudo rm -rf ./build", ClipType(.command)),
        ("NODE_ENV=test npm run build", ClipType(.command)), ("curl https://example.org \\\n  -H 'Accept: text/html'", ClipType(.command)),
        ("cat notes.txt | grep deal", ClipType(.command)), ("go test ./...", ClipType(.command)), ("kill 4242", ClipType(.command)),
        ("open the door", ClipType(.text)), ("find me a good example.", ClipType(.text)), ("go run home", ClipType(.text)),
        ("make sure it works", ClipType(.text)), ("cat", ClipType(.text)), ("echo of the past", ClipType(.text)),
    ]

    static let languages: [(String, ClipType)] = [
        ("func main() { fmt.Println(\"Hi\") }", .code(.go)),
        ("func ListDealHistory(ctx context.Context) ([]DealEvent, error) {\n\treturn nil, nil\n}", .code(.go)),
        ("package main\n\nimport \"fmt\"", .code(.go)), ("type Deal struct {\n\tID int64\n}", .code(.go)),
        ("class Deal < ApplicationRecord", .code(.ruby)), ("def total\n  items.sum\nend", .code(.ruby)),
        ("deals.each do |deal|\n  puts deal.id\nend", .code(.ruby)),
        ("interface Deal { id: number }", .code(.typescript)), ("export type ID = string | number;", .code(.typescript)),
        ("const total = (a: number, b: number): number => a + b;", .code(.typescript)),
        ("const fs = require('fs');", .code(.javascript)), ("module.exports = { a: 1 };", .code(.javascript)),
        ("SELECT id FROM deals;", .code(.sql)), ("select * from deals where id = 1", .code(.sql)),
        ("-- made-up\nINSERT INTO deals (id) VALUES (1)", .code(.sql)), ("WITH a AS (SELECT 1) SELECT * FROM a", .code(.sql)),
        ("def total(items):\n    return sum(items)", .code(.python)), ("from os import path", .code(.python)),
        ("if __name__ == \"__main__\":\n    run()", .code(.python)),
        ("struct A: View {\n    var body: some View { Text(\"a\") }\n}", .code(.swift)),
        ("guard let item else { return }", .code(.swift)), ("func add(_ a: Int, to b: Int) -> Int { a + b }", .code(.swift)),
        ("#!/bin/bash\ngit status", .code(.bash)), ("#!/usr/bin/env zsh\nls", .code(.zsh)), ("#!/usr/bin/env python3\nx = 1", .code(.python)),
        ("setopt AUTO_CD\nbindkey -e", .code(.zsh)), ("shopt -s globstar", .code(.bash)),
        ("```js\nlet a\n```", .code(.javascript)), ("```go\nx\n```", .code(.go)), ("```haskell\nmain = x\n```", .code(nil)),
        // Clearly code, but it fits several languages.
        ("const x = 42;", .code(nil)), ("function a() { return 1; }", .code(nil)), ("console.log('a');", .code(nil)),
        ("func a() {}", .code(nil)), ("if [ -f a ]; then\n  echo a\nfi", .code(nil)), ("<div class=\"a\">b</div>", .code(nil)),
        ("#include <stdio.h>\nint main() { return 0; }", .code(nil)), (".card { color: red; }", .code(nil)),
        // One word or a sentence is not enough.
        ("Select an item from the list", ClipType(.text)), ("Delete from the list", ClipType(.text)), ("import", ClipType(.text)),
        ("The class was cancelled", ClipType(.text)), ("Let me know if it works; thanks", ClipType(.text)),
        ("If this is the case:\nwrite to me", ClipType(.text)), ("Call total() later", ClipType(.text)),
    ]

    @Test(arguments: values + commands + languages)
    func detects(_ text: String, _ expected: ClipType) {
        #expect(ClipClassifier.classify(text) == expected)
    }

    @Test func everyTypeAndLanguageIsCovered() {
        let expected = Set((Self.values + Self.commands + Self.languages).map(\.1))
        #expect(expected == Set(ClipType.allOptions))
    }

    @Test(arguments: ["x", "x ", "a(", "{ ", "word: value; ", "x\n   "])
    func hugeTextIsFast(_ unit: String) {
        let text = String(repeating: unit, count: (3 << 20) / unit.utf8.count)
        let time = ContinuousClock().measure { _ = ClipClassifier.classify(text) }
        #expect(time < .seconds(1))
    }
}
