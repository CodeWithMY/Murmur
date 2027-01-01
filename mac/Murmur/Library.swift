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

/// An instruction for changing selected text, used by saying its name.
@Model
final class Transform {
    var name: String
    var instruction: String
    var added = Date.now

    init(name: String = "", instruction: String = "") {
        self.name = name
        self.instruction = instruction
    }
}

/// The text on the Notepad page.
@Model
final class Note {
    var text: String

    init(text: String = "") { self.text = text }
}

/// One dictation or edit, without what was said. Insights uses these, because they're kept for
/// longer than history is.
@Model
final class Activity {
    var date: Date
    var app: String
    /// How many words were spoken, and for how long. The time isn't known for the oldest ones.
    var words: Int
    var seconds: Double
    var isEdit: Bool

    init(date: Date = .now, app: String, words: Int, seconds: Double, isEdit: Bool) {
        self.date = date
        self.app = app
        self.words = words
        self.seconds = seconds
        self.isEdit = isEdit
    }

    var use: Insights.Use {
        .init(date: date, app: app, words: words, seconds: seconds, isEdit: isEdit)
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

extension HistoryEntry {
    private static let editMark = "Edit: "

    convenience init(_ transcript: Transcript) {
        self.init(
            app: transcript.app, heard: (transcript.isEdit ? Self.editMark : "") + transcript.heard,
            text: transcript.text)
    }

    var isEdit: Bool { heard.hasPrefix(Self.editMark) }

    /// What the user said, without the mark.
    var spoken: String { isEdit ? String(heard.dropFirst(Self.editMark.count)) : heard }
}

/// Everything the user has saved or said. Stored only on this Mac.
@MainActor
final class Library {
    static let keepHistoryKey = "keepHistory"
    static let historyDays = 30
    static let keepInsightsKey = "keepInsights"
    static let hasStartedInsightsKey = "hasStartedInsights"

    let container: ModelContainer
    private var context: ModelContext { container.mainContext }

    /// Pass nil to keep everything in memory.
    init(folder: URL?) throws {
        let models = Schema([
            DictionaryWord.self, Snippet.self, HistoryEntry.self, Transform.self, Note.self,
            Activity.self,
        ])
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
        for transform in (try? context.fetch(FetchDescriptor<Transform>())) ?? []
        where !transform.instruction.isEmpty && !transform.name.isEmpty {
            // People say "polish", but also "polish this" and "make it shorter".
            for phrase in ["%", "% this", "% it", "make this %", "make it %"] {
                rules.transforms.append(
                    (phrase.replacing("%", with: transform.name), transform.instruction))
            }
        }
        rules.snippets = snippets.filter { !$0.text.isEmpty }.map { ($0.phrase, $0.text) }
        return rules
    }

    /// Adds a spelling, or another mishearing of one that's there. Returns false if it's all known already.
    @discardableResult
    func learn(_ correction: Correction, save isSaving: Bool = true) -> Bool {
        let words = (try? context.fetch(FetchDescriptor<DictionaryWord>())) ?? []
        guard let entry = words.first(where: { $0.word.trimmingCharacters(in: .whitespaces) == correction.word })
        else {
            if isSaving {
                context.insert(DictionaryWord(word: correction.word, heardAs: correction.heardAs))
                save()
            }
            return true
        }
        let known = entry.heardAs.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard !correction.heardAs.isEmpty,
            !known.contains(where: { $0.caseInsensitiveCompare(correction.heardAs) == .orderedSame })
        else { return false }
        if isSaving {
            entry.heardAs = (known.filter { !$0.isEmpty } + [correction.heardAs]).joined(separator: ", ")
            save()
        }
        return true
    }

    func record(_ transcript: Transcript, keepHistory: Bool = true, keepInsights: Bool = true) {
        if keepHistory { context.insert(HistoryEntry(transcript)) }
        if keepInsights {
            context.insert(
                Activity(
                    app: transcript.app, words: transcript.heard.wordCount, seconds: transcript.seconds,
                    isEdit: transcript.isEdit))
        }
        deleteOldHistory()
    }

    /// Insights came later than history, so count what was already there. Only needed once.
    func startInsights() {
        for entry in (try? context.fetch(FetchDescriptor<HistoryEntry>())) ?? [] {
            context.insert(
                Activity(
                    date: entry.date, app: entry.app, words: entry.heard.wordCount, seconds: 0,
                    isEdit: entry.isEdit))
        }
        save()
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
