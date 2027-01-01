import Foundation

/// Checks that a language model only did what it was asked to: put right words that were misheard,
/// leave out what the speaker took back, and lay out lists. Anything else, such as an answer or nicer
/// wording, isn't what the user said.
enum SafeRewrite {
    /// The new text, or nil if something else was changed. Where the words are the same, so is
    /// everything around them: models like to change commas and spelling too.
    static func checked(_ new: String, against old: String) -> String? {
        let isCorrecting = old.contains(cue)
        let shorthand = /\[\[.*?\]\]/
        guard isCorrecting || old.matches(of: shorthand).map(\.output) == new.matches(of: shorthand).map(\.output)
        else { return nil }
        let isList = new.contains(listMark)
        let before = words(in: old)
        // The numbers in front of a list aren't words that were said.
        let marks = new.matches(of: listMark).map(\.range)
        let after = words(in: new).filter { word in !marks.contains { $0.overlaps(word.range) } }
        guard !after.isEmpty, after.count * 4 >= before.count else { return nil }

        var changed = 0
        var result = "", position = new.startIndex
        /// Where the last word was in both, if it's the same.
        var last: (old: Int, new: Int)? = (-1, -1)
        for step in steps(from: before.map(\.key), to: after.map(\.key)) {
            switch step {
            case .same(let i, let j):
                let between = new[position..<after[j].range.lowerBound]
                if let last, last == (i - 1, j - 1), !between.contains(where: \.isNewline) {
                    result += old[(i == 0 ? old.startIndex : before[i - 1].range.upperBound)..<before[i].range.upperBound]
                } else {
                    result += between + new[after[j].range]
                }
                position = after[j].range.upperBound
                last = (i, j)
            case .changed(let was, let now):
                last = nil
                let left = before[was].map(\.key), added = after[now].map(\.key)
                if added.isEmpty {
                    let isRepeat = (2...6).contains(left.count)
                        && (before[was.upperBound...].map(\.key).starts(with: left)
                            || before[..<was.lowerBound].map(\.key).reversed().starts(with: left.reversed()))
                    guard isCorrecting || isRepeat || left.allSatisfy(fillers.contains)
                        || isList && left.allSatisfy(counting.contains)
                    else { return nil }
                } else {
                    guard !left.isEmpty, soundAlike(left, added) else { return nil }
                    changed += left.count
                    let end = after[now.upperBound - 1].range.upperBound
                    // British spelling sounds the same as American.
                    result += WhisperEngine.spelled(String(new[position..<end]), like: old)
                    position = end
                }
            }
        }
        guard changed <= max(2, before.count / 3) else { return nil }
        if !isList, let last, last == (before.count - 1, after.count - 1) {
            return result + old[before[last.old].range.upperBound...]
        }
        return result + new[position...]
    }

    private nonisolated(unsafe) static let cue =
        /\b(?:no|wait|sorry|actually|i mean|i meant|meant to say|rather|scratch|correct|make (?:it|that))\b/
        .ignoresCase()
    private nonisolated(unsafe) static let listMark = /(?:^|\n)[ \t]*(?:[\-•*]|\d+[.)])[ \t]+/
    private static let fillers: Set = [
        "um", "uh", "hmm", "erm", "you", "know", "like", "so", "basically", "well",
    ]
    private static let counting: Set = [
        "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "first", "second",
        "third", "number", "bullet", "point", "next", "and",
    ]
    /// Changing one of these fixes the grammar or the meaning, not a mishearing.
    private static let neverMisheard: Set = [
        "nothing", "anything", "something", "don't", "doesn't", "didn't", "can", "can't", "not", "is", "are",
        "was", "were", "has", "have", "gone", "went",
    ]

    private static func words(in text: String) -> [(key: String, range: Range<String.Index>)] {
        text.matches(of: /\[\[.*?\]\]|[\p{L}\p{M}\p{N}_'’.,:\-]*[\p{L}\p{M}\p{N}_]/)
            .map { ($0.output.lowercased().replacing("’", with: "'"), $0.range) }
    }

    static func soundAlike(_ a: [String], _ b: [String]) -> Bool {
        guard neverMisheard.isDisjoint(with: a), neverMisheard.isDisjoint(with: b) else { return false }
        let (a, b) = (a.joined(), b.joined())
        let (x, y) = (sound(a), sound(b))
        return x == y || likeness(x, y) >= 0.75 && likeness(a, b) >= 0.5
    }

    /// The first letter and the consonants, with ones that are easily confused made the same.
    private static func sound(_ text: String) -> String {
        let letters = text.filter { $0.isLetter || $0.isNumber }
            .replacing("ph", with: "f").replacing("wh", with: "w").replacing(/c(?=[eiy])/, with: "s")
        var result = ""
        for (index, letter) in letters.enumerated() {
            let isVowel = "aeiouyh".contains(letter)
            if index > 0, isVowel || letter == "w" { continue }
            let sound: Character =
                switch letter {
                case _ where isVowel: "a"
                case "c", "k", "q", "g": "k"
                case "z", "s", "x": "s"
                case "b", "p": "p"
                case "d", "t": "t"
                case "v", "f": "f"
                default: letter
                }
            if sound != result.last { result.append(sound) }
        }
        return result
    }

    /// From 0 to 1, how much of both is the same.
    private static func likeness(_ a: String, _ b: String) -> Double {
        let (a, b) = (Array(a), Array(b))
        guard !a.isEmpty || !b.isEmpty else { return 1 }
        return Double(2 * lengths(a, b)[0][0]) / Double(a.count + b.count)
    }

    private enum Step {
        case same(Int, Int)
        /// These words of the old text became these of the new one. Either can be empty.
        case changed(Range<Int>, Range<Int>)
    }

    private static func steps(from old: [String], to new: [String]) -> [Step] {
        let lengths = lengths(old, new)
        var result: [Step] = []
        var (i, j, startI, startJ) = (0, 0, 0, 0)
        func close() {
            if i > startI || j > startJ { result.append(.changed(startI..<i, startJ..<j)) }
        }
        while i < old.count || j < new.count {
            if i < old.count, j < new.count, old[i] == new[j] {
                close()
                result.append(.same(i, j))
                (i, j) = (i + 1, j + 1)
                (startI, startJ) = (i, j)
            } else if j == new.count || i < old.count && lengths[i + 1][j] >= lengths[i][j + 1] {
                i += 1
            } else {
                j += 1
            }
        }
        close()
        return result
    }

    /// The length of the longest common part of what's left of both, from each pair of positions.
    private static func lengths<T: Equatable>(_ a: [T], _ b: [T]) -> [[Int]] {
        var table = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in a.indices.reversed() {
            for j in b.indices.reversed() {
                table[i][j] = a[i] == b[j] ? table[i + 1][j + 1] + 1 : max(table[i + 1][j], table[i][j + 1])
            }
        }
        return table
    }
}
