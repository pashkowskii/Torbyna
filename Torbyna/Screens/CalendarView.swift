import SwiftUI
import TorbynaCore

/// Quick choices and one month on top of the preview. The list changes at once.
struct CalendarView: View {
    let model: PanelModel

    static let width: CGFloat = 377
    private static let rowHeight: CGFloat = 33
    private static let radius: CGFloat = 9

    @State private var hovered: Date?
    @State private var pressed: Date?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            presets.frame(width: 122)
            VStack(spacing: 0) {
                header
                weekdays.padding(.top, 6)
                grid
            }
        }
        .padding(12)
        .frame(width: Self.width)
        .popup()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Calendar"))
    }

    // MARK: Quick choices

    private var presets: some View {
        VStack(spacing: 1) {
            preset("All Time", isOn: model.selectedDays == nil) { await model.choose(nil) }
            ForEach(DayPreset.allCases, id: \.self) { option in
                let days = option.selection(today: model.today, calendar: model.calendar)
                preset(title(option), isOn: model.selectedDays.map { $0.first == days.first && $0.last == days.last } ?? false) {
                    await model.choose(option)
                }
            }
        }
    }

    private func title(_ preset: DayPreset) -> LocalizedStringKey {
        switch preset {
        case .today: "Today"
        case .yesterday: "Yesterday"
        case .lastSevenDays: "Last 7 Days"
        case .thisMonth: "This Month"
        case .lastMonth: "Last Month"
        }
    }

    private func preset(_ title: LocalizedStringKey, isOn: Bool, action: @escaping () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            Text(title).font(.system(size: 13, weight: isOn ? .semibold : .regular))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
        }
        .buttonStyle(QuietButtonStyle(fill: isOn ? Theme.selection : .clear))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    // MARK: Month

    private var header: some View {
        HStack(spacing: 2) {
            Text(verbatim: model.l10n.month(model.month, calendar: model.calendar))
                .font(.system(size: 13, weight: .semibold)).padding(.leading, 14).accessibilityAddTraits(.isHeader)
            Spacer()
            arrow("chevron.left", "Previous Month", isShown: model.canShowPreviousMonth, offset: -1)
            arrow("chevron.right", "Next Month", isShown: model.canShowNextMonth, offset: 1)
        }
        .frame(height: 26)
    }

    private func arrow(_ symbol: String, _ label: LocalizedStringKey, isShown: Bool, offset: Int) -> some View {
        Button {
            Task { await model.showMonth(offset) }
        } label: {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).frame(width: 28, height: 26)
        }
        .buttonStyle(QuietButtonStyle(radius: 7))
        .accessibilityLabel(Text(label))
        .opacity(isShown ? 1 : 0)
        .disabled(!isShown)
        .accessibilityHidden(!isShown)
    }

    private var weekdays: some View {
        HStack(spacing: 0) {
            ForEach(Array(model.l10n.weekdays(model.calendar).enumerated()), id: \.offset) { _, name in
                Text(verbatim: name).font(.system(size: 11)).foregroundStyle(Theme.textSecondary).frame(maxWidth: .infinity)
            }
        }
        .frame(height: 18)
        .accessibilityHidden(true)
    }

    private var grid: some View {
        let month = MonthGrid(month: model.month, calendar: model.calendar)
        return GeometryReader { proxy in
            let width = proxy.size.width / 7
            VStack(spacing: 0) {
                ForEach(0..<month.rows, id: \.self) { row in
                    HStack(spacing: 0) {
                        ForEach(0..<7, id: \.self) { column in
                            Group { if let day = month.day(row: row, column: column) { button(day) } else { Color.clear } }
                                .frame(width: width, height: Self.rowHeight)
                        }
                    }
                }
            }
            .overlay {
                DayMouseArea { point in
                    let day = month.day(row: Int((point.y / Self.rowHeight).rounded(.down)), column: Int((point.x / width).rounded(.down)))
                    return day.flatMap { $0 <= model.today ? $0 : nil }
                } onClick: { day, extending in
                    Task { await model.chooseDay(day, extending: extending) }
                } onDrag: { days in
                    Task { await model.choose(days) }
                } onPress: {
                    pressed = $0
                }
                .accessibilityHidden(true)
            }
        }
        .frame(height: CGFloat(month.rows) * Self.rowHeight)
    }

    // MARK: Day

    /// The action alone would make a button out of a day that is still to come.
    @ViewBuilder private func button(_ day: Date) -> some View {
        if day > model.today { cell(day) } else { cell(day).accessibilityAction { Task { await model.chooseDay(day) } } }
    }

    private func cell(_ day: Date) -> some View {
        let count = model.dayCounts[day] ?? 0
        let days = model.selectedDays
        let isEdge = days?.first == day || days?.last == day
        let isInside = days?.contains(day) == true
        let date = model.l10n.date(day, now: model.now, calendar: model.calendar)
        let items = model.l10n.itemCount(count)
        // Nothing can be there yet, and a click does nothing.
        let isFuture = day > model.today
        return VStack(spacing: 2) {
            Text(verbatim: model.calendar.component(.day, from: day).formatted(.number.locale(model.l10n.locale)))
                .font(.system(size: 13, weight: day == model.today ? .bold : count > 0 ? .semibold : .regular))
                .monospacedDigit()
            HStack(spacing: 2) {
                ForEach(0..<Self.dots(count), id: \.self) { _ in Circle().frame(width: 3, height: 3) }
            }
            .foregroundStyle(isEdge ? Theme.onAccent : Theme.accent)
            .frame(height: 3)
        }
        .foregroundStyle(isEdge ? Theme.onAccent : count > 0 ? Theme.text : Theme.textSecondary.opacity(0.6))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if isInside, days?.isOneDay == false {
                // The band joins the days between the edges.
                Rectangle().fill(Theme.selection)
                    .clipShape(
                        .rect(
                            topLeadingRadius: days?.first == day ? Self.radius : 0,
                            bottomLeadingRadius: days?.first == day ? Self.radius : 0,
                            bottomTrailingRadius: days?.last == day ? Self.radius : 0,
                            topTrailingRadius: days?.last == day ? Self.radius : 0
                        )
                    )
            }
            if isEdge {
                RoundedRectangle(cornerRadius: Self.radius).fill(Theme.accent)
            } else if count > 0, pressed == day {
                RoundedRectangle(cornerRadius: Self.radius).fill(Theme.selection)
            } else if count > 0, hovered == day {
                RoundedRectangle(cornerRadius: Self.radius).fill(Theme.hover)
            }
            if day == model.today, !isEdge { RoundedRectangle(cornerRadius: Self.radius).strokeBorder(Theme.textSecondary, lineWidth: 1.5) }
        }
        .overlay {
            if model.focus == .calendar, model.dayCursor == day {
                RoundedRectangle(cornerRadius: Self.radius).inset(by: isEdge ? 2 : 0).strokeBorder(
                    isEdge ? Theme.onAccent : Theme.accent,
                    lineWidth: 2
                )
            }
        }
        .padding(.vertical, 1)
        .onHover { if $0 { hovered = day } else if hovered == day { hovered = nil } }
        .help(Text(verbatim: isFuture ? "" : items))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: isFuture ? date : "\(date), \(items)"))
        .accessibilityAddTraits(isFuture ? [] : isInside ? [.isButton, .isSelected] : .isButton)
    }

    /// One dot for a few items, three for many.
    static func dots(_ count: Int) -> Int { count == 0 ? 0 : count < 4 ? 1 : count < 8 ? 2 : 3 }
}
