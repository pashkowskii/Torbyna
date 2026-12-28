import SwiftUI
import TorbynaCore

/// The image of the preview on the whole panel. A click anywhere returns to the columns.
struct EnlargedImage: View {
    let model: PanelModel
    let item: ClipItem
    let info: ImageInfo

    var body: some View {
        ImagePreview(model: model, id: item.id, info: info, areas: item.hiddenAreas, isHidden: model.hidesImageParts)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay { ClickShield(isActive: { model.isImageEnlarged }, onClick: { model.closeImage() }).accessibilityHidden(true) }
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(Text("Standard View"))
            .accessibilityAction { model.closeImage() }
    }
}

/// A picture of a formatted text on the whole panel
struct EnlargedPicture: View {
    let model: PanelModel
    let key: String
    @State private var image: (id: HiddenPicture, image: CGImage)?

    private struct HiddenPicture: Equatable { let key: String, areas: [ImageArea] }

    var body: some View {
        let facts = model.shownPictures.facts[key]
        let id = HiddenPicture(key: key, areas: model.hidesImageParts ? facts?.secretAreas ?? [] : [])
        Group {
            if let image, image.id == id, let facts {
                Image(decorative: image.image, scale: 1).resizable()
                    .aspectRatio(facts.width / facts.height, contentMode: .fit)
                    .background(.white)
                    // Small ones get larger, but do not fall apart into dots.
                    .frame(maxWidth: facts.width * 2, maxHeight: facts.height * 2)
                    .clipShape(.rect(cornerRadius: 6))
                    .padding(10)
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay { ClickShield(isActive: { model.isImageEnlarged }, onClick: { model.closeImage() }).accessibilityHidden(true) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Image"))
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(Text("Standard View"))
        .accessibilityAction { model.closeImage() }
        .task(id: id) {
            guard let new = await model.picture(key, maxPixelSize: 2048), !Task.isCancelled else { return }
            image = (id, new)
        }
    }
}
