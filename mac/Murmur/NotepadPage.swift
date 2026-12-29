import SwiftData
import SwiftUI

struct NotepadPage: View {
    let keys: HoldKeys
    @Environment(\.modelContext) private var context
    @Query private var notes: [Note]
    @FocusState private var isFocused: Bool

    var body: some View {
        let text = Binding { notes.first?.text ?? "" } set: { new in
            if let note = notes.first { note.text = new } else if !new.isEmpty { context.insert(Note(text: new)) }
        }
        let words = text.wrappedValue.wordCount
        VStack(spacing: 0) {
            HStack {
                Text(words == 1 ? "1 word, saved as you go" : "\(words.formatted()) words, saved as you go")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Copy All") { NSPasteboard.copy(text.wrappedValue) }.disabled(words == 0)
            }
            .font(.callout).padding(.vertical, 12)
            Divider().overlay(Look.line)
            TextEditor(text: text)
                .font(.system(size: 17)).lineSpacing(6)
                .scrollContentBackground(.hidden)
                .focused($isFocused)
                .overlay(alignment: .topLeading) {
                    if text.wrappedValue.isEmpty {
                        Text("Hold \(keys.dictate.name) and start talking, or type here.")
                            .font(.system(size: 17)).foregroundStyle(.secondary)
                            .padding(.leading, 5).allowsHitTesting(false)
                    }
                }
                .padding(.top, 20)
        }
        .frame(maxWidth: 700).padding(.horizontal, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Look.raised)
        .onAppear { isFocused = true }
    }
}
