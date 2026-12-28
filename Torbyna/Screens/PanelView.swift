import SwiftUI
import TorbynaCore

/// The panel root: the history or the settings, and an editor or a question on top of them.
struct PanelView: View {
    let model: PanelModel
    var hasGlass = PanelGlass.isAvailable

    var body: some View {
        Group {
            if let section = model.settingsSection { SettingsScreen(model: model, section: section) } else { MainScreen(model: model) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .disabled(model.isCovered)
        .environment(\.isCovered, model.isCovered)
        .accessibilityHidden(model.isCovered)
        .overlay { PanelBox(model: model) }
        .environment(\.locale, model.l10n.locale)
        .font(Theme.body)
        .foregroundStyle(Theme.text)
        // On the glass this is a veil: without it a dark window behind a light panel would take the contrast of the text.
        .background(Theme.background)
        .readingGlass(isAvailable: hasGlass)
    }
}

struct MainScreen: View {
    let model: PanelModel

    var body: some View {
        switch model.content {
        case .firstRun: message { FirstRunView(model: model) }
        case .openFailed: message { OpenFailedView(model: model) }
        case .accessDenied: message { AccessDeniedView(model: model) }
        case .emptyHistory, .noMatches, .list: HistoryView(model: model)
        }
    }

    /// The whole panel without the columns. The settings stay reachable.
    private func message(@ViewBuilder _ content: () -> some View) -> some View {
        content().overlay(alignment: .topTrailing) {
            Button {
                model.openSettings()
            } label: {
                Label("Settings", systemImage: "slider.horizontal.3").labelStyle(HeaderLabelStyle())
            }
            .buttonStyle(QuietButtonStyle())
            .padding(.trailing, 12)
            .padding(.top, 10)
        }
    }
}

private struct HeaderLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 7) {
            configuration.icon.font(.system(size: 12))
            configuration.title.font(.system(size: 13))
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
    }
}
