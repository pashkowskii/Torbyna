import TorbynaCore
import SwiftUI

/// The panel root: the list or a screen on top of it.
struct PanelView: View {
    let model: PanelModel

    var body: some View {
        Group {
            switch model.screens.last {
            case .preview: if let item = model.openedItem { PreviewScreen(model: model, item: item) }
            case .changeType: if let item = model.openedItem { ChangeTypeScreen(model: model, item: item) }
            case .settings: SettingsScreen(model: model)
            case .organizer: OrganizerScreen(model: model)
            case .tagEditor(let tag, let itemID): TagEditor(model: model, tag: tag, itemID: itemID).id(tag.id)
            case .collectionEditor(let collection): CollectionEditor(model: model, collection: collection).id(collection.id)
            case nil: MainScreen(model: model)
            }
        }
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
        VStack(spacing: 0) {
            header
            switch model.content {
            case .firstRun: FirstRunView(model: model)
            case .openFailed: OpenFailedView(model: model)
            case .accessDenied: AccessDeniedView(model: model)
            case .emptyHistory, .noMatches, .list: HistoryView(model: model)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 20) {
            Text(verbatim: "Torbyna").font(.system(size: 14, weight: .semibold))
            Spacer()
            if showsPause { PauseButton(model: model) }
            Button { Task { await model.open(.settings) } } label: {
                Label("Settings", systemImage: "slider.horizontal.3").labelStyle(HeaderLabelStyle())
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 16)
        .padding(.trailing, 20)
        .frame(height: 44)
    }

    private var showsPause: Bool {
        switch model.content {
        case .firstRun, .openFailed, .accessDenied: false
        case .emptyHistory, .noMatches, .list: model.recording == .on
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

private struct PauseButton: View {
    let model: PanelModel
    @State private var anchor = MenuAnchor()

    var body: some View {
        Button {
            anchor.open(
                ActionMenu()
                    .add(model.l10n("For 15 Minutes")) { model.pause(.fifteenMinutes) }
                    .add(model.l10n("For 1 Hour")) { model.pause(.oneHour) }
                    .add(model.l10n("Until Resumed")) { model.pause(.untilResumed) }
            )
        } label: {
            Label("Pause", systemImage: "pause.fill").labelStyle(HeaderLabelStyle())
        }
        .buttonStyle(.plain)
        .background(MenuAnchorView(anchor: anchor))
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
