import Foundation
import os

/// OpenAI's Whisper, running on this Mac's graphics chip. It mishears far fewer words than Apple's
/// engine, above all names, and can be told which names to expect.
actor WhisperModel {
    struct Files {
        /// Holds `libmurmurwhisper.dylib` and what it needs. See `whisper/prepare.sh`.
        let libraries: URL
        let model: URL

        /// Nil if this copy of Murmur was built without Whisper, or this Mac can't run it.
        static var inApp: Files? {
            // Homebrew builds the libraries for the version of macOS they were installed on.
            guard #available(macOS 27, *), let libraries = Bundle.main.privateFrameworksURL,
                let model = Bundle.main.url(forResource: "whisper", withExtension: "bin")
            else { return nil }
            return Files(libraries: libraries, model: model)
        }
    }

    private struct Library {
        typealias Open = @convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>) -> OpaquePointer?
        typealias Token = @convention(c) (OpaquePointer, Int32) -> UnsafePointer<CChar>?
        typealias Run = @convention(c) (
            OpaquePointer, UnsafePointer<Float>, Int32, UnsafePointer<CChar>, UnsafePointer<Int32>, Int32,
            UnsafeMutablePointer<CChar>, Int
        ) -> Bool
        typealias Detect = @convention(c) (
            OpaquePointer, UnsafePointer<Float>, Int32, UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>
        ) -> Bool
        typealias Close = @convention(c) (OpaquePointer) -> Void

        let open: Open, token: Token, run: Run, detect: Detect, close: Close

        init?(in folder: URL) {
            let path = folder.appending(path: "libmurmurwhisper.dylib").path
            guard let handle = dlopen(path, RTLD_NOW | RTLD_LOCAL),
                let open = dlsym(handle, "murmur_whisper_open"),
                let token = dlsym(handle, "murmur_whisper_token"),
                let run = dlsym(handle, "murmur_whisper_run"),
                let detect = dlsym(handle, "murmur_whisper_detect"),
                let close = dlsym(handle, "murmur_whisper_close")
            else { return nil }
            self.open = unsafeBitCast(open, to: Open.self)
            self.token = unsafeBitCast(token, to: Token.self)
            self.run = unsafeBitCast(run, to: Run.self)
            self.detect = unsafeBitCast(detect, to: Detect.self)
            self.close = unsafeBitCast(close, to: Close.self)
        }
    }

    private struct Loaded {
        let library: Library
        let context: OpaquePointer
        let tokens: WhisperTokens
    }

    enum Failure: Error { case notLoaded, failed }

    static let sampleRate = 16_000.0
    /// The model takes about 1 GB of memory, so it isn't kept when nobody is dictating. Loading it
    /// again is quicker than saying a few words.
    private static let idleLimit = Duration.seconds(600)

    // Transcribing blocks its thread, so it needs one of its own.
    private let queue = DispatchSerialQueue(label: "whisper", qos: .userInitiated)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let files: Files
    private var loaded: Loaded?
    private var unloading: Task<Void, Never>?
    private var isClosed = false

    init(files: Files) { self.files = files }

    func load() throws {
        unloading?.cancel()
        unloading = Task { [weak self] in
            try? await Task.sleep(for: Self.idleLimit)
            if !Task.isCancelled { await self?.unload() }
        }
        guard loaded == nil, !isClosed else { return }
        let started = ContinuousClock.now
        guard let library = Library(in: files.libraries),
            let context = library.open(files.model.path, files.libraries.path)
        else {
            Logger.murmur.error("Whisper couldn't be loaded")
            throw Failure.notLoaded
        }
        let texts = (0...).lazy.map { library.token(context, $0) }.prefix { $0 != nil }
        loaded = Loaded(
            library: library, context: context, tokens: WhisperTokens(texts.map { Array(Data(cString: $0!)) }))
        // The first run is slow, because macOS prepares the graphics chip for it.
        _ = try? text(of: [Float](repeating: 0, count: Int(Self.sampleRate)), prompt: "")
        Logger.murmur.notice("Loaded Whisper in \(started.duration(to: .now).milliseconds) ms")
    }

    /// What was said in at most 30 seconds of audio.
    func text(of samples: [Float], words: [String], after before: String, in language: SpokenLanguage = .english)
        throws -> String
    {
        try load()
        let prompt = WhisperTokens.prompt(words: words, after: language == .hindi ? Hindi.example + before : before)
        return try text(of: samples, prompt: prompt, in: language)
    }

    /// Which language this is, or nil if that isn't clear.
    func language(of samples: [Float]) throws -> SpokenLanguage? {
        try load()
        guard let loaded else { throw Failure.notLoaded }
        var english: Float = 0, hindi: Float = 0
        guard loaded.library.detect(loaded.context, samples, Int32(samples.count), &english, &hindi) else { return nil }
        return SpokenLanguage(english: english, hindi: hindi)
    }

    private func text(of samples: [Float], prompt: String, in language: SpokenLanguage = .english) throws -> String {
        guard let loaded else { throw Failure.notLoaded }
        let tokens = loaded.tokens.split(prompt).suffix(WhisperTokens.longestPrompt).map(\.self)
        var text = [CChar](repeating: 0, count: 16_384)
        guard
            loaded.library.run(
                loaded.context, samples, Int32(samples.count), language.rawValue, tokens, Int32(tokens.count), &text,
                text.count)
        else { throw Failure.failed }
        return String(decoding: text.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func unload() {
        if let loaded { loaded.library.close(loaded.context) }
        loaded = nil
    }

    /// Must be called before Murmur quits. The library crashes if it's still in use then.
    nonisolated func close() {
        queue.sync {
            assumeIsolated {
                $0.isClosed = true
                $0.unloading?.cancel()
                $0.unload()
            }
        }
    }
}

/// Splits text into the pieces Whisper was trained on. Its own library splits names differently,
/// and then hardly recognises them.
struct WhisperTokens {
    /// Whisper ignores anything before this many tokens.
    static let longestPrompt = 220

    private let ids: [[UInt8]: Int32]

    /// - Parameter texts: The text of each token, in order. Earlier ones are joined up first.
    init(_ texts: [[UInt8]]) {
        ids = Dictionary(zip(texts, 0...), uniquingKeysWith: { first, _ in first })
    }

    func split(_ text: String) -> [Int32] {
        text.matches(of: #/'(?:s|t|re|ve|m|ll|d)| ?\p{L}+| ?\p{N}+| ?[^\s\p{L}\p{N}]+|\s+/#).flatMap { match in
            var parts = match.output.utf8.map { [$0] }
            while let next = parts.indices.dropLast()
                .compactMap({ index in ids[parts[index] + parts[index + 1]].map { (id: $0, index: index) } })
                .min(by: { $0.id < $1.id })
            {
                parts[next.index] += parts.remove(at: next.index + 1)
            }
            return parts.compactMap { ids[$0] }
        }
    }

    /// Tells Whisper which names to expect, and what was said just before. It's written as ordinary
    /// text, because Whisper carries on in the same style.
    static func prompt(words: [String], after before: String) -> String {
        var names = ""
        for word in words where names.count + word.count < 400 { names += (names.isEmpty ? "" : ", ") + word }
        return (names.isEmpty ? "" : " The names and terms used here include \(names).")
            + (before.isEmpty ? "" : " " + before.suffix(200))
    }
}

extension Data {
    fileprivate init(cString: UnsafePointer<CChar>) {
        self.init(bytes: cString, count: strlen(cString))
    }
}
