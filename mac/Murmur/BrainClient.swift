import Foundation

protocol TextCleaning: Sendable {
    /// Gets ready while the user is still speaking, so `clean` is quicker.
    func warmUp() async
    func clean(_ text: String, app: String, words: [String]) async throws -> String
}

struct CleaningError: LocalizedError, Equatable {
    let errorDescription: String?

    init(_ reason: String) { errorDescription = reason }
}

/// Runs the Python service in `brain/`, which asks Claude to clean up transcripts.
/// The service starts on first use, restarts if it dies, and stops when Murmur does.
actor BrainClient: TextCleaning {
    private struct Service {
        let process: Process
        let input: Pipe  // The service runs until this closes.
        let url: URL
    }

    /// The copy of `brain/` next to the source this app was built from.
    static let defaultExecutable = URL(filePath: #filePath)
        .deletingLastPathComponent().appending(path: "../../brain/.venv/bin/murmur").standardized

    private let executable: URL
    private let environment: [String: String]
    private let token = UUID().uuidString
    private let session: URLSession
    private var service: Task<Service, any Error>?

    init(executable: URL = defaultExecutable, environment: [String: String] = [:]) {
        self.executable = executable
        self.environment = environment
        let configuration = URLSessionConfiguration.ephemeral
        // Never send transcripts through a proxy on their way to this same Mac.
        configuration.connectionProxyDictionary = [:]
        session = URLSession(configuration: configuration)
    }

    func warmUp() async {
        _ = try? await post("warm", body: nil, timeout: 10)
    }

    func clean(_ text: String, app: String, words: [String]) async throws -> String {
        struct Request: Encodable {
            let text: String, app: String, words: [String]
        }
        struct Response: Decodable {
            let text: String
        }
        let body = try JSONEncoder().encode(Request(text: text, app: app, words: words))
        // The service has its own, shorter limit. This one is for when it's stuck.
        let timeout = 6 + Double(text.split(separator: " ").count) / 100
        return try JSONDecoder().decode(
            Response.self, from: await post("clean", body: body, timeout: timeout)
        ).text
    }

    private func post(
        _ path: String, body: Data?, timeout: TimeInterval, canRetry: Bool = true
    ) async throws -> Data {
        struct Failure: Decodable {
            let detail: String
        }
        let service = try await runningService()
        var request = URLRequest(url: service.url.appending(path: path))
        request.httpMethod = "POST"
        request.httpBody = body
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            // Stuck or dying. The next request starts a new one.
            service.process.terminate()
            service.process.waitUntilExit()
            guard canRetry, (error as? URLError)?.code != .timedOut else {
                throw CleaningError("Cleanup isn't responding")
            }
            return try await post(path, body: body, timeout: timeout, canRetry: false)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let failure = try? JSONDecoder().decode(Failure.self, from: data)
            throw CleaningError(failure?.detail ?? "Cleanup error")
        }
        return data
    }

    private func runningService() async throws -> Service {
        if let running = try? await service?.value, running.process.isRunning { return running }
        let task = Task { try await launch() }
        service = task
        return try await task.value
    }

    private func launch() async throws -> Service {
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        process.executableURL = executable
        process.environment = ProcessInfo.processInfo.environment
            .merging(environment) { $1 }
            .merging(["MURMUR_TOKEN": token]) { $1 }
        process.standardInput = input
        process.standardOutput = output
        do {
            try process.run()
        } catch {
            throw CleaningError("Cleanup isn't set up")
        }
        // The first line it prints is the port it listens on.
        for try await line in output.fileHandleForReading.bytes.lines {
            guard let port = Int(line), let url = URL(string: "http://127.0.0.1:\(port)") else { break }
            return Service(process: process, input: input, url: url)
        }
        process.terminate()
        throw CleaningError("Cleanup couldn't start")
    }
}
