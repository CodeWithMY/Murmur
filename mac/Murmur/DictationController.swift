import AppKit
import Observation
import os

extension Logger {
    /// Never log what the user said.
    static let murmur = Logger(subsystem: "com.codewithmy.murmur", category: "dictation")
}

/// Connects the dictation key to recording, transcription, cleanup and text insertion.
@MainActor
@Observable
final class DictationController {
    enum Phase: Equatable {
        case idle, listening, transcribing
        case message(String)
    }

    private(set) var phase = Phase.idle {
        didSet { if phase != oldValue { onPhaseChange?(phase) } }
    }
    private(set) var level: Float = 0
    private(set) var lastTranscript: String?

    @ObservationIgnored var onPhaseChange: ((Phase) -> Void)?
    /// Called with everything that was dictated, even if pasting it then fails.
    @ObservationIgnored var onTranscript: ((_ app: String, _ heard: String, _ text: String) -> Void)?
    @ObservationIgnored private let engine: any SpeechEngine
    @ObservationIgnored private let polisher: TextPolisher
    @ObservationIgnored private let inserter: any TextInserting
    @ObservationIgnored private let makeRecorder: () -> any AudioRecording
    @ObservationIgnored private var current: Dictation?
    @ObservationIgnored private var delivery: Task<Void, Never>?

    init(
        engine: any SpeechEngine, polisher: TextPolisher, inserter: any TextInserting,
        makeRecorder: @escaping () -> any AudioRecording
    ) {
        self.engine = engine
        self.polisher = polisher
        self.inserter = inserter
        self.makeRecorder = makeRecorder
    }

    func handle(_ action: HoldKeyDetector.Action) {
        switch action {
        case .start: start()
        case .finish: finish()
        case .cancel: cancel()
        }
    }

    /// Waits until every finished dictation has been inserted.
    func waitForDeliveries() async {
        await delivery?.value
    }

    private func start() {
        level = 0
        let dictation = Dictation(recorder: makeRecorder(), engine: engine) { [weak self] level in
            Task { @MainActor in self?.level = level }
        }
        current = dictation
        phase = .listening
        Task { await polisher.warmUp() }

        // Say so right away if the microphone fails, not after the user has finished talking.
        Task {
            do {
                try await dictation.waitUntilStarted()
            } catch where current === dictation {
                current = nil
                await dictation.cancel()
                show(error)
            } catch {}
        }
    }

    private func cancel() {
        guard let dictation = current else { return }
        current = nil
        phase = .idle
        Task { await dictation.cancel() }
    }

    private func finish() {
        guard let dictation = current else { return }
        current = nil
        phase = .transcribing
        let app = NSWorkspace.shared.frontmostApplication?.localizedName ?? "Unknown"
        let released = ContinuousClock.now
        let previous = delivery
        delivery = Task {
            let result: Result<TextPolisher.Result, any Error>
            var heard = ""
            do {
                heard = try await dictation.finish()
                let transcribed = released.duration(to: .now)
                let polished = heard.isEmpty ? .init(text: "") : await polisher.polish(heard, app: app)
                Logger.murmur.notice(
                    "Heard after \(transcribed), ready after \(released.duration(to: .now))")
                result = .success(polished)
            } catch {
                result = .failure(error)
            }
            // The user may already be dictating again; keep the text in the order it was spoken.
            await previous?.value
            if let text = try? result.get().text, !text.isEmpty { onTranscript?(app, heard, text) }
            await deliver(result)
        }
    }

    private func deliver(_ result: Result<TextPolisher.Result, any Error>) async {
        do {
            let polished = try result.get()
            guard !polished.text.isEmpty else { return show("Didn't catch that") }
            lastTranscript = polished.text
            if let problem = polished.problem {
                Logger.murmur.error("Cleanup skipped: \(problem)")
                show("Not cleaned up: \(problem)")
            } else if current == nil {
                phase = .idle
            }
            try await inserter.insert(polished.text)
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
