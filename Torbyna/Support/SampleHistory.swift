#if DEBUG
    import Foundation
    import TorbynaCore

    /// Made-up items for the debug menu and the debug history.
    enum SampleHistory {
        static func items(now: Date = Date(), calendar: Calendar = .current) -> [ClipItem] {
            let today = calendar.startOfDay(for: now)
            func ago(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }
            func day(_ days: Int, _ hour: Int, _ minute: Int) -> Date {
                let date = calendar.date(byAdding: .day, value: -days, to: today)!
                return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date)!
            }
            func item(_ content: String, _ type: ClipType, _ source: String?, _ date: Date, pinned: Bool = false) -> ClipItem {
                ClipItem(content: .text(content), type: type, sourceName: source, lastCopiedAt: date, pinnedAt: pinned ? date : nil)
            }
            return [
                item("docker compose up -d", ClipType(.command), "Terminal", day(3, 11, 20), pinned: true),
                item(goSample, .code(.go), "GoLand", ago(0)),
                item(#"{"id": 128, "status": "active"}"#, ClipType(.json), "GoLand", ago(1)),
                item("https://example.org/pull/42", ClipType(.url), "Browser", ago(2)),
                item("interface Deal { id: number }", .code(.typescript), "GoLand", ago(4)),
                item("I’m still working on change history", ClipType(.text), "Slack", ago(8)),
                item("SELECT id FROM deals;", .code(.sql), "GoLand", day(1, 18, 40)),
                item("class Deal < ApplicationRecord\nend", .code(.ruby), "GoLand", day(1, 17, 12)),
                item("const x = 42;", .code(nil), "GoLand", day(1, 16, 5)),
                item("dev@example.org", ClipType(.email), "Mail", day(1, 12, 30)),
                item("550e8400-e29b-41d4-a716-446655440000", ClipType(.uuid), nil, day(4, 15, 0)),
                item("#8B5CF6", ClipType(.color), "Browser", day(4, 14, 45))
            ]
        }

        /// Edge cases: long lines, a long app name, every type, many items.
        static func stressItems(now: Date = Date()) -> [ClipItem] {
            let long = String(repeating: "a very long line without a single break ", count: 40)
            var items = [
                ClipItem(
                    content: .text(long),
                    type: ClipType(.text),
                    sourceName: "An app with an extraordinarily long name that does not fit into a list row at all",
                    lastCopiedAt: now
                ),
                ClipItem(
                    content: .text(String(repeating: "x", count: 4000)),
                    type: .code(.typescript),
                    sourceName: "Another app with a very long name that checks how truncation behaves in a row",
                    lastCopiedAt: now.addingTimeInterval(-90)
                ),
                ClipItem(
                    content: .text("\n\n\t\tindentation and empty lines at the start\n\tsecond line\n"),
                    type: ClipType(.text),
                    lastCopiedAt: now.addingTimeInterval(-120)
                )
            ]
            for (index, type) in ClipType.allOptions.enumerated() {
                items.append(
                    ClipItem(
                        content: .text(type.kind == .color ? "#0A5" : "Example \(index + 1)"),
                        type: type,
                        sourceName: "Test",
                        lastCopiedAt: now.addingTimeInterval(-200 - Double(index) * 60)
                    )
                )
            }
            for index in 0..<120 {
                items.append(
                    ClipItem(
                        content: .text("Item number \(index + 1)"),
                        type: ClipType(.text),
                        sourceName: "Test",
                        lastCopiedAt: now.addingTimeInterval(-90_000 - Double(index) * 3600)
                    )
                )
            }
            return items
        }

        private static let goSample = """
            func ListDealHistory(ctx context.Context) ([]DealEvent, error) {
            \trows, err := db.QueryContext(ctx, listDealHistorySQL)
            \tif err != nil {
            \t\treturn nil, err
            \t}
            \tdefer rows.Close()

            \tvar events []DealEvent
            \tfor rows.Next() {
            \t\tvar e DealEvent
            \t\tif err := rows.Scan(&e.ID, &e.Status); err != nil {
            \t\t\treturn nil, err
            \t\t}
            \t\tevents = append(events, e)
            \t}
            \treturn events, rows.Err()
            }
            """
    }
#endif
