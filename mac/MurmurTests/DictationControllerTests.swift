import AVFoundation
import Testing

@MainActor
struct DictationControllerTests {
    private let inserter = FakeInserter()

    private func makeController(
        replies: [FakeReply], recorder: FakeRecorder = FakeRecorder(),
        cleaner: FakeCleaner = FakeCleaner(), editor: FakeEditor = FakeEditor(), limits: DictationController.Limits = .init()
    ) -> DictationController {
        DictationController(
            engine: FakeEngine(replies: replies),
            polisher: TextPolisher(cleaner: cleaner, editor: editor),
            inserter: inserter, limits: limits, makeRecorder: { recorder })
    }

    @Test func pastesTheCleanedText() async {
        let controller = makeController(replies: [.init("um hello")], cleaner: FakeCleaner { _ in "Hello." })
        controller.handle(.start)
        controller.handle(.finish)
        await controller.waitForDeliveries()
        #expect(inserter.inserted == ["Hello."])
    }

    @Test func saysWhatWasInsertedButNotWhenThatFailed() async {
        var inserted: [String] = []
        for error in [nil, InsertError.secureField] {
            let controller = makeController(replies: [.init("Hello")])
            controller.onInsert = { inserted.append($0) }
            inserter.error = error
            controller.handle(.start)
            controller.handle(.finish)
            await controller.waitForDeliveries()
        }
        #expect(inserted == ["Hello"])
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

    @Test func editsTheSelectedText() async {
        inserter.selected = "See you Thursday."
        let editor = FakeEditor { _ in "See you Friday." }
        let controller = makeController(replies: [.init("make it Friday")], editor: editor)
        var recorded: [String] = []
        controller.onTranscript = { recorded = [$0.heard, $0.text] }
        controller.handle(.start, mode: .edit)
        controller.handle(.finish, mode: .edit)
        await controller.waitForDeliveries()
        #expect(inserter.replaced == ["See you Thursday.": "See you Friday."])
        #expect(inserter.inserted.isEmpty)
        #expect(recorded == ["make it Friday", "See you Friday."])
        #expect(controller.phase == .idle)
    }

    @Test func editingNeedsASelection() async {
        let editor = FakeEditor()
        let controller = makeController(replies: [.init("make it shorter")], editor: editor)
        controller.handle(.start, mode: .edit)
        controller.handle(.finish, mode: .edit)
        await controller.waitForDeliveries()
        #expect(controller.phase == .message("Select some text first"))
        #expect(await editor.edits.isEmpty)
    }

    @Test func aFailedEditLeavesTheTextAlone() async {
        inserter.selected = "Keep me"
        let editor = FakeEditor { _ in throw EditError("Can't reach Claude") }
        let controller = makeController(replies: [.init("make it shorter")], editor: editor)
        controller.handle(.start, mode: .edit)
        controller.handle(.finish, mode: .edit)
        await controller.waitForDeliveries()
        #expect(inserter.replaced.isEmpty)
        #expect(controller.lastTranscript == nil)
        #expect(controller.phase == .message("Can't reach Claude"))
    }

    @Test func anEditWaitsForTheDictationBeforeIt() async {
        inserter.selected = "text"
        let controller = makeController(replies: [
            .init("first", delay: .milliseconds(500)), .init("shorter"),
        ])
        controller.handle(.start)
        try? await Task.sleep(for: .milliseconds(50))
        controller.handle(.finish)
        controller.handle(.start, mode: .edit)
        try? await Task.sleep(for: .milliseconds(50))
        controller.handle(.finish, mode: .edit)
        await controller.waitForDeliveries()
        #expect(inserter.log == ["insert", "selection", "replace"])
    }

    @Test func commandShortcutsShowNothing() async throws {
        let recorder = FakeRecorder()
        let cleaner = FakeCleaner()
        let controller = makeController(replies: [.init("x")], recorder: recorder, cleaner: cleaner)
        var phases: [DictationController.Phase] = []
        controller.onPhaseChange = { phases.append($0) }
        controller.handle(.start, mode: .edit)
        controller.handle(.cancel, mode: .edit)
        try await Task.sleep(for: .milliseconds(400))
        #expect(phases.isEmpty)
        #expect(await recorder.isStopped)
        #expect(await cleaner.warmUps == 0)
    }

    @Test func aStuckTranscriptionDoesNotBlockTheNextOne() async {
        let recorder = FakeRecorder()
        let controller = makeController(
            replies: [.init("lost", isStuck: true), .init("second")], recorder: recorder,
            limits: .init(transcription: .milliseconds(400)))
        for _ in 1...2 {
            controller.handle(.start)
            try? await Task.sleep(for: .milliseconds(50))
            controller.handle(.finish)
        }
        await controller.waitForDeliveries()
        #expect(inserter.inserted == ["second"])
        #expect(await recorder.isStopped)
    }

    @Test func aKeyThatIsStuckDownDoesNotRecordForever() async throws {
        let recorder = FakeRecorder()
        let controller = makeController(
            replies: [.init("hello")], recorder: recorder, limits: .init(recording: .milliseconds(200)))
        controller.handle(.start)
        try await Task.sleep(for: .milliseconds(600))
        await controller.waitForDeliveries()
        #expect(await recorder.isStopped)
        #expect(inserter.inserted == ["hello"])
    }

    @Test func handsFreeGoesOnUntilItIsFinished() async throws {
        let recorder = FakeRecorder()
        let controller = makeController(replies: [.init("x"), .init("hello")], recorder: recorder)
        controller.handle(.start)
        controller.handle(.cancel)
        controller.handle(.start)
        controller.handle(.goHandsFree)
        try await Task.sleep(for: .milliseconds(300))
        #expect(controller.handsFreeSince != nil)
        #expect(controller.phase == .listening)
        #expect(await recorder.stops == 1)
        controller.handle(.finish)
        #expect(controller.handsFreeSince == nil)
        await controller.waitForDeliveries()
        #expect(inserter.inserted.count == 1)
        #expect(await recorder.stops == 2)
    }

    @Test func aForgottenHandsFreeDictationEnds() async throws {
        let recorder = FakeRecorder()
        let controller = makeController(
            replies: [.init("hello")], recorder: recorder, limits: .init(recording: .milliseconds(200)))
        controller.handle(.start)
        controller.handle(.goHandsFree)
        try await Task.sleep(for: .milliseconds(600))
        await controller.waitForDeliveries()
        #expect(await recorder.isStopped)
        #expect(controller.handsFreeSince == nil)
        #expect(!controller.isRecording)
    }

    @Test func lockingTheMacStopsTheMicrophoneWithoutPasting() async {
        let recorder = FakeRecorder()
        let controller = makeController(replies: [.init("private")], recorder: recorder)
        var recorded: [String] = []
        controller.onTranscript = { recorded.append($0.text) }
        controller.handle(.start)
        controller.handle(.goHandsFree)
        controller.userLeft()
        await controller.waitForDeliveries()
        #expect(await recorder.isStopped)
        #expect(inserter.log.isEmpty)
        #expect(controller.lastTranscript == "private")
        #expect(recorded == ["private"])
        controller.userLeft()
        #expect(!controller.isRecording)
    }

    @Test func startingAgainStopsAForgottenRecording() async throws {
        let recorder = FakeRecorder()
        let controller = makeController(replies: [.init("a"), .init("b")], recorder: recorder)
        controller.handle(.start)
        controller.handle(.start, mode: .edit)
        try await Task.sleep(for: .milliseconds(200))
        #expect(await recorder.stops == 1)
    }

    @Test func aFailedPasteKeepsTheTranscript() async {
        inserter.error = InsertError.secureField
        let controller = makeController(replies: [.init("kept")])
        var recorded: [String] = []
        controller.onTranscript = { recorded = [$0.heard, $0.text] }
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
    var selected: String?
    var replaced: [String: String] = [:]
    var log: [String] = []
    var error: (any Error)?

    func insert(_ text: String) async throws {
        log.append("insert")
        if let error { throw error }
        inserted.append(text)
    }

    func selection() async throws -> Selection? {
        log.append("selection")
        return selected.map { Selection(text: $0, app: 1, isReported: true) }
    }

    func replace(_ selection: Selection, with text: String) async throws {
        log.append("replace")
        replaced[selection.text] = text
    }
}

private actor FakeRecorder: AudioRecording {
    private let error: (any Error)?
    private(set) var stops = 0
    var isStopped: Bool { stops > 0 }

    init(error: (any Error)? = nil) { self.error = error }

    func start(
        format: AVAudioFormat, onLevel: @escaping @Sendable (Float) -> Void
    ) throws -> AsyncStream<AudioChunk> {
        if let error { throw error }
        return AsyncStream { $0.finish() }
    }

    func stop() { stops += 1 }
}

private struct FakeReply: SpeechSession {
    let reply: String
    let delay: Duration
    let isStuck: Bool

    init(_ reply: String, delay: Duration = .zero, isStuck: Bool = false) {
        self.reply = reply
        self.delay = delay
        self.isStuck = isStuck
    }

    func text() async throws -> String {
        // Like the real engine, this doesn't react to being cancelled.
        if isStuck { await withUnsafeContinuation { (_: UnsafeContinuation<Void, Never>) in } }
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
