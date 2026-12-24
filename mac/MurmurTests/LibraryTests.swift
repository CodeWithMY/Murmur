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

    @Test func transformsAnswerToTheWaysPeopleSayThem() throws {
        let library = try Library(folder: nil)
        library.container.mainContext.insert(Transform(name: "Shorter", instruction: "Halve it"))
        library.container.mainContext.insert(Transform(name: "Unfinished"))
        let transforms = PhraseReplacer(library.rules.transforms)
        for said in ["Shorter.", "make it shorter", "Make this shorter!"] {
            #expect(transforms.replacement(forWhole: said) == "Halve it")
        }
        #expect(transforms.replacement(forWhole: "unfinished") == nil)
    }

    @Test func insightsNeverHoldWhatWasSaid() throws {
        let library = try Library(folder: nil)
        let said = Transcript(app: "Slack", heard: "um hello there", text: "Hello there", seconds: 2)
        library.record(said, keepHistory: false)
        library.record(said, keepInsights: false)
        let uses = try library.container.mainContext.fetch(FetchDescriptor<Activity>()).map(\.use)
        #expect(uses.map(\.words) == [3])
        #expect(uses.map(\.seconds) == [2])
        #expect(try entries(in: library).count == 1)
    }

    @Test func insightsStartWithTheHistoryThatIsThere() throws {
        let library = try Library(folder: nil)
        library.record(Transcript(app: "Slack", heard: "one two", text: ""), keepInsights: false)
        library.record(
            Transcript(app: "Mail", heard: "make it short", text: "", isEdit: true), keepInsights: false)
        library.startInsights()
        let insights = Insights(
            try library.container.mainContext.fetch(FetchDescriptor<Activity>()).map(\.use))
        #expect((insights.words, insights.dictations, insights.edits) == (2, 1, 1))
        #expect(insights.speed == nil)
    }

    @Test func forgetsHistoryAfterThirtyDays() throws {
        let library = try Library(folder: nil)
        let context = library.container.mainContext
        context.insert(
            HistoryEntry(date: .now.addingTimeInterval(-31 * 86_400), app: "Mail", heard: "", text: "old"))
        context.insert(
            HistoryEntry(date: .now.addingTimeInterval(-29 * 86_400), app: "Mail", heard: "", text: "recent"))
        library.record(Transcript(app: "Slack", heard: "um new", text: "New"))
        #expect(Set(try entries(in: library).map(\.text)) == ["recent", "New"])
    }

    @Test func isStillThereAfterReopening() throws {
        let folder = URL.temporaryDirectory.appending(path: "murmur-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try Library(folder: folder).record(Transcript(app: "Slack", heard: "um hi", text: "Hi"))
        let reopened = try Library(folder: folder)
        #expect(try entries(in: reopened).map(\.text) == ["Hi"])
    }
}
