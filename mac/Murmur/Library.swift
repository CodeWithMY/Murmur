import Foundation
import SwiftData
import os

/// A name or term to spell a particular way.
@Model
final class DictionaryWord {
    var word: String
    /// Mishearings that are always replaced, separated by commas.
    var heardAs: String
    var added = Date.now

    init(word: String = "", heardAs: String = "") {
        self.word = word
        self.heardAs = heardAs
    }
}

/// Text that is typed out when its phrase is spoken.
@Model
final class Snippet {
    var phrase: String
    var text: String
    var added = Date.now

    init(phrase: String = "", text: String = "") {
        self.phrase = phrase
        self.text = text
    }
}

@Model
final class HistoryEntry {
    var date: Date
    var app: String
    /// What the speech engine heard.
    var heard: String
    /// What was pasted.
    var text: String

    init(date: Date = .now, app: String, heard: String, text: String) {
        self.date = date
        self.app = app
        self.heard = heard
        self.text = text
    }
}

/// The user's dictionary, snippets and history. Stored only on this Mac.
@MainActor
final class Library {
    static let keepHistoryKey = "keepHistory"
    static let historyDays = 30

    let container: ModelContainer
    private var context: ModelContext { container.mainContext }

    /// Pass nil to keep everything in memory.
    init(folder: URL?) throws {
        let models = Schema([DictionaryWord.self, Snippet.self, HistoryEntry.self])
        let configuration: ModelConfiguration
        if let folder {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            configuration = ModelConfiguration(url: folder.appending(path: "Murmur.store"))
        } else {
            configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        }
        container = try ModelContainer(for: models, configurations: configuration)
    }

    /// Dictation must keep working even if the saved library can't be opened.
    static func openOrTemporary() -> Library {
        do {
            return try Library(folder: .applicationSupportDirectory.appending(path: "Murmur"))
        } catch {
            Logger.murmur.fault("Can't open the library, nothing will be saved: \(error)")
            return try! Library(folder: nil)
        }
    }

    var rules: TextPolisher.Rules {
        let words = (try? context.fetch(FetchDescriptor<DictionaryWord>())) ?? []
        let snippets = (try? context.fetch(FetchDescriptor<Snippet>())) ?? []
        var rules = TextPolisher.Rules()
        for entry in words {
            let word = entry.word.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !word.isEmpty else { continue }
            rules.words.append(word)
            rules.fixes += entry.heardAs.split(separator: ",").map { (String($0), word) }
        }
        rules.snippets = snippets.filter { !$0.text.isEmpty }.map { ($0.phrase, $0.text) }
        return rules
    }

    func record(app: String, heard: String, text: String) {
        context.insert(HistoryEntry(app: app, heard: heard, text: text))
        deleteOldHistory()
    }

    /// Also saves any other changes.
    func deleteOldHistory(now: Date = .now) {
        let cutoff = now.addingTimeInterval(-Double(Self.historyDays) * 86_400)
        let old = FetchDescriptor<HistoryEntry>(predicate: #Predicate { $0.date < cutoff })
        for entry in (try? context.fetch(old)) ?? [] { context.delete(entry) }
        save()
    }

    private func save() {
        do { try context.save() } catch { Logger.murmur.error("Can't save the library: \(error)") }
    }
}
