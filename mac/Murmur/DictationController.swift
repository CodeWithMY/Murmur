import AppKit
import Observation
import os

extension Logger {
    /// Never log what the user said.
    static let murmur = Logger(subsystem: "com.codewithmy.murmur", category: "dictation")
}

extension Duration {
    var milliseconds: Int { Int(self / .milliseconds(1)) }
}

/// Something the user dictated, or an edit they asked for.
struct Transcript: Equatable {
    var app: String
    /// What the speech engine heard.
    var heard: String
    /// What was pasted.
    var text: String
    /// How long the key was held.
    var seconds = 0.0
    var isEdit = false
}

/// Connects the dictation key to recording, transcription, cleanup and text insertion.
@MainActor
@Observable
final class DictationController {
    enum Mode: CaseIterable {
        /// Types what was said.
        case dictate
        /// Changes the selected text as asked.
        case edit
    }

    enum Phase: Equatable {
        case idle, listening, transcribing
        case message(String)
    }

    private(set) var phase = Phase.idle {
        didSet { if phase != oldValue { onPhaseChange?(phase) } }
    }
    private(set) var mode = Mode.dictate
    private(set) var level: Float = 0
    /// When the hands-free dictation that's going on was started.
    private(set) var handsFreeSince: Date? {
        didSet {
            if let stayingAwake { ProcessInfo.processInfo.endActivity(stayingAwake) }
            // Talking isn't touching the Mac, so the screen would go off and lock.
            stayingAwake = handsFreeSince.map { _ in
                ProcessInfo.processInfo.beginActivity(
                    options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Hands-free dictation")
            }
        }
    }
    @ObservationIgnored private var stayingAwake: (any NSObjectProtocol)?
    private(set) var lastTranscript: String?

    @ObservationIgnored var onPhaseChange: ((Phase) -> Void)?
    /// Called with everything that was dictated or edited, even if pasting it then fails.
    @ObservationIgnored var onTranscript: ((Transcript) -> Void)?
    /// Called once dictated text is in the app.
    @ObservationIgnored var onInsert: ((String) -> Void)?
    /// How long to wait before showing that Murmur is listening, for keys that are mostly pressed
    /// for shortcuts. Those shouldn't flash anything on screen.
    private static let shortcutGrace = Duration.milliseconds(250)

    struct Limits {
        /// Transcribing takes about 0.1 seconds, because it happens while the user speaks.
        var transcription = Duration.seconds(10)
        /// In case the key is stuck down, macOS never says it was released, or the user forgets about a
        /// hands-free dictation.
        var recording = Duration.seconds(600)
    }

    @ObservationIgnored private let limits: Limits
    @ObservationIgnored private let isForShortcuts: (Mode) -> Bool
    @ObservationIgnored private let engine: any SpeechEngine
    @ObservationIgnored private let polisher: TextPolisher
    @ObservationIgnored private let inserter: any TextInserting
    @ObservationIgnored private let makeRecorder: () -> any AudioRecording
    @ObservationIgnored private var current: Dictation? {
        didSet { if current == nil, handsFreeSince != nil { handsFreeSince = nil } }
    }
    @ObservationIgnored private var recordingLimit: Task<Void, Never>?
    @ObservationIgnored private var started = ContinuousClock.now
    @ObservationIgnored private var delivery: Task<Void, Never>?

    init(
        engine: any SpeechEngine, polisher: TextPolisher, inserter: any TextInserting,
        limits: Limits = Limits(), isForShortcuts: @escaping (Mode) -> Bool = { $0 == .edit },
        makeRecorder: @escaping () -> any AudioRecording
    ) {
        self.limits = limits
        self.isForShortcuts = isForShortcuts
        self.engine = engine
        self.polisher = polisher
        self.inserter = inserter
        self.makeRecorder = makeRecorder
    }

    func handle(_ action: HoldKeyDetector.Action, mode: Mode = .dictate) {
        switch action {
        case .start: start(mode)
        case .finish: finish()
        case .cancel: cancel()
        case .goHandsFree: if current != nil { handsFreeSince = .now }
        }
    }

    var isRecording: Bool { current != nil }

    /// Call when the screen is locked or the Mac goes to sleep. Nobody is there to stop the recording,
    /// and there's nowhere safe to paste it.
    func userLeft() {
        if mode == .dictate { finish(isPasting: false) } else { cancel() }
    }

    /// Waits until every finished dictation has been inserted.
    func waitForDeliveries() async {
        await delivery?.value
    }

    private func start(_ mode: Mode) {
        cancel()  // Nothing should still be recording, but never leave a microphone on.
        self.mode = mode
        started = .now
        level = 0
        let dictation = Dictation(recorder: makeRecorder(), engine: engine) { [weak self] level in
            Task { @MainActor in self?.level = level }
        }
        current = dictation
        if isForShortcuts(mode) {
            Task {
                try? await Task.sleep(for: Self.shortcutGrace)
                showListening(to: dictation)
            }
        } else {
            showListening(to: dictation)
        }

        recordingLimit = Task {
            try? await Task.sleep(for: limits.recording)
            if !Task.isCancelled { finish() }
        }

        // Say so right away if the microphone fails, not after the user has finished talking.
        Task {
            do {
                try await dictation.waitUntilStarted()
            } catch where current === dictation {
                current = nil
                recordingLimit?.cancel()
                await dictation.cancel()
                show(error)
            } catch {}
        }
    }

    private func showListening(to dictation: Dictation) {
        guard current === dictation else { return }
        phase = .listening
        Task { [mode] in await polisher.warmUp(for: mode) }
    }

    private func cancel() {
        guard let dictation = current else { return }
        current = nil
        recordingLimit?.cancel()
        phase = .idle
        Task { await dictation.cancel() }
    }

    private func finish(isPasting: Bool = true) {
        guard let dictation = current else { return }
        current = nil
        recordingLimit?.cancel()
        phase = .transcribing
        let app = NSWorkspace.shared.frontmostApplication?.localizedName ?? "Unknown"
        let released = ContinuousClock.now
        let held = started.duration(to: released)
        Logger.murmur.notice("Held for \(held.milliseconds) ms")
        let previous = delivery
        if mode == .edit {
            let instruction = Task { try await transcript(of: dictation) }
            delivery = Task {
                await previous?.value
                await edit(as: instruction, app: app, held: held)
            }
            return
        }
        delivery = Task {
            let result: Result<String, any Error>
            var heard = ""
            do {
                heard = try await transcript(of: dictation)
                let transcribed = released.duration(to: .now)
                let polished = heard.isEmpty ? "" : await polisher.polish(heard, app: app)
                Logger.murmur.notice(
                    "Heard \(heard.count) characters after \(transcribed.milliseconds) ms, ready after \(released.duration(to: .now).milliseconds) ms")
                result = .success(polished)
            } catch {
                result = .failure(error)
            }
            // The user may already be dictating again; keep the text in the order it was spoken.
            await previous?.value
            if let text = try? result.get(), !text.isEmpty {
                onTranscript?(Transcript(app: app, heard: heard, text: text, seconds: held / .seconds(1)))
            }
            await deliver(result, isPasting: isPasting)
        }
    }

    private func transcript(of dictation: Dictation) async throws -> String {
        do {
            return try await withDeadline(limits.transcription, orThrow: SpeechError.tooSlow) {
                try await dictation.finish()
            }
        } catch {
            Task { await dictation.cancel() }
            throw error
        }
    }

    /// Changes the selected text. If anything goes wrong, the text is left as it was.
    private func edit(as instruction: Task<String, any Error>, app: String, held: Duration) async {
        do {
            let instruction = try await instruction.value
            guard !instruction.isEmpty else { return show("Didn't catch that") }
            guard let selection = try await inserter.selection() else {
                return show("Select some text first")
            }
            let started = ContinuousClock.now
            let text = try await polisher.edit(selection.text, instruction: instruction, app: app)
            Logger.murmur.notice(
                "Edited \(selection.text.count) characters in \(started.duration(to: .now).milliseconds) ms")
            lastTranscript = text
            onTranscript?(
                Transcript(
                    app: app, heard: instruction, text: text, seconds: held / .seconds(1), isEdit: true))
            if current == nil { phase = .idle }
            try await inserter.replace(selection, with: text)
        } catch {
            show(error)
        }
    }

    private func deliver(_ result: Result<String, any Error>, isPasting: Bool) async {
        do {
            let text = try result.get()
            guard !text.isEmpty else { return show("Didn't catch that") }
            lastTranscript = text
            guard isPasting else { return show("Not pasted. Use Copy Last Transcript") }
            if current == nil { phase = .idle }
            try await inserter.insert(text)
            onInsert?(text)
        } catch {
            show(error)
        }
    }

    private func show(_ error: any Error) {
        Logger.murmur.error("Dictation failed: \(error)")
        show(error.localizedDescription)
    }

    private func show(_ text: String) {
        guard current == nil else { return }
        let message = Phase.message(text)
        phase = message
        Task {
            try? await Task.sleep(for: .seconds(3))
            if phase == message { phase = .idle }
        }
    }
}
