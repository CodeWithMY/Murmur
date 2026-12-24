import AVFoundation
import Speech

/// Turns audio into text. Kept behind a protocol so another engine, such as Whisper,
/// can replace Apple's without touching the rest of the app.
protocol SpeechEngine: Sendable {
    /// The audio format `startSession` expects.
    func audioFormat() async throws -> AVAudioFormat
    /// Starts transcribing while audio is still arriving.
    func startSession(audio: AsyncStream<AudioChunk>) async throws -> any SpeechSession
}

protocol SpeechSession: Sendable {
    /// The whole transcript. Call once the audio stream has ended.
    func text() async throws -> String
    func cancel() async
}

enum SpeechError: LocalizedError {
    case unavailable, tooSlow

    var errorDescription: String? {
        switch self {
        case .unavailable: "Speech recognition isn't available on this Mac"
        case .tooSlow: "Speech recognition got stuck. Try again"
        }
    }
}

/// Apple's on-device speech engine. Audio never leaves the Mac.
actor AppleSpeechEngine: SpeechEngine {
    private struct Setup {
        let locale: Locale
        let format: AVAudioFormat
    }

    private static let options = SpeechAnalyzer.Options(
        priority: .userInitiated, modelRetention: .processLifetime)
    /// The best of 0.3, 0.5 and 1 second at rescuing short words with a clipped start.
    private static let leadIn = 0.5

    private var setup: Task<Setup, any Error>?

    func audioFormat() async throws -> AVAudioFormat {
        try await prepare().format
    }

    func startSession(audio: AsyncStream<AudioChunk>) async throws -> any SpeechSession {
        let setup = try await prepare()
        let transcriber = Self.makeTranscriber(setup.locale)
        let silence = AnalyzerInput(buffer: Self.silence(in: setup.format))
        let analyzer = SpeechAnalyzer(modules: [transcriber], options: Self.options)
        let results = Task {
            var text = ""
            for try await result in transcriber.results { text += String(result.text.characters) }
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let analysis = Task {
            // Without a pause first, a short word at the very start is often missed altogether.
            _ = try await analyzer.analyzeSequence(
                AsyncStream {
                    $0.yield(silence)
                    $0.finish()
                })
            return try await analyzer.analyzeSequence(audio.map { AnalyzerInput(buffer: $0.buffer) })
        }
        return AppleSpeechSession(analyzer: analyzer, analysis: analysis, results: results)
    }

    /// Picks the language and loads the model. Runs once; a failure is retried next time.
    private func prepare() async throws -> Setup {
        if let setup { return try await setup.value }
        let task = Task { try await Self.loadModel() }
        setup = task
        do {
            return try await task.value
        } catch {
            setup = nil
            throw error
        }
    }

    private static func loadModel() async throws -> Setup {
        let isEnglish = Locale.current.language.languageCode == .english
        let preferred = isEnglish ? Locale.current : Locale(identifier: "en_US")
        guard SpeechTranscriber.isAvailable,
            let locale = await SpeechTranscriber.supportedLocale(equivalentTo: preferred)
        else { throw SpeechError.unavailable }

        let transcriber = makeTranscriber(locale)
        // Only does something if macOS doesn't have this language's model yet.
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber])
        else { throw SpeechError.unavailable }

        let analyzer = SpeechAnalyzer(modules: [transcriber], options: options)
        try await analyzer.prepareToAnalyze(in: format)
        await analyzer.cancelAndFinishNow()
        return Setup(locale: locale, format: format)
    }

    private static func silence(in format: AVAudioFormat) -> AVAudioPCMBuffer {
        let frames = AVAudioFrameCount(leadIn * format.sampleRate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for channel in UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList) {
            if let data = channel.mData { memset(data, 0, Int(channel.mDataByteSize)) }
        }
        return buffer
    }

    private static func makeTranscriber(_ locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, preset: .transcription)
    }
}

private struct AppleSpeechSession: SpeechSession {
    let analyzer: SpeechAnalyzer
    /// Ends when the audio does, with the time of the last sample, or nil if there was no audio.
    let analysis: Task<CMTime?, any Error>
    let results: Task<String, any Error>

    func text() async throws -> String {
        guard let end = try await analysis.value else {
            // Finalizing without any audio never returns.
            await cancel()
            return ""
        }
        try await analyzer.finalizeAndFinish(through: end)
        return try await results.value
    }

    func cancel() async {
        analysis.cancel()
        results.cancel()
        await analyzer.cancelAndFinishNow()
    }
}
