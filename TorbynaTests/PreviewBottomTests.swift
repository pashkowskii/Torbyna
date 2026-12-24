import AppKit
import TorbynaCore
import SwiftUI
import Testing
@testable import Torbyna

/// The bottom of the preview: the switch "Styles", the line of the state and the line of actions. All data is made up.
@MainActor
struct PreviewBottomTests {
    @MainActor private final class Output {
        var plain: [ClipCapture.Payload] = [], formats: [ClipFormats] = []
        /// Whether the last one had styles. `nil` if nothing was taken.
        var hadStyles: Bool?
    }

    private func formats(_ html: String) throws -> ClipFormats { try #require(ClipFormats([[.init(type: "public.html", data: Data(html.utf8))]])) }

    /// Every text gets a bold version, except the ones that begin with "plain".
    private func make(_ texts: [String], type: ClipType = ClipType(.text), html: String? = nil) async throws -> (PanelModel, DatabaseClipRepository, Output, [UUID]) {
        let items = texts.enumerated().map { ClipItem(content: .text($1), type: type, lastCopiedAt: Date() - Double($0 * 60 + 60)) }
        let repository = try DatabaseClipRepository.temporary(items), output = Output(), model = PanelModel(repository: repository, recording: .on)
        for item in items { if let text = item.text, !text.hasPrefix("plain") { try await repository.setFormats(try formats(html ?? "<b>\(text)</b>"), id: item.id) } }
        model.onWrite = { output.plain.append($0); output.hadStyles = false; return .written }
        model.onWriteFormats = { output.formats.append($0); output.hadStyles = true; return .written }
        await model.prepareForOpening(targetIsTerminal: false)
        await model.waitForPreview()
        return (model, repository, output, items.map(\.id))
    }

    // MARK: The switch and every way to paste

    @Test func switchDecidesWhatIsTaken() async throws {
        let (model, _, output, ids) = try await make(["one", "two", "three"])
        func styles(_ take: () async -> Void) async -> Bool? {
            output.hadStyles = nil
            await take()
            return output.hadStyles
        }
        for isOn in [true, false] {
            model.usesStyles = isOn
            #expect(await styles { await model.perform(.primary) } == isOn)
            #expect(await styles { await model.perform(.copy) } == isOn)
            #expect(await styles { await model.perform(.primaryPlain) } == false)
            #expect(await styles { await model.perform(.primaryForShortcut(1)) } == isOn)
            // A double click and "Copy" in the menu of this item
            #expect(await styles { await model.choose(ids[0], model.primaryAction) } == isOn)
            #expect(await styles { await model.choose(ids[0], .copy) } == isOn)
            #expect(model.usesStyles == isOn)
        }
        // Another item has its own styles.
        #expect(await styles { await model.perform(.primaryForShortcut(2)) } == true)
        #expect(model.selection == ids[1] && model.usesStyles)
    }

    @Test func cursorInAnUnchangedTextKeepsTheChoice() async throws {
        let (model, _, output, ids) = try await make(["one"])
        await model.startEditing(ids[0])
        await model.perform(.primary)
        #expect(output.hadStyles == true)
        model.leaveText()
        model.usesStyles = false
        await model.startEditing(ids[0])
        await model.perform(.primary)
        #expect(output.hadStyles == false && output.plain == [.text("one")])
    }

    @Test func switchIsOnAgainForAnotherItem() async throws {
        let (model, _, _, ids) = try await make(["one", "two", "three"])
        model.usesStyles = false
        // The same item, a new order of the list and the view of the panel change nothing.
        model.select(ids[0])
        await model.historyChanged()
        await model.togglePin([ids[0]])
        model.toggleSidebar()
        #expect(!model.usesStyles && model.selection == ids[0])
        await model.perform(.move(1))
        #expect(model.usesStyles)
        model.usesStyles = false
        await model.perform(.move(-1))
        #expect(model.usesStyles)
        model.usesStyles = false
        await model.delete([ids[0]])
        #expect(model.usesStyles)
        model.usesStyles = false
        await model.prepareForOpening(targetIsTerminal: false)
        #expect(model.usesStyles)
    }

    @Test func switchStaysOffWhileTheChoiceChanges() async throws {
        let (model, _, output, ids) = try await make(["one", "two", "three", "four"])
        await model.perform(.extendChoice(1))
        await model.waitForPreview()
        #expect(model.offersStyles)
        model.usesStyles = false
        await model.perform(.extendChoice(1))
        model.addToChoice(ids[3])
        model.addToChoice(ids[0])
        model.reverseChoice()
        model.setSeparator(.space)
        // The search moves the selection, but the choice stays.
        await model.search("four")
        #expect(!model.usesStyles && model.choice.ids == [ids[3], ids[2], ids[1]])
        await model.perform(.primary)
        await model.perform(.copy)
        #expect(output.plain == [.text("four three two"), .text("four three two")] && output.formats.isEmpty)
        // A row of its own is not the result.
        await model.search("")
        await model.choose(ids[1], .copy)
        #expect(output.hadStyles == true)
    }

    @Test func switchIsOnAgainWithoutTheChoice() async throws {
        let (model, _, _, ids) = try await make(["one", "two", "three"])
        func chooseTwo() async {
            model.select(ids[0])
            model.addToChoice(ids[1])
            await model.waitForPreview()
            model.usesStyles = false
        }
        await chooseTwo()
        await model.perform(.escape)
        #expect(model.choice.isEmpty && model.usesStyles)
        await chooseTwo()
        model.select(ids[1])
        #expect(model.usesStyles)
        await chooseTwo()
        await model.perform(.move(1))
        #expect(model.usesStyles)
        await chooseTwo()
        model.addToChoice(ids[1])
        #expect(!model.usesStyles && model.choice.ids == [ids[0]])
        model.addToChoice(ids[0])
        #expect(model.choice.isEmpty && model.usesStyles)
        // An item turned off alone is still off together with the next one.
        model.select(ids[0])
        model.usesStyles = false
        model.addToChoice(ids[2])
        #expect(!model.usesStyles)
        await model.delete([ids[0], ids[2]])
        #expect(model.usesStyles)
    }

    @Test func switchIsThereForEveryTextWithFormats() async throws {
        #expect(try await make(["one"]).0.offersStyles)
        #expect(try await make(["plain"]).0.offersStyles == false)
        let (code, _, output, _) = try await make(["let a = 1"], type: .code(nil))
        #expect(code.formatting == .none && code.offersStyles)
        code.usesStyles = false
        await code.perform(.primary)
        #expect(output.hadStyles == false)
        #expect(try await make([#"{"a":1}"#], type: ClipType(.json)).0.offersStyles)
        let (large, _, _, _) = try await make(["a"], html: "<table>" + String(repeating: "<tr><td>a<td>b", count: 2_000) + "</table>")
        #expect(large.formatting == .tooLarge && large.offersStyles && large.previewStates == [.tooLarge])
        large.usesStyles = false
        #expect(large.previewStates.isEmpty)
        let (group, _, _, _) = try await make(["plain one", "plain two"])
        await group.perform(.extendChoice(1))
        await group.waitForPreview()
        #expect(group.shownGroup != nil && !group.offersStyles)
    }

    // MARK: The states

    @Test func statesHaveAnOrder() async throws {
        let secret = "password: Qx7!vB2#mK9z", image = "<img src='https://example.org/a.png'>"
        let (model, _, _, ids) = try await make([secret, "two"], html: "<b>\(secret)</b>\(image)")
        model.settings.loadsPictures = false
        #expect(model.previewStates == [.passwords(isShown: false), .pictures(.offer)])
        model.showsSecrets = true
        #expect(model.previewStates == [.passwords(isShown: true), .pictures(.offer)])
        await model.loadPictures()
        #expect(model.previewStates == [.passwords(isShown: true), .pictures(.failed)])
        // The plain text has no images.
        model.usesStyles = false
        #expect(model.previewStates == [.passwords(isShown: true)])
        model.edit(secret + ".", of: try #require(model.shown?.item))
        #expect(model.previewStates == [.edited(.init()), .passwords(isShown: true)])
        model.pause(.untilResumed)
        #expect(model.previewStates.first == .edited(.init(isSaved: false)))
        model.settings.hidesSecrets = false
        #expect(model.previewStates == [.edited(.init(isSaved: false))])
        model.resetEdit(of: ids[0])
        model.usesStyles = true
        #expect(model.previewStates == [.pictures(.failed)])

        model.settings.hidesSecrets = true
        await model.perform(.extendChoice(1))
        await model.waitForPreview()
        #expect(model.previewStates == [.passwords(isShown: false), .pictures(.offer)])
        model.usesStyles = false
        #expect(model.previewStates == [.passwords(isShown: false)])
    }

    // MARK: Room

    @Test func thingsGiveWayInOrder() {
        let all = PreviewTools(canEdit: true, offersStyles: true, conversion: .formatJSON, offersCopy: true).rooms
        #expect(all.map(\.hasEditName) == [true] + Array(repeating: false, count: 8))
        #expect(all.map(\.conversion) == [.full, .full, .name, .short, .sign, .none, .none, .none, .none])
        #expect(all.map(\.hasEdit) == [true, true, true, true, true, true, false, false, false])
        #expect(all.map(\.hasCopy) == [true, true, true, true, true, true, true, false, false])
        #expect(all.map(\.hasStylesName) == Array(repeating: true, count: 8) + [false])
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
                    let tools = PreviewTools(canEdit: true, isEditing: isEditing, offersStyles: !isEditing, conversion: conversion, offersCopy: pastes)
                    let line = ActionLine(model: model), rooms = tools.rooms.map { ($0, width(line.line(tools, $0), language)) }
                    func room(_ width: CGFloat) -> PreviewTools.Room? { rooms.first { $0.1 <= width }?.0 }
                    let narrow = try #require(room(374)), small = try #require(room(214)), collapsed = try #require(room(358))
                    // The word "Styles" and every action stay in the usual widths.
                    for room in [narrow, collapsed, try #require(room(518))] {
                        #expect(room.hasEdit && room.hasStylesName == !isEditing && room.hasCopy == pastes && (conversion == nil) == (room.conversion == .none))
                    }
                    #expect(rooms.last!.1 <= 214 && (small.hasEdit || small.conversion == .none))
                }
            }
        }
    }

    /// The passwords have one short word, only the eye changes.
    @Test func eyeOfThePasswordsChanges() {
        let hidden = PanelModel.PreviewState.passwords(isShown: false), visible = PanelModel.PreviewState.passwords(isShown: true)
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
        let states: [PanelModel.PreviewState] = [.edited(.init()), .edited(.init(isSaved: false)), .edited(.init(losesMacros: true)), .pictures(.offer), .pictures(.loading), .pictures(.failed), .tooLarge]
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

    @Test func stylesOffShowThePlainTextOfSeveral() async throws {
        let (model, _, _, _) = try await make(["one", "two"])
        await model.perform(.extendChoice(1))
        await model.waitForPreview()
        let group = try #require(model.shownGroup), tools = ActionLine(model: model, group: group).tools
        #expect(tools == PreviewTools(offersStyles: true))
        model.isPasteAllowed = { true }
        model.settings.autoPaste = true
        model.tick()
        #expect(ActionLine(model: model, group: group).tools == PreviewTools(offersStyles: true, offersCopy: true))
    }

    /// Typing makes the preview lower by the line of the state. The cursor must stay in sight.
    @Test func cursorStaysAboveTheLine() async throws {
        let text = (1...60).map { "line \($0)" }.joined(separator: "\n")
        let (model, _, _, ids) = try await make([text])
        await model.startEditing(ids[0])
        let host = NSHostingView(rootView: PreviewColumn(model: model).environment(\.locale, model.l10n.locale))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 390, height: 540), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> CodeTextView? { view as? CodeTextView ?? view.subviews.lazy.compactMap(find).first }
        let view = try #require(find(host)), scroll = try #require(view.enclosingScrollView), height = scroll.frame.height
        window.makeFirstResponder(view)
        // The last line that is whole at the bottom
        let layout = try #require(view.layoutManager), container = try #require(view.textContainer)
        let glyph = layout.glyphIndex(for: NSPoint(x: 5, y: scroll.contentView.bounds.maxY - 34), in: container)
        view.setSelectedRange(NSRange(location: layout.characterIndexForGlyph(at: glyph), length: 0))
        view.insertText("x", replacementRange: view.selectedRange())
        for _ in 0..<20 where scroll.frame.height == height {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(model.previewStates == [.edited(.init())] && scroll.frame.height == height - 36)
        let line = layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: view.selectedRange().location), effectiveRange: nil).offsetBy(dx: 0, dy: view.textContainerOrigin.y)
        #expect(scroll.contentView.bounds.minY <= line.minY && line.maxY <= scroll.contentView.bounds.maxY)
    }
}
