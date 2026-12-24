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

    private let cleaner = FakeCleaner()
    private let editor = FakeEditor()

    private func polisher(isCleanupOn: Bool = true) -> TextPolisher {
        TextPolisher(cleaner: cleaner, editor: editor, isCleanupOn: { isCleanupOn }, rules: { rules })
    }

    @Test func usesTheCleanedText() async {
        let polisher = TextPolisher(cleaner: FakeCleaner { _ in "Hello." }, editor: editor)
        #expect(await polisher.polish("um hello", app: "Slack") == "Hello.")
    }

    @Test func snippetsAndFixesWorkWithCleanupOff() async {
        let polisher = polisher(isCleanupOn: false)
        await polisher.warmUp(for: .dictate)
        let text = await polisher.polish("Open tape tied, here's my calendar link.", app: "Slack")
        #expect(text == "Open Tapetide, here's https://cal.example/me.")
        #expect(await cleaner.requests.isEmpty)
        #expect(await cleaner.warmUps == 0)
    }

    @Test func cleanupGetsTheDictionaryButNeverSnippetText() async {
        let text = await polisher().polish("Um, book via My calendar, link.", app: "Mail")
        #expect(
            await cleaner.requests == [
                .init(text: "Um, book via [[My calendar, link]].", app: "Mail", words: ["Tapetide"])
            ])
        #expect(text == "Um, book via https://cal.example/me.")
    }

    @Test func aSnippetAloneSkipsCleanup() async {
        #expect(await polisher().polish("Sign off.", app: "Mail") == "Thanks,\nMukesh")
        #expect(await cleaner.requests.isEmpty)
    }

    @Test func cleanupGetsTheStyleForTheApp() async {
        let polisher = TextPolisher(
            cleaner: cleaner, editor: editor, style: { $0 == "WhatsApp" ? .veryCasual : .formal })
        _ = await polisher.polish("hi", app: "WhatsApp")
        _ = await polisher.polish("hi", app: "Mail")
        #expect(await cleaner.requests.map(\.style) == [.veryCasual, .formal])
    }

    @Test func onlyEditsWarmUpClaude() async {
        await polisher().warmUp(for: .dictate)
        #expect(await cleaner.warmUps == 1)
        #expect(await editor.warmUps == 0)
        await polisher().warmUp(for: .edit)
        #expect(await editor.warmUps == 1)
    }

    @Test func editsUseTheDictionary() async throws {
        let text = try await polisher().edit("Old", instruction: "say tape tied", app: "Mail")
        #expect(text == "Old")
        #expect(
            await editor.edits == [
                .init(text: "Old", instruction: "say Tapetide", app: "Mail", words: ["Tapetide"])
            ])
    }

    @Test func aTransformsNameStandsForItsInstruction() async throws {
        let rules = TextPolisher.Rules(transforms: [("polish", "Rewrite this clearly")])
        let polisher = TextPolisher(cleaner: cleaner, editor: editor, rules: { rules })
        for said in ["Polish.", "polish the second line"] {
            _ = try await polisher.edit("Old", instruction: said, app: "Mail")
        }
        #expect(await editor.edits.map(\.instruction) == ["Rewrite this clearly", "polish the second line"])
    }

    @Test func veryLongTextIsRefused() async {
        await #expect(throws: EditError("That's too much text to edit at once")) {
            try await polisher().edit(String(repeating: "a", count: 12_001), instruction: "shorter", app: "Mail")
        }
        #expect(await editor.edits.isEmpty)
    }

    @Test func aStuckEditGivesUp() async {
        struct Stuck: TextEditing {
            func warmUp() async {}
            func edit(_ text: String, instruction: String, app: String, words: [String]) async -> String {
                await withUnsafeContinuation { (_: UnsafeContinuation<Void, Never>) in }
                return ""
            }
        }
        let polisher = TextPolisher(cleaner: cleaner, editor: Stuck(), editLimit: .milliseconds(100))
        await #expect(throws: EditError("The edit took too long")) {
            try await polisher.edit("Old", instruction: "shorter", app: "Mail")
        }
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

/// Returns the text unchanged unless told otherwise.
actor FakeCleaner: TextCleaning {
    struct Request: Equatable {
        let text: String, app: String, words: [String]
        var style = WritingStyle.automatic
    }

    private let reply: @Sendable (String) -> String
    private(set) var requests: [Request] = []
    private(set) var warmUps = 0

    init(reply: @escaping @Sendable (String) -> String = { $0 }) { self.reply = reply }

    func warmUp() { warmUps += 1 }

    func clean(_ text: String, app: String, words: [String], style: WritingStyle) -> String {
        requests.append(Request(text: text, app: app, words: words, style: style))
        return reply(text)
    }
}

/// Stands in for Claude. Returns the text unchanged unless told otherwise.
actor FakeEditor: TextEditing {
    struct Edit: Equatable {
        let text: String, instruction: String, app: String, words: [String]
    }

    private let reply: @Sendable (String) throws -> String
    private(set) var edits: [Edit] = []
    private(set) var warmUps = 0

    init(reply: @escaping @Sendable (String) throws -> String = { $0 }) { self.reply = reply }

    func warmUp() { warmUps += 1 }

    func edit(_ text: String, instruction: String, app: String, words: [String]) throws -> String {
        edits.append(Edit(text: text, instruction: instruction, app: app, words: words))
        return try reply(text)
    }
}
