import AppKit
import Carbon.HIToolbox
import os

/// Watches the hold-to-talk keys in every app. Needs the Accessibility permission.
///
/// Uses passive event monitors rather than an event tap, so Murmur can never
/// delay or swallow the user's typing.
@MainActor
final class HotkeyMonitor {
    typealias Mode = DictationController.Mode

    private let keys: HoldKeys
    private let isKeyDown: (HoldKey) -> Bool
    private let onAction: (HoldKeyDetector.Action, Mode) -> Void
    /// The keys being held right now.
    private var held: [Mode: (key: HoldKey, detector: HoldKeyDetector)] = [:]
    private var monitors: [Any] = []
    private var releaseWatch: Task<Void, Never>?

    init(
        keys: HoldKeys, isKeyDown: @escaping (HoldKey) -> Bool = { $0.isDown },
        onAction: @escaping (HoldKeyDetector.Action, Mode) -> Void
    ) {
        self.keys = keys
        self.isKeyDown = isKeyDown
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

    func handle(_ event: NSEvent) {
        // Murmur's own ⌘C and ⌘V must not cancel a dictation that has just started.
        guard !event.isFromMurmur else { return }
        for mode in Mode.allCases {
            // If the setting changes while a key is held, the old key must still end it.
            if let meaning = Self.meaning(of: event, for: held[mode]?.key ?? keys[mode]) {
                send(meaning, to: mode, at: event.timestamp)
            }
        }
    }

    /// Some keyboards also send this as an ordinary key when the Globe key is pressed.
    private static let globeKeyPress = 179

    static func meaning(of event: NSEvent, for key: HoldKey) -> HoldKeyDetector.Event? {
        let code = Int(event.keyCode)
        if code == globeKeyPress { return nil }
        if event.type == .keyDown { return code == kVK_Escape ? .escape : .otherKey }

        let hasOtherModifiers = !event.modifierFlags.isDisjoint(with: key.otherModifiers)
        guard code == key.keyCode else { return hasOtherModifiers ? .otherKey : nil }
        if event.modifierFlags.rawValue & key.flag == 0 { return .keyUp }
        return hasOtherModifiers ? nil : .keyDown
    }

    private func send(_ event: HoldKeyDetector.Event, to mode: Mode, at time: TimeInterval) {
        let key = held[mode]?.key ?? keys[mode]
        var detector = held[mode]?.detector
            ?? HoldKeyDetector(shortcutWindow: key.isForShortcuts ? .infinity : 0.6)
        guard let action = detector.handle(event, at: time) else { return }
        held[mode] = detector.isHeld ? (key, detector) : nil
        releaseWatch?.cancel()
        if action == .start { watchForMissedRelease(of: mode) }
        onAction(action, mode)
    }

    /// macOS can drop the key-up event (sleep, screen lock, secure input). Checking the
    /// real key state means the microphone can't be left on by accident.
    ///
    /// Only a change from down to up counts. If macOS never reports the key as down, its answer
    /// can't be trusted, and believing it would cut the user off mid-sentence.
    private func watchForMissedRelease(of mode: Mode) {
        releaseWatch = Task { [weak self] in
            var wasDown = false
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled, let self, let key = self.held[mode]?.key else { return }
                if self.isKeyDown(key) {
                    wasDown = true
                } else if wasDown {
                    // The real event usually arrives a moment later.
                    try? await Task.sleep(for: .milliseconds(100))
                    guard !Task.isCancelled else { return }
                    Logger.murmur.notice("Missed the key release")
                    self.send(.keyUp, to: mode, at: ProcessInfo.processInfo.systemUptime)
                    return
                }
            }
        }
    }
}
