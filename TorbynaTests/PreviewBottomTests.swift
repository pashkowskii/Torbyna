import AppKit
import SwiftUI
import Testing
import TorbynaCore

@testable import Torbyna

/// The bottom of the preview: the line of the state and the line of actions. All data is made up.
@MainActor
struct PreviewBottomTests {
    @MainActor private final class Output {
        var plain: [ClipCapture.Payload] = [], formats: [ClipFormats] = []
        /// Whether the last one had styles. `nil` if nothing was taken.
        var hadStyles: Bool?
    }

    private func formats(_ html: String) throws -> ClipFormats {
        try #require(ClipFormats([[.init(type: "public.html", data: Data(html.utf8))]]))
    }

    /// Every text gets a bold version, except the ones that begin with "plain".
    private func make(_ texts: [String], type: ClipType = ClipType(.text), html: String? = nil) async throws -> (
        PanelModel, DatabaseClipRepository, Output, [UUID]
    ) {
        let items = texts.enumerated().map { ClipItem(content: .text($1), type: type, lastCopiedAt: Date() - Double($0 * 60 + 60)) }
        let repository = try DatabaseClipRepository.temporary(items)
        let output = Output()
        let model = PanelModel(repository: repository, recording: .on)
        for item in items {
            if let text = item.text, !text.hasPrefix("plain") {
                try await repository.setFormats(try formats(html ?? "<b>\(text)</b>"), id: item.id)
            }
        }
        model.onWrite = {
            output.plain.append($0)
            output.hadStyles = false
            return .written
        }
        model.onWriteFormats = {
            output.formats.append($0)
            output.hadStyles = true
            return .written
        }
        await model.prepareForOpening(targetIsTerminal: false)
        await model.waitForPreview()
        return (model, repository, output, items.map(\.id))
    }

    // MARK: Every way to paste

    @Test func onlyThePlainWaysLeaveStylesOut() async throws {
        let (model, _, output, ids) = try await make(["one", "two", "three"])
        func styles(_ take: () async -> Void) async -> Bool? {
            output.hadStyles = nil
            await take()
            return output.hadStyles
        }
        #expect(await styles { await model.perform(.primary) } == true)
        #expect(await styles { await model.perform(.copy) } == true)
        #expect(await styles { await model.perform(.primaryPlain) } == false)
        #expect(await styles { await model.perform(.primaryForShortcut(1)) } == true)
        // A double click, "Copy" and "Copy Without Styles" in the menu of this item
        #expect(await styles { await model.choose(ids[0], model.primaryAction) } == true)
        #expect(await styles { await model.choose(ids[0], .copy) } == true)
        #expect(await styles { await model.choose(ids[0], .copy, isPlain: true) } == false)
        // It is for one time only.
        #expect(await styles { await model.perform(.primary) } == true)
        // With the cursor in an unchanged text too
        await model.startEditing(ids[0])
        #expect(await styles { await model.perform(.primary) } == true)
    }

    @Test func severalTextsWithAndWithoutStyles() async throws {
        let (model, _, output, _) = try await make(["one", "two", "three", "four"])
        await model.perform(.extendChoice(1))
        await model.waitForPreview()
        #expect(model.offersPlain)
        await model.perform(.primary)
        #expect(output.hadStyles == true)
        await model.perform(.primaryPlain)
        #expect(output.hadStyles == false && output.plain == [.text("one\ntwo")])
    }

    /// The tooltip of the main button names ⇧Enter only where it gives something else.
    @Test func plainPastingIsOfferedForEveryTextWithFormats() async throws {
        #expect(try await make(["one"]).0.offersPlain)
        #expect(try await make(["plain"]).0.offersPlain == false)
        let (code, _, output, ids) = try await make(["let a = 1"], type: .code(nil))
        #expect(code.formatting == .none && code.offersPlain)
        await code.perform(.primaryPlain)
        #expect(output.hadStyles == false)
        await code.startEditing(ids[0])
        #expect(!code.offersPlain)
        #expect(try await make([#"{"a":1}"#], type: ClipType(.json)).0.offersPlain)
        let (large, _, _, _) = try await make(["a"], html: "<table>" + String(repeating: "<tr><td>a<td>b", count: 2_000) + "</table>")
        #expect(large.formatting == .tooLarge && large.offersPlain && large.previewStates == [.tooLarge])
        let (group, _, _, _) = try await make(["plain one", "plain two"])
        await group.perform(.extendChoice(1))
        await group.waitForPreview()
        #expect(group.shownGroup != nil && !group.offersPlain)
    }

    // MARK: The states

    @Test func statesHaveAnOrder() async throws {
        let secret = "password: Qx7!vB2#mK9z"
        let image = "<img src='https://example.org/a.png'>"
        let (model, _, _, ids) = try await make([secret, "two"], html: "<b>\(secret)</b>\(image)")
        model.settings.loadsPictures = false
        #expect(model.previewStates == [.passwords(isShown: false), .pictures(.offer)])
        model.showsSecrets = true
        #expect(model.previewStates == [.passwords(isShown: true), .pictures(.offer)])
        await model.loadPictures()
        #expect(model.previewStates == [.passwords(isShown: true), .pictures(.failed)])
        // A plain text has no images.
        model.edit(secret + ".", of: try #require(model.shown?.item))
        #expect(model.previewStates == [.edited(.init()), .passwords(isShown: true)])
        model.pause(.untilResumed)
        #expect(model.previewStates.first == .edited(.init(isSaved: false)))
        model.settings.hidesSecrets = false
        #expect(model.previewStates == [.edited(.init(isSaved: false))])
        model.resetEdit(of: ids[0])
        #expect(model.previewStates == [.pictures(.failed)])

        model.settings.hidesSecrets = true
        await model.perform(.extendChoice(1))
        await model.waitForPreview()
        #expect(model.previewStates == [.passwords(isShown: false), .pictures(.offer)])
    }

    // MARK: Room

    @Test func thingsGiveWayInOrder() {
        let all = PreviewTools(canEdit: true, conversion: .formatJSON, offersCopy: true).rooms
        #expect(all.map(\.hasEditName) == [true] + Array(repeating: false, count: 7))
        #expect(all.map(\.conversion) == [.full, .full, .name, .short, .sign, .none, .none, .none])
        #expect(all.map(\.hasEdit) == [true, true, true, true, true, true, false, false])
        #expect(all.map(\.hasCopy) == [true, true, true, true, true, true, true, false])
        #expect(all.allSatisfy { !$0.hasNewLineHint })
        #expect(PreviewTools(canEdit: true, isEditing: true).rooms.map(\.hasNewLineHint) == [true, false, false, false])
        #expect(PreviewTools().rooms.count == 1)
    }

    private func width(_ view: some View, _ language: AppLanguage) -> CGFloat {
        NSHostingView(rootView: view.environment(\.locale, language.locale).fixedSize()).fittingSize.width
    }

    /// The preview is 374 wide, 518 with the collapsed sidebar. A panel of 720 leaves 358 and with the expanded sidebar 214.
    @Test(arguments: [AppLanguage.ukrainian, .english]) func everythingFits(language: AppLanguage) async throws {
        let (model, _, _, _) = try await make(["one", "two"])
        model.settings.language = language
        model.isPasteAllowed = { true }
        let conversions: [TextConversion?] = [nil, .formatJSON, .compactJSON, .decodeText]
        for pastes in [false, true] {
            model.settings.autoPaste = pastes
            model.tick()
            #expect(model.primaryAction == (pastes ? .paste : .copy))
            for isEditing in [false, true] {
                for conversion in conversions {
                    let tools = PreviewTools(canEdit: true, isEditing: isEditing, conversion: conversion, offersCopy: pastes)
                    let line = ActionLine(model: model)
                    let rooms = tools.rooms.map { ($0, width(line.line(tools, $0), language)) }
                    func room(_ width: CGFloat) -> PreviewTools.Room? { rooms.first { $0.1 <= width }?.0 }
                    let narrow = try #require(room(374))
                    let small = try #require(room(214))
                    let collapsed = try #require(room(358))
                    // Every action stays in the usual widths.
                    for room in [narrow, collapsed, try #require(room(518))] {
                        #expect(room.hasEdit && room.hasCopy == pastes && (conversion == nil) == (room.conversion == .none))
                    }
                    #expect(rooms.last!.1 <= 214 && (small.hasEdit || small.conversion == .none))
                }
            }
        }
    }

    @Test func mainButtonExplainsWhyItOnlyCopies() async throws {
        let (model, _, _, _) = try await make(["plain one"])
        model.settings.language = .english
        model.isPasteAllowed = { true }
        model.settings.autoPaste = true
        await model.prepareForOpening(targetIsTerminal: true)
        #expect(ActionLine(model: model).mainHelp == "In terminal apps it only copies.")
        await model.prepareForOpening(targetIsTerminal: false)
        #expect(ActionLine(model: model).mainHelp.isEmpty)
    }

    /// The passwords have one short word, only the eye changes.
    @Test func eyeOfThePasswordsChanges() {
        let hidden = PanelModel.PreviewState.passwords(isShown: false)
        let visible = PanelModel.PreviewState.passwords(isShown: true)
        #expect([hidden.sign, visible.sign] == ["eye.slash", "eye"])
        #expect(!hidden.isSentence && !visible.isSentence)
        for length in [StateLine.Length.words, .short] {
            #expect(hidden.name(length)?.key == "Passwords")
            #expect(visible.name(length)?.key == "Passwords")
        }
        // The tooltip and VoiceOver say what a click does.
        #expect(hidden.action(isOnly: true)?.key == "Show Passwords")
        #expect(visible.action(isOnly: true)?.key == "Hide Passwords")
    }

    /// Any other single state is a sentence in the usual widths, in both languages.
    @Test(arguments: [AppLanguage.ukrainian, .english]) func sentencesFit(language: AppLanguage) async throws {
        let (model, _, _, _) = try await make(["one"])
        model.settings.language = language
        let states: [PanelModel.PreviewState] = [
            .edited(.init()), .edited(.init(isSaved: false)), .edited(.init(losesMacros: true)), .pictures(.offer), .pictures(.loading),
            .pictures(.failed), .tooLarge
        ]
        for state in states { #expect(width(Sentence(model: model, state: state), language) <= 358, "\(state)") }
    }

    /// A long name of the main button of the main button is alone in the line.
    @Test(arguments: [AppLanguage.ukrainian, .english]) func mainButtonsFitTheSmallestPanel(language: AppLanguage) async throws {
        let (model, _, _, _) = try await make(["one", "two"])
        model.settings.language = language
        for title in [model.l10n("Copy Image ↵"), model.l10n("Copy \(100) ↵"), model.l10n("Paste \(100) ↵")] {
            let button = Button(title) {}.buttonStyle(PanelButtonStyle(kind: .primary)).fixedSize()
            #expect(width(button, language) <= 214, "\(title.count)")
        }
    }

    @Test func severalItemsHaveOnlyTheWaysToTakeThem() async throws {
        let (model, _, _, _) = try await make(["one", "two"])
        await model.perform(.extendChoice(1))
        await model.waitForPreview()
        let group = try #require(model.shownGroup)
        let tools = ActionLine(model: model, group: group).tools
        #expect(tools == PreviewTools())
        model.isPasteAllowed = { true }
        model.settings.autoPaste = true
        model.tick()
        #expect(ActionLine(model: model, group: group).tools == PreviewTools(offersCopy: true))
    }

    /// Typing makes the preview lower by the line of the state. The cursor must stay in sight.
    @Test func cursorStaysAboveTheLine() async throws {
        let text = (1...60).map { "line \($0)" }.joined(separator: "\n")
        let (model, _, _, ids) = try await make([text])
        await model.startEditing(ids[0])
        let host = NSHostingView(rootView: PreviewColumn(model: model).environment(\.locale, model.l10n.locale))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 390, height: 540),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> CodeTextView? { view as? CodeTextView ?? view.subviews.lazy.compactMap(find).first }
        let view = try await found { find(host) }
        let scroll = try #require(view.enclosingScrollView)
        let height = scroll.frame.height
        window.makeFirstResponder(view)
        // The last line that is whole at the bottom
        let layout = try #require(view.layoutManager)
        let container = try #require(view.textContainer)
        let glyph = layout.glyphIndex(for: NSPoint(x: 5, y: scroll.contentView.bounds.maxY - 34), in: container)
        view.setSelectedRange(NSRange(location: layout.characterIndexForGlyph(at: glyph), length: 0))
        view.insertText("x", replacementRange: view.selectedRange())
        for _ in 0..<20 where scroll.frame.height == height {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(model.previewStates == [.edited(.init())] && scroll.frame.height == height - 36)
        let line = layout.lineFragmentRect(
            forGlyphAt: layout.glyphIndexForCharacter(at: view.selectedRange().location),
            effectiveRange: nil
        ).offsetBy(dx: 0, dy: view.textContainerOrigin.y)
        #expect(scroll.contentView.bounds.minY <= line.minY && line.maxY <= scroll.contentView.bounds.maxY)
    }
}
