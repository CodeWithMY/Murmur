import Foundation

/// Decides what a press of a hold-to-talk key means.
/// Pure logic, so it can be tested without real key events.
struct HoldKeyDetector {
    enum Event {
        case keyDown, keyUp, otherKey, escape
    }

    enum Action: Equatable {
        case start, finish, cancel
        /// Keeps recording with the key up, until it's tapped again.
        case goHandsFree
    }

    private enum State {
        case idle
        case held(since: TimeInterval, isSecondTap: Bool)
        case tapped(at: TimeInterval)
        /// `isPressed` is for a tap that has begun, and isn't part of a shortcut so far.
        case handsFree(isPressed: Bool)
        case finishedHandsFree(at: TimeInterval)
    }

    /// Shorter presses are treated as accidental, or as half of a double tap.
    static let minimumHold: TimeInterval = 0.3
    /// The longest time between two taps that belong together.
    static let doubleTapGap: TimeInterval = 0.4
    /// Another key this soon after the press means a shortcut such as ⌥E, not dictation.
    /// Later stray keys are ignored, so they can't throw away a long dictation.
    var shortcutWindow: TimeInterval = 0.6
    /// Whether tapping twice starts a dictation that goes on without holding the key.
    var allowsHandsFree = false

    private var state = State.idle

    init(shortcutWindow: TimeInterval = 0.6, allowsHandsFree: Bool = false) {
        self.shortcutWindow = shortcutWindow
        self.allowsHandsFree = allowsHandsFree
    }

    var isHeld: Bool { if case .held = state { true } else { false } }
    var isHandsFree: Bool { if case .handsFree = state { true } else { false } }

    mutating func handle(_ event: Event, at time: TimeInterval) -> Action? {
        switch state {
        case .idle:
            return event == .keyDown ? start(at: time) : nil
        case .tapped(let tap):
            if event == .keyDown { return start(at: time, isSecondTap: time - tap <= Self.doubleTapGap) }
            if event != .keyUp { state = .idle }
            return nil
        case .finishedHandsFree(let end):
            // Some people also tap twice to stop. The second tap shouldn't start anything.
            return event == .keyDown && time - end > Self.doubleTapGap ? start(at: time) : nil
        case .held(let start, let isSecondTap):
            return handleHeld(event, at: time, since: start, isSecondTap: isSecondTap)
        case .handsFree(let isPressed):
            return handleHandsFree(event, at: time, isPressed: isPressed)
        }
    }

    private mutating func start(at time: TimeInterval, isSecondTap: Bool = false) -> Action {
        state = .held(since: time, isSecondTap: isSecondTap)
        return .start
    }

    private mutating func handleHeld(
        _ event: Event, at time: TimeInterval, since start: TimeInterval, isSecondTap: Bool
    ) -> Action? {
        switch event {
        case .keyDown:
            return nil
        case .otherKey where time - start > shortcutWindow:
            return nil
        case .otherKey, .escape:
            state = .idle
            return .cancel
        case .keyUp where time - start >= Self.minimumHold:
            state = .idle
            return .finish
        case .keyUp where isSecondTap && allowsHandsFree:
            state = .handsFree(isPressed: false)
            return .goHandsFree
        case .keyUp:
            state = .tapped(at: time)
            return .cancel
        }
    }

    /// The user can type and use shortcuts meanwhile, even ones with this key.
    private mutating func handleHandsFree(_ event: Event, at time: TimeInterval, isPressed: Bool) -> Action? {
        switch event {
        case .keyDown:
            state = .handsFree(isPressed: true)
            return nil
        case .otherKey:
            state = .handsFree(isPressed: false)
            return nil
        case .keyUp:
            guard isPressed else { return nil }
            state = .finishedHandsFree(at: time)
            return .finish
        case .escape:
            state = .idle
            return .cancel
        }
    }
}
