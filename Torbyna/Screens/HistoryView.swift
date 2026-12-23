import TorbynaCore
import SwiftUI

/// Search, filters, banners, the list and the footer.
struct HistoryView: View {
    let model: PanelModel

    var body: some View {
        VStack(spacing: 0) {
            searchField
            FilterBar(model: model).padding(.vertical, 8)
            Theme.line.frame(height: 1)
            if model.isCalendarOpen {
                CalendarView(model: model)
                Theme.line.frame(height: 1)
            }
            ActiveFilterRow(model: model)
            ForEach(model.banners, id: \.self) { banner in
                BannerView(model: model, banner: banner).padding(.horizontal, 12).padding(.top, 8)
            }
            content
        }
    }

    private var searchField: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.textSecondary).accessibilityHidden(true)
            SearchField(
                placeholder: model.l10n("Search history…"),
                text: model.query.text,
                isFocused: model.focus == .search,
                onChange: { model.type($0) },
                onFocus: { model.focus = .search }
            )
            Text(verbatim: "⌘F").font(Theme.meta).foregroundStyle(Theme.textSecondary).accessibilityHidden(true)
            calendarButton
        }
        .padding(.leading, 12)
        .padding(.trailing, 5)
        .frame(height: 36)
        .fieldBox(radius: 9)
        .padding(.horizontal, 12)
    }

    /// Stays colored while dates are chosen, also when the calendar is closed.
    private var calendarButton: some View {
        let hasDays = model.selectedDays != nil
        return Button { Task { await model.toggleCalendar() } } label: {
            Image(systemName: "calendar").font(.system(size: 14))
                .foregroundStyle(hasDays ? Theme.onAccent : model.isCalendarOpen ? Theme.accent : Theme.textSecondary)
                .frame(width: 30, height: 26)
                .background(hasDays ? Theme.accent : model.isCalendarOpen ? Theme.selection : .clear, in: .rect(cornerRadius: 7))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(Text(verbatim: model.l10n("Calendar") + " ⌘D"))
        .accessibilityLabel(Text("Calendar"))
        .accessibilityValue(Text(verbatim: model.selectedDays.map { model.l10n.days($0, now: model.now, calendar: model.calendar) } ?? ""))
        .accessibilityAddTraits(model.isCalendarOpen ? .isSelected : [])
    }

    @ViewBuilder private var content: some View {
        switch model.content {
        case .emptyHistory: EmptyHistoryView()
        case .noMatches(let canClearQuery, let canResetFilter):
            NoMatchesView(model: model, canClearQuery: canClearQuery, canResetFilter: canResetFilter)
        default:
            ClipListView(model: model)
            FooterView(model: model)
        }
    }
}

/// The chosen dates and the chosen tag or collection with its full name. Each one can be taken off.
private struct ActiveFilterRow: View {
    let model: PanelModel

    var body: some View {
        let organizer = organizerFilter
        if model.selectedDays != nil || organizer != nil {
            HStack(spacing: 14) {
                if let days = model.selectedDays {
                    part(model.l10n.days(days, now: model.now, calendar: model.calendar), reset: "Reset Dates") {
                        Task { await model.choose(nil) }
                    } icon: {
                        Image(systemName: "calendar").font(.system(size: 12)).foregroundStyle(Theme.accent)
                    }
                    .layoutPriority(1)
                }
                if let organizer {
                    part(organizer.name, details: organizer.details, reset: "Reset Filter") {
                        model.filterStop = .all
                        Task { await model.apply(.all) }
                    } icon: {
                        if let color = organizer.color {
                            Circle().fill(color).frame(width: 10, height: 10)
                        } else {
                            Image(systemName: "folder").font(.system(size: 12)).foregroundStyle(Theme.accent)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 16)
            .padding(.trailing, 12)
            .frame(height: 32)
            .overlay(alignment: .bottom) { Theme.line.frame(height: 1) }
        }
    }

    /// `color` is `nil` for a collection.
    private var organizerFilter: (name: String, details: String, color: Color?)? {
        switch model.query.filter {
        case .collection(let collection): (collection.name, collection.details(model.tags, model.l10n), nil)
        case .tag(let id): model.tags.first { $0.id == id }.map { ($0.name, "", $0.color.color) }
        default: nil
        }
    }

    private func part(
        _ name: String, details: String = "", reset: LocalizedStringKey, action: @escaping () -> Void, @ViewBuilder icon: () -> some View
    ) -> some View {
        HStack(spacing: 6) {
            icon().frame(width: 16).accessibilityHidden(true)
            Text(verbatim: name).font(.system(size: 13, weight: .semibold)).lineLimit(1).layoutPriority(1)
            if !details.isEmpty { Text(verbatim: details).font(Theme.meta).foregroundStyle(Theme.textSecondary).lineLimit(1) }
            Button(action: action) {
                Image(systemName: "xmark").font(.system(size: 10)).foregroundStyle(Theme.textSecondary).frame(width: 24, height: 24).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(reset))
        }
    }
}

private struct FilterBar: View {
    let model: PanelModel
    @State private var codeAnchor = MenuAnchor()
    @State private var moreAnchor = MenuAnchor()
    @State private var organizerAnchor = MenuAnchor()

    var body: some View {
        HStack(spacing: 2) {
            chip("All", .all)
            chip("Pinned", .pinned)
            chip("Text", .text)
            codeChip
            chip("JSON", .json)
            chip("Links", .url)
            moreChip
            organizerChip
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .onAppear {
            model.onOpenFilterMenu = { stop in
                switch stop {
                case .codeMenu: openCodeMenu()
                case .organizer: openOrganizerMenu()
                default: openMoreMenu()
                }
            }
        }
    }

    private func chip(_ title: LocalizedStringKey, _ stop: FilterStop) -> some View {
        let isActive = model.query.filter == stop.filter
        return Button { apply(stop.filter ?? .all, stop) } label: {
            Text(title).modifier(ChipText(isActive: isActive)).padding(.horizontal, 9)
        }
        .buttonStyle(.plain)
        .modifier(ChipBox(isActive: isActive, isFocused: isFocused(stop)))
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    /// The word selects all code, the arrow opens the language menu.
    private var codeChip: some View {
        let title: String? = switch model.query.filter {
        case .kind(.code): model.l10n("Code")
        case .language(let language): language.map { ClipPresentation(.code($0)).label(model.l10n) } ?? model.l10n("Code, no language")
        default: nil
        }
        let isActive = title != nil
        return HStack(spacing: 0) {
            Button { apply(.kind(.code), .code) } label: {
                Text(verbatim: title ?? model.l10n("Code"))
                    .modifier(ChipText(isActive: isActive)).padding(.leading, 9).padding(.trailing, 2)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isActive ? .isSelected : [])
            Button(action: openCodeMenu) { chevron(isActive).padding(.leading, 3).padding(.trailing, 9) }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Choose code language"))
                .overlay { if isFocused(.codeMenu) { focusRing } }
        }
        .background(MenuAnchorView(anchor: codeAnchor))
        .modifier(ChipBox(isActive: isActive, isFocused: isFocused(.code)))
    }

    private var moreChip: some View {
        let title: String? = switch model.query.filter {
        case .kind(.image): model.l10n("Images")
        case .kind(.file): model.l10n("Files")
        case .kind(.command): model.l10n("Commands")
        case .kind(.email): model.l10n("Emails")
        case .kind(.uuid): "UUID"
        case .kind(.color): model.l10n("Colors")
        default: nil
        }
        return Button(action: openMoreMenu) {
            HStack(spacing: 5) {
                Text(verbatim: title ?? model.l10n("More")).modifier(ChipText(isActive: title != nil))
                chevron(title != nil)
            }
            .padding(.horizontal, 9)
        }
        .buttonStyle(.plain)
        .background(MenuAnchorView(anchor: moreAnchor))
        .modifier(ChipBox(isActive: title != nil, isFocused: isFocused(.more)))
        .accessibilityAddTraits(title != nil ? .isSelected : [])
    }

    /// Only the icon: the name is in the row below, because it may be long.
    private var organizerChip: some View {
        let title: String? = switch model.query.filter {
        case .collection(let collection): collection.name
        case .tag(let id): model.tags.first { $0.id == id }?.name
        default: nil
        }
        let isActive = title != nil
        return Button(action: openOrganizerMenu) {
            HStack(spacing: 5) {
                Image(systemName: "tag").font(.system(size: 11.5, weight: isActive ? .semibold : .regular))
                    .foregroundStyle(isActive ? Theme.background : Theme.text)
                chevron(isActive)
            }
            .padding(.horizontal, 9)
        }
        .buttonStyle(.plain)
        .background(MenuAnchorView(anchor: organizerAnchor))
        .modifier(ChipBox(isActive: isActive, isFocused: isFocused(.organizer)))
        .accessibilityLabel(Text("Tags and Collections"))
        .accessibilityValue(Text(verbatim: title ?? ""))
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private func chevron(_ isActive: Bool) -> some View {
        Image(systemName: "chevron.down")
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(isActive ? Theme.background : Theme.text)
            .frame(height: 26)
            .contentShape(.rect)
    }

    private var focusRing: some View {
        RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.accent, lineWidth: 2)
    }

    private func isFocused(_ stop: FilterStop) -> Bool { model.focus == .filters && model.filterStop == stop }

    private func apply(_ filter: ClipFilter, _ stop: FilterStop) {
        model.filterStop = stop
        Task { await model.apply(filter) }
    }

    private func openCodeMenu() {
        let menu = ActionMenu()
        func add(_ title: String, _ filter: ClipFilter) {
            menu.add(title, isOn: model.query.filter == filter) { apply(filter, .code) }
        }
        add(model.l10n("All Code"), .kind(.code))
        menu.addItem(.separator())
        // Languages first, then settings, data and documents.
        for isFormat in [false, true] {
            let languages = ClipPresentation.languages.filter { language in
                language.isFormat == isFormat && (model.languages.contains(language) || model.query.filter == .language(language))
            }
            for language in languages { add(ClipPresentation.name(of: language), .language(language)) }
            if !languages.isEmpty { menu.addItem(.separator()) }
        }
        add(model.l10n("Language Not Detected"), .language(nil))
        codeAnchor.open(menu)
    }

    private func openMoreMenu() {
        let menu = ActionMenu()
        let options: [(String, ClipKind)] = [
            (model.l10n("Images"), .image), (model.l10n("Files"), .file), (model.l10n("Commands"), .command), (model.l10n("Email"), .email),
            ("UUID", .uuid), (model.l10n("Colors"), .color),
        ]
        for (title, kind) in options {
            menu.add(title, isOn: model.query.filter == .kind(kind)) { apply(.kind(kind), .more) }
        }
        moreAnchor.open(menu)
    }

    private func openOrganizerMenu() {
        let menu = ActionMenu()
        if !model.collections.isEmpty {
            menu.addItem(.sectionHeader(title: model.l10n("Collections")))
            for collection in model.collections {
                menu.add(collection.name, isOn: model.query.filter == .collection(collection)) { apply(.collection(collection), .organizer) }
            }
        }
        if !model.tags.isEmpty {
            menu.addItem(.sectionHeader(title: model.l10n("Tags")))
            for tag in model.tags {
                menu.add(tag.name, isOn: model.query.filter == .tag(tag.id), image: tag.color.menuImage) { apply(.tag(tag.id), .organizer) }
            }
        }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        menu.add(model.l10n("New Collection…")) { Task { await model.open(.collectionEditor(ClipCollection(name: ""))) } }
        menu.add(model.l10n("Edit Tags and Collections…")) { Task { await model.open(.organizer) } }
        organizerAnchor.open(menu)
    }

    private struct ChipText: ViewModifier {
        let isActive: Bool
        func body(content: Content) -> some View {
            content
                .font(.system(size: 12.5, weight: isActive ? .semibold : .regular))
                .foregroundStyle(isActive ? Theme.background : Theme.text)
                .lineLimit(1)
                .fixedSize()
                .frame(height: 26)
                .contentShape(.rect)
        }
    }

    private struct ChipBox: ViewModifier {
        let isActive: Bool
        let isFocused: Bool
        func body(content: Content) -> some View {
            content
                .background(isActive ? Theme.text : .clear, in: .rect(cornerRadius: 7))
                .overlay {
                    if isFocused { RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.accent, lineWidth: 2) }
                }
        }
    }
}

struct BannerView: View {
    let model: PanelModel
    let banner: PanelBanner

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 14)).frame(width: 20).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(verbatim: details).font(Theme.meta).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(buttonTitle, action: action).buttonStyle(PanelButtonStyle(kind: .warning, height: 28))
        }
        .foregroundStyle(Theme.onWarning)
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .background(Theme.warning, in: .rect(cornerRadius: 9))
    }

    private var icon: String {
        switch banner {
        case .diskError, .fileUnavailable, .copyFailed: "exclamationmark.triangle"
        case .paused, .recordingOff: "pause.fill"
        }
    }

    private var title: LocalizedStringKey {
        switch banner {
        case .diskError: "History wasn’t saved"
        case .fileUnavailable: "File unavailable"
        case .copyFailed: "Couldn’t copy"
        case .paused: "Recording is paused"
        case .recordingOff: "Recording is off"
        }
    }

    private var details: String {
        switch banner {
        case .diskError: model.l10n("Couldn’t write to disk. The database is unchanged.")
        case .fileUnavailable: model.l10n("It was moved or deleted. The clipboard is unchanged.")
        case .copyFailed: model.l10n("Try again.")
        case .paused(let until): model.l10n.pauseDetails(until: until, now: model.now)
        case .recordingOff: model.l10n.pauseDetails(until: nil, now: model.now)
        }
    }

    private var buttonTitle: LocalizedStringKey {
        switch banner {
        case .diskError: "Try Again"
        case .fileUnavailable, .copyFailed: "OK"
        case .paused: "Resume"
        case .recordingOff: "Turn On"
        }
    }

    private func action() {
        switch banner {
        case .diskError: Task { await model.retry() }
        case .fileUnavailable, .copyFailed: model.copyProblem = nil
        case .paused, .recordingOff: model.resume()
        }
    }
}

private struct FooterView: View {
    let model: PanelModel

    var body: some View {
        HStack(spacing: 16) {
            Text(verbatim: model.l10n.itemCount(model.list.total))
            Spacer()
            Text("↑↓ Select")
            if model.primaryAction == .paste {
                Text("⌘↵ Copy")
                Text("↵ Paste").fontWeight(.semibold).foregroundStyle(Theme.text)
            } else {
                Text("↵ Copy").fontWeight(.semibold).foregroundStyle(Theme.text)
            }
        }
        .font(Theme.meta)
        .foregroundStyle(Theme.textSecondary)
        .padding(.horizontal, 16)
        .frame(height: 34)
        .overlay(alignment: .top) { Theme.line.frame(height: 1) }
    }
}
