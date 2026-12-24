import AVFoundation
import AppKit
import ApplicationServices
import Observation

/// Tracks the two permissions Murmur needs.
@MainActor
@Observable
final class Permissions {
    private(set) var microphone = false
    private(set) var accessibility = false

    var allGranted: Bool { microphone && accessibility }

    init() { refresh() }

    /// Shows macOS's own prompts for whatever is missing, then waits until both are granted.
    func requestAll() async {
        if !microphone { _ = await AVCaptureDevice.requestAccess(for: .audio) }
        refresh()
        if !accessibility {
            // The value of kAXTrustedCheckOptionPrompt, which Swift 6 can't use directly.
            AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        }
        while !allGranted {
            try? await Task.sleep(for: .seconds(1))
            refresh()
        }
    }

    func openSettings(_ pane: Pane) {
        NSWorkspace.shared.open(pane.url)
    }

    private func refresh() {
        microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        accessibility = AXIsProcessTrusted()
    }

    enum Pane: String {
        case microphone = "Privacy_Microphone"
        case accessibility = "Privacy_Accessibility"

        var url: URL {
            URL(string: "x-apple.systempreferences:com.apple.preference.security?\(rawValue)")!
        }
    }
}
