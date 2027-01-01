import Foundation

/// Puts right words that were heard as another word with the same sound, such as "after this cell"
/// for "after this sell". Only the meaning can tell those apart, so a language model chooses.
///
/// It can only choose between the two words, so it can't change, add or answer anything else.
struct SoundAlikes {
    /// Returns whichever of the words fits best where the sentence has a blank.
    typealias Choose = @Sendable (_ sentence: String, _ words: [String]) async throws -> String

    /// What was heard, and what may have been said. Each question takes about 0.2 seconds, so common
    /// words that are hardly ever wrong, such as "stock", aren't here the other way around.
    private static let pairs = [
        "cell": "sell", "cells": "sells", "sell": "cell", "sells": "cells",
        "stroke": "stock", "strokes": "stocks", "by": "buy", "male": "mail", "sail": "sale",
        "prophet": "profit", "prophets": "profits", "brake": "break",
    ]

    let choose: Choose
    /// For the whole text. Sentences that there's no time for stay as they were heard.
    let limit: Duration

    /// - Parameter words: Names and terms the user has spelled out, which are never changed.
    func fix(_ text: String, keeping words: [String]) async -> String {
        let deadline = ContinuousClock.now + limit
        let kept = Set(words.flatMap(Tidy.words))
        var sentences = Tidy.sentences(in: text)
        for index in sentences.indices {
            let sentence = Sentence(sentences[index], keeping: kept)
            let left = ContinuousClock.now.duration(to: deadline)
            guard !sentence.doubts.isEmpty, left > .zero else { continue }
            if let changed = try? await withDeadline(left, orThrow: CancellationError(), { [choose] in
                try await sentence.misheard(choose)
            }) {
                sentences[index] = sentence.text(changing: changed)
            }
        }
        return sentences.joined()
    }

    private struct Sentence: Sendable {
        /// The text around the doubtful words: one more piece than there are doubts.
        private var pieces: [String] = []
        private(set) var doubts: [(heard: String, other: String)] = []

        init(_ text: String, keeping kept: Set<String>) {
            // Shorthand is in [[double brackets]] here, and is replaced as a whole later.
            let shorthand = text.ranges(of: /\[\[.*?\]\]/)
            var position = text.startIndex
            for match in text.matches(of: /[\p{L}\p{N}'’\-]+/) {
                let heard = String(match.output), lowercased = heard.lowercased()
                guard let other = SoundAlikes.pairs[lowercased], !kept.contains(lowercased),
                    !shorthand.contains(where: { $0.overlaps(match.range) })
                else { continue }
                let before = Tidy.words(in: String(text[..<match.range.lowerBound]))
                // "The Strokes" is a name, and so is "CELL".
                guard heard == lowercased || before.isEmpty && heard.dropFirst() == lowercased.dropFirst()
                else { continue }
                // "By" is in every other sentence, but rarely where a verb goes.
                if lowercased == "by", !before.suffix(1).allSatisfy(SoundAlikes.beforeVerbs.contains) { continue }
                let isCapital = heard != lowercased
                pieces.append(String(text[position..<match.range.lowerBound]))
                doubts.append((heard, isCapital ? other.prefix(1).uppercased() + other.dropFirst() : other))
                position = match.range.upperBound
            }
            pieces.append(String(text[position...]))
        }

        func text(changing changed: Set<Int>, blank: Int? = nil) -> String {
            var text = pieces[0]
            for (index, doubt) in doubts.enumerated() {
                text += index == blank ? "___" : changed.contains(index) ? doubt.other : doubt.heard
                text += pieces[index + 1]
            }
            return text
        }

        /// Which of the words to change.
        func misheard(_ choose: Choose) async throws -> Set<Int> {
            // Two misheard words make each other look right, as in "how many strokes after this
            // cell". So first see if each one fits once the others are changed too.
            let all = Set(doubts.indices)
            if doubts.count > 1 {
                var fitsAll = true
                for index in doubts.indices where fitsAll {
                    fitsAll = try await isMisheard(index, changing: all, choose)
                }
                if fitsAll { return all }
            }
            var changed: Set<Int> = []
            for index in doubts.indices where try await isMisheard(index, changing: changed, choose) {
                changed.insert(index)
            }
            return changed
        }

        /// The model leans towards one place in the list, so a change needs the same answer both
        /// ways round.
        private func isMisheard(_ index: Int, changing changed: Set<Int>, _ choose: Choose) async throws -> Bool {
            let sentence = text(changing: changed, blank: index)
                .replacing("[[", with: "").replacing("]]", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let heard = doubts[index].heard.lowercased(), other = doubts[index].other.lowercased()
            guard try await choose(sentence, [heard, other]) == other else { return false }
            return try await choose(sentence, [other, heard]) == other
        }
    }

    private static let beforeVerbs: Set = [
        "to", "i", "we", "you", "they", "should", "could", "can", "will", "would", "shall", "must", "might",
        "don't", "didn't", "let's", "please", "i'll", "we'll", "not", "never",
    ]
}
