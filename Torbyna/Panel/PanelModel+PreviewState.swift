import Foundation
import TorbynaCore

extension PanelModel {
    /// What stands under the text about its pictures
    enum PicturesNote { case offer, loading, failed }
    var picturesNote: PicturesNote? {
        guard shownPictures.hasMissing else { return nil }
        let ids = shownGroup?.ids ?? shown.map { [$0.item.id] } ?? []
        if let picturesAsked, picturesAsked.ids == ids { return picturesAsked.isLoading ? .loading : .failed }
        let isConcealed = shownGroup?.items.contains(where: \.isConcealed) ?? shown?.item.isConcealed ?? false
        return settings.loadsPictures && !isConcealed ? nil : .offer
    }

    /// What the user should know about an edited text
    struct Edited: Equatable {
        /// Recording is on, so the result will be a new item.
        var isSaved = true
        var losesMacros = false, losesPrivateData = false, mayChangeFonts = false
    }

    /// What the line at the bottom of the preview says, in its order
    enum PreviewState: Equatable {
        case edited(Edited)
        case passwords(isShown: Bool)
        case pictures(PicturesNote)
        case tooLarge
    }

    var previewStates: [PreviewState] {
        var states: [PreviewState] = []
        var hasSecrets = false
        var isTooLarge = false
        var hasPictures = false
        if let group = shownGroup {
            switch group.result {
            case .text(let joined, let formatting):
                hasPictures = formatting != .none
                hasSecrets = !joined.secrets.isEmpty || hasPictures && group.pictures.hasSecrets
                isTooLarge = formatting == .tooLarge
            case .files, .images: hasSecrets = group.hasHiddenParts
            case .mixed: break
            }
        } else if let shown {
            if let draft = styledDraft {
                states.append(
                    .edited(
                        Edited(
                            isSaved: recording == .on,
                            losesMacros: draft.losesMacros,
                            losesPrivateData: draft.losesPrivateData,
                            mayChangeFonts: draft.isWrittenAnew
                        )
                    )
                )
            } else if drafts[shown.item.id] != nil {
                states.append(.edited(Edited(isSaved: recording == .on)))
            }
            hasPictures = showsFormatting
            hasSecrets =
                styledDraft.map { $0.hasSecrets || hasPictures && shown.pictures.hasSecrets } ?? shown.hasSecrets(withStyles: hasPictures)
                || foundLine?.secrets.isEmpty == false
            isTooLarge = formatting == .tooLarge
        }
        if settings.hidesSecrets, hasSecrets { states.append(.passwords(isShown: showsSecrets)) }
        if hasPictures, let picturesNote { states.append(.pictures(picturesNote)) }
        if isTooLarge { states.append(.tooLarge) }
        return states
    }

    /// The line of a file that the search found, the same as in the list. The text of a single picture is shown whole.
    var foundLine: (text: String, secrets: [NSRange])? {
        guard let item = shown?.item, case .files = item.content, item.imageText == nil,
            let row = list.items.first(where: { $0.id == item.id }), let line = row.fileMatch
        else { return nil }
        return (line, row.secrets)
    }
}
