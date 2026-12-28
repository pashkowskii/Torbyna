import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import TorbynaCore

struct TextConversionTests {
    private func text(_ conversion: TextConversion, _ source: String) -> String? {
        if case .text(let text, _) = conversion.result(of: source) { text } else { nil }
    }

    private func base64(_ text: String) -> String { Data(text.utf8).base64EncodedString() }

    // MARK: JSON

    @Test func jsonKeepsEverythingBetweenTheSpaces() {
        let source =
            #"{"z":90071992547409931234,"a":1.0,"a":1.50e+3,"m":[],"n":{},"s":"\u0456 / \/ \" , : { ї 🙂","l":[true,false,null,-0,[1]],"e":1e999}"#
        let formatted = """
            {
              "z": 90071992547409931234,
              "a": 1.0,
              "a": 1.50e+3,
              "m": [],
              "n": {},
              "s": "\\u0456 / \\/ \\" , : { ї 🙂",
              "l": [
                true,
                false,
                null,
                -0,
                [
                  1
                ]
              ],
              "e": 1e999
            }
            """
        #expect(TextConversion.offered(for: source) == .formatJSON)
        #expect(text(.formatJSON, source) == formatted)
        #expect(TextConversion.offered(for: formatted) == .compactJSON)
        #expect(text(.compactJSON, formatted) == source)
    }

    @Test func spacesOutsideAndInsideJSON() {
        #expect(TextConversion.offered(for: "\n [ 1 , 2 ] \n") == .formatJSON)
        #expect(text(.formatJSON, "\n [ 1 , 2 ] \n") == "[\n  1,\n  2\n]")
        #expect(TextConversion.offered(for: "[1,\r\n\t2]") == .compactJSON)
        #expect(text(.compactJSON, "[1,\r\n\t{ \"a  b\" : [ ] }]") == #"[1,{"a  b":[]}]"#)
    }

    @Test(arguments: [
        "", " ", "{}", "[ ]", "{\n}", "true", "1", "\"a\"", "null",
        "{\"a\":1,}", "[1,]", "[,1]", "[1 2]", "{\"a\"}", "{\"a\":}", "{a:1}", "{'a':1}", "{\"a\":1", "[1}", "{\"a\":1]", "[1]]", "[1] x",
        "[1]\n[2]",
        "[01]", "[1.]", "[.5]", "[+1]", "[1e]", "[NaN]", "[tru]", "[\"\\x\"]", "[\"\\u12g4\"]", "[\"\\u12", "[\"a\nb\"]", "[\"a]", "[\"\\",
        "{\"a\":1} // note", "{\"a\":1}\n{\"a\":2}", "/* c */ [1]"
    ])
    func notOfferedForJSON(_ source: String) {
        #expect(TextConversion.offered(for: source) == nil)
        #expect(TextConversion.formatJSON.result(of: source) == nil || JSONText(source)?.isEmpty == true)
    }

    @Test func hugeAndDeepJSON() throws {
        let row = #"{"id":123456789012345678901,"name":"made up","tags":["a","b"]}"#
        let source = "[" + Array(repeating: row, count: 500).joined(separator: ",") + "]"
        let start = ContinuousClock.now
        let formatted = try #require(text(.formatJSON, source))
        #expect(text(.compactJSON, formatted) == source)
        #expect(ContinuousClock.now - start < allowed(.seconds(10)))
        func nested(_ depth: Int) -> String { String(repeating: "[", count: depth) + "1" + String(repeating: "]", count: depth) }
        #expect(TextConversion.offered(for: nested(500)) == .formatJSON)
        // A million levels must not stop the app.
        #expect(TextConversion.offered(for: nested(1_000_000)) == nil)
        // A small text that would become gigabytes of spaces
        let wide =
            String(repeating: "[", count: 500) + Array(repeating: "1", count: 40_000).joined(separator: ",")
            + String(repeating: "]", count: 500)
        #expect(TextConversion.offered(for: wide) == nil)
        #expect(TextConversion.offered(for: "[\"" + String(repeating: "a", count: JSONText.sizeLimit) + "\"]") == nil)
    }

    // MARK: Base64

    @Test func base64OfText() {
        let plain = "Привіт, 🙂\n\tmade up  text"
        #expect(TextConversion.offered(for: base64(plain)) == .decodeText)
        #expect(TextConversion.decodeText.result(of: base64(plain)) == .text(plain, isJSON: false))
        #expect(TextConversion.decodeText.result(of: "\n" + base64(#"{"user":"demo"}"#) + "\n") == .text(#"{"user":"demo"}"#, isJSON: true))
        // Without padding
        let short = "made up text 1"
        #expect(base64(short).hasSuffix("=") && text(.decodeText, base64(short).replacingOccurrences(of: "=", with: "")) == short)
        // The letters of web addresses
        let web = "???>>>made up???>>>"
        let letters = base64(web).replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "+", with: "-")
        #expect(letters.contains("_") && text(.decodeText, letters) == web)
        #expect(text(.decodeText, "data:text/plain;charset=utf-8;base64,aGk=") == "hi")
    }

    @Test func base64InLines() {
        let plain = String(repeating: "made up words ", count: 30)
        let whole = Data(plain.utf8)
        for options in [Data.Base64EncodingOptions.lineLength76Characters, [.lineLength64Characters, .endLineWithLineFeed]] {
            #expect(text(.decodeText, whole.base64EncodedString(options: options)) == plain)
        }
    }

    @Test(arguments: [
        "password", "encyclopedically", "circumstantially", "aGVsbG8=", "made up text of some words", "internationalization",
        "aHR0cHM6Ly9leGFtcGxl!", "bWFkZSB1cCB0ZXh0IDE==", "bWFkZSB1=cCB0ZXh0IDEy",
        "bWFkZSB1cCB0ZXh0IDEyMw+_", "d41d8cd98f00b204e9800998ecf8427e", "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
        "123e4567-e89b-12d3-a456-426614174000", "/usr/local/share/examples", "applicationDidFinishLaunching", "1234567890123456",
        "https://example.com/bWFkZSB1cCB0ZXh0",
        "applicationDidFinish\nLaunching\nWithNotification", "data:text/plain,made%20up", "data:;base64,", "aaaaaaaaaaaaaaaaaaaaa"
    ])
    func notOfferedForBase64(_ source: String) {
        #expect(TextConversion.offered(for: source) == nil)
    }

    @Test func bytesThatAreNotTextStayAsTheyAre() {
        for data in [
            Data([0x50, 0x4B, 3, 4] + (0..<40).map { UInt8($0 * 5) }), Data("made up text\0 with zero".utf8),
            Data(repeating: 0x20, count: 30)
        ] {
            #expect(TextConversion.offered(for: data.base64EncodedString()) == nil)
        }
    }

    @Test func base64OfAnImage() throws {
        let context = try #require(
            CGContext(
                data: nil,
                width: 12,
                height: 8,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        let data = NSMutableData()
        let image = try #require(context.makeImage())
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        let letters = (data as Data).base64EncodedString(options: .lineLength76Characters)
        for source in [letters, "data:image/png;base64," + letters] {
            #expect(TextConversion.offered(for: source) == .decodeImage)
            #expect(TextConversion.decodeImage.result(of: source) == .image(data as Data))
        }
    }
}
