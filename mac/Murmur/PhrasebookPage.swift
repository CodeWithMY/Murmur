import SwiftData
import SwiftUI

/// What the user has taught Murmur: spellings, shorthand and recipes for voice edits.
struct PhrasebookPage: View {
    @Bindable var navigation: Navigation
    let keys: HoldKeys

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top) {
                    PageIntro(page: navigation.page)
                    Spacer()
                    Picker("Show", selection: $navigation.page) {
                        ForEach(Page.phrasebook) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                switch navigation.page {
                case .shorthand: ShorthandList()
                case .recipes: RecipeList(keys: keys)
                default: SpellingList()
                }
            }
            .padding(28)
            .frame(maxWidth: 960).frame(maxWidth: .infinity)
        }
    }
}

private struct SpellingList: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \DictionaryWord.added) private var words: [DictionaryWord]

    var body: some View {
        EntryTable(
            items: words, columns: ("Spell it", "When it's heard as"), addLabel: "Add a spelling",
            note: "Murmur corrects words that sound like one of these. If it keeps missing one, add what it "
                + "types instead in the second column, separated by commas.",
            add: { context.insert(DictionaryWord()) }, delete: { context.delete($0) }
        ) { entry in
            @Bindable var entry = entry
            TextField("Spell it", text: $entry.word, prompt: Text("Word or name"))
        } second: { entry in
            @Bindable var entry = entry
            TextField("When it's heard as", text: $entry.heardAs, prompt: Text("Optional"))
        }
    }
}

private struct ShorthandList: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Snippet.added) private var snippets: [Snippet]

    var body: some View {
        EntryTable(
            items: snippets, columns: ("When I say", "Type this"), addLabel: "Add shorthand",
            note: "Pick phrases you wouldn't say by accident, such as “my calendar link”.",
            add: { context.insert(Snippet()) }, delete: { context.delete($0) }
        ) { snippet in
            @Bindable var snippet = snippet
            TextField("When I say", text: $snippet.phrase, prompt: Text("Phrase"))
        } second: { snippet in
            @Bindable var snippet = snippet
            TextField("Type this", text: $snippet.text, prompt: Text("Text"), axis: .vertical)
                .lineLimit(1...8)
        }
    }
}

private struct RecipeList: View {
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
        EntryTable(
            items: transforms, columns: ("Name", "What to do with the text"), addLabel: "Add a recipe",
            note: "To use one, select text in any app, hold \(keys.edit.name) and say its name.",
            add: { context.insert(Transform()) }, delete: { context.delete($0) }
        ) { transform in
            @Bindable var transform = transform
            TextField("Name", text: $transform.name, prompt: Text("Name"))
        } second: { transform in
            @Bindable var transform = transform
            TextField(
                "What to do with the text", text: $transform.instruction, prompt: Text("Instruction"),
                axis: .vertical
            )
            .lineLimit(1...8)
        }
        let unused = Self.ideas.filter { idea in !transforms.contains { $0.name == idea.0 } }
        if !unused.isEmpty {
            HStack {
                Text("Ready-made").foregroundStyle(.secondary)
                ForEach(unused, id: \.0) { name, instruction in
                    Button(name) { context.insert(Transform(name: name, instruction: instruction)) }
                        .help(instruction)
                }
            }
        }
    }
}

/// Two columns that can be edited in place, with a last row for adding more. Changes are saved
/// automatically.
private struct EntryTable<Item: PersistentModel, First: View, Second: View>: View {
    let items: [Item]
    let columns: (String, String)
    let addLabel: String
    let note: String
    let add: () -> Void
    let delete: (Item) -> Void
    @ViewBuilder let first: (Item) -> First
    @ViewBuilder let second: (Item) -> Second

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(spacing: 0) {
                row {
                    Text(columns.0)
                } second: {
                    Text(columns.1)
                } end: {
                    EmptyView()
                }
                .font(.callout.weight(.medium)).foregroundStyle(.secondary)
                .background(Look.bar)
                ForEach(items) { item in
                    row {
                        first(item).fontWeight(.medium)
                    } second: {
                        second(item)
                    } end: {
                        Button("Delete", systemImage: "minus.circle") { delete(item) }
                            .labelStyle(.iconOnly).buttonStyle(.borderless).help("Delete")
                    }
                    .textFieldStyle(.plain)
                    Divider().overlay(Look.line)
                }
                Button(action: add) {
                    Label(addLabel, systemImage: "plus")
                        .foregroundStyle(Look.accent)
                        .padding(EdgeInsets(top: 11, leading: 14, bottom: 11, trailing: 14))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            .background(Look.raised)
            .clipShape(.rect(cornerRadius: 6))
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Look.line) }
            Text(note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(
        @ViewBuilder first: () -> some View, @ViewBuilder second: () -> some View,
        @ViewBuilder end: () -> some View
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            first().frame(width: 230, alignment: .leading)
            second().frame(maxWidth: .infinity, alignment: .leading)
            end().frame(width: 20)
        }
        .padding(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14))
    }
}
