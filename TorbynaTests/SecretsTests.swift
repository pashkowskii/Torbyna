import AppKit
import TorbynaCore
import SwiftUI
import Testing
@testable import Torbyna

/// All values are made up.
@MainActor
struct SecretsTests {
    private let text = "DB_HOST=localhost\nDB_PASSWORD=sunflower\nAPI_TOKEN=abcd-1234\n"

    private func makeField(_ text: String, _ secrets: ExactTextView.Secrets = .hidden, onEdit: ((String) -> Void)? = { _ in }) throws -> (NSHostingView<ExactTextView>, CodeTextView) {
        let host = NSHostingView(rootView: ExactTextView(text: text, isMonospaced: true, label: "", secrets: secrets, onEdit: onEdit))
        host.frame = NSRect(x: 0, y: 0, width: 400, height: 200)
        host.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> CodeTextView? { view as? CodeTextView ?? view.subviews.lazy.compactMap(find).first }
        return (host, try #require(find(host)))
    }

    private func hidden(_ field: CodeTextView) -> [String] {
        var parts: [String] = []
        field.textStorage?.enumerateAttribute(.secret, in: NSRange(location: 0, length: field.string.utf16.count)) { value, range, _ in
            if value != nil { parts.append((field.string as NSString).substring(with: range)) }
        }
        return parts
    }

    private func picture(_ field: NSView) throws -> Data {
        let image = try #require(field.bitmapImageRepForCachingDisplay(in: field.bounds))
        field.cacheDisplay(in: field.bounds, to: image)
        return try #require(image.tiffRepresentation)
    }

    @Test func onlyThePictureChanges() throws {
        let (host, field) = try makeField(text)
        #expect(hidden(field) == ["sunflower", "abcd-1234"] && field.string == text)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        field.selectAll(nil)
        #expect(field.writeSelection(to: pasteboard, types: field.writablePasteboardTypes) && pasteboard.string(forType: .string) == text)

        host.rootView = ExactTextView(text: text, isMonospaced: true, label: "", secrets: .shown, onEdit: { _ in })
        host.layoutSubtreeIfNeeded()
        #expect(hidden(field).isEmpty && field.string == text)
    }

    /// Two passwords of the same length give the same picture, so nothing can be guessed from it.
    @Test func pictureDoesNotDependOnTheSecret() throws {
        let first = try picture(makeField("PASSWORD=sunflower").1), second = try picture(makeField("PASSWORD=wwwwiiii1").1)
        #expect(first == second)
        #expect(try picture(makeField("PASSWORD=sunflower", .shown).1) != first)
    }

    @Test func confidentialCopyIsHiddenWhole() throws {
        #expect(try hidden(makeField("just words", .allHidden).1) == ["just words"])
        #expect(try hidden(makeField("just words").1).isEmpty)
    }

    @Test func screenReadersGetDots() throws {
        let (_, field) = try makeField(text)
        #expect(field.accessibilityValue() == "DB_HOST=localhost\nDB_PASSWORD=•••••••••\nAPI_TOKEN=•••••••••\n")
        #expect(field.accessibilityString(for: NSRange(location: 27, length: 6)) == "RD=•••")
        field.setSelectedRange(NSRange(location: 30, length: 9))
        #expect(field.accessibilitySelectedText() == "•••••••••")
    }

    @Test func editingShowsOnlyThatValue() throws {
        var edited = ""
        let (_, field) = try makeField(text) { edited = $0 }
        field.setSelectedRange(NSRange(location: 3, length: 0))
        field.insertText("x", replacementRange: field.selectedRange())
        #expect(hidden(field) == ["sunflower", "abcd-1234"])
        field.setSelectedRange(NSRange(location: 40, length: 0))
        field.insertText("7", replacementRange: field.selectedRange())
        #expect(hidden(field) == ["abcd-1234"] && edited.contains("DB_PASSWORD=sunflower7\n"))
        field.undoManager?.undo()
        #expect(hidden(field) == ["abcd-1234"])
    }

    @Test func modelHidesAgainOnEveryOpening() async throws {
        let items = [text, "a note"].map { ClipItem(content: .text($0), type: ClipType(.text), lastCopiedAt: Date()) }
        let model = PanelModel(repository: try DatabaseClipRepository.temporary(items), recording: .on)
        await model.prepareForOpening(targetIsTerminal: false)
        await model.open(.preview(items[0].id))
        #expect(model.hasSecrets && !model.showsSecrets && model.settings.hidesSecrets)
        model.showsSecrets = true
        model.back()
        await model.open(.preview(items[1].id))
        #expect(!model.hasSecrets)
        model.back()
        await model.open(.preview(items[0].id))
        #expect(model.hasSecrets && !model.showsSecrets)
        // The real text is pasted.
        var written: [ClipCapture.Payload] = []
        model.onWrite = { written.append($0); return .written }
        await model.perform(.copy)
        #expect(written == [.text(text)])
    }

    @Test func voiceOverTitle() {
        let row = ClipSummary(ClipItem(content: .text("token=abcd-1234 password=q1w2e3r4"), type: ClipType(.text), lastCopiedAt: Date()))
        let l10n = L10n(.english)
        #expect(row.spokenTitle(l10n, hidesSecrets: true) == "token=hidden password=hidden")
        #expect(row.spokenTitle(l10n, hidesSecrets: false) == row.snippet)
    }

    @Test func settingIsOnAtFirstAndIsSaved() throws {
        let name = "SecretsTests", defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(PanelSettings.load(from: defaults).hidesSecrets)
        PanelSettings(hidesSecrets: false).save(to: defaults)
        #expect(!PanelSettings.load(from: defaults).hidesSecrets)
    }
}
