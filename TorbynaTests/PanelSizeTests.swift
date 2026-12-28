import Foundation
import Testing

@testable import Torbyna

@MainActor
struct PanelSizeTests {
    @Test func thePanelFitsASmallScreen() {
        #expect(PanelController.size(on: NSSize(width: 1512, height: 950)) == NSSize(width: 880, height: 560))
        #expect(PanelController.size(on: NSSize(width: 912, height: 590)) == NSSize(width: 880, height: 560))
        #expect(PanelController.size(on: NSSize(width: 800, height: 500)) == NSSize(width: 768, height: 470))
        #expect(PanelController.size(on: NSSize(width: 640, height: 480)) == NSSize(width: 720, height: 450))
    }

    @Test(arguments: [false, true]) func theCalendarIsNextToTheSearchField(isGlass: Bool) {
        for isCollapsed in [false, true] {
            let place = HistoryView.overlayLeft(width: CalendarView.width, panelWidth: 880, isCollapsed: isCollapsed, isGlass: isGlass)
            #expect(!place.coversList)
            #expect(place.left + CalendarView.width <= 880 - 8)
        }
    }

    @Test(arguments: [false, true]) func theCalendarStaysInANarrowPanel(isGlass: Bool) {
        let place = HistoryView.overlayLeft(width: CalendarView.width, panelWidth: 720, isCollapsed: true, isGlass: isGlass)
        #expect(place.coversList)
        #expect(place.left >= SidebarView.room(isCollapsed: true, isGlass: isGlass))
        #expect(place.left == 720 - 8 - CalendarView.width)
    }
}
