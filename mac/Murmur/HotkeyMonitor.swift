import AppKit
import Carbon.HIToolbox

/// Watches the Right Option key in every app. Needs the Accessibility permission.
///
/// Uses passive event monitors rather than an event tap, so Murmur can never
/// delay or swallow the user's typing.
@MainActor
final class HotkeyMonitor {
    private static let rightOptionFlag: UInt = 0x40  // NX_DEVICERALTKEYMASK

    private let onAction: (HoldKeyDetector.Action) -> Void
    private var detector = HoldKeyDetector()
    private var monitors: [Any] = []
    private var releaseWatch: Task<Void, Never>?

    init(onAction: @escaping (HoldKeyDetector.Action) -> Void) {
        self.onAction = onAction
    }

    func start() {
        guard monitors.isEmpty else { return }
        let events: NSEvent.EventTypeMask = [.flagsChanged, .keyDown]
        let global = NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
        }
        let local = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
            return event
        }
        monitors = [global, local].compactMap { $0 }
    }

    private func handle(_ event: NSEvent) {
        let code = Int(event.keyCode)
        if event.type == .keyDown {
            send(code == kVK_Escape ? .escape : .otherKey, at: event.timestamp)
            return
        }

        let otherModifiers = !event.modifierFlags.isDisjoint(with: [.command, .control, .shift])
        if code == kVK_RightOption {
            let isDown = event.modifierFlags.rawValue & Self.rightOptionFlag != 0
            if !isDown {
                send(.keyUp, at: event.timestamp)
            } else if !otherModifiers {
                send(.keyDown, at: event.timestamp)
            }
        } else if otherModifiers {
            send(.otherKey, at: event.timestamp)
        }
    }

    private func send(_ event: HoldKeyDetector.Event, at time: TimeInterval) {
        guard let action = detector.handle(event, at: time) else { return }
        releaseWatch?.cancel()
        if action == .start { watchForMissedRelease() }
        onAction(action)
    }

    /// macOS can drop the key-up event (sleep, screen lock, secure input). Checking the
    /// real key state means the microphone can't be left on by accident.
    private func watchForMissedRelease() {
        releaseWatch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled, let self, self.detector.isHeld else { return }
                if !CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(kVK_RightOption)) {
                    self.send(.keyUp, at: ProcessInfo.processInfo.systemUptime)
                    return
                }
            }
        }
    }
}
