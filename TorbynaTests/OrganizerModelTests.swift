import Foundation
import TorbynaCore
import Testing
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
        let menu = model.tagMenu(for: id, current: [])
        #expect(menu.items.count == 1)
        var tag = model.newTag()
        await model.open(.tagEditor(tag, item: id))
        #expect(model.keyPlace == .other)

        // An empty name keeps the editor open and is not a disk error.
        await model.save(tag, for: id)
        #expect(model.screens.count == 1 && !model.diskError && model.tags.isEmpty)
        tag.name = "Work"
        await model.save(tag, for: id)
        #expect(model.screens.isEmpty && model.selection == id && model.tags == [tag])
        #expect(model.list.items.map(\.tags) == [[tag], []])
        #expect(model.newTag().color != tag.color)
        #expect(model.tagMenu(for: id, current: [tag]).items.first?.state == .on)
    }

    @Test func previewShowsNewTagAtOnce() async throws {
        let (model, _) = try await makeModel(["first"])
        let id = try #require(model.selection), tag = ClipTag(name: "Work", color: .red)
        await model.open(.tagEditor(tag, item: id))
        await model.save(tag, for: id)
        #expect(model.screens.isEmpty && model.shown?.item.tags == [tag])
        await model.setTag(tag.id, false, for: id)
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
        await model.setTag(tag.id, false, for: ids[1])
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

        await model.open(.collectionEditor(collection))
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

    @Test func escapeCancelsQuestionFirst() async throws {
        let (model, _) = try await makeModel(["a"])
        await model.open(.organizer)
        await model.open(.tagEditor(ClipTag(name: "Work", color: .red), item: nil))
        model.isConfirmingRemoval = true
        await model.perform(.escape)
        #expect(!model.isConfirmingRemoval && model.screens.count == 2)
        await model.perform(.escape)
        #expect(model.screens == [.organizer])
        await model.perform(.escape)
        #expect(model.screens.isEmpty)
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
