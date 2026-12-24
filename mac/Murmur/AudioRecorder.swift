import AVFoundation
import CoreAudio
import os

/// A piece of recorded audio. The buffer is freshly allocated by `ChunkConverter`
/// and never changed afterwards, which is what makes it safe to pass between threads.
struct AudioChunk: @unchecked Sendable {
    let buffer: AVAudioPCMBuffer
}

enum AudioError: LocalizedError {
    case noMicrophone, notReady

    var errorDescription: String? {
        switch self {
        case .noMicrophone: "No microphone found"
        case .notReady: "Murmur is still getting ready"
        }
    }
}

protocol AudioRecording: Sendable {
    /// Starts the microphone. The returned stream ends when `stop()` is called. If that has
    /// already happened, this throws instead, so the microphone can't come on afterwards.
    func start(
        format: AVAudioFormat, onLevel: @escaping @Sendable (Float) -> Void
    ) async throws -> AsyncStream<AudioChunk>
    func stop() async
}

/// Records the default microphone for one dictation.
actor AudioRecorder: AudioRecording {
    private var engine = AVAudioEngine()
    private let tap = Tap()
    private let onStop: @Sendable () -> Void
    private var preparedFor: (device: AudioDeviceID, format: AVAudioFormat)?
    private var deviceChanges: Task<Void, Never>?
    private var isStopped = false
    /// Stops a faulty device from restarting the microphone over and over.
    private var restartsLeft = 5

    init(onStop: @escaping @Sendable () -> Void = {}) { self.onStop = onStop }

    deinit { deviceChanges?.cancel() }

    /// Does the slow part of opening the microphone ahead of time, without turning it on.
    /// Otherwise the first syllable is over before recording begins.
    func prepare() throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw AudioError.noMicrophone }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { @Sendable [tap] buffer, time in
            tap.receive(buffer, at: time)
        }
        engine.prepare()
        watchForDeviceChanges()
        preparedFor = AudioDeviceID.defaultInput.map { ($0, input.inputFormat(forBus: 0)) }
    }

    func start(
        format: AVAudioFormat, onLevel: @escaping @Sendable (Float) -> Void
    ) throws -> AsyncStream<AudioChunk> {
        guard !isStopped else { throw AudioError.notReady }
        let (stream, continuation) = AsyncStream.makeStream(of: AudioChunk.self)
        tap.connect(
            Tap.Sink(converter: ChunkConverter(to: format), continuation: continuation, onLevel: onLevel))
        if !isStillPrepared { try reset() }
        do {
            try engine.start()
        } catch {
            try reset()
            try engine.start()
        }
        return stream
    }

    func stop() {
        guard !isStopped else { return }
        isStopped = true
        deviceChanges?.cancel()
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        tap.finish()
        onStop()
    }

    /// False if the user has since plugged in, unplugged or reconfigured a microphone.
    /// Starting with an outdated format would crash.
    private var isStillPrepared: Bool {
        guard let preparedFor else { return false }
        return preparedFor.device == .defaultInput
            && preparedFor.format == engine.inputNode.inputFormat(forBus: 0)
    }

    private func reset() throws {
        engine = AVAudioEngine()
        try prepare()
    }

    private func watchForDeviceChanges() {
        deviceChanges?.cancel()
        let changes = NotificationCenter.default
            .notifications(named: .AVAudioEngineConfigurationChange, object: engine)
            .map { _ in () }
        deviceChanges = Task { [weak self] in
            for await _ in changes { await self?.deviceChanged() }
        }
    }

    /// Bluetooth headsets switch audio mode when their microphone opens, which stops the engine.
    /// Restart it so the rest of the sentence isn't lost.
    private func deviceChanged() {
        // A change that matters stops the engine. Don't interrupt the user for any other.
        guard !engine.isRunning, !isStopped else { return }
        Logger.murmur.notice("Audio device changed")
        preparedFor = nil
        guard tap.isConnected, restartsLeft > 0 else { return }
        restartsLeft -= 1
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        do {
            // A new engine, because the old one can hold on to the previous device's format,
            // and recording with the wrong format crashes.
            try reset()
            try engine.start()
        } catch {
            Logger.murmur.error("Microphone restart failed: \(error.localizedDescription)")
        }
    }
}

/// Hands out recorders, keeping the next one prepared while nothing is being recorded.
@MainActor
final class RecorderSupply {
    private var next: AudioRecorder?

    func take() -> AudioRecorder {
        defer { next = nil }
        return next ?? makeRecorder()
    }

    private func makeRecorder() -> AudioRecorder {
        AudioRecorder(onStop: { [weak self] in Task { await self?.refill() } })
    }

    func refill() async {
        guard next == nil else { return }
        let recorder = makeRecorder()
        next = recorder
        // If this fails, `start` tries again and reports it.
        try? await recorder.prepare()
    }
}

extension AudioDeviceID {
    static var defaultInput: AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr && device != kAudioObjectUnknown ? device : nil
    }
}

/// Receives audio on the system's audio thread and passes it on once connected.
private final class Tap: @unchecked Sendable {
    struct Sink {
        let converter: ChunkConverter
        let continuation: AsyncStream<AudioChunk>.Continuation
        let onLevel: @Sendable (Float) -> Void
    }

    private let lock = NSLock()
    private var sink: Sink?
    private var connected = AVAudioTime.seconds(forHostTime: mach_absolute_time())
    private var hasAudio = false

    var isConnected: Bool { lock.withLock { sink != nil } }

    func connect(_ sink: Sink) {
        lock.withLock {
            self.sink = sink
            connected = AVAudioTime.seconds(forHostTime: mach_absolute_time())
        }
    }

    func receive(_ buffer: AVAudioPCMBuffer, at time: AVAudioTime) {
        let onLevel = lock.withLock {
            if !hasAudio, time.isHostTimeValid {
                hasAudio = true
                let delay = Int((AVAudioTime.seconds(forHostTime: time.hostTime) - connected) * 1000)
                Logger.murmur.notice("Microphone opened after \(delay) ms")
            }
            if let sink, let chunk = sink.converter.convert(buffer) { sink.continuation.yield(chunk) }
            return sink?.onLevel
        }
        onLevel?(buffer.loudness)
    }

    func finish() {
        lock.withLock {
            sink?.continuation.finish()
            sink = nil
        }
    }
}

/// Converts consecutive buffers to one format, keeping resampler state between them.
/// Not thread-safe.
final class ChunkConverter {
    private let format: AVAudioFormat
    private var converter: AVAudioConverter?

    init(to format: AVAudioFormat) {
        self.format = format
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> AudioChunk? {
        guard buffer.frameLength > 0 else { return nil }
        if converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: format)
            converter?.primeMethod = .none
        }
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
        guard let converter,
            let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity)
        else { return nil }

        // `convert` calls this block synchronously, so the shared flag is safe.
        nonisolated(unsafe) var isConsumed = false
        nonisolated(unsafe) let input = buffer
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if isConsumed {
                status.pointee = .noDataNow
                return nil
            }
            isConsumed = true
            status.pointee = .haveData
            return input
        }
        guard error == nil, output.frameLength > 0 else { return nil }
        return AudioChunk(buffer: output)
    }
}

extension AVAudioPCMBuffer {
    /// Loudness from 0 (quiet room) to 1 (loud speech), for the on-screen meter.
    var loudness: Float {
        guard let samples = floatChannelData?[0], frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<Int(frameLength) { sum += samples[i * stride] * samples[i * stride] }
        let decibels = 10 * log10(max(sum / Float(frameLength), 1e-10))
        return min(max((decibels + 55) / 40, 0), 1)
    }
}
