import Testing

@testable import TorbynaCore

@Test func kindsMatchStoredValues() {
    #expect(ClipKind.allCases.map(\.rawValue) == ["text", "code", "json", "url", "command", "email", "uuid", "color", "image", "file"])
}
