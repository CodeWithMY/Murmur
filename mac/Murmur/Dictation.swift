import Foundation

/// One press-and-hold of the dictation key: recording plus live transcription.
@MainActor
final class Dictation {
    /// Keeps recording briefly after release, so the last word isn't cut off.
    private static let tail = Duration.milliseconds(150)

    private let recorder: any AudioRecording
    private let session: Task<any SpeechSession, any Error>

    init(
        recorder: any AudioRecording, engine: any SpeechEngine,
        onLevel: @escaping @Sendable (Float) -> Void
    ) {
        self.recorder = recorder
        session = Task {
            let audio = try await recorder.start(format: engine.audioFormat(), onLevel: onLevel)
            return try await engine.startSession(audio: audio)
        }
    }

    /// Throws if the microphone or speech engine couldn't start.
    func waitUntilStarted() async throws {
        _ = try await session.value
    }

    /// Stops recording and returns what was said.
    func finish() async throws -> String {
        try? await Task.sleep(for: Self.tail)
        do {
            let session = try await session.value
            await recorder.stop()
            return try await session.text()
        } catch {
            await recorder.stop()
            throw error
        }
    }

    func cancel() async {
        let session = try? await session.value
        await recorder.stop()
        await session?.cancel()
    }
}
