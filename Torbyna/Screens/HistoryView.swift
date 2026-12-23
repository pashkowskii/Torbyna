import TorbynaCore
import SwiftUI

/// The three columns: sections, the list and the preview of the selected item.
struct HistoryView: View {
    let model: PanelModel
    @State private var languageAnchor = MenuAnchor()
    @State private var otherAnchor = MenuAnchor()
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        HStack(spacing: 0) {
            SidebarView(model: model, otherAnchor: otherAnchor)
            if model.content == .emptyHistory {
                VStack(spacing: 0) {
                    banners
                    EmptyHistoryView()
                }
            } else {
                list
                    .frame(width: model.isSidebarCollapsed ? 290 : 304)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(Text("History"))
                PreviewColumn(model: model)
                    .overlay(alignment: .topLeading) { if model.isCalendarOpen { calendar } }
            }
        }
        .animation(reducesMotion ? nil : .easeInOut(duration: 0.22), value: model.isSidebarCollapsed)
        .onAppear {
            model.onOpenSectionMenu = { menu in
                switch menu {
                case .languages: openLanguageMenu()
                case .other: openOtherMenu()
                }
            }
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            searchField
            chosenRow
            banners
            Group {
                if case .noMatches(let canClearQuery, let canResetFilter) = model.content {
                    NoMatchesView(model: model, canClearQuery: canClearQuery, canResetFilter: canResetFilter)
                } else {
                    ClipListView(model: model)
                }
            }
            .padding(.top, 4)
            Text(verbatim: model.l10n.itemCount(model.list.total))
                .font(Theme.meta)
                .foregroundStyle(Theme.textSecondary)
                .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                .padding(.leading, 21)
        }
    }

    private var banners: some View {
        ForEach(model.banners, id: \.self) { banner in
            BannerView(model: model, banner: banner).padding(.horizontal, 10).padding(.top, 8)
        }
    }

    private var calendar: some View {
        CalendarView(model: model)
            .frame(width: 377)
            .background(Theme.popup, in: .rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.line) }
            .shadow(color: .black.opacity(0.22), radius: 14, y: 6)
            .padding(.top, 10)
    }

    // MARK: Search

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 13)).foregroundStyle(Theme.textSecondary).accessibilityHidden(true)
            SearchField(
                placeholder: model.l10n("Search history…"),
                text: model.query.text,
                isFocused: model.focus == .search,
                onChange: { model.type($0) },
                onFocus: { model.focus = .search }
            )
            if model.query.text.isEmpty {
                Text(verbatim: "⌘F").font(Theme.meta).foregroundStyle(Theme.textSecondary).accessibilityHidden(true)
            } else {
                Button { Task { await model.search("") } } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.textSecondary).frame(width: 24, height: 24)
                }
                .buttonStyle(QuietButtonStyle(radius: 7))
                .help(Text("Clear Search"))
                .accessibilityLabel(Text("Clear Search"))
            }
            calendarButton
        }
        .padding(.leading, 11)
        .padding(.trailing, 4)
        .frame(height: 34)
        .fieldBox(radius: 9, fill: Theme.control)
        .focusRing(model.focus == .search, radius: 9, opacity: 0.55)
        .padding(.horizontal, 10)
        .padding(.top, 12)
    }

    /// Stays colored while dates are chosen, also when the calendar is closed.
    private var calendarButton: some View {
        let hasDays = model.selectedDays != nil
        return Button { Task { await model.toggleCalendar() } } label: {
            Image(systemName: "calendar").font(.system(size: 14))
                .foregroundStyle(hasDays ? Theme.onAccent : model.isCalendarOpen ? Theme.accent : Theme.text)
                .frame(width: 30, height: 26)
        }
        .buttonStyle(QuietButtonStyle(fill: hasDays ? Theme.accent : model.isCalendarOpen ? Theme.selection : .clear, radius: 7))
        .help(Text(verbatim: model.l10n("Calendar") + " ⌘D"))
        .accessibilityLabel(Text("Calendar"))
        .accessibilityValue(Text(verbatim: model.selectedDays.map { model.l10n.days($0, now: model.now, calendar: model.calendar) } ?? ""))
        .accessibilityAddTraits(model.isCalendarOpen ? .isSelected : [])
    }

    // MARK: Chosen language and dates

    @ViewBuilder private var chosenRow: some View {
        let showsLanguage = model.section == .kind(.code)
        if showsLanguage || model.selectedDays != nil {
            HStack(spacing: 6) {
                if showsLanguage { languageButton.layoutPriority(1) }
                if let days = model.selectedDays {
                    let full = model.l10n.days(days, now: model.now, calendar: model.calendar)
                    ViewThatFits(in: .horizontal) {
                        chosenDays(full)
                        chosenDays(model.l10n.shortDays(days, now: model.now, calendar: model.calendar))
                    }
                    .help(Text(verbatim: full))
                }
                Spacer(minLength: 0)
            }
            .font(.system(size: 12.5, weight: .semibold))
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.top, 8)
        }
    }

    private var languageButton: some View {
        Button(action: openLanguageMenu) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.left.forwardslash.chevron.right").font(.system(size: 11))
                Text(verbatim: languageName)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
        }
        .buttonStyle(QuietButtonStyle(fill: Theme.selection))
        .background(MenuAnchorView(anchor: languageAnchor))
        .accessibilityLabel(Text("Choose code language"))
        .accessibilityValue(Text(verbatim: languageName))
    }

    private var languageName: String {
        guard case .language(let language) = model.query.filter else { return model.l10n("All Code") }
        return language.map(ClipPresentation.name(of:)) ?? model.l10n("Language Not Detected")
    }

    private func chosenDays(_ name: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "calendar").font(.system(size: 12)).accessibilityHidden(true)
            Text(verbatim: name)
            Button { Task { await model.choose(nil) } } label: { Image(systemName: "xmark").font(.system(size: 10)).frame(width: 22, height: 22) }
                .buttonStyle(QuietButtonStyle(radius: 6))
                .help(Text("Reset Dates"))
                .accessibilityLabel(Text("Reset Dates"))
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .frame(height: 28)
        .background(Theme.selection, in: .rect(cornerRadius: 8))
    }

    // MARK: Menus

    private func openLanguageMenu() {
        let menu = ActionMenu()
        func add(_ title: String, _ filter: ClipFilter) {
            menu.add(title, isOn: model.query.filter == filter) { Task { await model.apply(filter) } }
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
        languageAnchor.open(menu)
    }

    private func openOtherMenu() {
        let menu = ActionMenu()
        for kind in PanelSection.otherKinds {
            menu.add(SidebarView.name(of: kind, model.l10n), isOn: model.query.filter == .kind(kind)) { Task { await model.apply(.kind(kind)) } }
        }
        otherAnchor.open(menu)
    }
}

struct BannerView: View {
    let model: PanelModel
    let banner: PanelBanner

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: icon).font(.system(size: 12)).frame(width: 18).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Text(verbatim: details).font(Theme.meta).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button(buttonTitle, action: action).buttonStyle(PanelButtonStyle(kind: .warning, height: 26))
        }
        .foregroundStyle(Theme.onWarning)
        .padding(10)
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
