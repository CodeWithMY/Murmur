import AVFoundation
import Testing

@MainActor
struct DictationControllerTests {
    private let inserter = FakeInserter()

    private func makeController(
        replies: [FakeReply], recorder: FakeRecorder = FakeRecorder(),
        cleaner: FakeCleaner = FakeCleaner()
    ) -> DictationController {
        DictationController(
            engine: FakeEngine(replies: replies),
            polisher: TextPolisher(cleaner: cleaner),
            inserter: inserter, makeRecorder: { recorder })
    }

    @Test func pastesRawTextAndSaysWhyWhenCleanupFails() async {
        let cleaner = FakeCleaner { _ in throw CleaningError("Can't reach Claude") }
        let controller = makeController(replies: [.init("um hello")], cleaner: cleaner)
        controller.handle(.start)
        controller.handle(.finish)
        await controller.waitForDeliveries()
        #expect(inserter.inserted == ["um hello"])
        #expect(controller.phase == .message("Not cleaned up: Can't reach Claude"))
    }

    @Test func insertsWhatWasSaid() async {
        let recorder = FakeRecorder()
        let controller = makeController(replies: [.init("Hello")], recorder: recorder)
        controller.handle(.start)
        #expect(controller.phase == .listening)
        controller.handle(.finish)
        #expect(controller.phase == .transcribing)
        await controller.waitForDeliveries()
        #expect(inserter.inserted == ["Hello"])
        #expect(controller.lastTranscript == "Hello")
        #expect(controller.phase == .idle)
        #expect(await recorder.isStopped)
    }

    @Test func keepsSpokenOrderWhenTheFirstIsSlower() async {
        let controller = makeController(replies: [
            .init("first", delay: .milliseconds(500)), .init("second"),
        ])
        controller.handle(.start)
        try? await Task.sleep(for: .milliseconds(50))
        controller.handle(.finish)
        controller.handle(.start)
        try? await Task.sleep(for: .milliseconds(50))
        controller.handle(.finish)
        await controller.waitForDeliveries()
        #expect(inserter.inserted == ["first", "second"])
    }

    @Test func cancellingInsertsNothingAndStopsTheMicrophone() async throws {
        let recorder = FakeRecorder()
        let controller = makeController(replies: [.init("secret")], recorder: recorder)
        controller.handle(.start)
        controller.handle(.cancel)
        #expect(controller.phase == .idle)
        try await Task.sleep(for: .milliseconds(200))
        #expect(inserter.inserted.isEmpty)
        #expect(controller.lastTranscript == nil)
        #expect(await recorder.isStopped)
    }

    @Test func silenceShowsAMessage() async {
        let controller = makeController(replies: [.init("")])
        controller.handle(.start)
        controller.handle(.finish)
        await controller.waitForDeliveries()
        #expect(inserter.inserted.isEmpty)
        #expect(controller.phase == .message("Didn't catch that"))
    }

    @Test func microphoneFailureShowsWhileStillHolding() async throws {
        let recorder = FakeRecorder(error: AudioError.noMicrophone)
        let controller = makeController(replies: [.init("x")], recorder: recorder)
        controller.handle(.start)
        try await Task.sleep(for: .milliseconds(200))
        #expect(controller.phase == .message("No microphone found"))
        controller.handle(.finish)
        await controller.waitForDeliveries()
        #expect(inserter.inserted.isEmpty)
    }

    @Test func aFailedPasteKeepsTheTranscript() async {
        inserter.error = InsertError.secureField
        let controller = makeController(replies: [.init("kept")])
        var recorded: [String] = []
        controller.onTranscript = { _, heard, text in recorded = [heard, text] }
        controller.handle(.start)
        controller.handle(.finish)
        await controller.waitForDeliveries()
        #expect(controller.lastTranscript == "kept")
        #expect(recorded == ["kept", "kept"])
        #expect(controller.phase == .message("Can't type into a password field"))
    }
}

@MainActor
private final class FakeInserter: TextInserting {
    var inserted: [String] = []
    var error: (any Error)?

    func insert(_ text: String) async throws {
        if let error { throw error }
        inserted.append(text)
    }
}

private actor FakeRecorder: AudioRecording {
    private let error: (any Error)?
    private(set) var isStopped = false

    init(error: (any Error)? = nil) { self.error = error }

    func start(
        format: AVAudioFormat, onLevel: @escaping @Sendable (Float) -> Void
    ) throws -> AsyncStream<AudioChunk> {
        if let error { throw error }
        return AsyncStream { $0.finish() }
    }

    func stop() { isStopped = true }
}

private struct FakeReply: SpeechSession {
    let reply: String
    let delay: Duration

    init(_ reply: String, delay: Duration = .zero) {
        self.reply = reply
        self.delay = delay
    }

    func text() async throws -> String {
        try await Task.sleep(for: delay)
        return reply
    }

    func cancel() async {}
}

private actor FakeEngine: SpeechEngine {
    private var replies: [FakeReply]

    init(replies: [FakeReply]) { self.replies = replies }

    func audioFormat() -> AVAudioFormat {
        AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
    }

    func startSession(audio: AsyncStream<AudioChunk>) -> any SpeechSession {
        replies.removeFirst()
    }
}
