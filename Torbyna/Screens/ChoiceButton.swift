import SwiftUI

/// A button that shows the selected value and opens a menu of options.
struct ChoiceButton<Value: Hashable>: View {
    let label: LocalizedStringKey
    let options: [Value]
    let title: (Value) -> String
    var image: (Value) -> NSImage? = { _ in nil }
    @Binding var selection: Value
    @State private var anchor = MenuAnchor()

    var body: some View {
        Button {
            let menu = ActionMenu()
            for option in options { menu.add(title(option), isOn: option == selection, image: image(option)) { selection = option } }
            anchor.open(menu)
        } label: {
            HStack(spacing: 8) {
                if let image = image(selection) { Image(nsImage: image).resizable().interpolation(.high).frame(width: 16, height: 16).accessibilityHidden(true) }
                Text(verbatim: title(selection)).font(.system(size: 13))
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .padding(.leading, 11)
            .padding(.trailing, 9)
            .frame(height: 28)
        }
        .buttonStyle(QuietButtonStyle(fill: Theme.field))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.line).allowsHitTesting(false) }
        .background(MenuAnchorView(anchor: anchor))
        .accessibilityLabel(Text(label))
        .accessibilityValue(Text(verbatim: title(selection)))
    }
}
