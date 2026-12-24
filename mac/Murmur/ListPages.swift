import SwiftData
import SwiftUI

struct DictionaryPage: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \DictionaryWord.added) private var words: [DictionaryWord]

    var body: some View {
        EditableList(
            items: words, addLabel: "Add Word", emptyTitle: "No words yet", icon: Page.dictionary.icon,
            note: "Murmur corrects words that sound like one of these. If it keeps missing one, add what it "
                + "types instead under “Often heard as”.",
            add: { context.insert(DictionaryWord()) }, delete: { context.delete($0) }
        ) { entry in
            @Bindable var entry = entry
            HStack {
                TextField("Word", text: $entry.word, prompt: Text("Word or name"))
                TextField(
                    "Often heard as", text: $entry.heardAs, prompt: Text("Often heard as, separated by commas"))
            }
        }
    }
}

struct SnippetsPage: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Snippet.added) private var snippets: [Snippet]

    var body: some View {
        EditableList(
            items: snippets, addLabel: "Add Snippet", emptyTitle: "No snippets yet", icon: Page.snippets.icon,
            note: "Pick phrases you wouldn't say by accident, such as “my calendar link”.",
            add: { context.insert(Snippet()) }, delete: { context.delete($0) }
        ) { snippet in
            @Bindable var snippet = snippet
            HStack(alignment: .firstTextBaseline) {
                TextField("Phrase", text: $snippet.phrase, prompt: Text("When I say")).frame(width: 200)
                TextField("Text", text: $snippet.text, prompt: Text("Type this"), axis: .vertical)
                    .lineLimit(1...8)
            }
        }
    }
}

struct TransformsPage: View {
    let keys: HoldKeys
    @Environment(\.modelContext) private var context
    @Query(sort: \Transform.added) private var transforms: [Transform]

    private static let ideas = [
        ("Polish", "Improve the clarity and flow. Keep the meaning, the tone and about the same length."),
        ("Shorter", "Cut this to about half its length. Keep every name, number and date."),
        ("Bullet points", "Turn this into a short list of bullet points."),
        ("Fix grammar", "Fix spelling, grammar and punctuation. Change nothing else."),
    ]

    var body: some View {
        EditableList(
            items: transforms, addLabel: "Add Transform", emptyTitle: "No transforms yet",
            icon: Page.transforms.icon,
            note: "To use one, select text in any app, hold \(keys.edit.name) and say its name.",
            add: { context.insert(Transform()) }, delete: { context.delete($0) }
        ) { transform in
            @Bindable var transform = transform
            HStack(alignment: .firstTextBaseline) {
                TextField("Name", text: $transform.name, prompt: Text("Name")).frame(width: 200)
                TextField(
                    "Instruction", text: $transform.instruction, prompt: Text("What to do with the text"),
                    axis: .vertical
                )
                .lineLimit(1...8)
            }
        } footer: {
            let unused = Self.ideas.filter { idea in !transforms.contains { $0.name == idea.0 } }
            if !unused.isEmpty {
                HStack {
                    Text("Ideas").foregroundStyle(.secondary)
                    ForEach(unused, id: \.0) { name, instruction in
                        Button(name, systemImage: "plus") {
                            context.insert(Transform(name: name, instruction: instruction))
                        }
                        .help(instruction)
                    }
                }
            }
        }
    }
}

/// Rows that can be edited in place, added and removed. Changes are saved automatically.
private struct EditableList<Item: PersistentModel, Row: View, Footer: View>: View {
    let items: [Item]
    let addLabel: String
    let emptyTitle: String
    let icon: String
    let note: String
    let add: () -> Void
    let delete: (Item) -> Void
    @ViewBuilder let row: (Item) -> Row
    @ViewBuilder var footer: () -> Footer

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline, spacing: 24) {
                    Text(note).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button(addLabel, systemImage: "plus", action: add).buttonStyle(.borderedProminent)
                }
                footer()
                if items.isEmpty {
                    ContentUnavailableView(emptyTitle, systemImage: icon)
                        .padding(.vertical, 60).frame(maxWidth: .infinity)
                } else {
                    VStack(spacing: 0) {
                        ForEach(items) { item in
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                row(item).textFieldStyle(.roundedBorder)
                                Button("Delete", systemImage: "trash") { delete(item) }
                                    .labelStyle(.iconOnly).buttonStyle(.borderless).help("Delete")
                            }
                            .padding(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                            if item != items.last { Divider() }
                        }
                    }
                    .card(padding: 0)
                }
            }
            .padding(EdgeInsets(top: 0, leading: 32, bottom: 32, trailing: 32))
        }
    }
}

extension EditableList where Footer == EmptyView {
    init(
        items: [Item], addLabel: String, emptyTitle: String, icon: String, note: String,
        add: @escaping () -> Void, delete: @escaping (Item) -> Void, @ViewBuilder row: @escaping (Item) -> Row
    ) {
        self.init(
            items: items, addLabel: addLabel, emptyTitle: emptyTitle, icon: icon, note: note, add: add,
            delete: delete, row: row, footer: { EmptyView() })
    }
}
