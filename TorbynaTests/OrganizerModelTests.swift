import Foundation
import Testing
import TorbynaCore

@testable import Torbyna

@MainActor
struct OrganizerModelTests {
    private func makeModel(_ texts: [String]) async throws -> (PanelModel, DatabaseClipRepository) {
        let repository = try DatabaseClipRepository.temporary()
        for (index, text) in texts.enumerated() {
            try await repository.add(ClipCapture(.text(text), date: Date() - Double(index) * 60), limits: .unlimited)
        }
        let model = PanelModel(repository: repository, recording: .on)
        await model.prepareForOpening(targetIsTerminal: false)
        return (model, repository)
    }

    @Test func newTagFromMenuLandsOnItem() async throws {
        let (model, _) = try await makeModel(["first", "second"])
        let id = try #require(model.selection)
        let menu = model.tagMenu(for: [id], current: [[]])
        #expect(menu.items.count == 1)
        var tag = model.newTag()
        await model.open(.tag(tag, items: [id]))
        #expect(model.keyPlace == .editor)

        // An empty name keeps the editor open and is not a disk error.
        await model.save(tag, for: [id])
        #expect(model.editor != nil && !model.diskError && model.tags.isEmpty)
        tag.name = "Work"
        await model.save(tag, for: [id])
        #expect(model.editor == nil && model.selection == id && model.tags == [tag])
        #expect(model.list.items.map(\.tags) == [[tag], []])
        #expect(model.newTag().color != tag.color)
        #expect(model.tagMenu(for: [id], current: [[tag]]).items.first?.state == .on)
    }

    @Test func editorTellsThatNothingWasWritten() async throws {
        let repository = SlowRepository(try DatabaseClipRepository.temporary())
        let model = PanelModel(repository: repository, recording: .on)
        await model.prepareForOpening(targetIsTerminal: false)
        let tag = ClipTag(name: "Work", color: .red)
        model.openSettings()
        await model.open(.tag(tag))
        await repository.failToChange(true)
        await model.save(tag)
        #expect(model.editor == .tag(tag) && model.failedChange == .saving && model.banners.isEmpty)
        await repository.failToChange(false)
        await model.save(tag)
        #expect(model.editor == nil && model.failedChange == nil && model.tags == [tag])
        await model.open(.tag(tag))
        await repository.failToChange(true)
        model.ask(.deleteTag(tag))
        await model.confirm(.deleteTag(tag))
        #expect(model.editor == .tag(tag) && model.question == nil && model.failedChange == .deletion && model.tags == [tag])
        // The settings under the editor have nothing to tell.
        model.closeEditor()
        #expect(model.failedChange == nil && model.settingsSection != nil)
    }

    @Test func previewShowsNewTagAtOnce() async throws {
        let (model, _) = try await makeModel(["first"])
        let id = try #require(model.selection)
        let tag = ClipTag(name: "Work", color: .red)
        await model.open(.tag(tag, items: [id]))
        await model.save(tag, for: [id])
        #expect(model.editor == nil && model.shown?.item.tags == [tag])
        await model.setTag(tag.id, false, for: [id])
        #expect(model.shown?.item.tags == [])
    }

    @Test func removingTagInItsFilterSelectsNext() async throws {
        let (model, repository) = try await makeModel(["a", "b", "c"])
        let tag = ClipTag(name: "Work", color: .red)
        try await repository.saveTag(tag)
        for item in model.list.items { try await repository.setTag(tag.id, true, itemID: item.id) }
        await model.prepareForOpening(targetIsTerminal: false)
        await model.apply(.tag(tag.id))
        let ids = model.list.items.map(\.id)
        model.select(ids[1])
        await model.setTag(tag.id, false, for: [ids[1]])
        #expect(model.list.items.map(\.id) == [ids[0], ids[2]] && model.selection == ids[2])
    }

    @Test func activeFilterFollowsItsCollection() async throws {
        let (model, repository) = try await makeModel(["https://example.org/1", "words"])
        let tag = ClipTag(name: "Work", color: .red)
        try await repository.saveTag(tag)
        var collection = ClipCollection(name: "Mine", type: .kind(.url))
        await model.save(collection)
        await model.apply(.collection(collection))
        #expect(model.section == .collection(collection.id))
        await model.waitForCounts()
        #expect(model.count(of: model.section) == 1)
        #expect(model.list.items.map(\.snippet) == ["https://example.org/1"])

        await model.open(.collection(collection))
        collection.type = .kind(.text)
        await model.save(collection)
        #expect(model.query.filter == .collection(collection) && model.list.items.map(\.snippet) == ["words"])

        // Deleting the tag deletes the collection too, so the filter is reset.
        collection.tagID = tag.id
        await model.save(collection)
        #expect(model.list.items.isEmpty)
        await model.deleteTag(tag.id)
        #expect(model.query.filter == .all && model.section == .all && model.list.items.count == 2 && model.collections.isEmpty)
    }

    @Test func escapeGoesBackOneStepAtATime() async throws {
        let (model, _) = try await makeModel(["a"])
        let tag = ClipTag(name: "Work", color: .red)
        await model.perform(.openSettings)
        await model.open(.tag(tag))
        model.ask(.deleteTag(tag))
        #expect(model.keyPlace == .question)
        await model.perform(.escape)
        // The same editor, so nothing typed is lost.
        #expect(model.question == nil && model.editor == .tag(tag) && model.keyPlace == .editor)
        await model.perform(.escape)
        #expect(model.editor == nil && model.settingsSection == .general && model.keyPlace == .settings)
        await model.perform(.escape)
        #expect(model.settingsSection == nil && model.focus == .search)
    }

    @Test func focusReturnsToHistoryAfterEditorAndQuestion() async throws {
        let (model, _) = try await makeModel(["a", "b"])
        await model.save(ClipTag(name: "Work", color: .red))
        let tag = try #require(model.tags.first)
        for focus in [PanelFocus.search, .sections, .list, .preview, .text] {
            if focus == .text { await model.perform(.edit) } else { model.focus = focus }
            await model.open(.tag(tag))
            #expect(model.focus == .elsewhere)
            model.closeEditor()
            #expect(model.focus == focus)
            model.ask(.deleteTag(tag))
            #expect(model.focus == .elsewhere && model.editor == nil)
            model.cancelQuestion()
            #expect(model.focus == focus)
        }
        // From the settings it returns there.
        model.openSettings()
        await model.open(.tag(tag))
        model.closeEditor()
        #expect(model.focus == .elsewhere && model.settingsSection == .general)
    }

    @Test func deletingFromEditorClosesBoth() async throws {
        let (model, _) = try await makeModel(["a"])
        let tag = ClipTag(name: "Work", color: .red)
        await model.save(tag, for: model.chosenIDs)
        await model.save(ClipCollection(name: "Mine", tagID: tag.id))
        model.openSettings()
        model.showSettings(.organizer)
        await model.open(.tag(tag))
        model.ask(.deleteTag(tag))
        await model.confirm(.deleteTag(tag))
        #expect(model.tags.isEmpty && model.collections.isEmpty && model.list.items.count == 1)
        #expect(model.editor == nil && model.question == nil && model.settingsSection == .organizer)

        let collection = ClipCollection(name: "Code", type: .kind(.code))
        await model.save(collection)
        await model.confirm(.deleteCollection(collection))
        #expect(model.collections.isEmpty)
    }

    @Test func numbersInSettingsIgnoreTheSearch() async throws {
        let (model, repository) = try await makeModel(["apple", "plum", "pear"])
        let tag = ClipTag(name: "Work", color: .red)
        let empty = ClipTag(name: "Empty", color: .blue)
        for tag in [tag, empty] { try await repository.saveTag(tag) }
        for item in model.list.items { try await repository.setTag(tag.id, true, itemID: item.id) }
        await model.prepareForOpening(targetIsTerminal: false)
        await model.search("apple")
        await model.waitForCounts()
        #expect(model.count(of: .tag(tag.id)) == 1 && model.tagCounts == nil)
        model.openSettings()
        model.showSettings(.organizer)
        await model.waitForCounts()
        #expect(model.tagCounts?[tag.id] == 3 && model.tagCounts?[empty.id] == nil)
        // A copy arrives while the settings are open.
        let id = try #require(await repository.add(ClipCapture(.text("fig")), limits: .unlimited))
        try await repository.setTag(tag.id, true, itemID: id)
        await model.historyChanged()
        await model.waitForCounts()
        #expect(model.tagCounts?[tag.id] == 4)
    }

    @Test func excludedAppIsShownByItsName() {
        #expect(
            AppIcons.name(of: "com.apple.finder")?.isEmpty == false && AppIcons.name(of: "com.apple.finder")?.hasSuffix(".app") == false
        )
        #expect(AppIcons.name(of: "com.example.made-up.missing") == nil && AppIcons.icon(of: "com.example.made-up.missing") == nil)
    }

    @Test func everyColorAndConditionHasName() {
        for language in [AppLanguage.english, .ukrainian] {
            let l10n = L10n(language)
            #expect(Set(TagColor.allCases.map { $0.label(l10n) }).count == TagColor.allCases.count)
            let options = ClipCollection.TypeRule.allOptions
            #expect(Set(options.map { $0.label(l10n) }).count == options.count)
        }
        #expect(TagColor.allCases.allSatisfy { $0.menuImage != nil })
    }
}
