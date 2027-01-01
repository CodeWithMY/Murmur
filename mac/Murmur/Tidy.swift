import AppKit

/// The rules for tidying up a transcript. Each one is careful to do nothing when unsure.
enum Tidy {
    // MARK: Leaving things out

    static func withoutFillers(_ text: String) -> String {
        let filler = #"(?:u+m+|u+h+m*|e+r+m+|h+m{2,})"#
        // "Hi Rahul, um, thanks" needs its comma.
        var text = text.replacingOccurrences(
            of: #"(?i)((?:^|[.!?] )(?:hi|hello|hey|dear|yes|yeah|no|so|well|okay|ok|thanks)(?: \p{L}+)?), \#(filler)\b,? "#,
            with: "$1, ", options: .regularExpression)
        text = replace(#"(,)?\s*\b\#(filler)\b(,)?"#, in: text) { match in
            // "We should, uh, ship it" loses both commas, but "Yes, um I think" keeps its one.
            match[1] != nil && match[2] == nil ? "," : ""
        }
        return replace(#"^you know,|, you know(?:,|(?=[.!?]|$))"#, in: text) { _ in "" }
    }

    static func withoutRepeats(_ text: String) -> String {
        // "I want to, I want to walk"
        let text = replace(#"\b((?:[\p{L}'’]+ ){1,4}[\p{L}'’]+)(?:[,.…]* \1\b)+"#, in: text) { $0[1] ?? "" }
        // "the the team". Other words can be doubled on purpose, as in "very very" or "had had".
        return replace(
            #"\b(the|an?|to|i|and|of|in|we|it|you|for|my|on|at|with|but|this|he|she|they|our|your|be|are|was|can|will|if)(?:,? \1\b)+"#,
            in: text
        ) { $0[1] ?? "" }
    }

    /// Corrections of a day or a number, which are easy to recognise: "at four, no, five".
    static func withSimpleCorrections(_ text: String) -> String {
        let cue = #"(?:no,? wait|wait,? no|no,? sorry|sorry|no|i mean|actually|or rather)(?:,? (?:make (?:that|it)))?"#
        let days = "monday|tuesday|wednesday|thursday|friday|saturday|sunday|today|tonight|tomorrow"
        let numbers =
            #"\d[\d.,:]*\d|\d|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|fifteen|twenty|thirty|forty|fifty|sixty|hundred"#
        return [days, numbers].reduce(text) { text, kind in
            replace(
                #"\b(?:\#(kind))\b[^.,!?\n]{0,20}[,.]? \#(cue),? (?:(?:to|at|on|by|for) )?(?=(?:\#(kind))\b)"#,
                in: text) { _ in "" }
        }
    }

    private static let correction = try! NSRegularExpression(
        pattern:
            #"\bno,? wait\b|\bwait,? no\b|\b(?:scratch|strike|delete) that\b|\bi mean\b|\bor rather\b|\bnever ?mind\b|\boops\b|[,.] (?:no,? )?(?:sorry|actually),? (?=\w)|, no, (?=\w)|\bactually,? (?:no\b|(?=make\b))|\bcorrection\b"#,
        options: .caseInsensitive)

    /// Whether the speaker may be taking something back.
    static func mayCorrect(_ text: String) -> Bool { afterCorrection(text) != nil }

    /// What was said after the speaker last seemed to take something back.
    private static func afterCorrection(_ text: String) -> Substring? {
        correction.matches(in: text, range: NSRange(text.startIndex..., in: text)).last
            .flatMap { Range($0.range, in: text) }.map { text[$0.upperBound...] }
    }

    /// Whether `result` is `original` without what was taken back: some words left out, but
    /// nothing added or moved, and nothing missing from the new version at the end.
    static func isCorrected(_ result: String, from original: String) -> Bool {
        let kept = words(in: result)
        guard kept.reversed().starts(with: words(in: String(afterCorrection(original) ?? "")).reversed())
        else { return false }
        var rest = words(in: original)[...]
        guard kept.count >= max(1, rest.count / 4) else { return false }
        for word in kept {
            guard let position = rest.firstIndex(of: word) else { return false }
            rest = rest[(position + 1)...]
        }
        return true
    }

    // MARK: Layout

    /// "New line" only counts as a command when it stands on its own, unlike in "a new line of shoes".
    static func withLineBreaks(_ text: String) -> String {
        var result = text
        for (word, breaks) in [("line", "\n"), ("paragraph", "\n\n")] {
            result = result.replacingOccurrences(
                of: #"(?:(^|[.!?:])|[,;]) ?(?:[Nn]ew|[Nn]ext) \#(word)(?:[.,:]|(?= \p{Lu})|$) ?"#,
                with: "$1" + breaks, options: .regularExpression)
        }
        return result.split(separator: "\n", omittingEmptySubsequences: false)
            .map { capitalized(String($0)) }.joined(separator: "\n")
    }

    /// Speech recognition writes 4:30 as 430 or 4.30.
    static func withTimes(_ text: String) -> String {
        sentences(in: text).map { sentence in
            let space = sentence.reversed().prefix(while: \.isWhitespace).reversed()
            return withTimesInSentence(String(sentence.dropLast(space.count))) + String(space)
        }.joined()
    }

    private static func withTimesInSentence(_ text: String) -> String {
        // "Bought at 4.30" is a price.
        let isAboutPrices = text.contains(
            /\b(?:price|priced|rate|ratio|bought|buy|sold|sell|share|shares|stock|trading|trades?|closed|opened|rupees|dollars|percent|points?)\b/
                .ignoresCase())
        // So is "a stop loss at 245", though "share it by 430" is a time.
        guard !text.contains(
            /\b(?:price|priced|bought|buy|sold|sell|shares|stocks?|trading|trades?|stop ?loss|targets?|strike|premium|nifty|sensex)\b/
                .ignoresCase())
        else { return text }
        let dot = isAboutPrices ? "" : #"|(?<!by )(?:[1-9]|1[0-2])\.[0-5][05]"#
        return replace(
            #"\b(at|by|until|till|before|after|around) ((?:[1-9]|1[0-2])[0-5][05]\#(dot))\b(?=[.,!?\n]|$| (?:am|pm|on|and|or|today|tonight|tomorrow|in|if|for|with|to|but|please|so|then|instead)\b)"#,
            in: text
        ) { match in
            let time = (match[2] ?? "").replacing(".", with: "")
            return "\(match[1] ?? "") \(time.dropLast(2)):\(time.suffix(2))"
        }
    }

    static func laidOutAsEmail(_ text: String) -> String {
        guard !text.contains("\n") else { return text }
        var text = text
        let greeting = "(?:Hi|Hello|Hey|Dear|Good (?:morning|afternoon|evening))"
        let name = #"(?: \p{Lu}[\p{L}.]*)"#
        // Whisper can leave out the comma, as in "Hi Rahul thanks for calling".
        text = text.replacingOccurrences(
            of: #"^(?:(\#(greeting)\#(name){0,3})[,.] (?=\S)|(\#(greeting)\#(name){1,3}) (?=\p{Ll}))"#,
            with: "$1$2,\n\n", options: .regularExpression)
        if let start = text.range(of: "\n\n") {
            text = text[..<start.upperBound] + capitalized(String(text[start.upperBound...]))
        }
        if let match = text.firstMatch(
            of: /(?<end>[.!?]),? ((?:Best|Kind|Warm)(?: regards| wishes)?|Regards|Thanks|Many thanks|Thank you|Cheers|Sincerely)[,.]? (\p{Lu}[\p{L}]*(?: \p{Lu}[\p{L}]*)?)\.?$/)
        {
            text = text[..<match.range.lowerBound] + "\(match.end)\n\n\(match.2),\n\(match.3)"
        }
        return text
    }

    // MARK: Style

    static func styled(_ text: String, _ style: WritingStyle, keeping words: [String]) -> String {
        switch style {
        case .automatic: return text
        case .formal:
            let text = capitalized(text)
            return text.last.map { $0.isLetter || $0.isNumber } == true ? text + (Hindi.isIn(text.suffix(20)) ? "।" : ".") : text
        case .casual: return withoutLastStop(text)
        case .veryCasual:
            let names = PhraseReplacer(words.map { ($0, $0) })
            return names.replacePhrases(in: withoutLastStop(text).lowercased())
        }
    }

    private static func withoutLastStop(_ text: String) -> String {
        text.hasSuffix("।") || text.hasSuffix(".") && !text.hasSuffix("..") ? String(text.dropLast()) : text
    }

    // MARK: Helpers

    /// Splits the text without losing any of it. "4.2" isn't the end of a sentence.
    static func sentences(in text: String) -> [String] {
        text.matches(of: /(?:[^.!?।\n]|[.!?](?=\S))+[.!?।]*\s*|\s+|[.!?।]+\s*/).map { String($0.0) }
    }

    static func words(in text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "’" }.map(String.init)
    }

    /// Gives a sentence back the capital letter and full stop that `original` had.
    static func finished(_ text: String, like original: String) -> String {
        let text = original.first(where: { !$0.isWhitespace })?.isUppercase == true ? capitalized(text) : text
        guard let stop = original.last(where: { !$0.isWhitespace }), ".!?".contains(stop),
            let last = text.last, last.isLetter || last.isNumber || last == "]"
        else { return text }
        return text + String(stop)
    }

    private static func capitalized(_ text: String) -> String {
        guard let first = text.firstIndex(where: { !$0.isWhitespace }) else { return text }
        return text[..<first] + text[first].uppercased() + text[text.index(after: first)...]
    }

    /// Replaces each match, then repairs the spacing and the capital letter if a sentence lost
    /// its first word.
    private static func replace(_ pattern: String, in text: String, with replacement: ([String?]) -> String)
        -> String
    {
        let regex = try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
        var result = ""
        var position = text.startIndex
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text), range.lowerBound >= position else { continue }
            result += text[position..<range.lowerBound]
            let groups = (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
            let new = replacement(groups)
            result += new
            position = range.upperBound
            guard new.isEmpty || new == "," else { continue }

            var rest = text[position...]
            let before = result.last { !$0.isWhitespace }
            let isStart = before == nil || ".!?\n".contains(before!) || result.last == "\n"
            if isStart { rest = rest.drop { $0 == " " || $0 == "," } } else { rest = rest.drop { $0 == " " } }
            position = rest.startIndex
            guard let next = rest.first else { continue }
            if let last = result.last, !last.isWhitespace, !".,!?;:".contains(next) { result += " " }
            if isStart, next.isLowercase {
                result += next.uppercased()
                position = rest.index(after: position)
            }
        }
        return (result + text[position...]).trimmingCharacters(in: .whitespaces)
    }
}

/// Recognises dictionary words that were misheard, such as "tape tied" for "Tapetide".
struct SpokenNames {
    private let entries: [(word: String, letters: String, sound: String)]

    init(_ words: [String]) {
        entries = words.map { ($0, Self.letters($0), Self.sound($0)) }.filter { !$0.1.isEmpty }
    }

    @MainActor
    func fix(_ text: String) -> String {
        guard !entries.isEmpty else { return text }
        let tokens = text.matches(of: /[\p{L}\p{N}'’]+/).map(\.range)
        var result = ""
        var position = text.startIndex
        var index = 0
        while index < tokens.count {
            var next = index + 1
            for count in (1...3).reversed() where index + count <= tokens.count {
                let range = tokens[index].lowerBound..<tokens[index + count - 1].upperBound
                let heard = String(text[range])
                // Never join words across a comma or full stop.
                guard !heard.contains(where: { ".,!?;:\n".contains($0) }), let word = match(heard) else { continue }
                result += text[position..<range.lowerBound] + word
                position = range.upperBound
                next = index + count
                break
            }
            index = next
        }
        return result + text[position...]
    }

    @MainActor
    private func match(_ heard: String) -> String? {
        let letters = Self.letters(heard)
        if let same = entries.first(where: { $0.letters == letters }) { return same.word }
        let isPhrase = heard.contains(" ")
        guard letters.count > 3, isPhrase || !Self.isEnglish(heard) else { return nil }
        let sound = Self.sound(heard)
        return entries.first { entry in
            guard entry.letters.first == letters.first || entry.sound.first == sound.first else { return false }
            let distance = Self.distance(entry.letters, letters)
            if entry.letters.count > 4, distance <= entry.letters.count / 4 { return true }
            // Long names can be spelled very differently and still be clear. Short phrases can't.
            let limit = sound.count > 4 ? entry.letters.count * 3 / 5
                : isPhrase ? entry.letters.count * 2 / 5 : (entry.letters.count + 1) / 2
            return entry.sound == sound && distance <= limit
                && (sound.count > 3 || !isPhrase && (sound.count > 2 || heard.first?.isUppercase == true))
        }?.word
    }

    @MainActor
    private static func isEnglish(_ word: String) -> Bool {
        NSSpellChecker.shared.checkSpelling(
            of: word, startingAt: 0, language: "en", wrap: false, inSpellDocumentWithTag: 0,
            wordCount: nil
        ).location == NSNotFound
    }

    private static func letters(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// The consonants, with ones that are easily confused made the same.
    private static func sound(_ text: String) -> String {
        var result = ""
        let letters = letters(text).replacing("ph", with: "f").replacing("bh", with: "v")
            .replacing("ch", with: "s")
        for letter in letters {
            let sound: Character? =
                switch letter {
                case "a", "e", "i", "o", "u", "y", "h", "w": nil
                case "c", "k", "q", "g": "k"
                case "z", "s", "x": "s"
                case "b", "p": "p"
                case "d", "t": "t"
                case "v", "f": "f"
                default: letter
                }
            if let sound, sound != result.last { result.append(sound) }
        }
        return result
    }

    private static func distance(_ a: String, _ b: String) -> Int {
        let b = Array(b)
        var row = Array(0...b.count)
        for (i, x) in a.enumerated() {
            var previous = row[0]
            row[0] = i + 1
            for (j, y) in b.enumerated() {
                (previous, row[j + 1]) = (row[j + 1], min(row[j + 1] + 1, row[j] + 1, previous + (x == y ? 0 : 1)))
            }
        }
        return row[b.count]
    }
}
