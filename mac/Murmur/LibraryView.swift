import SwiftData
import SwiftUI

/// The window for looking at past dictations and editing the dictionary and snippets.
struct LibraryView: View {
    static let windowID = "library"

    var body: some View {
        TabView {
            Tab("History", systemImage: "clock") { HistoryView() }
            Tab("Dictionary", systemImage: "character.book.closed") { DictionaryView() }
            Tab("Snippets", systemImage: "text.badge.plus") { SnippetsView() }
        }
        .frame(minWidth: 520, minHeight: 380)
    }
}

private struct HistoryView: View {
    @Environment(\.modelContext) private var context
    @AppStorage(Library.keepHistoryKey) private var keepHistory = true
    @Query(sort: \HistoryEntry.date, order: .reverse) private var entries: [HistoryEntry]
    @State private var search = ""
    @State private var isConfirmingClear = false

    private var matches: [HistoryEntry] {
        guard !search.isEmpty else { return entries }
        return entries.filter {
            $0.text.localizedStandardContains(search) || $0.heard.localizedStandardContains(search)
                || $0.app.localizedStandardContains(search)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            TextField("Search", text: $search, prompt: Text("Search history"))
                .textFieldStyle(.roundedBorder)
                .padding(12)
            List(matches) { HistoryRow(entry: $0) }
                .overlay {
                    if entries.isEmpty {
                        ContentUnavailableView(
                            "No dictations yet", systemImage: "waveform",
                            description: Text("Hold Right Option (⌥) in any app and speak."))
                    } else if matches.isEmpty {
                        ContentUnavailableView.search(text: search)
                    }
                }
            HStack {
                Toggle("Keep history for \(Library.historyDays) days", isOn: $keepHistory)
                Spacer()
                Button("Clear History…", role: .destructive) { isConfirmingClear = true }
                    .disabled(entries.isEmpty)
            }
            .padding(12)
        }
        .confirmationDialog("Delete all history?", isPresented: $isConfirmingClear) {
            Button("Delete All", role: .destructive) {
                for entry in entries { context.delete(entry) }
                try? context.save()
            }
        } message: {
            Text("This can't be undone. Your dictionary and snippets are kept.")
        }
    }
}

private struct HistoryRow: View {
    @Environment(\.modelContext) private var context
    let entry: HistoryEntry
    @State private var isShowingOriginal = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                Text(entry.text).textSelection(.enabled)
                Spacer()
                Button("Copy", systemImage: "doc.on.doc") { copy(entry.text) }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).help("Copy")
            }
            HStack(spacing: 6) {
                Text("\(entry.app) · \(entry.date.formatted(date: .abbreviated, time: .shortened))")
                if entry.heard != entry.text {
                    Button(isShowingOriginal ? "Hide Original" : "Show Original") {
                        isShowingOriginal.toggle()
                    }
                    .buttonStyle(.link)
                }
            }
            .font(.caption).foregroundStyle(.secondary)
            if isShowingOriginal {
                Text(entry.heard).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
        .padding(.vertical, 4)
        .contextMenu {
            Button("Copy") { copy(entry.text) }
            Button("Copy Original") { copy(entry.heard) }
            Divider()
            Button("Delete", role: .destructive) { context.delete(entry) }
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

private struct DictionaryView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \DictionaryWord.added) private var words: [DictionaryWord]

    var body: some View {
        EditableList(
            items: words, addLabel: "Add Word",
            note: "Names and terms to spell your way. Claude sees this list when it cleans up a "
                + "dictation. “Often heard as” is optional, and works without Claude too.",
            add: { context.insert(DictionaryWord()) }, delete: { context.delete($0) }
        ) { entry in
            @Bindable var entry = entry
            HStack {
                TextField("Word", text: $entry.word, prompt: Text("Word"))
                TextField(
                    "Often heard as", text: $entry.heardAs, prompt: Text("Often heard as, separated by commas"))
            }
        }
    }
}

private struct SnippetsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Snippet.added) private var snippets: [Snippet]

    var body: some View {
        EditableList(
            items: snippets, addLabel: "Add Snippet",
            note: "Say the phrase and Murmur types the text instead. The text stays on this Mac. "
                + "Pick phrases you wouldn't say by accident, such as “my calendar link”.",
            add: { context.insert(Snippet()) }, delete: { context.delete($0) }
        ) { snippet in
            @Bindable var snippet = snippet
            HStack(alignment: .firstTextBaseline) {
                TextField("Phrase", text: $snippet.phrase, prompt: Text("When I say")).frame(width: 170)
                TextField("Text", text: $snippet.text, prompt: Text("Type this"), axis: .vertical)
                    .lineLimit(1...8)
            }
        }
    }
}

/// A list of rows that can be edited in place, added and removed.
private struct EditableList<Item: PersistentModel, Row: View>: View {
    let items: [Item]
    let addLabel: String
    let note: String
    let add: () -> Void
    let delete: (Item) -> Void
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        VStack(spacing: 0) {
            List(items) { item in
                HStack(alignment: .firstTextBaseline) {
                    row(item).textFieldStyle(.roundedBorder)
                    Button("Delete", systemImage: "trash") { delete(item) }
                        .labelStyle(.iconOnly).buttonStyle(.borderless).help("Delete")
                }
                .padding(.vertical, 2)
            }
            HStack(alignment: .top) {
                Text(note).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 16)
                Button(addLabel, systemImage: "plus", action: add)
            }
            .padding(12)
        }
    }
}
