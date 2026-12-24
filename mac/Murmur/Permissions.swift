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

    /// macOS only asks once. After that, the user has to change it in System Settings.
    func requestMicrophone() async {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            _ = await AVCaptureDevice.requestAccess(for: .audio)
        } else {
            openSettings(.microphone)
        }
        refresh()
    }

    func requestAccessibility() {
        // The value of kAXTrustedCheckOptionPrompt, which Swift 6 can't use directly.
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        openSettings(.accessibility)
    }

    func waitUntilGranted() async {
        while !allGranted {
            try? await Task.sleep(for: .seconds(1))
            refresh()
        }
    }

    private func openSettings(_ pane: Pane) {
        NSWorkspace.shared.open(pane.url)
    }

    private func refresh() {
        microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        accessibility = AXIsProcessTrusted()
    }

    private enum Pane: String {
        case microphone = "Privacy_Microphone"
        case accessibility = "Privacy_Accessibility"

        var url: URL {
            URL(string: "x-apple.systempreferences:com.apple.preference.security?\(rawValue)")!
        }
    }
}
