import SwiftUI
import TorbynaCore

/// The sections of the history. Collapsed, it shows only the icons.
struct SidebarView: View {
    let model: PanelModel
    /// The menu of "Other…" opens under its row.
    let otherAnchor: MenuAnchor
    @State private var pauseAnchor = MenuAnchor()
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    static let width: CGFloat = 178
    static let collapsedWidth: CGFloat = 48
    /// On the glass the sidebar is a block of its own with a margin around it.
    static let glassMargin: CGFloat = 8

    /// What the sidebar takes from the panel.
    static func room(isCollapsed: Bool, isGlass: Bool) -> CGFloat { (isCollapsed ? collapsedWidth : width) + (isGlass ? glassMargin : 0) }

    /// The left edge of the rows and the width of a row with its name.
    private static let inset: CGFloat = 8, collapsedInset: CGFloat = 7
    private static let rowWidth = width - 2 * inset

    private var isCollapsed: Bool { model.isSidebarCollapsed }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                model.toggleSidebar()
            } label: {
                Image(systemName: "sidebar.left").font(.system(size: 14)).frame(width: 34, height: 28)
            }
            .buttonStyle(QuietButtonStyle())
            .help(
                Text(
                    verbatim: [model.l10n(isCollapsed ? "Expand Sidebar" : "Collapse Sidebar"), model.l10n("Space"), "⌃⌘S"]
                        .joined(separator: " · ")
                )
            )
            .accessibilityLabel(Text(isCollapsed ? "Expand Sidebar" : "Collapse Sidebar"))
            .padding(.leading, Self.collapsedInset)
            .padding(.vertical, 7)
            sections
            bottomButtons
        }
        .frame(width: isCollapsed ? Self.collapsedWidth : Self.width, alignment: .leading)
        .frame(maxHeight: .infinity)
        .clipped()
        .sidebarBox()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Sections"))
    }

    private var sections: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    row(.all)
                    row(.pinned)
                    title("Types")
                    ForEach(PanelSection.kinds, id: \.self) { row(.kind($0)) }
                    row(.other).background(MenuAnchorView(anchor: otherAnchor))
                    title("Tags", isEmpty: model.tags.isEmpty, add: "New Tag…") { await model.open(.tag(model.newTag())) }
                    ForEach(model.tags) { row(.tag($0.id)) }
                    title("Collections", isEmpty: model.collections.isEmpty, add: "New Collection…") {
                        await model.open(.collection(ClipCollection(name: "")))
                    }
                    ForEach(model.collections) { row(.collection($0.id)) }
                }
                // On the right it is the room for the focus ring of a row.
                .padding(.horizontal, isCollapsed ? Self.collapsedInset : Self.inset)
                .padding(.vertical, 2)
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: model.focusedSection) { _, section in proxy.scrollTo(section) }
            .onChange(of: model.focus) { if model.focus == .sections { proxy.scrollTo(model.focusedSection) } }
        }
        .frame(maxHeight: .infinity)
    }

    // MARK: Rows

    private func row(_ section: PanelSection) -> some View {
        let isChosen = model.section == section
        let count = model.count(of: section)
        let name = name(of: section)
        return Button {
            Task { await model.choose(section) }
        } label: {
            HStack(spacing: 0) {
                icon(of: section).foregroundStyle(Theme.accent).frame(width: isCollapsed ? 34 : 16).padding(.leading, isCollapsed ? 0 : 9)
                HStack(spacing: 6) {
                    Text(verbatim: name).font(.system(size: 13, weight: isChosen ? .semibold : .regular)).lineLimit(1)
                    Spacer(minLength: 0)
                    if count > 0 { Text(verbatim: "\(count)").font(Theme.meta).monospacedDigit().foregroundStyle(Theme.textSecondary) }
                }
                .padding(.leading, 9)
                .padding(.trailing, 9)
                .frame(width: Self.rowWidth - 25)
                .opacity(isCollapsed ? 0 : 1)
                .animation(reducesMotion ? nil : .easeOut(duration: 0.1), value: isCollapsed)
            }
            .frame(width: isCollapsed ? 34 : Self.rowWidth, height: isCollapsed ? 28 : 27, alignment: .leading)
        }
        .buttonStyle(QuietButtonStyle(fill: isChosen ? Theme.selection : .clear))
        .clipShape(.rect(cornerRadius: 8))
        .overlay(alignment: .leading) {
            if isChosen, isCollapsed {
                RoundedRectangle(cornerRadius: 1.5).fill(Theme.accent).frame(width: 3, height: 16).offset(x: -Self.collapsedInset + 1)
            }
        }
        .focusRing(model.focus == .sections && model.focusedSection == section, radius: 8)
        .disabled(!model.isEnabled(section))
        .overlay { if let menu = menu(of: section) { RightClickCatcher(menu: menu) } }
        .help(isCollapsed ? Text(verbatim: count > 0 ? "\(name) \(count)" : name) : Text(verbatim: ""))
        .accessibilityLabel(Text(verbatim: name))
        .accessibilityValue(Text(verbatim: count > 0 ? model.l10n.itemCount(count) : ""))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .accessibilityActions {
            if let (editor, question) = editing(of: section) {
                Button("Edit…") { Task { await model.open(editor) } }
                Button("Delete…") { model.ask(question) }
            }
        }
        .id(section)
    }

    /// The collapsed sidebar has only a line there, and none above nothing.
    @ViewBuilder private func title(
        _ name: LocalizedStringKey,
        isEmpty: Bool = false,
        add: LocalizedStringKey? = nil,
        action: @escaping () async -> Void = {}
    ) -> some View {
        ZStack(alignment: .leading) {
            Theme.line.frame(width: 22, height: 1).padding(.leading, 6).opacity(isCollapsed && !isEmpty ? 1 : 0)
            HStack(spacing: 0) {
                Text(name).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textSecondary).accessibilityAddTraits(.isHeader)
                Spacer()
                if let add {
                    Button {
                        Task { await action() }
                    } label: {
                        Image(systemName: "plus").font(.system(size: 11, weight: .medium)).frame(width: 24, height: 22)
                    }
                    .buttonStyle(QuietButtonStyle(radius: 6))
                    .foregroundStyle(Theme.textSecondary)
                    .help(Text(add))
                    .accessibilityLabel(Text(add))
                }
            }
            .padding(.leading, 9)
            .padding(.trailing, 2)
            .frame(width: Self.rowWidth)
            .opacity(isCollapsed ? 0 : 1)
            .animation(reducesMotion ? nil : .easeOut(duration: 0.1), value: isCollapsed)
            .disabled(isCollapsed)
            .accessibilityHidden(isCollapsed)
        }
        .frame(width: isCollapsed ? 34 : Self.rowWidth, height: isCollapsed ? (isEmpty ? 0 : 13) : 26, alignment: .leading)
        .clipped()
    }

    private func name(of section: PanelSection) -> String {
        switch section {
        case .all: model.l10n("All History")
        case .pinned: model.l10n("Pinned")
        case .kind(let kind): Self.name(of: kind, model.l10n)
        case .other:
            if case .kind(let kind) = model.query.filter, model.section == .other {
                Self.name(of: kind, model.l10n)
            } else {
                model.l10n("Other…")
            }
        case .tag(let id): model.tags.first { $0.id == id }?.name ?? ""
        case .collection(let id): model.collections.first { $0.id == id }?.name ?? ""
        }
    }

    static func name(of kind: ClipKind, _ l10n: L10n) -> String {
        switch kind {
        case .text: l10n("Text")
        case .code: l10n("Code")
        case .image: l10n("Images")
        case .url: l10n("Links")
        case .command: l10n("Commands")
        case .json: "JSON"
        case .file: l10n("Files")
        case .email: l10n("Emails")
        case .uuid: "UUID"
        case .color: l10n("Colors")
        }
    }

    @ViewBuilder private func icon(of section: PanelSection) -> some View {
        switch section {
        case .all: symbol("clock")
        case .pinned: symbol("pin")
        case .kind(let kind):
            switch kind {
            case .text: symbol("text.alignleft")
            case .code: symbol("chevron.left.forwardslash.chevron.right")
            case .image: symbol("photo")
            case .url: symbol("link")
            case .command: symbol("terminal")
            case .json: symbol("curlybraces")
            default: symbol("doc")
            }
        case .other: symbol("ellipsis.circle")
        case .tag(let id):
            let tag = model.tags.first { $0.id == id }
            if isCollapsed {
                Text(verbatim: letter(tag?.name)).font(.system(size: 10.5, weight: .bold)).foregroundStyle(Theme.onAccent)
                    .frame(width: 18, height: 18).background(tag?.color.color ?? .clear, in: .circle)
            } else {
                Circle().fill(tag?.color.color ?? .clear).frame(width: 9, height: 9)
            }
        case .collection:
            // Several folders in a row would look the same without their names.
            if isCollapsed {
                Text(verbatim: letter(name(of: section))).font(.system(size: 10.5, weight: .bold))
                    .frame(width: 18, height: 18).overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.accent, lineWidth: 1.2) }
            } else {
                symbol("folder")
            }
        }
    }

    private func symbol(_ name: String) -> some View { Image(systemName: name).font(.system(size: 12.5)) }

    private func letter(_ name: String?) -> String { name?.first.map { $0.description.uppercased(with: model.l10n.locale) } ?? "" }

    // MARK: Tags and collections

    private func editing(of section: PanelSection) -> (PanelEditor, PanelQuestion)? {
        switch section {
        case .tag(let id): model.tags.first { $0.id == id }.map { (.tag($0), .deleteTag($0)) }
        case .collection(let id): model.collections.first { $0.id == id }.map { (.collection($0), .deleteCollection($0)) }
        default: nil
        }
    }

    private func menu(of section: PanelSection) -> (@MainActor () -> ActionMenu)? {
        guard let (editor, question) = editing(of: section) else { return nil }
        return {
            ActionMenu()
                .add(model.l10n("Edit…")) { Task { await model.open(editor) } }
                .add(model.l10n("Delete…"), isDestructive: true) { model.ask(question) }
        }
    }

    // MARK: Pause and settings

    private var bottomButtons: some View {
        let layout = isCollapsed ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            pauseButton
            Button {
                model.openSettings()
            } label: {
                bottomIcon("slider.horizontal.3")
            }
            .buttonStyle(QuietButtonStyle())
            .help(Text(verbatim: model.l10n("Settings") + " ⌘,"))
            .accessibilityLabel(Text("Settings"))
        }
        .padding(.leading, Self.collapsedInset)
        .padding(.vertical, 6)
    }

    @ViewBuilder private var pauseButton: some View {
        if model.recording == .on {
            Button {
                pauseAnchor.open(StatusMenu.pauseMenu(for: model))
            } label: {
                bottomIcon("pause.fill")
            }
            .buttonStyle(QuietButtonStyle())
            .background(MenuAnchorView(anchor: pauseAnchor))
            .help(Text("Pause Recording"))
            .accessibilityLabel(Text("Pause Recording"))
        } else {
            Button {
                model.resume()
            } label: {
                bottomIcon("play.fill").foregroundStyle(Theme.onWarning)
            }
            .buttonStyle(QuietButtonStyle(fill: PanelFill(Theme.warning)))
            .help(Text("Resume Recording"))
            .accessibilityLabel(Text("Resume Recording"))
        }
    }

    private func bottomIcon(_ name: String) -> some View { Image(systemName: name).font(.system(size: 13)).frame(width: 34, height: 28) }
}

private struct SidebarBox: ViewModifier {
    @Environment(\.isGlass) private var isGlass

    func body(content: Content) -> some View {
        let radius: CGFloat = isGlass ? 15 : 0
        content
            .clipShape(.rect(cornerRadius: radius))
            .background {
                if isGlass {
                    Color.clear.fieldBox(radius: PanelRadius(solid: 0, glass: radius), fill: Theme.sidebar)
                } else {
                    Rectangle().fill(Theme.sidebar)
                }
            }
            .overlay(alignment: .trailing) { if !isGlass { Theme.line.frame(width: 1) } }
            .padding([.leading, .vertical], isGlass ? SidebarView.glassMargin : 0)
    }
}

extension View {
    /// The background of the sidebar, also in the settings.
    func sidebarBox() -> some View { modifier(SidebarBox()) }
}
