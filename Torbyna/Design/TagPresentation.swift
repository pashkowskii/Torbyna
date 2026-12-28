import AppKit
import SwiftUI
import TorbynaCore

extension TagColor {
    private var assetName: String { "tag" + rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    var color: Color { Color(assetName) }

    func label(_ l10n: L10n) -> String {
        switch self {
        case .red: l10n("Red")
        case .orange: l10n("Orange")
        case .yellow: l10n("Yellow")
        case .green: l10n("Green")
        case .teal: l10n("Teal")
        case .blue: l10n("Blue")
        case .purple: l10n("Purple")
        case .gray: l10n("Gray")
        }
    }

    /// A colored dot for menus.
    @MainActor var menuImage: NSImage? {
        NSImage(systemSymbolName: "circle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(
                .init(pointSize: 9, weight: .regular).applying(.init(paletteColors: [NSColor(named: assetName) ?? .gray]))
            )
    }
}

extension [ClipTag] {
    /// Colored dots with names in one line. The names matter: color alone is not enough.
    var line: AttributedString {
        reduce(into: AttributedString()) { result, tag in
            if !result.characters.isEmpty { result += AttributedString("  ") }
            var dot = AttributedString("●")
            dot.foregroundColor = tag.color.color
            result += dot + AttributedString(" " + tag.name)
        }
    }

    /// The first tag and how many more there are.
    var short: AttributedString { count > 1 ? Array(prefix(1)).line + AttributedString(" +\(count - 1)") : line }

    /// The first color that no tag has yet.
    var nextColor: TagColor { TagColor.allCases.first { color in !contains { $0.color == color } } ?? .blue }
}

extension PanelModel {
    /// The menu that puts tags on the items and takes them off. A tag is on if all of them have it.
    func tagMenu(for ids: [UUID], current: [[ClipTag]]) -> ActionMenu {
        let menu = ActionMenu()
        for tag in tags {
            let isOn = !current.isEmpty && current.allSatisfy { $0.contains { $0.id == tag.id } }
            menu.add(tag.name, isOn: isOn, image: tag.color.menuImage) { Task { await self.setTag(tag.id, !isOn, for: ids) } }
        }
        if !tags.isEmpty { menu.addItem(.separator()) }
        return menu.add(l10n("New Tag…")) { Task { await self.open(.tag(self.newTag(), items: ids)) } }
    }

    func newTag() -> ClipTag { ClipTag(name: "", color: tags.nextColor) }
}

extension ClipCollection.TypeRule {
    /// All options in the order of the panel filters.
    static let allOptions: [ClipCollection.TypeRule] =
        [.kind(.text), .kind(.code)] + ClipPresentation.languages.map { .language($0) } + [.language(nil)]
        + [ClipKind.json, .url, .image, .file, .command, .email, .uuid, .color].map { .kind($0) }

    func label(_ l10n: L10n) -> String {
        switch self {
        case .kind(.code): l10n("All Code")
        case .kind(let kind): ClipPresentation(ClipType(kind)).label(l10n)
        case .language(let language?): ClipPresentation(.code(language)).label(l10n)
        case .language(nil): l10n("Code, no language")
        }
    }
}
