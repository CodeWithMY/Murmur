import Foundation
import Testing

struct SoundAlikesTests {
    private func fix(
        _ text: String, keeping words: [String] = [], limit: Duration = .seconds(5),
        choose: @escaping SoundAlikes.Choose
    ) async -> String {
        await SoundAlikes(choose: choose, limit: limit).fix(text, keeping: words)
    }

    /// The real model. Free, because it runs on this Mac.
    @Test(.enabled(if: AppleModel.isAvailable), arguments: [
        ("How many strokes will be remaining for HDFC-SML 250 after this cell?",
         "How many stocks will be remaining for HDFC-SML 250 after this sell?"),
        ("Place a cell order for 20 shares.", "Place a sell order for 20 shares."),
        ("Should I by more of this stock?", "Should I buy more of this stock?"),
        ("Cell all my shares of Infosys.", "Sell all my shares of Infosys."),
        ("Add a border to this sell in the spreadsheet.", "Add a border to this cell in the spreadsheet."),
    ])
    func usesTheWordThatMakesSense(heard: String, said: String) async {
        #expect(await fix(heard, choose: AppleModel.choose) == said)
    }

    @Test(.enabled(if: AppleModel.isAvailable), arguments: [
        "After this sell, how many do I have left?", "Add a border to this cell in the spreadsheet.",
        "My cell phone is dead.", "She swims with long, even strokes.", "Each cell shows one brush stroke.",
        "The patient is a 40 year old male.", "Send it to me by Friday.", "I want to sell my old laptop.",
    ])
    func keepsWordsThatAlreadyMakeSense(said: String) async {
        #expect(await fix(said, choose: AppleModel.choose) == said)
    }

    @Test func changesOnlyTheWordItself() async {
        let text = await fix("Cell it.  Is this 4.2% cell, or not?\nThe cells") { _, words in
            words.first { $0.hasPrefix("sell") }!
        }
        #expect(text == "Sell it.  Is this 4.2% sell, or not?\nThe sells")
    }

    @Test func aChangeNeedsTheSameAnswerTwice() async {
        #expect(await fix("After this sell, wait.") { _, words in words[1] } == "After this sell, wait.")
    }

    @Test func twoMisheardWordsAreJudgedTogether() async {
        // Each only looks wrong once the other is right.
        let text = await fix("How many strokes after this cell?") { sentence, words in
            let isAboutTrading = sentence.contains("stocks") || sentence.contains("sell")
            return words.first { ["stocks", "sell"].contains($0) == isAboutTrading }!
        }
        #expect(text == "How many stocks after this sell?")
    }

    @Test func leavesNamesAndShorthandAlone() async {
        let text = "I like The Strokes, [[my cell]], CELL and a cell-based one."
        #expect(await fix(text) { _, _ in Issue.record("Asked"); return "" } == text)
        #expect(await fix("The cell wall", keeping: ["Cell Press"]) { _, _ in Issue.record("Asked"); return "" } == "The cell wall")
    }

    @Test func ordinaryByIsNotWorthAsking() async {
        let text = "It was written by Maya and sent by noon."
        #expect(await fix(text) { _, _ in Issue.record("Asked"); return "" } == text)
    }

    @Test func keepsTheWordsWhenTheModelFailsOrIsStuck() async {
        let said = "After this cell, another cell."
        #expect(await fix(said) { _, _ in throw CancellationError() } == said)
        let started = ContinuousClock.now
        let stuck = await fix(said, limit: .milliseconds(200)) { _, _ in
            await withUnsafeContinuation { (_: UnsafeContinuation<Void, Never>) in }
            return ""
        }
        #expect(stuck == said)
        #expect(started.duration(to: .now) < .seconds(2))
    }
}
