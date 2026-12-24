import Foundation

/// Decides what a press of the dictation key means.
/// Pure logic, so it can be tested without real key events.
struct HoldKeyDetector {
    enum Event {
        case keyDown, keyUp, otherKey, escape
    }

    enum Action: Equatable {
        case start, finish, cancel
    }

    /// Shorter presses are treated as accidental.
    static let minimumHold: TimeInterval = 0.3
    /// Another key this soon after the press means a shortcut such as ⌥E, not dictation.
    /// Later stray keys are ignored, so they can't throw away a long dictation.
    static let shortcutWindow: TimeInterval = 0.6

    private var heldSince: TimeInterval?

    var isHeld: Bool { heldSince != nil }

    mutating func handle(_ event: Event, at time: TimeInterval) -> Action? {
        guard let start = heldSince else {
            guard event == .keyDown else { return nil }
            heldSince = time
            return .start
        }
        switch event {
        case .keyDown:
            return nil
        case .otherKey where time - start > Self.shortcutWindow:
            return nil
        case .otherKey, .escape:
            heldSince = nil
            return .cancel
        case .keyUp:
            heldSince = nil
            return time - start >= Self.minimumHold ? .finish : .cancel
        }
    }
}
