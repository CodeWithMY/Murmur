import SwiftData
import SwiftUI

struct HomePage: View {
    let keys: HoldKeys
    let navigation: Navigation
    @Environment(\.modelContext) private var context
    @AppStorage(Library.keepHistoryKey) private var keepHistory = true
    @Query(sort: \HistoryEntry.date, order: .reverse) private var entries: [HistoryEntry]
    @Query private var activities: [Activity]
    @State private var insights = Insights()
    @State private var search = ""
    @State private var isConfirmingClear = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                header
                KeyBanner(keys: keys)
                HStack {
                    Text("History").font(.title3.bold())
                    Spacer()
                    TextField("Search", text: $search, prompt: Text("Search history"))
                        .textFieldStyle(.roundedBorder).frame(width: 220)
                    Button("Clear History…", role: .destructive) { isConfirmingClear = true }
                        .disabled(entries.isEmpty)
                }
                .padding(.top, 8)
                history
            }
            .padding(EdgeInsets(top: 36, leading: 32, bottom: 32, trailing: 32))
        }
        .task(id: activities.count) { insights = Insights(activities.map(\.use)) }
        .confirmationDialog("Delete all history?", isPresented: $isConfirmingClear) {
            Button("Delete All", role: .destructive) {
                for entry in entries { context.delete(entry) }
                try? context.save()
            }
        } message: {
            Text("This can't be undone. Your dictionary, snippets and Insights are kept.")
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(greeting).font(.system(size: 26, weight: .bold))
            Spacer()
            Button { navigation.page = .insights } label: {
                HStack(spacing: 14) {
                    Label("\(insights.streak) day streak", systemImage: "flame")
                    Label("\(insights.words.formatted()) words", systemImage: "text.word.spacing")
                    if let speed = insights.speed {
                        Label("\(speed) wpm", systemImage: "gauge.with.needle")
                    }
                }
                .font(.callout)
                .padding(EdgeInsets(top: 7, leading: 14, bottom: 7, trailing: 14))
                .background(Look.card, in: .capsule)
                .overlay { Capsule().strokeBorder(Look.line) }
            }
            .buttonStyle(.plain).help("Open Insights")
            .opacity(activities.isEmpty ? 0 : 1)
        }
    }

    @ViewBuilder private var history: some View {
        let matches = matches
        if entries.isEmpty {
            ContentUnavailableView(
                keepHistory ? "No dictations yet" : "History is off", systemImage: "waveform",
                description: Text(
                    keepHistory
                        ? "Hold \(keys.dictate.name) in any app and speak."
                        : "Turn it on in Settings to see what you dictate here.")
            )
            .padding(.vertical, 40).frame(maxWidth: .infinity)
        } else if matches.isEmpty {
            ContentUnavailableView.search(text: search).padding(.vertical, 40).frame(maxWidth: .infinity)
        }
        ForEach(HistoryDay.group(matches)) { day in
            Text(day.name).font(.callout.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 4)
            VStack(spacing: 0) {
                ForEach(day.entries) { entry in
                    HistoryRow(entry: entry)
                    if entry != day.entries.last { Divider() }
                }
            }
            .card(padding: 0)
        }
    }

    private var matches: [HistoryEntry] {
        guard !search.isEmpty else { return entries }
        return entries.filter {
            $0.text.localizedStandardContains(search) || $0.heard.localizedStandardContains(search)
                || $0.app.localizedStandardContains(search)
        }
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: .now) {
        case 5..<12: "Good morning"
        case 12..<17: "Good afternoon"
        default: "Good evening"
        }
    }
}

private struct HistoryDay: Identifiable {
    let id: Date
    var entries: [HistoryEntry]

    var name: String {
        if Calendar.current.isDateInToday(id) { return "Today" }
        if Calendar.current.isDateInYesterday(id) { return "Yesterday" }
        return id.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }

    /// Expects the newest entry first.
    static func group(_ entries: [HistoryEntry]) -> [HistoryDay] {
        var days: [HistoryDay] = []
        for entry in entries {
            let day = Calendar.current.startOfDay(for: entry.date)
            if days.last?.id != day { days.append(HistoryDay(id: day, entries: [])) }
            days[days.count - 1].entries.append(entry)
        }
        return days
    }
}

private struct KeyBanner: View {
    let keys: HoldKeys

    var body: some View {
        HStack(spacing: 0) {
            item("mic", "Hold \(keys.dictate.name) and speak", "Your words appear at the cursor in any app.")
            Rectangle().fill(.white.opacity(0.25)).frame(width: 1).padding(.trailing, 20)
            item(
                "wand.and.stars", "Select text, hold \(keys.edit.name)",
                "Then say the change, such as “make this shorter”.")
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(20)
        .foregroundStyle(.white)
        .background(Look.banner, in: .rect(cornerRadius: 12))
    }

    private func item(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.title2).frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail).font(.callout).opacity(0.85)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct HistoryRow: View {
    let entry: HistoryEntry
    @Environment(\.modelContext) private var context
    @State private var isShowingOriginal = false
    @State private var isHovered = false

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Text(entry.date.formatted(date: .omitted, time: .shortened))
                .font(.callout).foregroundStyle(.secondary).frame(width: 64, alignment: .leading)
            VStack(alignment: .leading, spacing: 5) {
                Text(entry.text).textSelection(.enabled)
                HStack(spacing: 8) {
                    Text(entry.app)
                    if entry.isEdit { Label("Edit", systemImage: "wand.and.stars") }
                    if entry.heard != entry.text {
                        Button(isShowingOriginal ? "Hide what you said" : "Show what you said") {
                            isShowingOriginal.toggle()
                        }
                        .buttonStyle(.plain).foregroundStyle(Look.accent)
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
                if isShowingOriginal {
                    Text(entry.heard).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 10) {
                Button("Copy", systemImage: "doc.on.doc") { NSPasteboard.copy(entry.text) }.help("Copy")
                Button("Delete", systemImage: "trash") { delete() }.help("Delete")
            }
            .labelStyle(.iconOnly).buttonStyle(.borderless)
            .opacity(isHovered ? 1 : 0.35)
        }
        .padding(EdgeInsets(top: 14, leading: 18, bottom: 14, trailing: 18))
        .contentShape(.rect)
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("Copy") { NSPasteboard.copy(entry.text) }
            Button("Copy What You Said") { NSPasteboard.copy(entry.heard) }
            Divider()
            Button("Delete", role: .destructive) { delete() }
        }
    }

    private func delete() {
        context.delete(entry)
        try? context.save()
    }
}
