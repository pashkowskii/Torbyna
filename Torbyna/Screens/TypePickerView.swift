import SwiftUI
import TorbynaCore

/// Chooses the type or the language of the item under its name in the preview.
struct TypePickerView: View {
    let model: PanelModel
    let picker: TypePicker
    /// The text of the item. Needed only for the color swatch.
    let content: String

    static let size = CGSize(width: 292, height: 360)

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 13)).foregroundStyle(Theme.textSecondary).accessibilityHidden(true)
                SearchField(
                    placeholder: model.l10n("Find a type"),
                    text: picker.text,
                    isFocused: model.focus == .picker,
                    onChange: { model.searchType($0) },
                    onFocus: { model.focus = .picker }
                )
            }
            .padding(.horizontal, 11)
            .frame(height: 34)
            .fieldBox(radius: .capsule(height: 34, solid: 9))
            .focusRing(true, radius: .capsule(height: 34, solid: 9), opacity: 0.55)
            .padding([.horizontal, .top], 10)
            .padding(.bottom, 6)
            list
            Theme.line.frame(height: 1).padding(.horizontal, 10)
            Button("Detect Automatically") { Task { await model.pick(.automatic) } }
                .buttonStyle(PanelButtonStyle(kind: .secondary, height: 28))
                .focusRing(picker.highlighted == .automatic, radius: .capsule(height: 28))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
        }
        .popup()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Type or Language"))
        .accessibilityAddTraits(.isModal)
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 1) {
                    ForEach(picker.options, id: \.self) { type in option(type).id(type) }
                    if picker.options.isEmpty {
                        Text("Nothing Found").foregroundStyle(Theme.textSecondary).frame(
                            maxWidth: .infinity,
                            minHeight: 32,
                            alignment: .leading
                        ).padding(.leading, 6)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 4)
                .padding(.bottom, 10)
            }
            .scrollIndicators(.never)
            .frame(maxHeight: .infinity)
            // Rows fade out at both ends instead of being cut.
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 6)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 12)
                }
            }
            .onAppear { if case .type(let type) = picker.highlighted { proxy.scrollTo(type, anchor: .center) } }
            .onChange(of: picker.highlighted) { _, choice in if case .type(let type) = choice { proxy.scrollTo(type) } }
        }
    }

    private func option(_ type: ClipType) -> some View {
        let isCurrent = picker.current == type
        let isHighlighted = picker.highlighted == .type(type)
        return Button {
            Task { await model.pick(.type(type)) }
        } label: {
            HStack(spacing: 10) {
                ClipIcon(type: type, content: content, size: 24, isSelected: isHighlighted)
                Text(verbatim: type.optionLabel(model.l10n)).font(.system(size: 13)).lineLimit(1)
                Spacer(minLength: 0)
                if isCurrent { Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold)) }
            }
            .padding(.leading, 6)
            .padding(.trailing, 10)
            .frame(height: 32)
        }
        .buttonStyle(QuietButtonStyle(fill: isHighlighted ? Theme.selection : .clear))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}
