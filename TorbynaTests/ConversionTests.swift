import AppKit
import SwiftUI
import Testing
import TorbynaCore

@testable import Torbyna

@MainActor
struct ConversionTests {
    private let oneLine = #"{"z":90071992547409931234,"a":1.0,"password":"made-Up-77"}"#
    private let formatted = "{\n  \"z\": 90071992547409931234,\n  \"a\": 1.0,\n  \"password\": \"made-Up-77\"\n}"

    private final class Output {
        var written: [ClipCapture.Payload] = []
        var saved: [ClipCapture] = []
        var images = 0
    }

    private func base64(_ text: String) -> String { Data(text.utf8).base64EncodedString() }

    private func makeModel(_ text: String, isConcealed: Bool = false, _ recording: RecordingState = .on) async throws -> (
        PanelModel, DatabaseClipRepository, UUID, Output
    ) {
        let repository = try DatabaseClipRepository.temporary([])
        let output = Output()
        let id = try #require(
            try await repository.add(ClipCapture(.text(text), isConcealed: isConcealed, date: Date() - 60), limits: .unlimited)
        )
        let model = PanelModel(repository: repository, recording: recording)
        model.onWrite = {
            output.written.append($0)
            return .written
        }
        model.onSaveEdited = {
            output.saved.append($0)
            return UUID()
        }
        model.onSaveImage = {
            output.images += 1
            return try? await repository.add($0, limits: .unlimited)
        }
        await model.prepareForOpening(targetIsTerminal: false)
        await model.waitForPreview()
        return (model, repository, id, output)
    }

    @Test func jsonIsAnEditThatGoesBothWays() async throws {
        let (model, repository, id, output) = try await makeModel(oneLine)
        let before = try await repository.item(id)
        #expect(model.offeredConversion == .formatJSON)
        await model.perform(.convert)
        #expect(model.drafts[id] == formatted && model.offeredConversion == .compactJSON)
        // The password stays hidden in its new place.
        let shown = try #require(model.shown)
        #expect(shown.text == formatted && shown.secrets.map { (formatted as NSString).substring(with: $0) } == ["made-Up-77"])
        // Back to the original means that nothing is edited.
        await model.perform(.convert)
        #expect(model.drafts.isEmpty && model.draftTypes.isEmpty && model.offeredConversion == .formatJSON)

        await model.perform(.convert)
        await model.perform(.copy)
        #expect(output.written == [.text(formatted)] && output.saved.map(\.payload) == [.text(formatted)])
        #expect(model.drafts.isEmpty && model.draftTypes.isEmpty)
        #expect(try await repository.item(id) == before)
    }

    @Test func base64WithJSONInsideIsShownAsJSON() async throws {
        let (model, _, id, _) = try await makeModel(base64(oneLine))
        #expect(model.offeredConversion == .decodeText && model.shown?.item.type.kind == .text)
        await model.perform(.convert)
        let item = try #require(model.shown?.item)
        #expect(model.drafts[id] == oneLine && model.shownType(of: item) == ClipType(.json) && model.offeredConversion == .formatJSON)
        #expect(model.shown?.secrets.count == 1)
        await model.perform(.convert)
        #expect(model.drafts[id] == formatted)
        model.resetEdit(of: id)
        await model.waitForPreview()
        #expect(model.drafts.isEmpty && model.shownType(of: item) == item.type)
    }

    @Test func concealedStaysConcealed() async throws {
        let (model, _, _, output) = try await makeModel(base64("made up words"), isConcealed: true)
        #expect(model.offeredConversion == .decodeText)
        await model.perform(.convert)
        #expect(model.shown?.secrets == [NSRange(location: 0, length: 13)])
        await model.perform(.copy)
        #expect(output.saved.first?.isConcealed == true)
    }

    @Test func nothingHappensWhereItIsNotPossible() async throws {
        let (model, repository, id, _) = try await makeModel("made up")
        #expect(model.offeredConversion == nil)
        await model.perform(.convert)
        #expect(model.drafts.isEmpty)
        // Typed JSON gets the button too.
        let item = try #require(model.shown?.item)
        model.edit("[1,2]", of: item)
        await model.findConversion(in: "[1,2]", of: id)
        #expect(model.offeredConversion == .formatJSON)
        await model.perform(.convert)
        #expect(model.drafts[id] == "[\n  1,\n  2\n]")
        // Several items have no button.
        try await repository.add(ClipCapture(.text("[3,4]")), limits: .unlimited)
        await model.historyChanged()
        model.select(id)
        model.addToChoice(try #require(model.list.items.first { $0.id != id }?.id))
        await model.waitForPreview()
        let drafts = model.drafts
        await model.perform(.convert)
        #expect(model.shownGroup?.items.count == 2 && model.drafts == drafts)
    }

    @Test func imageBecomesANewItem() async throws {
        let rep = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: 20,
                pixelsHigh: 10,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            )
        )
        let png = try #require(rep.representation(using: .png, properties: [:]))
        let text = "data:image/png;base64," + png.base64EncodedString()
        let (model, repository, id, output) = try await makeModel(text)
        #expect(model.offeredConversion == .decodeImage)
        // This section cannot show the new item.
        await model.apply(.kind(.text))
        await model.waitForPreview()
        await model.perform(.convert)
        await model.waitForPreview()
        let new = try #require(model.selection)
        #expect(
            new != id && output.images == 1 && model.query == ClipQuery() && model.shown?.item.id == new
                && model.shown?.item.type.kind == .image
        )
        guard case .image(let saved) = try await repository.payload(new) else { return #expect(Bool(false)) }
        #expect(saved == png && model.drafts.isEmpty)
        #expect(try await repository.item(id).text == text)
        // Once more there is still one image.
        model.select(id)
        await model.waitForPreview()
        await model.perform(.convert)
        #expect(model.selection == new && model.list.items.count == 2)

        // Nothing is saved while the recording is paused.
        let (paused, _, _, silent) = try await makeModel(text, .off)
        #expect(paused.offeredConversion == nil)
        await paused.perform(.convert)
        #expect(silent.images == 0)
    }

    /// The real text view: the new text, its hidden part and ⌘Z.
    @Test func conversionIsOneStepOfUndo() async throws {
        let (model, _, id, _) = try await makeModel(base64(oneLine))
        let window = NSWindow(
            contentRect: NSRect(x: -3000, y: 0, width: 880, height: 560),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let host = NSHostingView(rootView: PanelView(model: model))
        host.sizingOptions = []
        window.contentView = host
        window.orderFrontRegardless()
        func find(_ view: NSView) -> CodeTextView? { view as? CodeTextView ?? view.subviews.lazy.compactMap(find).first }
        try await settle()
        await model.perform(.edit)
        try await settle()
        let field = try await found { find(host) }
        await model.perform(.convert)
        try await settle()
        await model.perform(.convert)
        try await settle()
        #expect(field.string == formatted && field.guides != nil && field.hiddenRanges.count == 1)
        field.insertText(" ", replacementRange: NSRange(location: 0, length: 0))
        try await settle()
        #expect(model.drafts[id] == " " + formatted)

        field.undoManager?.undo()
        try await settle()
        #expect(field.string == formatted && model.drafts[id] == formatted)
        field.undoManager?.undo()
        try await settle()
        #expect(field.string == oneLine && model.drafts[id] == oneLine && field.hiddenRanges.count == 1)
        field.undoManager?.undo()
        try await settle()
        #expect(field.string == base64(oneLine) && model.drafts.isEmpty && field.guides == nil)
        field.undoManager?.redo()
        try await settle()
        #expect(field.string == oneLine && model.drafts[id] == oneLine && field.hiddenRanges.count == 1)
        // Reset starts from the beginning.
        model.resetEdit(of: id)
        try await settle()
        #expect(field.string == base64(oneLine) && field.undoManager?.canUndo == false)
    }
}
