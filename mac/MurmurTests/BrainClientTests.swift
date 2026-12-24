import Foundation
import Testing

/// Runs the real Python service, but signed out of Claude, so nothing leaves this Mac.
@Suite(.timeLimit(.minutes(1)))
struct BrainClientTests {
    @Test func reachesTheServiceAndPassesOnItsReason() async throws {
        let home = URL.temporaryDirectory.appending(path: "murmur-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let brain = BrainClient(environment: [
            "HOME": home.path, "ANTHROPIC_API_KEY": "", "ANTHROPIC_AUTH_TOKEN": "",
        ])
        await brain.warmUp()
        await #expect(throws: CleaningError("Claude sign-in needed")) {
            try await brain.clean("um hello", app: "Slack", words: [])
        }
    }

    @Test func explainsWhenTheServiceIsMissing() async {
        let brain = BrainClient(executable: URL(filePath: "/nonexistent/murmur"))
        await #expect(throws: CleaningError("Cleanup isn't set up")) {
            try await brain.clean("hello", app: "Slack", words: [])
        }
    }
}
