import Foundation

/// Runs `work`, but stops waiting for it after a while. Everything that depends on another
/// process goes through this, because one stuck dictation would hold up all the ones after it.
///
/// Unlike a task group, this returns on time even if `work` ignores being cancelled.
func withDeadline<T: Sendable>(
    _ limit: Duration, orThrow error: any Error, _ work: @escaping @Sendable () async throws -> T
) async throws -> T {
    let (results, continuation) = AsyncThrowingStream.makeStream(of: T.self)
    let working = Task {
        do {
            continuation.yield(try await work())
        } catch {
            continuation.finish(throwing: error)
        }
    }
    let timer = Task {
        try await Task.sleep(for: limit)
        continuation.finish(throwing: error)
    }
    defer {
        working.cancel()
        timer.cancel()
    }
    for try await result in results { return result }
    throw CancellationError()
}
