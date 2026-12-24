import SwiftUI

struct StylePage: View {
    let styles: WritingStyles
    @AppStorage(TextPolisher.cleanUpKey) private var isCleanupOn = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if !isCleanupOn {
                    Label("Cleanup is off in Settings, so styles aren't used.", systemImage: "info.circle")
                        .card(padding: 14)
                }
                ForEach(WritingStyles.kinds) { kind in
                    VStack(alignment: .leading, spacing: 10) {
                        Label(kind.name, systemImage: kind.icon).font(.headline)
                        HStack(spacing: 12) {
                            ForEach(WritingStyle.allCases) { style in
                                StyleCard(style: style, isSelected: styles[kind] == style) { styles[kind] = style }
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Text("Code editors, terminals and AI apps always get your words as spoken. Pages in a web browser "
                    + "count as everything else, because Murmur only sees the name of the browser.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .padding(EdgeInsets(top: 0, leading: 32, bottom: 32, trailing: 32))
        }
    }
}

private struct StyleCard: View {
    let style: WritingStyle
    let isSelected: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(style.name).fontWeight(.semibold)
                    Spacer()
                    if isSelected { Image(systemName: "checkmark.circle.fill").foregroundStyle(Look.accent) }
                }
                Text(style.explanation).font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Text(style.example).font(.callout)
            }
            .multilineTextAlignment(.leading)
            .frame(maxHeight: .infinity, alignment: .top)
            .card(padding: 14)
            .overlay {
                if isSelected { RoundedRectangle(cornerRadius: 12).strokeBorder(Look.accent, lineWidth: 2) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
