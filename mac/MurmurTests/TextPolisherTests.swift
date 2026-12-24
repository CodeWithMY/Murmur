import Foundation
import Testing

@MainActor
struct TextPolisherTests {
    private let rules = TextPolisher.Rules(
        words: ["Tapetide"],
        fixes: [("tape tied", "Tapetide")],
        snippets: [
            ("my calendar link", "https://cal.example/me"),
            ("my link", "https://example.com"),
            ("sign off", "Thanks,\nMukesh"),
        ])

    private func polisher(_ cleaner: FakeCleaner, isCleanupOn: Bool = true) -> TextPolisher {
        TextPolisher(cleaner: cleaner, isCleanupOn: { isCleanupOn }, rules: { rules })
    }

    @Test func usesTheCleanedText() async {
        let result = await polisher(FakeCleaner { _ in "Hello." }).polish("um hello", app: "Slack")
        #expect(result == .init(text: "Hello."))
    }

    @Test func nothingIsSentWhenCleanupIsOff() async {
        let cleaner = FakeCleaner()
        let polisher = polisher(cleaner, isCleanupOn: false)
        await polisher.warmUp()
        let result = await polisher.polish("Open tape tied, here's my calendar link.", app: "Slack")
        #expect(result == .init(text: "Open Tapetide, here's https://cal.example/me."))
        #expect(await cleaner.requests.isEmpty)
        #expect(await cleaner.warmUps == 0)
    }

    @Test func claudeGetsTheDictionaryButNeverSnippetText() async {
        let cleaner = FakeCleaner()
        let result = await polisher(cleaner).polish("Um, book via My calendar, link.", app: "Mail")
        #expect(
            await cleaner.requests == [
                .init(text: "Um, book via [[My calendar, link]].", app: "Mail", words: ["Tapetide"])
            ])
        #expect(result.text == "Um, book via https://cal.example/me.")
    }

    @Test func snippetsSurviveLostBrackets() async {
        let cleaner = FakeCleaner { _ in "Book via my calendar link." }
        let result = await polisher(cleaner).polish("um book via my calendar link", app: "Mail")
        #expect(result.text == "Book via https://cal.example/me.")
    }

    @Test func aSnippetAloneSkipsClaude() async {
        let cleaner = FakeCleaner()
        #expect(await polisher(cleaner).polish("Sign off.", app: "Mail").text == "Thanks,\nMukesh")
        #expect(await cleaner.requests.isEmpty)
    }

    @Test func snippetsAndFixesStillWorkWhenClaudeFails() async {
        let cleaner = FakeCleaner { _ in throw CleaningError("Can't reach Claude") }
        let result = await polisher(cleaner).polish("tape tied my link", app: "Slack")
        #expect(result == .init(text: "Tapetide https://example.com", problem: "Can't reach Claude"))
    }
}

struct PhraseReplacerTests {
    @Test func matchesWholeWordsOnly() {
        let replacer = PhraseReplacer([("cal", "X")])
        #expect(replacer.replacePhrases(in: "Cal called about calories, cal.") == "X called about calories, X.")
    }

    @Test func replacementsAreNotReplacedAgain() {
        let replacer = PhraseReplacer([("a", "b"), ("b", "a")])
        #expect(replacer.replacePhrases(in: "a b") == "b a")
    }

    @Test func handlesOtherScriptsAndSpecialCharacters() {
        let replacer = PhraseReplacer([("मेरा पता", "Pune"), ("c++ (new)", "C++23")])
        #expect(replacer.replacePhrases(in: "यह मेरा पता है") == "यह Pune है")
        #expect(replacer.replacePhrases(in: "use C++ new now") == "use C++23 now")
    }

    @Test func emptyPhrasesDoNothing() {
        let replacer = PhraseReplacer([("", "X"), (" , ", "Y")])
        #expect(replacer.replacePhrases(in: "hello, there") == "hello, there")
        #expect(replacer.replacement(forWhole: "...") == nil)
    }
}

/// Stands in for Claude. Returns the text unchanged unless told otherwise.
actor FakeCleaner: TextCleaning {
    struct Request: Equatable {
        let text: String, app: String, words: [String]
    }

    private let reply: @Sendable (String) throws -> String
    private(set) var requests: [Request] = []
    private(set) var warmUps = 0

    init(reply: @escaping @Sendable (String) throws -> String = { $0 }) { self.reply = reply }

    func warmUp() { warmUps += 1 }

    func clean(_ text: String, app: String, words: [String]) throws -> String {
        requests.append(Request(text: text, app: app, words: words))
        return try reply(text)
    }
}
