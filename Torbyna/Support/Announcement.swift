import AppKit

/// What VoiceOver says at once, wherever its cursor is.
@MainActor enum Announcement {
    /// Tests listen here.
    static var post: (String) -> Void = { text in
        NSAccessibility.post(
            element: NSApp as Any,
            notification: .announcementRequested,
            userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue]
        )
    }
}
