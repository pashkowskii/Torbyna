import TorbynaCore
import SwiftUI

/// The image of the preview on the whole panel. A click anywhere returns to the columns.
struct EnlargedImage: View {
    let model: PanelModel
    let item: ClipItem
    let info: ImageInfo

    var body: some View {
        ImagePreview(model: model, id: item.id, info: info, areas: item.hiddenAreas, isHidden: model.hidesImageParts)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
            .overlay { ClickShield(isActive: { model.isImageEnlarged }, onClick: { model.closeImage() }).accessibilityHidden(true) }
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(Text("Standard View"))
            .accessibilityAction { model.closeImage() }
    }
}
