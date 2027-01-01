import AVFoundation
import Testing

private enum Prepared {
    static let folder = URL(filePath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "whisper/build")
    static let isReady = FileManager.default.fileExists(atPath: folder.appending(path: "whisper.bin").path)
}

/// Whisper as the app uses it. These only run after `whisper/prepare.sh`.
@Suite(.serialized, .enabled(if: Prepared.isReady), .timeLimit(.minutes(1)))
final class WhisperTests {
    private let whisper = WhisperModel(
        files: .init(
            libraries: Prepared.folder.appending(path: "lib"),
            model: Prepared.folder.appending(path: "whisper.bin")))
    deinit { whisper.close() }

    private func hear(_ name: String, words: [String] = []) async throws -> String {
        // The first time on a Mac takes a while, and the app does it when it starts.
        try await whisper.load()
        let engine = WhisperEngine(apple: AppleSpeechEngine(), whisper: whisper, words: { words })
        return try await engine.startSession(playing: name).text()
    }

    @Test func hearsNamesFromTheDictionary() async throws {
        let text = try await hear("names.m4a", words: ["Siobhan", "Aneesh", "Tapetide", "Zerodha"])
        for name in ["Siobhan", "Aneesh", "Tapetide", "Zerodha"] { #expect(text.contains(name)) }
    }

    @Test(arguments: [("clipped-yes.wav", "yes"), ("clipped-thanks.wav", "thanks"), ("review.m4a", "latency")])
    func hearsWhatApplesEngineHears(file: String, word: String) async throws {
        #expect(try await hear(file).lowercased().contains(word))
    }

    /// An English sentence, a Hindi one and another in English.
    @Test func keepsEachSentenceInItsLanguage() async throws {
        try await whisper.load()
        let engine = WhisperEngine(
            apple: AppleSpeechEngine(), whisper: whisper, words: { [] }, expectsHindi: { true })
        let text = try await engine.startSession(playing: "hindi.wav").text()
        #expect(text.hasPrefix("Can you send me the quarterly report"))
        #expect(text.contains("जिम नहीं जा रहा"))
        #expect(text.hasSuffix("because the login page is broken."))
    }

    /// Whisper by itself hears "Thank you" here.
    @Test func silenceGivesNoText() async throws {
        let engine = WhisperEngine(apple: AppleSpeechEngine(), whisper: whisper, words: { [] })
        let format = try await engine.audioFormat()
        let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(format.sampleRate * 2))!
        silence.frameLength = silence.frameCapacity
        let audio = AsyncStream {
            $0.yield(AudioChunk(buffer: silence))
            $0.finish()
        }
        #expect(try await engine.startSession(audio: audio).text() == "")
    }

    @Test func canBeClosedTwiceAndIsNotLoadedAgain() async throws {
        try await whisper.load()
        whisper.close()
        whisper.close()
        await #expect(throws: (any Error).self) {
            _ = try await whisper.text(of: [Float](repeating: 0, count: 16_000), words: [], after: "")
        }
    }
}

/// How Whisper's text and Apple's are combined.
struct WhisperEngineTests {
    private struct Heard: SpeechEngine, SpeechSession {
        let heard: String
        func audioFormat() async throws -> AVAudioFormat { AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)! }
        func startSession(audio: AsyncStream<AudioChunk>) async throws -> any SpeechSession { self }
        func text() async throws -> String { heard }
        func cancel() async {}
    }

    @Test func applesTextIsUsedIfWhisperCannotRun() async throws {
        let missing = URL(filePath: "/nowhere")
        let engine = WhisperEngine(
            apple: Heard(heard: "Hello there"), whisper: WhisperModel(files: .init(libraries: missing, model: missing)),
            words: { [] })
        #expect(try await engine.startSession(audio: AsyncStream { $0.finish() }).text() == "Hello there")
    }

    @Test(arguments: [
        ("Yes.", "yes", true), ("Ask Siobhan about it.", "Ask shiv on about it", true), ("", "Hello there", false),
        ("Thank you.", "Please send me the three files before lunch tomorrow", false),
        ("no no no no no no no no no no", "no", false),
        ("Milk and eggs, New Lyle, two onions.", "Milk and eggs. New line. Two onions.", false),
    ])
    func veryDifferentTextIsNotTrusted(better: String, heard: String, isPlausible: Bool) {
        #expect(WhisperEngine.isPlausible(better, insteadOf: heard) == isPlausible)
    }

    @Test func usesTheSpellingOfTheRegion() {
        let heard = "I love the colour of the centre. The travelling show is organised, and we analyse the filling"
        #expect(
            WhisperEngine.spelled("Color of the centers and center. Traveling, organized, analyze", like: heard)
                == "Colour of the centers and centre. Travelling, organised, analyse")
        // Not the same word, only similar.
        #expect(WhisperEngine.spelled("The filing is for the actors", like: heard + " four") == "The filing is for the actors")
        #expect(WhisperEngine.spelled("The color", like: "The color") == "The color")
    }

    @Test(arguments: [
        ("I sold ten. And then?", "I sold ten. And then?"),
        ("hey are you around\n\nyeah maybe like 6 ish", ""), ("Yes. ok then", ""), ("func add() {\n    ", ""),
        ("- Milk\n- Eggs\n- ", "Milk. Eggs."), ("I think that", "I think that."),
        (String(repeating: "word ", count: 50) + "end. Sell ten. Then", "Sell ten. Then."),
        (String(repeating: "word ", count: 50), ""),
        ("Olá, às três", "Olá, às três."),
        ("See you. नमस्ते", ""), ("12 300\n***", ""), ("", ""),
    ])
    func whatIsAlreadyWrittenIsMadeSafeToCopy(written: String, context: String) {
        #expect(WhisperEngine.context(from: written) == context)
    }

    private func audio(_ parts: [(seconds: Double, level: Float)]) -> AsyncStream<AudioChunk> {
        let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        let samples = parts.flatMap { part in [Float](repeating: part.level, count: Int(part.seconds * 16_000)) }
        return AsyncStream { stream in
            for start in stride(from: 0, to: samples.count, by: 1600) {
                let piece = samples[start..<min(start + 1600, samples.count)]
                let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1600)!
                buffer.frameLength = AVAudioFrameCount(piece.count)
                for (index, sample) in piece.enumerated() { buffer.floatChannelData![0][index] = sample }
                stream.yield(AudioChunk(buffer: buffer))
            }
            stream.finish()
        }
    }

    @Test func longSpeechIsSplitWhereItIsQuiet() async throws {
        var lengths: [Double] = [], before: [String] = []
        var early: [String] = []
        let text = try await WhisperEngine.transcribe(
            audio([(18, 0.5), (0.4, 0), (20, 0.5)]), onPiece: { early.append($0) }
        ) {
            lengths.append(Double($0.count) / 16_000)
            before.append($1)
            #expect($2 == .english)
            return "piece \(lengths.count)"
        }
        #expect(text == "piece 1 piece 2")
        #expect(early == ["piece 1"])
        #expect(before == ["", "piece 1"])
        #expect(abs(lengths[0] - 18.2) < 0.15)
        #expect(abs(lengths.reduce(0, +) - 38.4) < 0.01)
    }

    @Test func shortSpeechIsNotSplit() async throws {
        var count = 0
        _ = try await WhisperEngine.transcribe(audio([(10, 0.5), (1, 0), (12, 0.5)])) { _, _, _ in count += 1; return "" }
        #expect(count == 1)
    }

    @Test func wordsAreSplitTheWayWhisperLearned() {
        let tokens = WhisperTokens(["a", "b", "c", " ", "bc", "ab", " a"].map { Array($0.utf8) })
        // "bc" was learned before "ab", so it's joined first, though "ab" comes first in the word.
        #expect(tokens.split("abc abc") == [0, 4, 6, 4])
    }

    @Test func thePromptAlwaysFits() {
        #expect(WhisperTokens.prompt(words: [], after: "") == "")
        #expect(WhisperTokens.prompt(words: ["Aneesh", "Zerodha"], after: "Hi.").hasSuffix("include Aneesh, Zerodha. Hi."))
        let long = WhisperTokens.prompt(words: (0..<900).map { "Name\($0)" }, after: String(repeating: "word ", count: 900))
        #expect(long.count < 700)
    }
}
