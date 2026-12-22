import Foundation
@testable import TorbynaCore

/// Made-up data: 22 December 2026, 12:00 Kyiv time.
let kyiv: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Kyiv")!
    return calendar
}()
let noon = kyiv.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 12))!

func makeItem(
    _ content: String,
    _ type: ClipType = ClipType(.text),
    minutesAgo: Double = 0,
    source: String? = nil,
    pinnedMinutesAgo: Double? = nil
) -> ClipItem {
    ClipItem(
        content: content,
        detectedType: type,
        sourceName: source,
        lastCopiedAt: noon.addingTimeInterval(-minutesAgo * 60),
        pinnedAt: pinnedMinutesAgo.map { noon.addingTimeInterval(-$0 * 60) }
    )
}

func summaries(_ items: ClipItem...) -> [ClipSummary] { items.map(ClipSummary.init) }
