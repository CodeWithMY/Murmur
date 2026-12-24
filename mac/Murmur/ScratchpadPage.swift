import SwiftData
import SwiftUI

struct ScratchpadPage: View {
    let keys: HoldKeys
    @Environment(\.modelContext) private var context
    @Query private var notes: [Note]
    @FocusState private var isFocused: Bool

    var body: some View {
        let text = Binding { notes.first?.text ?? "" } set: { new in
            if let note = notes.first { note.text = new } else if !new.isEmpty { context.insert(Note(text: new)) }
        }
        VStack(spacing: 12) {
            TextEditor(text: text)
                .font(.system(size: 15)).lineSpacing(4)
                .scrollContentBackground(.hidden)
                .focused($isFocused)
                .overlay(alignment: .topLeading) {
                    if text.wrappedValue.isEmpty {
                        Text("Hold \(keys.dictate.name) and start talking, or type here.")
                            .font(.system(size: 15)).foregroundStyle(.secondary)
                            .padding(.leading, 5).allowsHitTesting(false)
                    }
                }
                .card()
            HStack {
                let words = text.wrappedValue.wordCount
                Text(words == 1 ? "1 word" : "\(words.formatted()) words").foregroundStyle(.secondary)
                Spacer()
                Button("Copy All", systemImage: "doc.on.doc") { NSPasteboard.copy(text.wrappedValue) }
                    .disabled(words == 0)
            }
        }
        .padding(EdgeInsets(top: 0, leading: 32, bottom: 24, trailing: 32))
        .onAppear { isFocused = true }
    }
}
