import SwiftUI
import TorbynaCore

/// Pictures side by side with their names. A click enlarges one.
struct PictureGrid<Element, Caption: View>: View {
    let model: PanelModel
    let elements: [Element]
    let tile: (Element) -> ImageTile
    @ViewBuilder let caption: (Element) -> Caption

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 12, alignment: .top)], spacing: 14) {
                ForEach(Array(elements.enumerated()), id: \.offset) { _, element in
                    VStack(alignment: .leading, spacing: 6) {
                        TileButton(model: model, tile: tile(element)).aspectRatio(1.6, contentMode: .fit)
                        caption(element).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityHint(Text("Enlarge"))
                }
            }
            .padding(14)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

private struct TileButton: View {
    let model: PanelModel
    let tile: ImageTile
    @State private var isHovered = false

    var body: some View {
        Button {
            model.enlarge(tile)
        } label: {
            TileImage(model: model, tile: tile, maxPixelSize: 640)
                .clipShape(.rect(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(isHovered ? Theme.accent : Theme.line) }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

/// Fills its place. Until the picture is ready and if it cannot be opened there is only the sign.
struct TileImage: View {
    let model: PanelModel
    let tile: ImageTile
    let maxPixelSize: Int
    @State private var image: CGImage?
    @State private var isMissing = false

    var body: some View {
        Theme.line
            .overlay {
                if let image {
                    GeometryReader { place in picture(image, in: place.size).frame(width: place.size.width, height: place.size.height) }
                } else if isMissing {
                    Image(systemName: "photo").font(.system(size: 14)).foregroundStyle(Theme.textSecondary)
                }
            }
            .clipped()
            .task(id: ShownTile(tile, model)) {
                let new = await model.image(tile, maxPixelSize: maxPixelSize)
                if !Task.isCancelled { (image, isMissing) = (new, new == nil) }
            }
    }

    /// A photo loses a little at its edges. A screenshot or a tall poster would lose too much, so it is shown whole.
    @ViewBuilder private func picture(_ image: CGImage, in place: CGSize) -> some View {
        let shape = CGFloat(image.width) / CGFloat(max(image.height, 1))
        let frame = place.width / max(place.height, 1)
        let picture = Image(decorative: image, scale: 1).resizable()
        if min(shape, frame) / max(shape, frame) > 0.8 {
            picture.scaledToFill().onPaper(image)
        } else {
            picture.aspectRatio(shape, contentMode: .fit).onPaper(image).frame(
                maxWidth: CGFloat(image.width),
                maxHeight: CGFloat(image.height)
            )
        }
    }
}

/// A picture has to be drawn again when it hides other parts.
private struct ShownTile: Hashable {
    let tile: ImageTile
    let isHidden: Bool

    @MainActor init(_ tile: ImageTile, _ model: PanelModel) { (self.tile, isHidden) = (tile, model.hidesImageParts) }
}

extension CGImage {
    /// Drawings are made for white pages: black lines would disappear on the dark panel.
    var isSeeThrough: Bool { ![.none, .noneSkipFirst, .noneSkipLast].contains(alphaInfo) }
}

extension View {
    /// White under a see-through picture, in both themes
    func onPaper(_ image: CGImage) -> some View { background(image.isSeeThrough ? .white : .clear) }
}

/// A picture in its own shape, not larger than twice its size.
private struct WholePicture: View {
    let image: CGImage
    var growth: CGFloat = 1

    var body: some View {
        Image(decorative: image, scale: 1).resizable()
            .aspectRatio(CGFloat(image.width) / CGFloat(max(image.height, 1)), contentMode: .fit)
            .onPaper(image)
            .frame(maxWidth: CGFloat(image.width) * growth, maxHeight: CGFloat(image.height) * growth)
            .clipShape(.rect(cornerRadius: 6))
    }
}

/// An image or a file on the whole panel. A click anywhere returns to the columns.
struct EnlargedTile: View {
    let model: PanelModel
    let tile: ImageTile
    @State private var image: CGImage?
    @State private var isMissing = false

    var body: some View {
        Group {
            if let image {
                WholePicture(image: image, growth: 2).padding(10)
            } else if isMissing {
                Text(tile.position == nil ? "Image unavailable" : "File unavailable").foregroundStyle(Theme.textSecondary)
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
        .task(id: ShownTile(tile, model)) {
            let new = await model.image(tile, maxPixelSize: 2048)
            if !Task.isCancelled { (image, isMissing) = (new, new == nil) }
        }
    }
}

struct EnlargeButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 12, weight: .medium)).frame(width: 32, height: 28)
        }
        .buttonStyle(QuietButtonStyle(radius: 8))
        .fieldBox(radius: 8, fill: Theme.popup)
        .padding(8)
        .help(Text("Enlarge"))
        .accessibilityLabel(Text("Enlarge"))
    }
}

// MARK: Files

struct ShownFile {
    let url: URL
    /// `nil` if the file is not a picture.
    let tile: ImageTile?
    /// The place of the item among several chosen ones, for its first file.
    var number: Int?

    /// The files of one item, or of several chosen ones.
    static func files(of items: [ClipItem], isNumbered: Bool) -> [ShownFile] {
        items.enumerated().flatMap { place, item -> [ShownFile] in
            guard case .files(let urls) = item.content else { return [] }
            return urls.enumerated().map { index, url in
                ShownFile(
                    url: url,
                    tile: item.filePictures[index].map { ImageTile(id: item.id, position: index, areas: $0) },
                    number: isNumbered && index == 0 ? place + 1 : nil
                )
            }
        }
    }
}

/// Pictures are shown as pictures, other files as a list.
struct FilesPreview: View {
    let model: PanelModel
    let files: [ShownFile]

    var body: some View {
        if files.contains(where: { $0.tile == nil }) {
            FileList(model: model, files: files)
        } else if files.count == 1, let file = files.first, let tile = file.tile {
            FilePicture(model: model, file: file, tile: tile).id(tile.id)
        } else {
            PictureGrid(model: model, elements: files, tile: { $0.tile! }) { file in
                HStack(spacing: 6) {
                    if let number = file.number { PartNumber(number: number, width: 0) }
                    if model.hidesImageParts, file.tile?.areas.isEmpty == false {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.textSecondary)
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        FileName(url: file.url, words: model.foundWords, size: 12.5)
                        Group {
                            switch model.sizes.known[file.url] {
                            case .missing: Text("File unavailable").foregroundStyle(Theme.danger)
                            case .bytes(let count): Text(verbatim: model.l10n.byteCount(count)).foregroundStyle(Theme.textSecondary)
                            // The place is kept, so that the pictures below do not move.
                            case .unknown, nil: Text(verbatim: " ")
                            }
                        }
                        .font(.system(size: 12)).lineLimit(1)
                    }
                }
                .help(Text(verbatim: file.folder))
            }
        }
    }
}

extension ShownFile {
    fileprivate var folder: String { (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath }
}

private struct FileName: View {
    let url: URL
    let words: FoundWords
    let size: CGFloat

    var body: some View {
        MarkedText(text: url.lastPathComponent, secrets: [], words: words, font: .systemFont(ofSize: size, weight: .semibold)).lineLimit(1)
            .truncationMode(.middle)
    }
}

/// The name, the size and the folder
private struct FileLine: View {
    let model: PanelModel
    let file: ShownFile
    /// The size of the only file is in the header.
    let hasSize: Bool

    var body: some View {
        let size = model.sizes.known[file.url]
        VStack(alignment: .leading, spacing: 2) {
            FileName(url: file.url, words: model.foundWords, size: 14)
            Group {
                if size == .missing {
                    Text("File unavailable").foregroundStyle(Theme.danger)
                } else {
                    HStack(spacing: 0) {
                        if hasSize, case .bytes(let count) = size { Text(verbatim: model.l10n.byteCount(count) + " · ").fixedSize() }
                        Text(verbatim: file.folder).truncationMode(.middle)
                    }
                }
            }
            .font(Theme.meta).foregroundStyle(Theme.textSecondary).lineLimit(1)
        }
    }
}

private struct FileList: View {
    let model: PanelModel
    let files: [ShownFile]

    var body: some View {
        let isNumbered = files.contains { $0.number != nil }
        let hasPictures = files.contains { $0.tile != nil }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(Array(files.enumerated()), id: \.offset) { _, file in
                    HStack(spacing: 12) {
                        if isNumbered { PartNumber(number: file.number) }
                        if let tile = file.tile {
                            Button {
                                model.enlarge(tile)
                            } label: {
                                TileImage(model: model, tile: tile, maxPixelSize: 160)
                                    .frame(width: 44, height: 32)
                                    .clipShape(.rect(cornerRadius: 6))
                                    .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.line) }.contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .help(Text("Enlarge"))
                        } else {
                            ClipIcon(type: ClipType(.file), fileNames: [file.url.lastPathComponent]).frame(width: hasPictures ? 44 : 32)
                        }
                        FileLine(model: model, file: file, hasSize: files.count > 1)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(14)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

/// The only copied file is a picture.
private struct FilePicture: View {
    let model: PanelModel
    let file: ShownFile
    let tile: ImageTile
    @State private var image: CGImage?
    @State private var isMissing = false

    var body: some View {
        Group {
            if isMissing {
                FileList(model: model, files: [ShownFile(url: file.url, tile: nil)])
            } else {
                VStack(spacing: 0) {
                    Group {
                        if let image {
                            Button {
                                model.enlarge(tile)
                            } label: {
                                WholePicture(image: image).contentShape(.rect)
                            }.buttonStyle(.plain).accessibilityLabel(Text("Enlarge"))
                        } else {
                            Color.clear
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .topTrailing) {
                        if image != nil { EnlargeButton { model.enlarge(tile) }.accessibilityHidden(true) }
                    }
                    FileLine(model: model, file: file, hasSize: false).frame(maxWidth: .infinity, alignment: .leading).padding(
                        .horizontal,
                        14
                    ).padding(.bottom, 12)
                }
            }
        }
        .task(id: ShownTile(tile, model)) {
            let new = await model.image(tile, maxPixelSize: 2000)
            if !Task.isCancelled { (image, isMissing) = (new, new == nil) }
        }
    }
}
