import AVFoundation
import os

/// A piece of recorded audio. The buffer is freshly allocated by `ChunkConverter`
/// and never changed afterwards, which is what makes it safe to pass between threads.
struct AudioChunk: @unchecked Sendable {
    let buffer: AVAudioPCMBuffer
}

enum AudioError: LocalizedError {
    case noMicrophone

    var errorDescription: String? { "No microphone found" }
}

protocol AudioRecording: Sendable {
    /// Starts the microphone. The returned stream ends when `stop()` is called.
    func start(
        format: AVAudioFormat, onLevel: @escaping @Sendable (Float) -> Void
    ) async throws -> AsyncStream<AudioChunk>
    func stop() async
}

/// Records the default microphone. Use a new one for each dictation, so it always
/// picks up the current input device.
actor AudioRecorder: AudioRecording {
    private let engine = AVAudioEngine()
    private var sink: TapSink?
    private var deviceChanges: Task<Void, Never>?

    func start(
        format: AVAudioFormat, onLevel: @escaping @Sendable (Float) -> Void
    ) throws -> AsyncStream<AudioChunk> {
        let (stream, continuation) = AsyncStream.makeStream(of: AudioChunk.self)
        let sink = TapSink(
            converter: ChunkConverter(to: format), continuation: continuation, onLevel: onLevel)
        self.sink = sink
        try startEngine(feeding: sink)

        // Bluetooth headsets switch audio mode when their microphone opens, which stops
        // the engine. Restart it so the rest of the sentence isn't lost.
        let changes = NotificationCenter.default
            .notifications(named: .AVAudioEngineConfigurationChange, object: engine)
            .map { _ in () }
        deviceChanges = Task { [weak self] in
            for await _ in changes { await self?.restart() }
        }
        return stream
    }

    func stop() {
        deviceChanges?.cancel()
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        sink?.finish()
        sink = nil
    }

    private func startEngine(feeding sink: TapSink) throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw AudioError.noMicrophone }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { @Sendable buffer, _ in
            sink.receive(buffer)
        }
        engine.prepare()
        try engine.start()
    }

    private func restart() {
        guard let sink else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        do {
            try startEngine(feeding: sink)
        } catch {
            Logger.murmur.error("Microphone restart failed: \(error.localizedDescription)")
        }
    }
}

/// Receives audio on the system's audio thread and passes it on in the engine's format.
private final class TapSink: @unchecked Sendable {
    private let lock = NSLock()
    private let converter: ChunkConverter
    private let continuation: AsyncStream<AudioChunk>.Continuation
    private let onLevel: @Sendable (Float) -> Void

    init(
        converter: ChunkConverter, continuation: AsyncStream<AudioChunk>.Continuation,
        onLevel: @escaping @Sendable (Float) -> Void
    ) {
        self.converter = converter
        self.continuation = continuation
        self.onLevel = onLevel
    }

    func receive(_ buffer: AVAudioPCMBuffer) {
        lock.withLock {
            if let chunk = converter.convert(buffer) { continuation.yield(chunk) }
        }
        onLevel(buffer.loudness)
    }

    func finish() {
        lock.withLock { continuation.finish() }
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
