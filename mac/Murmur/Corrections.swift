import AppKit

/// A word that Murmur got wrong and the user put right.
struct Correction: Equatable {
    var word: String
    /// What Murmur wrote instead. Empty if that's an ordinary word, because replacing it every time
    /// would spoil sentences that do mean it.
    var heardAs = ""

    /// The names and terms the user put right in what was pasted. Ordinary words aren't included: they
    /// were misheard once, and there's nothing to learn from that.
    static func all(from pasted: String, to edited: String, isOrdinary: (String) -> Bool) -> [Correction] {
        let old = words(in: pasted), new = words(in: edited)
        return SafeRewrite.steps(from: old, to: new).compactMap { step in
            guard case .changed(let was, var now) = step, (1...3).contains(was.count), !now.isEmpty
            else { return nil }
            let before = old[was].map { $0.lowercased() }
            // After the last word, the user may have gone on writing.
            if was.upperBound == old.count {
                let end = now.prefix(3).first {
                    SafeRewrite.soundAlike(before, new[now.lowerBound...$0].map { $0.lowercased() })
                }
                guard let end else { return nil }
                now = now.lowerBound..<end + 1
            }
            guard now.count <= 3, SafeRewrite.soundAlike(before, new[now].map { $0.lowercased() }) else { return nil }

            let word = new[now].joined(separator: " "), heard = old[was].joined(separator: " ")
            guard (2...40).contains(word.count), (word + heard).allSatisfy({ $0 != "," && $0 != "[" }),
                word.contains(where: \.isLetter), heard.contains(where: \.isLetter),
                // The dictionary has some acronyms, such as SQL.
                !new[now].allSatisfy({ isOrdinary($0.lowercased()) })
                    || word.lowercased() != heard.lowercased() && word.dropFirst().contains(where: \.isUppercase)
            else { return nil }
            if word.lowercased() == heard.lowercased() {
                // A capital at the start is more likely about the sentence than the word.
                return word.dropFirst() == heard.dropFirst() ? nil : Correction(word: word)
            }
            let isSafe = was.count > 1 || !isOrdinary(heard.lowercased())
            return Correction(word: word, heardAs: isSafe ? heard : "")
        }
    }

    /// Whether the text is still there, rather than sent or deleted.
    static func isStillThere(_ pasted: String, in text: String) -> Bool {
        let old = words(in: pasted)
        let kept = SafeRewrite.steps(from: old, to: words(in: text)).count { if case .same = $0 { true } else { false } }
        return kept * 2 >= old.count
    }

    /// Whether a word is in the dictionary, in American or British English.
    @MainActor static func isOrdinary(_ word: String) -> Bool {
        ["en_US", "en_GB"].contains { language in
            NSSpellChecker.shared.checkSpelling(
                of: word, startingAt: 0, language: language, wrap: false, inSpellDocumentWithTag: 0,
                wordCount: nil
            ).location == NSNotFound
        }
    }

    private static func words(in text: String) -> [String] {
        SafeRewrite.words(in: text).map { String(text[$0.range]) }
    }
}

/// Looks at dictated text for a little while after it's pasted, to notice names the user puts right.
/// The text is only ever in memory. Nothing is saved unless the user says so.
@MainActor
final class CorrectionWatcher {
    static let isOnKey = "learnSpellings"

    struct Limits {
        var total = Duration.seconds(90)
        var interval = Duration.seconds(1)
        /// How many times in a row the text has to be the same. Until then the user may be typing.
        var settled = 3
    }

    /// Finds the pasted text in the app, and returns a way to read it again. Nil if the app won't say.
    typealias Finder = @MainActor (String) -> (@MainActor () -> String?)?

    private let limits: Limits
    private let find: Finder
    private let isOrdinary: @MainActor (String) -> Bool
    /// Asks the user about a correction. Returns false if it's not worth asking now.
    private let offer: @MainActor (Correction) -> Bool
    /// What was already offered since Murmur started. Nobody wants to say no twice.
    private var offered: Set<String> = []
    private(set) var watching: Task<Void, Never>?

    init(
        limits: Limits = Limits(), find: @escaping Finder = { FocusedText.reader(of: $0) },
        isOrdinary: @escaping @MainActor (String) -> Bool = { Correction.isOrdinary($0) },
        offer: @escaping @MainActor (Correction) -> Bool
    ) {
        self.limits = limits
        self.find = find
        self.isOrdinary = isOrdinary
        self.offer = offer
    }

    func stop() { watching?.cancel() }

    func watch(_ pasted: String) {
        stop()
        // Long enough for any message, and quick to compare.
        guard pasted.count <= 3000, let read = find(pasted) else { return }
        watching = Task {
            let deadline = ContinuousClock.now + limits.total
            var last = pasted, times = 0
            while ContinuousClock.now < deadline {
                try? await Task.sleep(for: limits.interval)
                guard !Task.isCancelled else { return }
                guard let text = read(), Correction.isStillThere(pasted, in: text) else {
                    // Sent, so the last version was the finished one.
                    return consider(last, insteadOf: pasted)
                }
                times = text == last ? times + 1 : 1
                last = text
                if times >= limits.settled { consider(text, insteadOf: pasted) }
            }
        }
    }

    private func consider(_ text: String, insteadOf pasted: String) {
        guard text != pasted else { return }
        for correction in Correction.all(from: pasted, to: text, isOrdinary: isOrdinary)
        where !offered.contains(correction.word) {
            if offer(correction) { offered.insert(correction.word) }
            return
        }
    }
}
