import Foundation
import GRDB
import Testing

@testable import TorbynaCore

/// All values are made up. The parts of tokens are joined here so that they look like tokens only to the finder.
struct SecretFinderTests {
    private static let random = "Zq3Xw8Rt5Yb2Nm7Kj4Hg9Fd6Sa1Pl0Ov8Ic3Ue5"

    /// The parts of the text that will be hidden.
    private func hidden(_ text: String, isConcealed: Bool = false) -> [String] {
        SecretFinder.ranges(in: text, isConcealed: isConcealed).map { (text as NSString).substring(with: $0) }
    }

    /// A beginning and the length of the random rest.
    private static let tokens: [(String, Int)] = [
        ("ghp_", 40), ("github_pat_", 40), ("glpat-", 20), ("AIza", 40), ("GOCSPX-", 28), ("xoxb-1234567890-", 24), ("sk_live_", 24),
        ("whsec_", 32),
        ("sk-ant-api03-", 40), ("sk-proj-", 40), ("1234567890:AA", 33), ("npm_", 36), ("SG.made-up-made-up-made.", 40), ("hf_", 34),
        ("dckr_pat_", 27),
        ("eyJhbGciOiJub25lIn0.eyJzdWIiOiJtYWRlLXVwIn0.", 40)
    ]

    @Test(arguments: tokens.map { $0.0 + String(random.prefix($0.1)) } + ["AKIA" + "MADEUPMADEUPMADE"])
    func knownTokens(_ token: String) {
        #expect(hidden("see \(token), then") == [token])
        #expect(hidden("key='\(token)'\nnext") == [token])
    }

    @Test(arguments: [
        ("DB_PASSWORD=sunflower\nDB_HOST=localhost", "sunflower"), ("export API_TOKEN=\"abcd-efgh\"", "abcd-efgh"),
        ("{\"client_secret\": \"made up 1\"}", "made up 1"),
        ("password: sunflower # comment", "sunflower"), ("apiKey: 'qwerty',", "qwerty"),
        ("let password: String = \"sunflower\"", "sunflower"),
        ("config[\"password\"] = \"sunflower\"", "sunflower"), ("if token == \"qwerty\" {", "qwerty"),
        ("Password := `sunflower`", "sunflower"),
        ("пароль: соняшник7", "соняшник7"), ("login: a password: q1w2e3r4", "q1w2e3r4"), ("SECRET_KEY_BASE=0a1b2c3d", "0a1b2c3d"),
        ("connect(password=q1w2e3)", "q1w2e3"),
        ("postgres://shop:sun-flower@db.example.org:5432/shop", "sun-flower"), ("redis://:sunflower@localhost", "sunflower"),
        ("https://example.org/a?id=5&token=abcdef12&b=1", "abcdef12"), ("Authorization: Bearer abcdef123456", "abcdef123456"),
        ("-H 'Authorization: Basic c2hvcDptYWRl'", "c2hvcDptYWRl"),
        ("mysql -u shop -psunflower shop", "sunflower"), ("curl -u shop:sunflower https://example.org", "sunflower"),
        ("tool --password sunflower --all", "sunflower"),
        ("<db><password>sunflower</password></db>", "sunflower"), ("card 4111 1111 1111 1111 ok", "4111 1111 1111"),
        ("5555555555554444", "555555555555"),
        ("Login\nshop\nPassword\ntulip7531x\nSave", "tulip7531x"), ("Your API key:\n0a1b2c3d4e5f\n", "0a1b2c3d4e5f"),
        ("Пароль\nтюльпан75", "тюльпан75")
    ])
    func valuesWithNames(_ text: String, _ secret: String) {
        #expect(hidden(text) == [secret])
    }

    /// Without quotes any sign may belong to the password.
    @Test(arguments: [
        "Qw7(x9!kLm", "Qw7x<9kLm2", "Qw7,x9kLm2", "@Qw7x9kLm2", "&Qw7x9kLm2", "$Qw7x9kLm2", "Qw7x;9kLm2pR", "Qw7x'9kLm2pR", "Qw7[x9!kLm",
        "Qw7|x9!kLm", "Qw7\\x9kLm", "Qw(7x)9kLm"
    ])
    func passwordWithSigns(_ password: String) {
        #expect(
            hidden("DB_PASSWORD=\(password)") == [password]
                && hidden("DB_HOST=db\n  export DB_PASSWORD=\(password) # comment\nPORT=1") == [password]
        )
        #expect(hidden("Wi-Fi password: \(password)\nnext") == [password] && hidden("[db]\npassword = \(password)\n") == [password])
        #expect(hidden("Server=db;User Id=sa;Password=\(password);Encrypt=true") == [password.prefix { $0 != "'" }].map(String.init))
        if !password.contains("'") { #expect(hidden("  - 'DB_PASSWORD=\(password)'\n") == [password]) }
    }

    @Test(arguments: [
        ("Password=q1w2e3r4;Encrypt=true", "q1w2e3r4"), ("Password=q1w2e3r4; User Id=sa", "q1w2e3r4"),
        ("password=q1w2e3r4&page=2", "q1w2e3r4"), ("password: q1w2e3r4,", "q1w2e3r4"),
        ("PASSWORD=q1w2e3r4;", "q1w2e3r4"), ("SECRET=c3VuZmxvd2Vy;dA==", "c3VuZmxvd2Vy;dA=="),
        ("let text = \"PASSWORD=q1w2,e3r4\\n\"", "q1w2,e3r4")
    ])
    func passwordEndsBeforeTheNextValue(_ text: String, _ secret: String) {
        #expect(hidden(text) == [secret])
    }

    @Test(arguments: [
        (#"{"password": "Qw7\"x9kLm2pR", "id": 5}"#, #"Qw7\"x9kLm2pR"#), (#"password = 'Qw7\'x9kLm2pR'"#, #"Qw7\'x9kLm2pR"#),
        (#"{"password": "Qw7x9\\", "id": "5"}"#, #"Qw7x9\\"#)
    ])
    func escapedQuoteIsAPartOfThePassword(_ text: String, _ secret: String) {
        #expect(hidden(text) == [secret])
    }

    @Test(arguments: [
        "password: Optional<String>,", "token: string|null", "token: Token[];", "password: z.string().min(8),",
        "password=decrypt(value, key)", "password: decrypt(value,\n", "token=items[0].value",
        "password=args[\"password\"],", "password=f\"{name}\"", "password: [a, b]", "password: {", "token: Secret{value}",
        "password=@password", "password: &str,", "password=&other", "PASSWORD=$OTHER_1", "password='$password'",
        "PASSWORD=$(cat name)", "password=%(password)s", "TOKEN = %r{[a-z]7}", "token = tokens[i + 1];", "token = x1 < y2",
        "password: >-\n  field", "token=a=>b", "password: App\\Models\\Password", "PASSWORD=C:\\keys\\a.txt", "\"password=%s, name=%s\"",
        "\"Password: missing\"", #"text = "password=args[\"name\"]""#, #"token = "\"$other\"""#
    ])
    func expressionsAreNotPasswords(_ text: String) {
        #expect(hidden(text).isEmpty)
    }

    @Test(arguments: [
        ("curl https://example.org \\\n  -H 'cookie: theme=dark; sid=\(random)' \\\n  -H 'accept: */*'", random),
        ("curl https://example.org -b 'sessionid=\(random)'", random), ("--cookie \"sid=\(random)\"", random),
        ("Set-Cookie: sid=q1w2e3r4; Path=/; Domain=shop1.example.org; Max-Age=31536000", "q1w2e3r4"),
        ("AccountName=shop;AccountKey=\(random)\(random)==;EndpointSuffix=example.org", random + random + "=="),
        ("mysql -u shop -p'sun flower' shop", "sun flower"), ("docker login -u shop -p sunflower example.org", "sunflower"),
        ("redis-cli -h db -a sunflower ping", "sunflower"),
        ("env:\n  - name: DB_PASSWORD\n    value: \"sunflower\"\n", "sunflower"), ("- name: DB_PASSWORD\n  value: Qw7,x9kLm", "Qw7,x9kLm"),
        ("{\"name\": \"API_TOKEN\", \"value\": \"sunflower\"}", "sunflower"),
        ("<add key=\"Password\" value=\"sunflower\"/>", "sunflower"),
        ("postgres://shop:sun@flower7@db.example.org/shop?mail=a@example.org", "sun@flower7")
    ])
    func valuesOfCommandsAndSettings(_ text: String, _ secret: String) {
        #expect(hidden(text) == [secret])
    }

    @Test(arguments: [
        "Cookie: we use them for statistics", "cookie: string;",
        "Set-Cookie: theme=dark; Path=/; Max-Age=31536000; Expires=Thu, 01 Jan 2026 00:00:00 GMT", "git checkout -b 'feature/shop'",
        "- name: DB_PASSWORD\n  valueFrom:\n    secretKeyRef:", "- name: DB_HOST\n  value: sunflower",
        "{\"name\": \"token\", \"value\": token}", "- name: DB_PASSWORD\n  value: $OTHER",
        "headers = \"Set-Cookie: a=1\\r\\nSet-Cookie: b=2\"", "docker run -p 8080:80 login", "mysql -u shop -p shop",
        "https://example.org/a:b/c@d", "Account key: main"
    ])
    func ordinaryCommandsAndSettings(_ text: String) {
        #expect(hidden(text).isEmpty)
    }

    @Test(arguments: [
        "password: invalid", "token: expired", "Password: changed.", "Пароль: змінено", "Пароль: обов'язковий", "\"password\": \"string\"",
        "'password' => 'required|min:8'", "\"password\": \"Пароль має містити 8 символів\"",
        "password: \"must contain 8+ characters\"", "root@server1", "shop_1@garden", "shop1@example.org,"
    ])
    func messagesAndNamesOfComputers(_ text: String) {
        #expect(hidden(text).isEmpty)
    }

    @Test(arguments: ["P@ssw0rd1", "p@ssw0rd", "Sun@Flower7"])
    func passwordWithAtSignCopiedAlone(_ password: String) {
        #expect(hidden(password) == [password])
    }

    @Test func privateKey() {
        let body = "Proc-Type: 4,ENCRYPTED\n\n\(Self.random)\n\(Self.random)"
        #expect(hidden("-----BEGIN RSA PRIVATE KEY-----\n\(body)\n-----END RSA PRIVATE KEY-----\n") == [body])
        #expect(hidden("-----BEGIN PRIVATE KEY-----\nabc") == ["abc"] && hidden("-----BEGIN CERTIFICATE-----\nabc").isEmpty)
    }

    @Test(arguments: ["Kq7#vL2p!xR9", "sun8flower!", "aBcD!eFg@hJ", "dexqof-cyPmin-7jerjy", "aB3dE5fG7hJ9", String(random.prefix(24))])
    func passwordCopiedAlone(_ password: String) {
        #expect(
            hidden(password) == [password] && hidden("  \(password)\n") == [password]
                && hidden("shop@example.org\n\(password)") == [password]
        )
        #expect(hidden("the word \(password) in a sentence").isEmpty)
    }

    @Test(arguments: [
        "sunflower", "Hello, world!", "3f2504e0-4f89-41d3-9a0c-0305e82c3301", "da39a3ee5e6b4b0d3255bfef95601890afd80709", "7a20840",
        "shop+test1@example.org", "+380 44 123 45 67",
        "https://example.org/Page1?q=2#Top3", "github.com/made-up/Shop2", "src/App1/Main.kt", "Report-2026-v1.pdf", "2026-12-23T10:20:30Z",
        "v1.2.3-beta4", "react@18.2.0", "UTF8ToUTF16Converter",
        "getUserById2(id);", "$HOME/Shop1", "#FF00AA", "text-gray-500", "iPhone15Pro", "let count = items.count1", "a1 && b2 || c3!",
        "1234567890123456", "4111 1111 1111 1112",
        "password: string;", "password := os.Getenv(\"NAME\")", "token = getToken()", "const { token, password } = req.body",
        "PASSWORD=$OTHER", "token: ${{ secrets.NAME }}", "password: process.env.NAME",
        "\"password\": \"Password\"", "\"password\": \"Enter your password\"", "password: must contain at least 8 characters",
        "maxTokens: 4096", "tokenCount = 1234567", "password_field = \"name12\"",
        "<input type=\"password\" name=\"q\">", "if err := check(password); err != nil {", "password=<your password>",
        "secret: \"********\"", "token: null", "PWD=/Users/shop", "return token", "password: user.password,", "Password\nForgot?",
        "Password\nshop1@example.org", "token\nitems1 = 5", "password:\n  field1:", "Change password\n12345678"
    ])
    func ordinaryTexts(_ text: String) {
        #expect(hidden(text).isEmpty)
    }

    @Test func placesAreInUTF16AndDoNotOverlap() {
        let text = "🙂 їжак\npassword=\"ghp_\(Self.random)\"\ntoken=abc-🙂-1"
        #expect(hidden(text) == ["ghp_" + Self.random, "abc-🙂-1"])
        #expect(hidden("").isEmpty && hidden("\n \n").isEmpty)
    }

    @Test func confidentialCopyIsHiddenWhole() {
        #expect(hidden(" sunflower \n", isConcealed: true) == ["sunflower"] && hidden(" \n", isConcealed: true).isEmpty)
    }

    @Test func longTextIsFast() {
        let text =
            String(repeating: "let password = \"a\" // some code, token: string; value = 12345\n", count: 1600)
            + String(repeating: "a", count: 100_000)
        #expect(ContinuousClock().measure { _ = SecretFinder.ranges(in: text) } < allowed(.seconds(1)))
        // A value of any length is hidden whole.
        #expect(
            hidden("{\"token\": \"" + String(repeating: String(repeating: "a", count: 98) + "\\\"", count: 5_000) + "\"}").first?.utf16
                .count == 500_000
        )
    }

    @Test(arguments: ["Password" + String(repeating: " ", count: 60_000), String(repeating: "sk-", count: 20_000)])
    func oddTextIsFast(_ text: String) {
        #expect(ContinuousClock().measure { _ = hidden(text) } < allowed(.seconds(1)))
    }

    // MARK: In the history

    @Test func listKnowsWhatToHide() async throws {
        let repository = try DatabaseClipRepository.temporary()
        let named = try #require(await repository.add(ClipCapture(.text("\nDB_PASSWORD=sunflower\n")), limits: .unlimited))
        let marked = try #require(await repository.add(ClipCapture(.text("sunflower"), isConcealed: true), limits: .unlimited))
        let rows = try await repository.list(ClipQuery()).items
        #expect(rows.first { $0.id == named }?.secrets == [NSRange(location: 12, length: 9)])
        #expect(rows.first { $0.id == marked }?.secrets == [NSRange(location: 0, length: 9)])
        let first = try await repository.item(marked)
        let second = try await repository.item(named)
        #expect(first.isConcealed && first.text == "sunflower" && !second.isConcealed)
        // The text is still found, and a usual copy does not take the mark off.
        #expect(try await repository.list(ClipQuery(text: "sunflower")).items.count == 2)
        #expect(try await repository.add(ClipCapture(.text("sunflower")), limits: .unlimited) == marked)
        #expect(try await repository.item(marked).isConcealed)
        // The mark may also come later.
        let plain = try #require(await repository.add(ClipCapture(.text("tulip")), limits: .unlimited))
        #expect(try await repository.add(ClipCapture(.text("tulip"), isConcealed: true), limits: .unlimited) == plain)
        #expect(try await repository.item(plain).isConcealed)
    }

    /// The line of a file that is shown for a search. The key may begin far above it, or on the same long line.
    @Test(arguments: ["\n", "\\n"])
    func foundLineOfLongKeyIsHidden(_ newline: String) throws {
        let body = (1...150).map { "line\($0)a" + String(repeating: "bcd", count: 25) }.joined(separator: newline)
        let text = ["title", "-----BEGIN RSA PRIVATE KEY-----", body, "-----END RSA PRIVATE KEY-----", "the visible end"]
            .joined(separator: newline)
        func isHidden(_ word: String) throws -> Bool {
            let match = try #require(TextMatch.find([word], in: SearchWords.form(text), original: text))
            let place = (match.text as NSString).range(of: word)
            return match.secrets.contains { NSIntersectionRange($0, place) == place }
        }
        #expect(try isHidden("line2a") && isHidden("line140a") && !isHidden("title") && !isHidden("visible"))
    }

    @Test func migrationKeepsItems() throws {
        let queue = try DatabaseQueue()
        try Migrations.migrator.migrate(queue, upTo: "6-copies")
        try queue.write {
            try $0.execute(
                sql: """
                    INSERT INTO clipboard_items (id, content, snippet, searchText, contentHash, kind, createdAt, lastCopiedAt, updatedAt)
                    VALUES ('a', ' x ', 'x', 'x', 'h', 'text', '2026-12-01', '2026-12-01', '2026-12-01')
                    """
            )
        }
        for _ in 0..<2 { try Migrations.migrator.migrate(queue) }
        let row = try #require(try queue.read { try Row.fetchOne($0, sql: "SELECT content, isConcealed FROM clipboard_items") })
        #expect(row["content"] == " x " && row["isConcealed"] == false)
    }
}
