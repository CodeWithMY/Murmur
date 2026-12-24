import Foundation
import SwiftData
import Testing

@MainActor
struct LibraryTests {
    private func entries(in library: Library) throws -> [HistoryEntry] {
        try library.container.mainContext.fetch(FetchDescriptor<HistoryEntry>())
    }

    @Test func turnsSavedItemsIntoRules() throws {
        let library = try Library(folder: nil)
        let context = library.container.mainContext
        context.insert(DictionaryWord(word: " Tapetide ", heardAs: "tape tied, tap ID"))
        context.insert(DictionaryWord(word: "", heardAs: "ignored"))
        context.insert(Snippet(phrase: "my link", text: "https://example.com"))
        context.insert(Snippet(phrase: "unfinished", text: ""))

        let rules = library.rules
        #expect(rules.words == ["Tapetide"])
        let fixes = PhraseReplacer(rules.fixes)
        #expect(fixes.replacePhrases(in: "tape tied or tap ID") == "Tapetide or Tapetide")
        #expect(rules.snippets.map(\.phrase) == ["my link"])
    }

    @Test func forgetsHistoryAfterThirtyDays() throws {
        let library = try Library(folder: nil)
        let context = library.container.mainContext
        context.insert(
            HistoryEntry(date: .now.addingTimeInterval(-31 * 86_400), app: "Mail", heard: "", text: "old"))
        context.insert(
            HistoryEntry(date: .now.addingTimeInterval(-29 * 86_400), app: "Mail", heard: "", text: "recent"))
        library.record(app: "Slack", heard: "um new", text: "New")
        #expect(Set(try entries(in: library).map(\.text)) == ["recent", "New"])
    }

    @Test func isStillThereAfterReopening() throws {
        let folder = URL.temporaryDirectory.appending(path: "murmur-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try Library(folder: folder).record(app: "Slack", heard: "um hi", text: "Hi")
        let reopened = try Library(folder: folder)
        #expect(try entries(in: reopened).map(\.text) == ["Hi"])
    }
}
