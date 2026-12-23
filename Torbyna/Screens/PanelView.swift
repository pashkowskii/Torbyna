import TorbynaCore
import SwiftUI

/// The panel root: the list or a screen on top of it.
struct PanelView: View {
    let model: PanelModel

    var body: some View {
        Group {
            switch model.screens.last {
            case .changeType: if let item = model.shown?.item { ChangeTypeScreen(model: model, item: item) }
            case .settings: SettingsScreen(model: model)
            case .organizer: OrganizerScreen(model: model)
            case .tagEditor(let tag, let itemID): TagEditor(model: model, tag: tag, itemID: itemID).id(tag.id)
            case .collectionEditor(let collection): CollectionEditor(model: model, collection: collection).id(collection.id)
            case nil: MainScreen(model: model)
            }
        }
        // The other screens still have their old width.
        .frame(maxWidth: model.screens.isEmpty ? .infinity : 620)
        .environment(\.locale, model.l10n.locale)
        .font(Theme.body)
        .foregroundStyle(Theme.text)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.background.ignoresSafeArea())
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
            Button { Task { await model.open(.settings) } } label: {
                Label("Settings", systemImage: "slider.horizontal.3").labelStyle(HeaderLabelStyle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, 20)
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
        .frame(height: 28)
        .contentShape(.rect)
    }
}

/// The "Back" bar with the screen title.
struct ScreenHeader: View {
    let title: LocalizedStringKey
    let onBack: () -> Void

    var body: some View {
        ZStack {
            Text(title).font(.system(size: 14, weight: .semibold))
            HStack {
                Button(action: onBack) {
                    Label("Back", systemImage: "chevron.left").labelStyle(BackLabelStyle())
                }
                .buttonStyle(.plain)
                Spacer()
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 49)
        .overlay(alignment: .bottom) { Theme.line.frame(height: 1) }
    }

    private struct BackLabelStyle: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 7) {
                configuration.icon.font(.system(size: 12, weight: .semibold))
                configuration.title
            }
            .foregroundStyle(Theme.accent)
            .frame(height: 28)
            .contentShape(.rect)
        }
    }
}
