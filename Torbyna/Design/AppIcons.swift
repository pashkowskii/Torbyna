import AppKit
import SwiftUI

/// Icons of the apps that items were copied from. macOS finds them by the bundle identifier.
@MainActor
enum AppIcons {
    private static var icons: [String: NSImage] = [:]
    /// Apps that are not on this Mac. They are looked for again at the next opening of the panel.
    private static var missing: Set<String> = []

    /// `nil` if the app is unknown or deleted. Then only its name is shown.
    static func icon(of bundleID: String?) -> NSImage? {
        guard let bundleID, !missing.contains(bundleID) else { return nil }
        if let icon = icons[bundleID] { return icon }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
              let icon = NSWorkspace.shared.icon(forFile: url.path).copy() as? NSImage else {
            missing.insert(bundleID)
            return nil
        }
        // The size in menus. Views set their own.
        icon.size = NSSize(width: 16, height: 16)
        icons[bundleID] = icon
        return icon
    }

    static func forgetMissing() { missing = [] }
}

/// A small icon before the name of the app. Takes no space if there is none.
struct AppIcon: View {
    let bundleID: String?

    var body: some View {
        if let icon = AppIcons.icon(of: bundleID) {
            Image(nsImage: icon).resizable().interpolation(.high)
                .frame(width: 14, height: 14)
                .padding(.trailing, 4)
                .accessibilityHidden(true)
        }
    }
}
