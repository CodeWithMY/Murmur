import AVFoundation
import os

/// Uses Whisper for its accuracy, and Apple's engine as a check on it.
///
/// Whisper makes up words when nobody is speaking, and now and then leaves out a sentence or repeats
/// one. Apple's engine doesn't, so its text is used if the two are very different, and also if
/// Whisper fails or takes too long.
struct WhisperEngine: SpeechEngine {
    let apple: any SpeechEngine
    let whisper: WhisperModel
    /// How long to wait for Whisper once Apple's engine has finished.
    var limit = Duration.seconds(4)
    /// The same if there may be Hindi, where Apple's text would be nonsense.
    var hindiLimit = Duration.seconds(8)
    /// Names and terms to listen for.
    let words: @MainActor @Sendable () -> [String]
    /// What's already written where the text will go, so that Whisper knows what it's about.
    var written: @Sendable () -> String? = { nil }
    /// Whether to expect Hindi as well as English.
    var expectsHindi: @Sendable () -> Bool = { false }
    /// Called with everything heard so far, each time a piece of long speech is done.
    var onPiece: @Sendable (String) -> Void = { _ in }

    func audioFormat() async throws -> AVAudioFormat {
        try await apple.audioFormat()
    }

    func startSession(audio: AsyncStream<AudioChunk>) async throws -> any SpeechSession {
        let (forApple, toApple) = AsyncStream.makeStream(of: AudioChunk.self)
        let (forWhisper, toWhisper) = AsyncStream.makeStream(of: AudioChunk.self)
        let copying = Task {
            for await chunk in audio {
                toApple.yield(chunk)
                toWhisper.yield(chunk)
            }
            toApple.finish()
            toWhisper.finish()
        }
        // Not on the main thread, because the app in front may be slow to answer.
        let context = Task.detached { [written] in written().map(Self.context) ?? "" }
        let words = await words()
        let expectsHindi = expectsHindi()
        let better = Task { [whisper, onPiece] in
            try await whisper.load()
            let context = await context.value
            let tracker = expectsHindi ? LanguageTracker { try await whisper.language(of: $0) } : nil
            return try await Self.transcribe(forWhisper, tracker: tracker, onPiece: onPiece) { samples, before, language in
                if language == .hindi {
                    let text = try await whisper.text(
                        of: samples, words: words, after: Hindi.isIn(before) ? before : "", in: .hindi)
                    if !Hindi.isLoop(text) { return Hindi.punctuated(text) }
                }
                // Hindi would make Whisper write English as Hindi.
                let before = Hindi.isIn(before) ? "" : before
                return try await whisper.text(
                    of: samples, words: words, after: context.isEmpty ? before : context + " " + before)
            }
        }
        do {
            let session = try await apple.startSession(audio: forApple)
            return WhisperSession(apple: session, better: better, limit: expectsHindi ? hindiLimit : limit, expectsHindi: expectsHindi)
        } catch {
            copying.cancel()
            better.cancel()
            throw error
        }
    }

    /// What's already written, if it's safe to show Whisper, which copies its style and language.
    /// Code and lower-case chat would cost the new text its capitals and question marks, and Hindi
    /// its English.
    static func context(from written: String) -> String {
        var text = written.suffix(200)
        if text.count < written.count {
            // It starts in the middle of a sentence, which says nothing about the style.
            guard let end = text.firstRange(of: /[.!?]\s+|\n/) else { return "" }
            text = text[end.upperBound...]
        }
        guard !text.contains(where: { $0.isLetter && !String($0).contains(/\p{Script=Latin}/) }),
            !text.contains(/(?:^|[.!?]\s|\n)[^\p{L}\p{N}\n]*\p{Ll}/)
        else { return "" }
        return text.split(whereSeparator: \.isNewline).compactMap { line in
            guard let start = line.firstIndex(where: { $0.isLetter || $0.isNumber }), line.contains(where: \.isLetter)
            else { return nil }
            let line = line[start...].trimmingCharacters(in: .whitespaces)
            return line + (line.last.map { ".!?".contains($0) } == true ? "" : ".")
        }.joined(separator: " ")
    }

    /// Transcribes long speech in pieces while the user is still talking. That keeps the wait at the
    /// end short, and Whisper is much less accurate on more than 30 seconds at once.
    static func transcribe(
        _ audio: AsyncStream<AudioChunk>, tracker: LanguageTracker? = nil, onPiece: (String) -> Void = { _ in },
        text: (_ samples: [Float], _ before: String, _ language: SpokenLanguage) async throws -> String
    ) async throws -> String {
        let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32, sampleRate: WhisperModel.sampleRate, channels: 1,
            interleaved: false)!
        let converter = ChunkConverter(to: format)
        var tracker = tracker
        var samples: [Float] = []
        var result = ""
        /// What came last in the same language. The other one would confuse Whisper.
        var last: (text: String, language: SpokenLanguage)?
        func add(_ end: Int, in language: SpokenLanguage) async throws {
            try Task.checkCancellation()
            let before = last?.language == language ? last!.text : ""
            let new = try await text(Array(samples[..<end]), before, language)
            samples.removeFirst(end)
            tracker?.removed(end)
            guard !new.isEmpty else { return }
            result += (result.isEmpty ? "" : " ") + new
            last = (before.isEmpty ? new : before + " " + new, language)
        }
        var started: ContinuousClock.Instant?, seconds = 0.0
        for await chunk in audio {
            let elapsed = (started ?? .now).duration(to: .now) / .seconds(1)
            started = started ?? .now
            guard let buffer = converter.convert(chunk.buffer)?.buffer, let data = buffer.floatChannelData
            else { continue }
            samples += UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength))
            seconds += Double(buffer.frameLength) / WhisperModel.sampleRate
            if let change = try await tracker?.next(in: samples, isBehind: elapsed > seconds + 0.5) {
                try await add(change.end, in: change.language)
                onPiece(result)
            }
            if let end = pause(in: samples) {
                try await add(end, in: tracker?.language ?? .english)
                onPiece(result)
            }
        }
        if let change = try await tracker?.finish(samples) { try await add(change.end, in: change.language) }
        if !samples.isEmpty { try await add(samples.count, in: tracker?.language ?? .english) }
        return result
    }

    /// Where to split, once there's enough audio: the quietest moment from 14 to 24 seconds in.
    static func pause(in samples: [Float]) -> Int? {
        let second = Int(WhisperModel.sampleRate)
        guard samples.count >= 24 * second else { return nil }
        let length = second / 5
        let quietest = stride(from: 14 * second, through: 24 * second - length, by: length / 4).min {
            loudness($0) < loudness($1)
        }
        func loudness(_ start: Int) -> Float {
            samples[start..<(start + length)].reduce(0) { $0 + $1 * $1 }
        }
        return quietest.map { $0 + length / 2 }
    }

    /// Whether Whisper's text is about as long as what Apple's engine heard.
    static func isPlausible(_ better: String, insteadOf heard: String) -> Bool {
        let (count, expected) = (better.wordCount, heard.wordCount)
        // Whisper sometimes hears a name in "new line".
        guard commands(in: better) >= commands(in: heard) else { return false }
        return count > 0 && count * 3 + 6 >= expected * 2 && count <= expected * 2 + 3
    }
}

extension WhisperEngine {
    private static func commands(in text: String) -> Int {
        text.matches(of: /\b(?:new|next) (?:line|paragraph)\b|\bscratch that\b/.ignoresCase()).count
    }

    /// Whisper always uses American spelling. Apple's engine uses the spelling of the user's region, so
    /// "color" becomes "colour" if that's what Apple's engine wrote.
    static func spelled(_ text: String, like heard: String) -> String {
        let known = Set(Tidy.words(in: heard))
        return text.replacing(/[\p{L}]{5,}/) { match in
            let word = String(match.output), lowercased = word.lowercased()
            guard !known.contains(lowercased) else { return word }
            let regional = [
                lowercased.replacing("or", with: "our"), lowercased.replacing(/er(?=s?$|ed$)/, with: "re"),
                lowercased.replacing(/([iy])z/) { "\($0.output.1)s" }, lowercased.replacing(/([ae])l(ed|ing|ers?)$/) { "\($0.output.1)ll\($0.output.2)" },
            ].first { $0 != lowercased && known.contains($0) }
            guard let regional else { return word }
            return word.first!.isUppercase ? regional.prefix(1).uppercased() + regional.dropFirst() : regional
        }
    }
}

private struct WhisperSession: SpeechSession {
    let apple: any SpeechSession
    let better: Task<String, any Error>
    let limit: Duration
    var expectsHindi = false

    func text() async throws -> String {
        let heard = try await apple.text()
        guard !heard.isEmpty || expectsHindi else {
            better.cancel()
            return ""
        }
        do {
            let text = try await withDeadline(limit, orThrow: SpeechError.tooSlow) { try await better.value }
            // Apple's engine only listens for English, so it can't judge Hindi.
            if Hindi.isIn(text) { return WhisperEngine.spelled(text, like: heard) }
            if heard.isEmpty { return "" }
            if WhisperEngine.isPlausible(text, insteadOf: heard) {
                return WhisperEngine.spelled(text, like: heard)
            }
            Logger.murmur.notice("Whisper heard \(text.wordCount) words, Apple \(heard.wordCount)")
        } catch {
            better.cancel()
            Logger.murmur.error("Whisper failed: \(error)")
        }
        return heard
    }

    func cancel() async {
        better.cancel()
        await apple.cancel()
    }
}
