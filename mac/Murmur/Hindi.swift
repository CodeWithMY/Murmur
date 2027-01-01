import Foundation

/// The languages Murmur can tell apart. The values are Whisper's names for them.
enum SpokenLanguage: String {
    case english = "en", hindi = "hi"

    /// Nil if it isn't clear, as with "No", "हाँ" or a cough.
    init?(english: Float, hindi: Float) {
        // English never gets more than 0.05 for Hindi. Short Hindi phrases can get as little as 0.25.
        if hindi >= 0.2 { self = .hindi } else if english >= 0.7 { self = .english } else { return nil }
    }
}

/// Hindi, also with English words in it.
enum Hindi {
    static let isOnKey = "speaksHindi"

    /// Whisper copies this style, and then leaves English words in English letters.
    static let example = "मैंने कल की meeting का report भेज दिया है। Please check करो। "

    static func isIn(_ text: some BidirectionalCollection<Character>) -> Bool { String(text).firstMatch(of: /\p{Script=Devanagari}/) != nil }

    /// Hindi sentences end with a danda. Whisper sometimes writes a full stop, or nothing.
    static func punctuated(_ text: String) -> String {
        let text = text.replacing(/(\p{Script=Devanagari})\.(?=\s|$)/) { "\($0.output.1)।" }
        guard let last = text.last, isIn(text), last.isLetter || last.isNumber else { return text }
        return text + "।"
    }

    /// Whisper says the same thing over and over if it was given the wrong language.
    static func isLoop(_ text: String) -> Bool {
        let words = Tidy.words(in: text)
        return words.count >= 6 && Set(words).count * 5 <= words.count * 2
    }

    /// Hindi is for people who speak it, because checking for it takes a little time.
    static var isLikely: Bool {
        Locale.current.region == .india || Locale.preferredLanguages.contains { $0.hasPrefix("hi") }
    }
}

/// Follows someone who switches between languages. It cuts the audio into pieces of one language each,
/// while they're still talking, and only where the language changes.
struct LanguageTracker {
    typealias Detect = ([Float]) async throws -> SpokenLanguage?

    private static let second = Int(WhisperModel.sampleRate)
    /// Loudness is measured in steps of this many samples.
    private static let step = second / 50

    let detect: Detect
    /// The language of everything before the current phrase, if it's known.
    private(set) var language: SpokenLanguage?
    private var phraseStart = 0
    /// What the current phrase seemed to be when it was this long.
    private var early: (length: Int, language: SpokenLanguage?)?

    init(detect: @escaping Detect) { self.detect = detect }

    /// Call as audio comes in. Returns where the language changed, and what it was before that.
    /// - Parameter isBehind: Whether there's more audio waiting. Then only what's needed is checked.
    mutating func next(in samples: [Float], isBehind: Bool = false) async throws -> (end: Int, language: SpokenLanguage)? {
        let length = samples.count - phraseStart
        if let end = Self.endOfPhrase(samples[phraseStart...]) {
            return try await endPhrase(at: end, in: samples)
        }
        // So that there's usually nothing left to check at the end.
        guard !isBehind else { return nil }
        let checked = early?.length ?? 0
        let half = Self.second / 2
        // At 0.8, 1.2 and 1.5 seconds, and then less often.
        if length >= (checked == 0 ? half * 8 / 5 : checked < 3 * half ? min(3 * half, checked * 3 / 2) : checked * 3 / 2) {
            early = (length, try await detect(Array(samples[phraseStart...])))
        }
        return nil
    }

    /// Call when there is no more audio.
    mutating func finish(_ samples: [Float]) async throws -> (end: Int, language: SpokenLanguage)? {
        guard phraseStart < samples.count, Self.hasSpeech(samples[phraseStart...]) else { return nil }
        return try await endPhrase(at: samples.count, in: samples)
    }

    /// Call after audio was taken off the start.
    mutating func removed(_ count: Int) {
        if count > phraseStart { early = nil }
        phraseStart = max(0, phraseStart - count)
        if phraseStart == 0 { language = nil }
    }

    private mutating func endPhrase(at end: Int, in samples: [Float]) async throws
        -> (end: Int, language: SpokenLanguage)?
    {
        let phrase = samples[phraseStart..<end]
        let new: SpokenLanguage?
        // A Hindi sentence can begin in English, as in "Server down है", so most of it has to be checked.
        if let early, early.language != nil, early.length * 3 / 2 >= phrase.count {
            new = early.language
        } else {
            new = try await detect(Array(phrase))
        }
        early = nil
        defer { phraseStart = end }
        guard let new else { return nil }
        defer { language = new }
        guard let language, language != new else { return nil }
        return (phraseStart, language)
    }

    private static func levels(_ samples: ArraySlice<Float>) -> [Float] {
        stride(from: samples.startIndex, to: samples.endIndex - step + 1, by: step).map { start in
            samples[start..<start + step].reduce(0) { $0 + $1 * $1 }.squareRoot()
        }
    }

    private static func isQuiet(_ levels: [Float]) -> (Float) -> Bool {
        let loud = levels.sorted()[levels.count * 9 / 10]
        return { $0 < loud / 5 }
    }

    private static func hasSpeech(_ samples: ArraySlice<Float>) -> Bool {
        samples.count >= second / 4 && samples.contains { abs($0) > 0.003 }
    }

    /// A phrase ends with a pause, or at the quietest moment if there isn't one for 5 seconds.
    static func endOfPhrase(_ samples: ArraySlice<Float>) -> Int? {
        guard samples.count >= second * 7 / 5 else { return nil }
        let levels = levels(samples)
        let isQuiet = isQuiet(levels)
        let pause = 18  // 0.36 seconds
        if levels.suffix(pause).allSatisfy(isQuiet), levels.count(where: { !isQuiet($0) }) >= 25 {
            return samples.startIndex + (levels.count - pause / 2) * step
        }
        guard samples.count >= 5 * second else { return nil }
        let quietest = (150..<240).min { levels[$0...($0 + 5)].reduce(0, +) < levels[$1...($1 + 5)].reduce(0, +) }!
        return samples.startIndex + (quietest + 3) * step
    }
}
