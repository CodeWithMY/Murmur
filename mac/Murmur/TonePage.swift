import SwiftUI

/// One row for each kind of app, with a sentence that shows what the choice does.
struct TonePage: View {
    let styles: WritingStyles
    @AppStorage(TextPolisher.cleanUpKey) private var isCleanupOn = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageIntro(page: .tone)
                if !isCleanupOn {
                    Label("Cleanup is off in Settings, so this isn't used.", systemImage: "info.circle")
                        .foregroundStyle(Look.signal)
                }
                VStack(spacing: 0) {
                    ForEach(WritingStyles.kinds) { kind in
                        row(kind)
                        if kind != WritingStyles.kinds.last { Divider().overlay(Look.line) }
                    }
                }
                .background(Look.raised)
                .clipShape(.rect(cornerRadius: 6))
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Look.line) }
                Text("Code editors, terminals and AI apps always get your words as spoken. Pages in a web browser "
                    + "count as everything else, because Murmur only sees the name of the browser.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .padding(28)
            .frame(maxWidth: 960).frame(maxWidth: .infinity)
        }
    }

    private func row(_ kind: AppKind) -> some View {
        HStack(alignment: .top, spacing: 24) {
            Text(kind.name).fontWeight(.semibold).frame(width: 150, alignment: .leading).padding(.top, 3)
            VStack(alignment: .leading, spacing: 12) {
                Picker(kind.name, selection: Binding { styles[kind] } set: { styles[kind] = $0 }) {
                    ForEach(WritingStyle.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Text(styles[kind].example).font(.system(size: 15))
                Text(styles[kind].explanation).font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(18)
    }
}
