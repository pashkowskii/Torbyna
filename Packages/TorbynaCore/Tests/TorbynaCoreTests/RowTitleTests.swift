import Foundation
import GRDB
import Testing

@testable import TorbynaCore

/// All texts are made up.
struct RowTitleTests {
    private func title(_ text: String, _ language: ClipLanguage?) -> String { RowTitle.make(.text(text), type: .code(language)).text }
    private func hidden(_ title: RowTitle) -> [String] { title.secrets.map { (title.text as NSString).substring(with: $0) } }

    // MARK: Code

    static let samples: [(ClipLanguage?, String, String)] = [
        (
            .go, "// Copyright\n\npackage main\n\nimport (\n\t\"fmt\" // print\n\t\"os\"\n)\n\n/* The\n   start */\nfunc main() {",
            "func main() {"
        ),
        (.go, "package main\nimport \"fmt\"\n\ttype Deal struct {", "type Deal struct {"),
        (
            .typescript,
            "'use client';\nimport React, {\n  useState,\n  useMemo,\n} from \"react\";\nimport \"./a.css\"\nimport type { A } from './a'\nexport function List() {",
            "export function List() {"
        ),
        (.typescript, "import('./late').then(run)", "import('./late').then(run)"),
        (
            .javascript,
            "\"use strict\";\nconst fs = require('fs');\nconst {\n  join,\n  dirname,\n} = require(\"path\");\n/** Adds\n * numbers.\n */\nfunction add(a, b) {",
            "function add(a, b) {"
        ),
        (.javascript, "const {\n  a,\n} = props;\nrun(a);", "const {"),
        (.javascript, " * the end of a comment\n */\nrun();", "run();"),
        (
            .python,
            "#!/usr/bin/env python3\n\"\"\"Made-up\ndescription.\"\"\"\nfrom __future__ import annotations\nfrom shop import (\n    Deal,\n)\nimport os, \\\n    sys\n@cached\ndef total():",
            "@cached"
        ),
        (.swift, "import SwiftUI\n@testable import Shop\n\n/// A deal.\nstruct Deal {}", "struct Deal {}"),
        (.c, "#pragma once\n#include <stdio.h>\n#define LIMIT 5\n", "#define LIMIT 5"),
        (.cpp, "#include <vector>\nusing namespace std;\nusing Row = vector<int>;", "using Row = vector<int>;"),
        (
            .csharp, "using System;\nusing Json = System.Text.Json;\nnamespace Shop.Deals;\nusing var file = Open();",
            "using var file = Open();"
        ),
        (.java, "package shop;\nimport java.util.List;\n@Entity\npublic class Deal {", "@Entity"),
        (.kotlin, "package shop\nimport shop.Deal\nfun main() {", "fun main() {"),
        (
            .rust, "#![allow(dead_code)]\nuse std::{\n    fs,\n    io,\n};\npub(crate) use a::B;\n#[derive(Debug)]\nstruct Deal;",
            "#[derive(Debug)]"
        ),
        (
            .php,
            "<?php\ndeclare(strict_types=1);\nnamespace App\\Shop;\nuse App\\Deal;\nrequire_once 'a.php';\n# note\n#[Route('/deals')]\nfunction list() {}",
            "#[Route('/deals')]"
        ),
        (.php, "<?php echo 1;", "echo 1;"),
        (.ruby, "# frozen_string_literal: true\nrequire \"json\"\nrequire_relative \"deal\"\n=begin\nold\n=end\nclass Deal", "class Deal"),
        (.sql, "-- newest first\n/* one */ SELECT id FROM deals;", "SELECT id FROM deals;"),
        (.lua, "--[[ a\nb ]]\nlocal json = require(\"json\")\nlocal x = 1", "local x = 1"),
        (.haskell, "{-# LANGUAGE GADTs #-}\nmodule Shop where\nimport Data.List", "module Shop where"),
        (.erlang, "% deals\n-module(deals).", "-module(deals)."),
        (.clojure, "; deals\n(ns shop.deals)", "(ns shop.deals)"),
        (.zig, "const std = @import(\"std\");\npub fn main() void {", "pub fn main() void {"),
        (.r, "library(dplyr)\n# mean\nmean(x)", "mean(x)"),
        (.elixir, "alias Shop.Deal\ndefmodule Shop do", "defmodule Shop do"),
        (.powershell, "<#\n note\n#>\nImport-Module Shop\nGet-Deal", "Get-Deal"),
        (.batch, "REM deals\n:: more\necho hi", "echo hi"),
        (.bash, "#!/bin/bash\n# deals\nset -e", "set -e"),
        (.scss, "@use 'colors';\n// note\n.deal { color: red }", ".deal { color: red }"),
        (.html, "<!DOCTYPE html>\n<!-- a\nb -->\n<title>Deals</title>", "<title>Deals</title>"),
        (.xml, "<?xml version=\"1.0\"?><deals><deal/></deals>", "<deals><deal/></deals>"),
        (.yaml, "---\n# deals\nname: shop", "name: shop"),
        (.ini, "; deals\n# more\n[shop]", "[shop]"),
        (.protobuf, "syntax = \"proto3\";\npackage shop;\nmessage Deal {", "message Deal {"),
        (.markdown, "# Deals\ntext", "# Deals"),
        (.csv, "#,name\n1,a", "#,name"),
        (.diff, "--- a/x\n+++ b/x", "--- a/x"),
        (nil, "// note\n# note\nimport os\n{\nx = 5", "x = 5"),
        (.go, "```go\nfunc main() {}\n```", "func main() {}"),
        // Nothing but skipped lines: the first one is better than nothing.
        (.go, "\n  // only\n// comments\n", "// only"),
        (.go, "package main", "package main"),
        (.go, "import (\n\t\"fmt\"", "import ("),
        (.javascript, "/* never closed\nrun()", "/* never closed"),
        (.go, "})\n}\n", "})")
    ]

    @Test(arguments: samples.indices) func meaningfulLine(_ index: Int) {
        let (language, text, expected) = Self.samples[index]
        #expect(title(text, language) == expected)
    }

    /// Every language of the samples gives some title, and it is a line of the text.
    @Test(arguments: LanguageSampleTests.samples("types") + LanguageSampleTests.samples("unseen"))
    func everyType(_ sample: LanguageSampleTests.Sample) {
        let title = RowTitle.make(.text(sample.text), type: sample.expected).text
        #expect(!title.isEmpty && title.count <= RowTitle.limit && !title.contains("\n"))
    }

    @Test func otherTypesKeepTheFirstLine() {
        for type in [ClipType(.text), ClipType(.command), ClipType(.url), ClipType(.color)] {
            #expect(RowTitle.make(.text("\n \t# first \nsecond"), type: type).text == "# first")
        }
        #expect(RowTitle.make(.text(" \n\t"), type: ClipType(.text)) == RowTitle(text: "", secrets: [], hasSecrets: false))
        #expect(RowTitle.make(.text(" \n\t"), type: .code(.go)).text.isEmpty)
        #expect(RowTitle.make(.text(String(repeating: "👨‍👩‍👧", count: 400)), type: ClipType(.text)).text.allSatisfy { $0 == "👨‍👩‍👧" })
    }

    // MARK: Data

    @Test func jsonInOneLine() {
        func title(_ text: String) -> String { RowTitle.make(.text(text), type: ClipType(.json)).text }
        #expect(
            title("{\n  \"id\": 128,\n  \"tags\": [\n    \"a  b\",\n    \"c\\\" d\"\n  ]\n}\n")
                == "{\"id\": 128, \"tags\": [\"a  b\", \"c\\\" d\"]}"
        )
        #expect(title("{\"id\":128,\"a\":[ ]}") == "{\"id\":128,\"a\":[]}")
        #expect(title("```json\n[\n  1\n]\n```").hasPrefix("[1]"))
        #expect(title("not json") == "not json")
        let long = title("[\n" + String(repeating: "  \"їжак 🦔\",\n", count: 2_000) + "]")
        #expect(long.hasPrefix("[\"їжак 🦔\", \"їжак") && long.utf16.count <= RowTitle.limit + 1 && !long.contains("\u{FFFD}"))
    }

    @Test func envShowsNamesOnly() {
        let text = "# made up\nDB_HOST=localhost\nexport DB_PASSWORD=sunflower\nPORT = 80\nKEY=\"first\nabcd=\nlast\"\nEMPTY=\n"
        let title = RowTitle.make(.text(text), type: .code(.env))
        #expect(title.text == "DB_HOST, DB_PASSWORD, PORT, KEY, EMPTY" && title.secrets.isEmpty)
        // The list shows a lock.
        #expect(title.hasSecrets)
        #expect(self.title("# nothing\njust words", .env) == "just words")
    }

    @Test func servicesAndResources() {
        let compose =
            "version: \"3\"\nservices: # all\n  web:\n    image: nginx\n    ports:\n      - 80:80\n  # old:\n  \"db\":\n    image: postgres\nvolumes:\n  data:\n"
        #expect(title(compose, .dockercompose) == "web, db")
        #expect(title("# part\nweb:\n  image: nginx", .dockercompose) == "web:")
        let kubernetes =
            "apiVersion: apps/v1\nkind: Deployment # main\nmetadata:\n  labels:\n    name: other\n  name: \"web\"\nspec:\n  name: no\n---\nkind: Service\nmetadata:\n  name: web-api\n"
        #expect(title(kubernetes, .kubernetes) == "Deployment web, Service web-api")
        #expect(title("apiVersion: v1\nkind: Secret", .kubernetes) == "apiVersion: v1")
        #expect(title("# ci\non: push\nname: 'Build and test'\njobs:\n  a:\n    name: inner", .githubactions) == "Build and test")
        #expect(title("on: push\njobs:\n  a:\n    name: inner", .githubactions) == "on: push")
    }

    @Test func imageAndFiles() {
        func title(_ text: String?) -> String { RowTitle.make(imageText: text, width: 40, height: 20, isConcealed: false).text }
        #expect(title(nil) == "40 × 20" && title("") == "40 × 20" && title("12:30\n×\n5 %") == "40 × 20")
        #expect(title("12:30\nOK\n  Не вдалося оновити \nTry again") == "Не вдалося оновити")
        #expect(
            RowTitle.make(.files([URL(filePath: "/a/b.txt"), URL(filePath: "/c d.pdf")]), type: ClipType(.file)).text == "b.txt, c d.pdf"
        )
    }

    // MARK: Passwords

    @Test func passwordInTitle() {
        let named = RowTitle.make(.text("// note\nlet password = \"sunflower-77\"\n"), type: .code(.swift))
        #expect(named.text == "let password = \"sunflower-77\"" && hidden(named) == ["sunflower-77"])
        // The end of a card number is cut off, so only the whole text tells what it is.
        let card = RowTitle.make(.text(String(repeating: "a ", count: 145) + "4111 1111 1111 1111"), type: ClipType(.text))
        #expect(card.text.hasSuffix(" 4111 1111 ") && hidden(card) == ["4111 1111 "])
        let label = RowTitle.make(imageText: "PIN\n12\nToken:\ntulip7531x", width: 4, height: 2, isConcealed: false)
        #expect(label.text == "PIN" && label.secrets.isEmpty && label.hasSecrets)
        let alone = RowTitle.make(imageText: "Wi\ntulip7531x\npassword: tulip7531x", width: 4, height: 2, isConcealed: false)
        #expect(alone.hasSecrets)
        let key = RowTitle.make(.text("-----BEGIN PRIVATE KEY-----\nMIIabcd\n-----END PRIVATE KEY-----"), type: .code(nil))
        #expect(key.hasSecrets && !key.text.contains("MII"))
        let json = RowTitle.make(.text("{\n  \"user\": \"a\",\n  \"password\":   \"sun flower-77\"\n}"), type: ClipType(.json))
        #expect(json.text == "{\"user\": \"a\", \"password\": \"sun flower-77\"}" && hidden(json) == ["sun flower-77"])
        // Far below the title.
        #expect(RowTitle.make(.text("a note\n\n\n\npassword: sunflower-77"), type: ClipType(.text)).hasSecrets)
        #expect(!RowTitle.make(.text("a note\nwithout it"), type: ClipType(.text)).hasSecrets)
    }

    @Test func confidentialIsHiddenWhole() {
        let text = RowTitle.make(.text("two words"), type: ClipType(.text), isConcealed: true)
        #expect(hidden(text) == ["two words"] && text.hasSecrets)
        let image = RowTitle.make(imageText: "two words", width: 4, height: 2, isConcealed: true)
        #expect(hidden(image) == ["two words"])
        // The size tells nothing.
        #expect(RowTitle.make(imageText: nil, width: 4, height: 2, isConcealed: true).secrets.isEmpty)
    }

    // MARK: History

    private func row(_ repository: DatabaseClipRepository, _ id: UUID) async throws -> ClipSummary {
        try #require(await repository.list(ClipQuery()).items.first { $0.id == id })
    }

    @Test func titleFollowsTheType() async throws {
        let repository = try DatabaseClipRepository.temporary()
        let text = "package main\n\nfunc main() {\n\tfmt.Println(1)\n}"
        let id = try #require(await repository.add(ClipCapture(.text(text)), limits: .unlimited))
        #expect(try await row(repository, id).snippet == "func main() {")
        try await repository.setManualType(ClipType(.text), id: id)
        #expect(try await row(repository, id).snippet == "package main")
        // A repeated copy keeps the manual type and its title.
        #expect(try await repository.add(ClipCapture(.text(text), hint: ClipSourceHint(editorLanguage: "go")), limits: .unlimited) == id)
        #expect(try await row(repository, id).snippet == "package main")
        try await repository.setManualType(nil, id: id)
        #expect(try await row(repository, id).snippet == "func main() {")
        #expect(try await repository.item(id).text == text)

        let note = try #require(await repository.add(ClipCapture(.text("# note\nvalue")), limits: .unlimited))
        #expect(try await row(repository, note).snippet == "# note")
        #expect(
            try await repository.add(
                ClipCapture(.text("# note\nvalue"), hint: ClipSourceHint(editorLanguage: "python")),
                limits: .unlimited
            ) == note
        )
        #expect(try await row(repository, note).snippet == "value")
        #expect(try await repository.add(ClipCapture(.text("# note\nvalue"), isConcealed: true), limits: .unlimited) == note)
        #expect(try await row(repository, note).secrets == [NSRange(location: 0, length: 5)])
    }

    @Test func titleOfImageFollowsItsText() async throws {
        let repository = try DatabaseClipRepository.temporary()
        let id = try #require(await repository.add(ClipCapture(.image(pngData())), limits: .unlimited))
        #expect(try await row(repository, id).snippet == "40 × 20")
        try await repository.saveImageText("12:30\npassword: tulip-7531", for: #require(await repository.nextUnreadImage()))
        let read = try await row(repository, id)
        #expect(read.snippet == "password: tulip-7531" && read.secrets == [NSRange(location: 10, length: 10)] && read.hasSecrets)
        // A repeated copy does not lose it, a mark of a password manager hides it whole.
        #expect(try await repository.add(ClipCapture(.image(pngData())), limits: .unlimited) == id)
        #expect(try await row(repository, id).snippet == "password: tulip-7531")
        #expect(try await repository.add(ClipCapture(.image(pngData()), isConcealed: true), limits: .unlimited) == id)
        #expect(try await row(repository, id).secrets == [NSRange(location: 0, length: 20)])
        try await repository.removeImageTexts()
        #expect(try await row(repository, id).snippet == "40 × 20")
    }

    /// Items with simple titles, which are the first lines.
    private func oldHistory(_ count: Int = 0) async throws -> (DatabaseManager, DatabaseClipRepository) {
        let queue = try DatabaseQueue()
        try Migrations.migrator.migrate(queue, upTo: "9-file-texts")
        try await queue.write { db in
            func insert(_ id: UUID, _ content: String?, _ title: String, _ kind: String, _ language: String? = nil) throws {
                try db.execute(
                    sql: """
                        INSERT INTO clipboard_items (id, content, snippet, searchText, contentHash, kind, language, isManual, createdAt, lastCopiedAt, updatedAt)
                        VALUES (?, ?, ?, 'x', ?, ?, ?, 1, '2026-12-01', '2026-12-01', '2026-12-01')
                        """,
                    arguments: [id.uuidString, content, title, id.uuidString, kind, language]
                )
            }
            try insert(UUID(), "// note\nlet password = \"sunflower-77\"", "// note", "code", "swift")
            try insert(UUID(), "TOKEN=abcd-1234", "TOKEN=abcd-1234", "text")
            try insert(UUID(), nil, "a.txt, b.txt", "file")
            let image = UUID()
            try insert(image, nil, "40 × 20", "image")
            try db.execute(
                sql: """
                    INSERT INTO attachments (id, hash, relativePath, contentType, byteCount, width, height, createdAt) VALUES ('a', 'h', 'p', 'public.png', 1, 40, 20, '2026-12-01');
                    INSERT INTO content_analysis (attachmentID, kind, version, text) VALUES ('a', 'text', 2, 'Made-up words');
                    """
            )
            try db.execute(
                sql: "INSERT INTO item_attachments (itemID, attachmentID, position) VALUES (?, 'a', 0)",
                arguments: [image.uuidString]
            )
            for index in 0..<count {
                let body = "// note \(index)\nimport A\n" + String(repeating: "let value = call(first, second)\n", count: 60)
                try insert(UUID(), body, "// note \(index)", "code", "swift")
            }
        }
        for _ in 0..<2 { try Migrations.migrator.migrate(queue) }
        let database = DatabaseManager(
            writer: queue,
            storage: AttachmentStorage(folder: .temporaryDirectory.appending(path: UUID().uuidString), key: HistoryKey.random().imageKey)
        )
        return (database, try DatabaseClipRepository(database))
    }

    @Test func savedTitlesAreMadeAgainOnce() async throws {
        let (database, repository) = try await oldHistory()
        let contents = try await database.writer.read {
            try String?.fetchAll($0, sql: "SELECT content FROM clipboard_items ORDER BY rowID")
        }
        // Before that the old titles work, and their passwords are hidden.
        let before = try await repository.list(ClipQuery()).items
        #expect(Set(before.map(\.snippet)) == ["// note", "TOKEN=abcd-1234", "a.txt, b.txt", "40 × 20"])
        #expect(before.first { $0.snippet.hasPrefix("TOKEN") }?.secrets == [NSRange(location: 6, length: 9)])

        // An interruption leaves old titles, the next launch finishes the work.
        try await database.writer.write { try $0.execute(sql: "UPDATE clipboard_items SET titleVersion = 1 WHERE kind = 'image'") }
        #expect(try await repository.updateTitles())
        try await database.writer.write { try $0.execute(sql: "UPDATE clipboard_items SET titleVersion = 0 WHERE kind = 'image'") }
        #expect(try await repository.updateTitles())
        #expect(try await !repository.updateTitles())

        let after = try await repository.list(ClipQuery()).items
        #expect(Set(after.map(\.snippet)) == ["let password = \"sunflower-77\"", "TOKEN=abcd-1234", "a.txt, b.txt", "Made-up words"])
        #expect(after.filter(\.hasSecrets).count == 2)
        #expect(
            try await database.writer.read { try String?.fetchAll($0, sql: "SELECT content FROM clipboard_items ORDER BY rowID") }
                == contents
        )
    }

    @Test func fiveThousandItems() async throws {
        let (_, repository) = try await oldHistory(5_000)
        let time = try await ContinuousClock().measure { _ = try await repository.updateTitles() }
        print("TIME titles", time)
        #expect(time < allowed(.seconds(60)))
        #expect(try await repository.list(ClipQuery(), after: nil, limit: 1).items.first?.snippet == "let value = call(first, second)")
    }
}
