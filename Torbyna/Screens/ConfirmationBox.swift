import SwiftUI

/// A question on top of a screen before something is deleted. Esc and a click outside cancel it.
struct ConfirmationBox<Options: View>: View {
    let title: LocalizedStringKey
    let details: LocalizedStringKey
    @ViewBuilder let options: Options
    let onCancel: () -> Void
    let onDelete: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.25).ignoresSafeArea().onTapGesture(perform: onCancel)
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Text(details).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                options
                HStack(spacing: 8) {
                    Spacer()
                    Button("Cancel", action: onCancel).buttonStyle(PanelButtonStyle(kind: .secondary, height: 30))
                    Button("Delete", action: onDelete).buttonStyle(PanelButtonStyle(kind: .destructive, height: 30))
                }
                .padding(.top, 4)
            }
            .padding(18)
            .frame(width: 340)
            .background(Theme.background, in: .rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.line) }
        }
    }
}
