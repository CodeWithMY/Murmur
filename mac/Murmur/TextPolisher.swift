import Foundation

/// Turns what was heard into what gets pasted. For dictation, that's dictionary fixes, then
/// cleanup, then snippets.
@MainActor
final class TextPolisher {
    struct Rules: Sendable {
        /// Names and terms to spell as given.
        var words: [String] = []
        /// Mishearings that are always replaced, even with cleanup off.
        var fixes: [(phrase: String, replacement: String)] = []
        var snippets: [(phrase: String, replacement: String)] = []
        /// Names that stand for a longer instruction in voice edits.
        var transforms: [(phrase: String, replacement: String)] = []
    }

    static let cleanUpKey = "cleanUp"
    /// About 2,000 words. More than this and Claude would take too long.
    static let longestEdit = 12_000

    private let cleaner: any TextCleaning
    private let editor: any TextEditing
    private let editLimit: Duration
    private let isCleanupOn: () -> Bool
    private let rules: () -> Rules
    private let style: (_ app: String) -> WritingStyle

    init(
        cleaner: any TextCleaning, editor: any TextEditing, isCleanupOn: @escaping () -> Bool = { true },
        rules: @escaping () -> Rules = { Rules() },
        style: @escaping (_ app: String) -> WritingStyle = { _ in .automatic },
        editLimit: Duration = .seconds(15)
    ) {
        self.cleaner = cleaner
        self.editor = editor
        self.isCleanupOn = isCleanupOn
        self.rules = rules
        self.style = style
        self.editLimit = editLimit
    }

    func warmUp(for mode: DictationController.Mode) async {
        switch mode {
        case .dictate: if isCleanupOn() { await cleaner.warmUp() }
        case .edit: await editor.warmUp()
        }
    }

    /// Gets a head start on long dictation, given all that was heard so far.
    func prepare(_ heard: String, app: String) async {
        guard isCleanupOn() else { return }
        let rules = rules()
        let fixed = PhraseReplacer(rules.fixes).replacePhrases(in: heard)
        await cleaner.prepare(PhraseReplacer(rules.snippets).markPhrases(in: fixed), app: app, words: rules.words)
    }

    func polish(_ heard: String, app: String) async -> String {
        let rules = rules()
        let snippets = PhraseReplacer(rules.snippets)
        if let text = snippets.replacement(forWhole: heard) { return text }

        let fixed = PhraseReplacer(rules.fixes).replacePhrases(in: heard)
        guard isCleanupOn() else { return snippets.replacePhrases(in: fixed) }
        // Cleanup sees only the spoken phrase, so it can't change the snippet's text.
        let cleaned = await cleaner.clean(
            snippets.markPhrases(in: fixed), app: app, words: rules.words, style: style(app))
        return snippets.replaceMarked(in: cleaned)
    }

    /// Changes text as the user asked.
    func edit(_ text: String, instruction: String, app: String) async throws -> String {
        guard text.count <= Self.longestEdit else {
            throw EditError("That's too much text to edit at once")
        }
        let rules = rules()
        let fixed = PhraseReplacer(rules.fixes).replacePhrases(in: instruction)
        let asked = PhraseReplacer(rules.transforms).replacement(forWhole: fixed) ?? fixed
        let limit = editLimit + .milliseconds(20) * text.wordCount
        return try await withDeadline(limit, orThrow: EditError("The edit took too long")) { [editor] in
            try await editor.edit(text, instruction: asked, app: app, words: rules.words)
        }
    }
}

extension String {
    var wordCount: Int { split(whereSeparator: \.isWhitespace).count }
}
