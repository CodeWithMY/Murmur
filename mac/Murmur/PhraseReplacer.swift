import Foundation

/// Replaces spoken phrases with other text, ignoring case and any punctuation the
/// speech engine put between the words. Longer phrases win over shorter ones.
struct PhraseReplacer {
    private let replacements: [String: String]
    private let pattern: NSRegularExpression?

    init(_ pairs: [(phrase: String, replacement: String)]) {
        let usable = pairs.map { (Self.words(in: $0.phrase), $0.replacement) }.filter { !$0.0.isEmpty }
        replacements = Dictionary(
            usable.map { ($0.0.joined(separator: " "), $0.1) }, uniquingKeysWith: { first, _ in first })
        let phrases = usable.map(\.0)
            .sorted { $0.joined().count > $1.joined().count }
            .map { $0.map(NSRegularExpression.escapedPattern).joined(separator: #"[^\p{L}\p{N}\p{M}]+"#) }
        pattern = phrases.isEmpty ? nil : try? NSRegularExpression(
            pattern: #"(?<![\p{L}\p{N}])(?:"# + phrases.joined(separator: "|") + #")(?![\p{L}\p{N}\p{M}])"#,
            options: .caseInsensitive)
    }

    /// The replacement, if the whole text is just one phrase.
    func replacement(forWhole text: String) -> String? {
        replacements[Self.words(in: text).joined(separator: " ")]
    }

    func replacePhrases(in text: String) -> String {
        rewrite(text) { _, replacement in replacement }
    }

    /// Wraps each phrase in [[double brackets]], which Claude is told to leave in place.
    func markPhrases(in text: String) -> String {
        rewrite(text) { phrase, _ in "[[\(phrase)]]" }
    }

    /// Replaces phrases marked by `markPhrases`, even if the brackets got lost on the way.
    func replaceMarked(in text: String) -> String {
        replacePhrases(in: text.replacing("[[", with: "").replacing("]]", with: ""))
    }

    /// Goes through the text once, so replacements are never searched for more phrases.
    private func rewrite(_ text: String, _ transform: (_ phrase: String, _ replacement: String) -> String)
        -> String
    {
        guard let pattern else { return text }
        var result = ""
        var position = text.startIndex
        for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text) else { continue }
            let phrase = String(text[range])
            result += text[position..<range.lowerBound]
            result += transform(phrase, replacement(forWhole: phrase) ?? phrase)
            position = range.upperBound
        }
        return result + text[position...]
    }

    private static func words(in text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
}
