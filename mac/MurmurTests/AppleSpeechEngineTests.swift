import AVFoundation
import Testing

/// Runs Apple's real speech engine on recorded audio, through the same conversion
/// step the microphone uses.
@Suite(.serialized, .timeLimit(.minutes(1)))
struct AppleSpeechEngineTests {
    private let engine = AppleSpeechEngine()

    /// The microphone opens slightly after the key is pressed, so the first 0.12 seconds are missing.
    @Test(arguments: [("clipped-yes.wav", "yes"), ("clipped-thanks.wav", "thanks")])
    func hearsOneWordWithAClippedStart(file: String, word: String) async throws {
        let text = try await engine.startSession(playing: file).text()
        #expect(text.lowercased().contains(word))
    }

    @Test func transcribesAudioArrivingAtLiveSpeed() async throws {
        let session = try await engine.startSession(playing: "review.m4a", atLiveSpeed: true)

        let clock = ContinuousClock()
        var text = ""
        let wait = try await clock.measure { text = try await session.text() }
        print("TRANSCRIPT: \(text)")
        print("WAIT AFTER SPEECH ENDED: \(wait)")

        let lowercased = text.lowercased()
        #expect(lowercased.contains("design review"))
        #expect(lowercased.contains("friday"))
        #expect(lowercased.contains("latency numbers"))
        #expect(wait < .seconds(1))
    }

    @Test func noAudioGivesNoText() async throws {
        let session = try await engine.startSession(audio: AsyncStream { $0.finish() })
        #expect(try await session.text() == "")
    }

    @Test func cancellingMidSpeechReturns() async throws {
        let (audio, continuation) = AsyncStream.makeStream(of: AudioChunk.self)
        let session = try await engine.startSession(audio: audio)
        continuation.finish()
        await session.cancel()
    }
}

extension SpeechEngine {
    /// Feeds in a recording in 100 ms pieces, as the microphone does.
    func startSession(playing name: String, atLiveSpeed: Bool = false) async throws
        -> any SpeechSession
    {
        let url = try #require(Bundle(for: BundleMarker.self).url(forResource: name, withExtension: nil))
        let file = try AVAudioFile(forReading: url)
        let converter = ChunkConverter(to: try await audioFormat())
        let (audio, continuation) = AsyncStream.makeStream(of: AudioChunk.self)
        let session = try await startSession(audio: audio)

        let frames: AVAudioFrameCount = 4800  // 100 ms at 48 kHz
        while file.framePosition < file.length {
            let buffer = try #require(
                AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames))
            try file.read(into: buffer, frameCount: frames)
            if let chunk = converter.convert(buffer) { continuation.yield(chunk) }
            if atLiveSpeed { try await Task.sleep(for: .milliseconds(100)) }
        }
        continuation.finish()
        return session
    }
}

private final class BundleMarker {}
