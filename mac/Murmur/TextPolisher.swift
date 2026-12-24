import Foundation

/// Turns what was heard into what gets pasted: dictionary fixes, then cleanup, then snippets.
@MainActor
final class TextPolisher {
    struct Rules {
        /// Names and terms Claude should spell as given.
        var words: [String] = []
        /// Mishearings that are always replaced, even without Claude.
        var fixes: [(phrase: String, replacement: String)] = []
        var snippets: [(phrase: String, replacement: String)] = []
    }

    struct Result: Equatable {
        var text: String
        /// Why cleanup was skipped, if it should have happened.
        var problem: String?
    }

    static let cleanupKey = "cleanUpWithClaude"

    private let cleaner: any TextCleaning
    private let isCleanupOn: () -> Bool
    private let rules: () -> Rules

    init(
        cleaner: any TextCleaning, isCleanupOn: @escaping () -> Bool = { true },
        rules: @escaping () -> Rules = { Rules() }
    ) {
        self.cleaner = cleaner
        self.isCleanupOn = isCleanupOn
        self.rules = rules
    }

    func warmUp() async {
        if isCleanupOn() { await cleaner.warmUp() }
    }

    /// Never fails: if Claude can't help, the user still gets their own words.
    func polish(_ heard: String, app: String) async -> Result {
        let rules = rules()
        let snippets = PhraseReplacer(rules.snippets)
        if let text = snippets.replacement(forWhole: heard) { return Result(text: text) }

        let fixed = PhraseReplacer(rules.fixes).replacePhrases(in: heard)
        let withSnippets = snippets.replacePhrases(in: fixed)
        guard isCleanupOn() else { return Result(text: withSnippets) }
        do {
            // Claude sees only the spoken phrase, never the snippet's text.
            let cleaned = try await cleaner.clean(
                snippets.markPhrases(in: fixed), app: app, words: rules.words)
            return Result(text: snippets.replaceMarked(in: cleaned))
        } catch {
            return Result(text: withSnippets, problem: error.localizedDescription)
        }
    }
}
