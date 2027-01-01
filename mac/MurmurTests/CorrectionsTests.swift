import Foundation
import Testing

@MainActor
struct CorrectionsTests {
    private func learned(_ pasted: String, _ edited: String) -> [Correction] {
        Correction.all(from: pasted, to: edited) { Correction.isOrdinary($0) }
    }

    @Test(arguments: [
        ("Open the tape tied dashboard.", "Open the Tapetide dashboard.", "Tapetide", "tape tied"),
        ("Ask tapetied about it.", "Ask Tapetide about it.", "Tapetide", "tapetied"),
        // "sequel" is a word of its own, so it mustn't always be replaced.
        ("Write a sequel query.", "Write a SQL query.", "SQL", ""),
        ("Send it to my iphone today.", "Send it to my iPhone today.", "iPhone", ""),
        // The user went on writing after the last word.
        ("Look it up in tape tied", "Look it up in Tapetide and then call me back", "Tapetide", "tape tied"),
    ])
    func learnsNames(pasted: String, edited: String, word: String, heardAs: String) {
        #expect(learned(pasted, edited) == [Correction(word: word, heardAs: heardAs)])
    }

    @Test(arguments: [
        ("We should role back.", "We should roll back."),
        ("See you on friday.", "See you on Friday."),
        ("That is very good.", "That is VERY good."),
        ("Call Maya tomorrow.", "Call Siobhan tomorrow."),
        ("The meeting is at 245.", "The meeting is at 2:45."),
        ("Send the report.", "Send the report to Siobhan."),
        ("Send the report to Maya.", "Send the report."),
        ("It works.", "It works."),
    ])
    func learnsNothingFromOtherChanges(pasted: String, edited: String) {
        #expect(learned(pasted, edited).isEmpty)
    }

    // MARK: Watching

    /// Shows each version of the text once, then the last one for good.
    private func offers(
        for versions: [String?], pasted: String = "Ask tapetied about it.", accepts: Bool = true
    ) async -> [Correction] {
        var left = versions, offers: [Correction] = []
        let watcher = CorrectionWatcher(
            limits: .init(total: .milliseconds(400), interval: .milliseconds(10)),
            find: { _ in { left.count > 1 ? left.removeFirst() : left[0] } },
            isOrdinary: { Correction.isOrdinary($0) },
            offer: {
                offers.append($0)
                return accepts
            })
        watcher.watch(pasted)
        await watcher.watching?.value
        return offers
    }

    @Test func offersOnceWhenTypingStops() async {
        let offers = await offers(for: [
            "Ask tapetied about it.", "Ask tapeti about it.", "Ask Tapeti about it.", "Ask Tapetide about it.",
        ])
        #expect(offers == [Correction(word: "Tapetide", heardAs: "tapetied")])
    }

    @Test(arguments: [nil, "", "Type a message"])
    func offersWhenTheMessageIsSentRightAway(after: String?) async {
        let offers = await offers(for: ["Ask Tapetide about it.", after])
        #expect(offers.map(\.word) == ["Tapetide"])
    }

    @Test func staysQuietIfNothingChanged() async {
        #expect(await offers(for: ["Ask tapetied about it."]).isEmpty)
        #expect(await offers(for: [nil]).isEmpty)
    }

    @Test func stopsForTheNextDictation() async throws {
        var offers = 0
        let watcher = CorrectionWatcher(
            limits: .init(interval: .milliseconds(20)), find: { _ in { "Ask Tapetide about it." } },
            offer: { _ in
                offers += 1
                return true
            })
        watcher.watch("Ask tapetied about it.")
        watcher.stop()
        await watcher.watching?.value
        #expect(offers == 0)
    }

    // MARK: Saving

    @Test func savesASpellingAndAddsToIt() throws {
        let library = try Library(folder: nil)
        let first = Correction(word: "Tapetide", heardAs: "tape tied")
        #expect(library.learn(first, save: false))
        #expect(library.rules.words.isEmpty)
        #expect(library.learn(first))
        #expect(!library.learn(first))
        #expect(!library.learn(Correction(word: "Tapetide")))
        #expect(library.learn(Correction(word: "Tapetide", heardAs: "tap ID")))
        #expect(library.rules.words == ["Tapetide"])
        #expect(PhraseReplacer(library.rules.fixes).replacePhrases(in: "tape tied, tap ID") == "Tapetide, Tapetide")
    }
}
