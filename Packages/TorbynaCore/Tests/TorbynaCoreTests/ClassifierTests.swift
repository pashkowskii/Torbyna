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
        ("{\"a\": 1,}", ClipType(.text)), ("[1, 2,]", ClipType(.text)),
        ("See https://example.org/pull/42", ClipType(.text)), ("https://", ClipType(.text)), ("ftp://example.org", ClipType(.text)),
        ("dev@example.org, qa@example.org", ClipType(.text)), ("#12345", ClipType(.text)), ("#hashtag", ClipType(.text)),
        ("", ClipType(.text)), (" \n\t ", ClipType(.text)), ("Привіт, як справи?", ClipType(.text))
    ]

    static let commands: [(String, ClipType)] = [
        ("docker compose up -d", ClipType(.command)), ("git status", ClipType(.command)), ("$ git commit -m \"Fix\"", ClipType(.command)),
        ("git add .", ClipType(.command)), ("ls -la", ClipType(.command)), ("sudo rm -rf ./build", ClipType(.command)),
        ("NODE_ENV=test npm run build", ClipType(.command)), ("curl https://example.org \\\n  -H 'Accept: text/html'", ClipType(.command)),
        ("cat notes.txt | grep deal", ClipType(.command)), ("go test ./...", ClipType(.command)), ("kill 4242", ClipType(.command)),
        ("open the door", ClipType(.text)), ("find me a good example.", ClipType(.text)), ("go run home", ClipType(.text)),
        ("make sure it works", ClipType(.text)), ("cat", ClipType(.text)), ("echo of the past", ClipType(.text))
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
        ("#!/bin/bash\ngit status", .code(.bash)), ("#!/usr/bin/env zsh\nls", .code(.zsh)),
        ("#!/usr/bin/env python3\nx = 1", .code(.python)),
        ("setopt AUTO_CD\nbindkey -e", .code(.zsh)), ("shopt -s globstar", .code(.bash)),
        ("for f in *.png; do echo $f; done", .code(.bash)), ("$name = 'Anna';\necho $name;", .code(.php)),
        ("```js\nlet a\n```", .code(.javascript)), ("```go\nx\n```", .code(.go)), ("```haskell\nmain = x\n```", .code(.haskell)),
        ("```unknown\nx\n```", .code(nil)),
        ("```go\nx\n```\n\nThis is **Go**.", .code(.markdown)),
        // Clearly code, but it fits several languages.
        ("const x = 42;", .code(nil)), ("function a() { return 1; }", .code(nil)),
        ("func a() {}", .code(nil)), ("return total;\n}", .code(nil)),
        // One word or a sentence is not enough.
        ("Select an item from the list", ClipType(.text)), ("Delete from the list", ClipType(.text)), ("import", ClipType(.text)),
        ("The class was cancelled", ClipType(.text)), ("Let me know if it works; thanks", ClipType(.text)),
        ("If this is the case:\nwrite to me", ClipType(.text)), ("Call total() later", ClipType(.text))
    ]

    @Test(arguments: values + commands + languages)
    func detects(_ text: String, _ expected: ClipType) {
        #expect(ClipClassifier.classify(text) == expected)
    }

    /// One line of Go is often copied alone.
    @Test(arguments: [
        "func total() int { return 1 }", "func (d *Deal) Close(reason string) error {", "func NewDeal(id int64, name string) *Deal",
        "func Map[T any](items []T) ([]T, error) {",
        "total := sum(prices)", "deal, err := repo.Find(ctx, id)", "if err == nil {", "defer rows.Close()", "go worker.Run(ctx)",
        "var deals []Deal\nvar name string",
        "type Status string", "type Handler func(id int) error", "ID int64 `json:\"id\"`", "done := make(chan struct{})", "return nil, err",
        "t.Errorf(\"got %v, want %v\", got, want)", "log.Printf(\"deal %+v\", deal)", "deal := &Deal{ID: 1}", "\t\"example.org/shop/deals\""
    ])
    func shortGo(_ text: String) {
        #expect(ClipClassifier.classify(text) == .code(.go))
    }

    @Test(arguments: [
        "func total() throws {", "func total() -> Int { return 1 }", "func total() {", "srcs := a.c b.c", "OBJS := $(SRCS)",
        "x := total(1);",
        "local deal, err = find(id)\nif not deal then\n  return nil, err\nend", "The name string", "Return nil, or an error",
        "let x: [String] = []", "names: string[]",
        "\"example.org/shop\": true"
    ])
    func notGo(_ text: String) {
        #expect(ClipClassifier.classify(text).language != .go)
    }

    @Test(arguments: [
        "./install.sh", "./gradlew build", "~/bin/deploy --all", "./manage.py migrate", "npx create-react-app my-app", "git --version",
        "docker -v", "git -C path status", "% git status", "flutter run", "composer install",
        "mvn clean install", "ffmpeg -i a.mov b.mp4", "jq '.a' file.json", "cd ..", "git log --oneline | grep слово",
        "git commit -m \"Додати пошук\"", "git commit -m 'the title\n\nand the body'", "npm install # встановити залежності",
        "curl -X POST https://example.org \\\n  -d '{\n  \"id\": 1\n}'", "brew install git jq wget node",
        "docker compose exec web rails console", "rails generate model User name email", "make clean build test", "cd Документи"
    ])
    func moreCommands(_ text: String) {
        #expect(ClipClassifier.classify(text) == ClipType(.command))
    }

    @Test(arguments: [
        "git push не працює", "git push is blocked for me", "docker build fails on CI", "npm install takes forever",
        "make test data for the demo", "docker compose не бачить змінні", "open a PR for main/dev", "find the file in src/app",
        "go to example.org and sign in", "python 3 is required", "which version is 2.1", "swift test results look good", "make docs better",
        "source of truth is docs/plan.md", "./src/app/main.go", "./README.md changed", "~/Documents/report.pdf"
    ])
    func sentencesAboutCommands(_ text: String) {
        #expect(ClipClassifier.classify(text) == ClipType(.text))
    }

    @Test(arguments: [
        "Delete from the list, where possible", "Select the best option from our catalog where price is low",
        "Create user accounts for the new team;", "SELECT a plan from the list and update it", "Select a file from the menu;",
        "Ціна => 500 грн", "=> next step", "Settings => General => Updates"
    ])
    func sentencesLikeCode(_ text: String) {
        #expect(ClipClassifier.classify(text) == ClipType(.text))
    }

    @Test(arguments: [
        "select id from deals;", "select id from deals where active", "select id from deals order by id", "drop table deals;",
        "create table deals (id int);", "SELECT id\nFROM deals", "DROP TABLE IF EXISTS deals",
        "UPDATE deals\nSET name = 'the new'\nWHERE id = 1", "CREATE UNIQUE INDEX i ON deals (id)", "Select Id From Deals Where Id = 1"
    ])
    func shortSQL(_ text: String) {
        #expect(ClipClassifier.classify(text) == .code(.sql))
    }

    @Test(arguments: ["items.map(item => item.id)", "(a, b) => a + b", "x => x * 2", "rescue => e", "Shop.version # => 2", "b = {'x'=>6}"])
    func arrowsOfCode(_ text: String) {
        #expect(ClipClassifier.classify(text) == .code(nil))
    }

    @Test(
        arguments: [
            ("openapi: 3.0.0\ninfo:\n  title: Shop\npaths:\n  /deals:\n    get:\n      summary: List", .code(.yaml)),
            ("responses:\n  200:\n    description: OK\n  404:\n    description: Not found", .code(.yaml)),
            ("dependencies:\n  \"@scope/x\": 1.0.0\n  left-pad: 1.3.0", .code(.yaml)),
            ("переклад:\n  угоди:\n    назва: Угоди", .code(.yaml)),
            ("scripts:\n  db:migrate: rails db:migrate\n  build: make", .code(.yaml)),
            ("db_host=localhost\ndb_port=5432", .code(.env)), ("a=1\nb=2", ClipType(.text)),
            // Notes
            ("Задачі:\n  Дизайн: Анна\n  Код: Богдан", ClipType(.text)), ("зробити:\n  - молоко\n  - хліб", ClipType(.text)),
            ("  Ціна: 5\n  Місто: Київ\n  Вік: 30", ClipType(.text)), ("ім'я: Анна\nмісто: Київ", ClipType(.text))
        ] as [(String, ClipType)]
    )
    func settingsAndNotes(_ text: String, _ expected: ClipType) {
        #expect(ClipClassifier.classify(text) == expected)
    }

    @Test(
        arguments: [
            ("TypeError: made up\n    at getDeal (/app/src/deal.js:10:5)\n    at node:internal/main/run_main_module:23:47", .code(.log)),
            ("app/a.rb:10:in `close': made up (NoMethodError)\n\tfrom app/b.rb:3:in `<main>'", .code(.log)),
            ("System.Exception: made up\n   at Shop.Deal.Close() in C:\\shop\\Deal.cs:line 42", .code(.log)),
            ("127.0.0.1 - - [02/Jan/2026:10:00:00 +0000] \"GET / HTTP/1.1\" 200 612", .code(.log)),
            ("Lunch\n  at Anna's place, room 5:12", ClipType(.text)), ("Зустріч\n  at 10:30", ClipType(.text)),
            ("## Error\n\n- it **fails**\n\n```\n    at getDeal (/app/src/deal.js:10:5)\n```\n\nWhy?", .code(.markdown))
        ] as [(String, ClipType)]
    )
    func traces(_ text: String, _ expected: ClipType) {
        #expect(ClipClassifier.classify(text) == expected)
    }

    @Test func everyTypeAndLanguageIsCovered() {
        let expected = Set((Self.values + Self.commands + Self.languages).map(\.1)).union(ClipLanguage.allCases.map { .code($0) })
        #expect(expected == Set(ClipType.allOptions))
    }

    @Test(arguments: ["x", "x ", "a(", "{ ", "word: value; ", "x\n   "])
    func hugeTextIsFast(_ unit: String) {
        let text = String(repeating: unit, count: (3 << 20) / unit.utf8.count)
        let time = ContinuousClock().measure { _ = ClipClassifier.classify(text) }
        #expect(time < allowed(.seconds(1)))
    }
}
