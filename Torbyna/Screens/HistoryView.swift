import SwiftUI
import TorbynaCore

/// The three columns: sections, the list and the preview of the selected item.
struct HistoryView: View {
    let model: PanelModel
    /// The number of items under the list.
    private static let countHeight: CGFloat = 34
    @State private var languageAnchor = MenuAnchor()
    @State private var otherAnchor = MenuAnchor()
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @Environment(\.isGlass) private var isGlass

    var body: some View {
        ZStack(alignment: .topLeading) {
            columns
                .opacity(model.isWholePanel ? 0 : 1)
                .animation(.easeOut(duration: 0.1), value: model.isWholePanel)
                .allowsHitTesting(!model.isWholePanel)
                .accessibilityHidden(model.isWholePanel)
            // The same view in the column and on the whole panel, so the cursor, the selection and undo stay.
            if model.content != .emptyHistory {
                PreviewColumn(model: model)
                    .padding(.leading, model.isWholePanel ? 0 : sidebarRoom + listWidth)
                    .animation(reducesMotion || !model.movesWholePanel ? nil : .easeInOut(duration: 0.22), value: model.isWholePanel)
            }
        }
        // An empty history has no list, but its last item can be brought back too.
        .overlay(alignment: .bottomLeading) {
            DeletedToast(model: model)
                .frame(width: listWidth - 24)
                .padding(.leading, model.isWholePanel ? 20 : sidebarRoom + 12)
                .padding(.bottom, model.isWholePanel ? PreviewColumn.wholeMargin + 8 : Self.countHeight + 6)
        }
        .overlay { overlays }
        // The enlarged image has no background of its own: on the glass it would be the only solid part.
        .opacity(model.isImageEnlarged ? 0 : 1)
        .animation(.easeOut(duration: 0.15), value: model.isImageEnlarged)
        .overlay {
            ZStack {
                if model.isImageEnlarged, let key = model.enlargedPicture {
                    EnlargedPicture(model: model, key: key).transition(.opacity)
                } else if model.isImageEnlarged, let tile = model.enlargedTile {
                    EnlargedTile(model: model, tile: tile).transition(.opacity)
                } else if model.isImageEnlarged, let item = model.shown?.item, case .image(let info) = item.content {
                    EnlargedImage(model: model, item: item, info: info).transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.15), value: model.isImageEnlarged)
            // While it fades out the next click belongs to the columns.
            .allowsHitTesting(model.isImageEnlarged)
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

    private var columns: some View {
        HStack(spacing: 0) {
            SidebarView(model: model, otherAnchor: otherAnchor)
            if model.content == .emptyHistory {
                VStack(spacing: 0) {
                    banners
                    EmptyHistoryView(isRecording: model.recording == .on && !model.accessDenied)
                }
            } else {
                list
                    .frame(width: listWidth)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(Text("History"))
                Spacer(minLength: 0)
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
            Text(verbatim: count)
                .font(Theme.meta)
                .foregroundStyle(Theme.textSecondary)
                .frame(maxWidth: .infinity, minHeight: Self.countHeight, alignment: .leading)
                .padding(.leading, 21)
        }
    }

    private var count: String {
        let chosen = model.choice.ids.count
        guard chosen > 0 else { return model.l10n.itemCount(model.list.total) }
        return model.chosenOutside == 0 ? model.l10n("\(chosen) of \(model.list.total) chosen") : model.l10n("Chosen: \(chosen)")
    }

    private var banners: some View {
        ForEach(model.banners, id: \.self) { banner in
            BannerView(model: model, banner: banner).padding(.horizontal, 10).padding(.top, 8)
        }
    }

    // MARK: On top of the preview

    private var sidebarRoom: CGFloat { SidebarView.room(isCollapsed: model.isSidebarCollapsed, isGlass: isGlass) }
    private var listWidth: CGFloat { Self.listWidth(isCollapsed: model.isSidebarCollapsed) }

    static func listWidth(isCollapsed: Bool) -> CGFloat { isCollapsed ? 290 : 304 }

    /// The left edge of something on top of the preview. On a narrow screen there may be no room, then its right edge stays in the panel.
    static func overlayLeft(width: CGFloat, indent: CGFloat = 0, panelWidth: CGFloat, isCollapsed: Bool, isGlass: Bool) -> (
        left: CGFloat, coversList: Bool
    ) {
        let preview = SidebarView.room(isCollapsed: isCollapsed, isGlass: isGlass) + listWidth(isCollapsed: isCollapsed) + 4
        let left = min(preview + indent, panelWidth - 8 - width)
        return (left, left < preview)
    }

    private var overlays: some View {
        GeometryReader { panel in
            let place = { (width: CGFloat, indent: CGFloat) in
                Self.overlayLeft(
                    width: width,
                    indent: indent,
                    panelWidth: panel.size.width,
                    isCollapsed: model.isSidebarCollapsed,
                    isGlass: isGlass
                )
            }
            let calendar = place(CalendarView.width, 0)
            ZStack(alignment: .topLeading) {
                Color.clear.allowsHitTesting(false)
                if model.isCalendarOpen {
                    CalendarView(model: model)
                        // Over the list it leaves the search field free.
                        .offset(x: calendar.left, y: calendar.coversList ? 54 : 12)
                        .transition(appearing)
                }
                if let link = model.styles.link, link.isReady {
                    let height = LinkFieldView.height(of: link)
                    let isWhole = model.isWholePanel
                    let block = isWhole ? 12 : place(0, 0).left
                    let bar =
                        model.search.isOpen ? FindBar.height(FindBar.layout(isWhole: isWhole, width: panel.size.width - block - 12)) : 0
                    ClickShield(isActive: { model.styles.link != nil }, onClick: { model.styles.closeLink() }).transition(.identity)
                        .accessibilityHidden(true)
                    LinkFieldView(model: model, field: link)
                        .offset(
                            // Its right edge is not further than the one of the text.
                            x: min(
                                isWhole ? block + max(0, link.line.minX - 9) : place(LinkFieldView.width, max(0, link.line.minX - 9)).left,
                                panel.size.width - 12 - LinkFieldView.width
                            ),
                            y: LinkFieldView.top(
                                for: link.line.offsetBy(
                                    dx: block,
                                    dy: (isWhole ? PreviewColumn.wholeMargin : PreviewColumn.blockTop) + bar
                                ),
                                height: height,
                                panelHeight: panel.size.height
                            )
                        )
                        .transition(appearing)
                }
                if let picker = model.picker {
                    ClickShield(isActive: { model.picker != nil }, onClick: { model.closePicker() }).transition(.identity)
                        .accessibilityHidden(true)
                    TypePickerView(model: model, picker: picker, content: model.shown?.item.text ?? "")
                        .frame(width: TypePickerView.size.width, height: min(TypePickerView.size.height, panel.size.height - 50))
                        .offset(x: place(TypePickerView.size.width, 40).left, y: 38)
                        .transition(appearing)
                }
            }
        }
        .animation(.easeOut(duration: 0.15), value: model.isCalendarOpen)
        .animation(.easeOut(duration: 0.15), value: model.picker == nil)
        .animation(.easeOut(duration: 0.15), value: model.styles.link?.isReady == true)
    }

    private var appearing: AnyTransition { reducesMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98)) }

    // MARK: Search

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 13)).foregroundStyle(Theme.textSecondary).accessibilityHidden(true)
            SearchField(
                placeholder: model.l10n("Search history…"),
                text: model.query.text,
                isFocused: model.focus == .search,
                isMain: true,
                onChange: { model.type($0) },
                onFocus: { model.focus = .search }
            )
            if model.query.text.isEmpty {
                Text(verbatim: "⌘F").font(Theme.meta).foregroundStyle(Theme.textSecondary).accessibilityHidden(true)
            } else {
                Button {
                    Task { await model.search("") }
                } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.textSecondary).frame(
                        width: 24,
                        height: 24
                    )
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
        .fieldBox(radius: .capsule(height: 34, solid: 9))
        .focusRing(model.focus == .search, radius: .capsule(height: 34, solid: 9), opacity: 0.55)
        .padding(.horizontal, 10)
        .padding(.top, 12)
    }

    /// Stays colored while dates are chosen, also when the calendar is closed.
    private var calendarButton: some View {
        let hasDays = model.selectedDays != nil
        return Button {
            Task { await model.toggleCalendar() }
        } label: {
            Image(systemName: "calendar").font(.system(size: 14))
                .foregroundStyle(hasDays ? Theme.onAccent : model.isCalendarOpen ? Theme.accent : Theme.text)
                .frame(width: 30, height: 26)
        }
        .buttonStyle(
            QuietButtonStyle(
                fill: hasDays ? PanelFill(Theme.accent) : model.isCalendarOpen ? Theme.selection : .clear,
                radius: .capsule(height: 26, solid: 7)
            )
        )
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
        .buttonStyle(QuietButtonStyle(fill: Theme.selection, radius: .capsule(height: 28)))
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
            Button {
                Task { await model.choose(nil) }
            } label: {
                Image(systemName: "xmark").font(.system(size: 10)).frame(width: 22, height: 22)
            }
            .buttonStyle(QuietButtonStyle(radius: .capsule(height: 22, solid: 6)))
            .help(Text("Reset Dates"))
            .accessibilityLabel(Text("Reset Dates"))
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .frame(height: 28)
        .background(Theme.selection, in: PanelRadius.capsule(height: 28).shape(isGlass))
    }

    // MARK: Menus

    private func openLanguageMenu() {
        let menu = ActionMenu()
        func add(_ title: String, _ filter: ClipFilter, count: Int, image: NSImage? = nil) {
            menu.add(title, isOn: model.query.filter == filter, count: count, image: image) { Task { await model.apply(filter) } }
        }
        add(model.l10n("All Code"), .kind(.code), count: model.count(of: .kind(.code)))
        menu.addItem(.separator())
        // Languages first, then settings, data and documents.
        for isFormat in [false, true] {
            let languages = ClipPresentation.languages.filter { language in
                language.isFormat == isFormat && (model.languages.contains(language) || model.query.filter == .language(language))
            }
            for language in languages {
                add(
                    ClipPresentation.name(of: language),
                    .language(language),
                    count: model.count(of: language),
                    image: ClipPresentation(.code(language)).menuImage
                )
            }
            if !languages.isEmpty { menu.addItem(.separator()) }
        }
        add(model.l10n("Language Not Detected"), .language(nil), count: model.count(of: nil))
        languageAnchor.open(menu)
    }

    private func openOtherMenu() {
        let menu = ActionMenu()
        for kind in PanelSection.otherKinds {
            menu.add(
                SidebarView.name(of: kind, model.l10n),
                isOn: model.query.filter == .kind(kind),
                count: model.counts.kinds[kind] ?? 0,
                image: ClipPresentation(ClipType(kind)).menuImage
            ) { Task { await model.apply(.kind(kind)) } }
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
                    Text(verbatim: model.l10n(title)).font(.system(size: 13, weight: .semibold))
                    if !details.isEmpty { Text(verbatim: details).font(Theme.meta).fixedSize(horizontal: false, vertical: true) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button(buttonTitle, action: action).buttonStyle(PanelButtonStyle(kind: .warning, height: 26))
        }
        .foregroundStyle(Theme.onWarning)
        .padding(10)
        .background(Theme.warning, in: .rect(cornerRadius: 9))
        .onAppear { if isProblem { Announcement.post("\(model.l10n(title)). \(details)") } }
    }

    /// The user asked for something and it did not happen. The state of the recording is not news.
    private var isProblem: Bool {
        switch banner {
        case .diskError, .readFailed, .fileUnavailable, .imageUnavailable, .copyFailed: true
        case .accessDenied, .paused, .recordingOff: false
        }
    }

    private var icon: String {
        switch banner {
        case .diskError, .readFailed, .fileUnavailable, .imageUnavailable, .copyFailed: "exclamationmark.triangle"
        case .accessDenied: "lock"
        case .paused, .recordingOff: "pause.fill"
        }
    }

    private var title: LocalizedStringResource {
        switch banner {
        case .diskError: "History wasn’t saved"
        case .readFailed: "Couldn’t read history"
        case .fileUnavailable: "File unavailable"
        case .imageUnavailable: "Image unavailable"
        case .copyFailed: "Couldn’t copy"
        case .accessDenied: "macOS restricted clipboard access"
        case .paused: "Recording is paused"
        case .recordingOff: "Recording is off"
        }
    }

    private var details: String {
        switch banner {
        case .diskError: model.l10n("Couldn’t write to disk. The database is unchanged.")
        case .readFailed: model.l10n("The database is unchanged.")
        case .imageUnavailable: model.l10n("Its copy in the history is missing or damaged. The clipboard is unchanged.")
        case .fileUnavailable: model.l10n("It was moved or deleted. The clipboard is unchanged.")
        case .copyFailed: model.l10n("Try again.")
        case .accessDenied: model.l10n("New copies don’t reach the history.")
        case .paused(let until): model.l10n.pauseDetails(until: until, now: model.now, hasItems: !model.list.historyIsEmpty)
        case .recordingOff: model.l10n.pauseDetails(until: nil, now: model.now, hasItems: !model.list.historyIsEmpty)
        }
    }

    private var buttonTitle: LocalizedStringKey {
        switch banner {
        case .diskError, .readFailed: "Try Again"
        case .fileUnavailable, .imageUnavailable, .copyFailed: "OK"
        case .accessDenied: "Open System Settings"
        case .paused: "Resume"
        case .recordingOff: "Turn On"
        }
    }

    private func action() {
        switch banner {
        case .diskError, .readFailed: Task { await model.retry() }
        case .fileUnavailable, .imageUnavailable, .copyFailed: model.copyProblem = nil
        case .accessDenied: AccessDeniedView.openSettings()
        case .paused, .recordingOff: model.resume()
        }
    }
}
