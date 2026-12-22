import TorbynaCore
import SwiftUI

struct ChangeTypeScreen: View {
    let model: PanelModel
    let item: ClipItem

    var body: some View {
        let presentation = ClipPresentation(item.type)
        VStack(alignment: .leading, spacing: 0) {
            ScreenHeader(title: "Type or Language") { model.back() }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text(verbatim: ClipSummary(item).title(model.l10n))
                        .font(presentation.isMonospaced ? Theme.code : Theme.body)
                        .lineLimit(1)
                        .padding(.horizontal, 13)
                        .frame(maxWidth: .infinity, minHeight: 35, alignment: .leading)
                        .fieldBox(radius: 8)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 2) {
                        ForEach(ClipType.allOptions, id: \.self, content: option)
                    }
                    Button("Detect Automatically") { Task { await model.setType(nil, for: item.id) } }
                        .buttonStyle(PanelButtonStyle(kind: .secondary, height: 30))
                }
                .padding(.horizontal, 17)
                .padding(.vertical, 12)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func option(_ type: ClipType) -> some View {
        let isCurrent = item.type == type
        let label = type == .code(nil) ? model.l10n("Code, no language") : ClipPresentation(type).label(model.l10n)
        return Button { Task { await model.setType(type, for: item.id) } } label: {
            HStack(spacing: 10) {
                ClipIcon(type: type, content: item.text ?? "", size: 28)
                Text(verbatim: label).font(.system(size: 13))
                Spacer(minLength: 0)
                if isCurrent {
                    Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.accent)
                }
            }
            .padding(.leading, 6)
            .padding(.trailing, 12)
            .frame(height: 38)
            .background(isCurrent ? Theme.selection : .clear, in: .rect(cornerRadius: 8))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}
