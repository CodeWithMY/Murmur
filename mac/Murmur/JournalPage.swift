import SwiftData
import SwiftUI

/// Everything dictated lately: a list on the left, and the whole of one entry on the right.
struct JournalPage: View {
    let keys: HoldKeys
    @Environment(\.modelContext) private var context
    @AppStorage(Library.keepHistoryKey) private var keepHistory = true
    @Query(sort: \HistoryEntry.date, order: .reverse) private var entries: [HistoryEntry]
    @State private var search = ""
    @State private var selection: PersistentIdentifier?
    @State private var isConfirmingClear = false

    var body: some View {
        Group {
            if entries.isEmpty {
                empty
            } else {
                let matches = matches
                let shown = matches.first { $0.id == selection } ?? matches.first
                HStack(spacing: 0) {
                    list(matches, shown: shown).frame(width: 330)
                    Divider().overlay(Look.line)
                    if let shown {
                        EntryDetail(entry: shown) { delete(shown, in: matches) }.id(shown.id)
                    } else {
                        ContentUnavailableView.search(text: search)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .confirmationDialog("Delete the whole journal?", isPresented: $isConfirmingClear) {
            Button("Delete All", role: .destructive) {
                for entry in entries { context.delete(entry) }
                try? context.save()
            }
        } message: {
            Text("This can't be undone. Your phrasebook and Patterns are kept.")
        }
    }

    private var empty: some View {
        VStack(spacing: 14) {
            RippleMark().frame(width: 84).foregroundStyle(Look.accent)
            Text(keepHistory ? "Nothing here yet" : "The journal is off")
                .font(.system(size: 20, weight: .semibold))
            Text(
                keepHistory
                    ? "Hold \(keys.dictate.name) in any app and speak."
                    : "Turn it on in Settings to see what you dictate here."
            )
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func list(_ matches: [HistoryEntry], shown: HistoryEntry?) -> some View {
        VStack(spacing: 0) {
            TextField("Search", text: $search, prompt: Text("Search the journal"))
                .textFieldStyle(.roundedBorder).padding(12)
            List(selection: Binding { shown?.id } set: { selection = $0 }) {
                ForEach(JournalDay.group(matches)) { day in
                    Section(day.name) {
                        ForEach(day.entries) { entry in
                            EntryRow(entry: entry).tag(entry.id)
                                .contextMenu {
                                    Button("Copy") { NSPasteboard.copy(entry.text) }
                                    Button("Copy What You Said") { NSPasteboard.copy(entry.spoken) }
                                    Divider()
                                    Button("Delete", role: .destructive) { delete(entry, in: matches) }
                                }
                        }
                    }
                }
            }
            .listStyle(.inset).scrollContentBackground(.hidden)
            .onDeleteCommand { if let shown { delete(shown, in: matches) } }
            Divider().overlay(Look.line)
            HStack {
                Text(matches.count == 1 ? "1 entry" : "\(matches.count.formatted()) entries")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Delete All…", role: .destructive) { isConfirmingClear = true }.buttonStyle(.borderless)
            }
            .font(.callout).padding(EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14))
        }
    }

    private var matches: [HistoryEntry] {
        guard !search.isEmpty else { return entries }
        return entries.filter {
            $0.text.localizedStandardContains(search) || $0.heard.localizedStandardContains(search)
                || $0.app.localizedStandardContains(search)
        }
    }

    /// Moves on to the entry below, or the one above if that was the last.
    private func delete(_ entry: HistoryEntry, in matches: [HistoryEntry]) {
        if selection == entry.id || selection == nil, let index = matches.firstIndex(of: entry) {
            let next = index + 1 < matches.count ? index + 1 : index - 1
            selection = next >= 0 ? matches[next].id : nil
        }
        context.delete(entry)
        try? context.save()
    }
}

private struct JournalDay: Identifiable {
    let id: Date
    var entries: [HistoryEntry]

    var name: String {
        if Calendar.current.isDateInToday(id) { return "Today" }
        if Calendar.current.isDateInYesterday(id) { return "Yesterday" }
        return id.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }

    /// Expects the newest entry first.
    static func group(_ entries: [HistoryEntry]) -> [JournalDay] {
        var days: [JournalDay] = []
        for entry in entries {
            let day = Calendar.current.startOfDay(for: entry.date)
            if days.last?.id != day { days.append(JournalDay(id: day, entries: [])) }
            days[days.count - 1].entries.append(entry)
        }
        return days
    }
}

private struct EntryRow: View {
    let entry: HistoryEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(entry.text.split(whereSeparator: \.isNewline).joined(separator: " ")).lineLimit(2)
            HStack(spacing: 5) {
                if entry.isEdit { Image(systemName: "pencil").accessibilityLabel("Voice edit") }
                Text(entry.app)
                Spacer()
                Text(entry.date.formatted(date: .omitted, time: .shortened)).monospacedDigit()
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 5)
    }
}

private struct EntryDetail: View {
    let entry: HistoryEntry
    let delete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.isEdit ? "Voice edit in \(entry.app)" : entry.app).fontWeight(.semibold)
                    Text(facts).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Copy", systemImage: "doc.on.doc") { NSPasteboard.copy(entry.text) }
                Button("Delete", systemImage: "trash", action: delete)
                    .labelStyle(.iconOnly).help("Delete")
            }
            .padding(EdgeInsets(top: 14, leading: 28, bottom: 14, trailing: 20))
            Divider().overlay(Look.line)
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    Text(entry.text).font(.system(size: 17)).lineSpacing(5).textSelection(.enabled)
                    if entry.spoken != entry.text {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(entry.isEdit ? "What you asked for" : "What you said").fontWeight(.medium)
                                Button("Copy") { NSPasteboard.copy(entry.spoken) }.buttonStyle(.link)
                            }
                            .font(.callout)
                            Text(entry.spoken).lineSpacing(3).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }
                }
                .frame(maxWidth: 620, alignment: .leading)
                .padding(28)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Look.raised)
    }

    private var facts: String {
        let words = entry.text.wordCount
        return entry.date.formatted(date: .abbreviated, time: .shortened)
            + (words == 1 ? ", 1 word" : ", \(words.formatted()) words")
    }
}
