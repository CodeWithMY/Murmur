import AVFoundation
import Testing

struct HindiTests {
    @Test func tellsLanguagesApart() {
        #expect(SpokenLanguage(english: 0.99, hindi: 0) == .english)
        #expect(SpokenLanguage(english: 0.09, hindi: 0.87) == .hindi)
        #expect(SpokenLanguage(english: 0.18, hindi: 0.23) == .hindi)
        #expect(SpokenLanguage(english: 0.04, hindi: 0) == nil)
    }

    @Test(arguments: [
        ("हाँ, ठीक है.", "हाँ, ठीक है।"), ("कल की meeting है. Please आना", "कल की meeting है। Please आना।"),
        ("क्या हुआ?", "क्या हुआ?"), ("It is 4.5 now", "It is 4.5 now"), ("", ""),
    ])
    func endsSentencesTheHindiWay(text: String, punctuated: String) {
        #expect(Hindi.punctuated(text) == punctuated)
    }

    @Test func noticesLoops() {
        #expect(Hindi.isLoop("सब्सक्राइब कर दो सब्सक्राइब कर दो सब्सक्राइब कर दो"))
        #expect(!Hindi.isLoop("भाई आज जिम नहीं जा रहा, बहुत थक गया हूँ।"))
        #expect(!Hindi.isLoop("नहीं नहीं"))
    }

    // MARK: Following the speaker

    /// Each part is a sound of one level, which stands for its language: 0.5 English, 0.6 Hindi, 0.7 unclear.
    private func pieces(_ parts: [(seconds: Double, level: Float)]) async throws -> [String] {
        let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        let samples = parts.flatMap { [Float](repeating: $0.level, count: Int($0.seconds * 16_000)) }
        let audio = AsyncStream { stream in
            for start in stride(from: 0, to: samples.count, by: 1600) {
                let part = samples[start..<min(start + 1600, samples.count)]
                let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1600)!
                buffer.frameLength = AVAudioFrameCount(part.count)
                for (index, sample) in part.enumerated() { buffer.floatChannelData![0][index] = sample }
                stream.yield(AudioChunk(buffer: buffer))
            }
            stream.finish()
        }
        let tracker = LanguageTracker { samples in
            let count = { (level: Float) in samples.count { abs($0 - level) < 0.01 } }
            return count(0.6) > count(0.5) ? .hindi : count(0.5) > count(0.7) ? .english : nil
        }
        var pieces: [String] = [], length = 0
        _ = try await WhisperEngine.transcribe(audio, tracker: tracker) { samples, _, language in
            length += samples.count
            pieces.append("\(language.rawValue) \((Double(samples.count) / 16_000).rounded())")
            return "text"
        }
        // Not a moment of it is lost or heard twice.
        #expect(abs(length - samples.count) < 200)
        return pieces
    }

    @Test func splitsOnlyWhereTheLanguageChanges() async throws {
        #expect(try await pieces([(3, 0.5), (0.5, 0), (3, 0.5), (0.5, 0), (3, 0.5)]) == ["en 10.0"])
        #expect(
            try await pieces([(3, 0.5), (0.5, 0), (4, 0.6), (0.5, 0), (3, 0.6), (0.5, 0), (2, 0.5)])
                == ["en 3.0", "hi 8.0", "en 2.0"])
    }

    @Test func unclearSoundsGoWithWhatIsAroundThem() async throws {
        #expect(try await pieces([(2, 0.7), (0.5, 0), (3, 0.6)]) == ["hi 6.0"])
        #expect(try await pieces([(3, 0.6), (0.5, 0), (2, 0.7)]) == ["hi 6.0"])
        #expect(try await pieces([(0.5, 0.7)]) == ["en 1.0"])
    }

    @Test func longSpeechInOneLanguageIsStillSplit() async throws {
        let parts = try await pieces((0..<8).flatMap { _ in [(4, 0.6), (0.5, 0)] })
        #expect(parts.count == 2 && parts.allSatisfy { $0.hasPrefix("hi") })
    }

    @Test func silenceIsNeverAPieceOfItsOwn() async throws {
        #expect(try await pieces([(7, 0), (3, 0.6), (6, 0)]).count == 1)
    }

    @Test func onlyChecksWhatItNeedsToWhenBehind() async throws {
        var checks = 0
        var tracker = LanguageTracker { _ in
            checks += 1
            return .english
        }
        let speech = [Float](repeating: 0.5, count: 2 * 16_000)
        _ = try await tracker.next(in: speech, isBehind: true)
        #expect(checks == 0)
        _ = try await tracker.next(in: speech)
        #expect(checks == 1)
        _ = try await tracker.finish(speech)
        #expect(checks == 1)
    }

    // MARK: Cleaning up

    @Test func theModelNeverSeesHindi() async {
        let text = "We should role back. भाई आज जिम नहीं जा रहा। Call me."
        let result = await LocalCleaner.rewritten(text, limit: .seconds(5)) {
            #expect(!Hindi.isIn($0))
            return $0.replacing("role", with: "roll")
        }
        #expect(result == "We should roll back. भाई आज जिम नहीं जा रहा। Call me.")
    }

    @Test(arguments: [
        "भाई आज जिम नहीं जा रहा, बहुत थक गया हूँ।", "कल की meeting postpone कर दो, client available नहीं है।",
        "जल्दी जल्दी चलो। धीरे धीरे मत करो।", "TCS के shares आज बहुत गिर गए, buy करना चाहिए क्या?",
    ])
    func cleanupLeavesHindiAlone(text: String) async {
        for app in ["Notes", "Mail", "Slack"] {
            #expect(await LocalCleaner().clean(text, app: app, words: ["Zerodha"], style: .automatic) == text)
        }
    }
}
