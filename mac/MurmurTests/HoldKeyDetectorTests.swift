import Foundation
import Testing

struct HoldKeyDetectorTests {
    @Test func holdingThenReleasingDictates() {
        var detector = HoldKeyDetector()
        #expect(detector.handle(.keyDown, at: 10) == .start)
        #expect(detector.handle(.keyUp, at: 12) == .finish)
        #expect(!detector.isHeld)
    }

    @Test func aQuickTapIsIgnored() {
        var detector = HoldKeyDetector()
        _ = detector.handle(.keyDown, at: 10)
        #expect(detector.handle(.keyUp, at: 10.1) == .cancel)
    }

    @Test func typingASpecialCharacterCancels() {
        var detector = HoldKeyDetector()
        _ = detector.handle(.keyDown, at: 10)
        #expect(detector.handle(.otherKey, at: 10.2) == .cancel)
        #expect(detector.handle(.keyUp, at: 12) == nil)
    }

    @Test func aStrayKeyDoesNotLoseALongDictation() {
        var detector = HoldKeyDetector()
        _ = detector.handle(.keyDown, at: 10)
        #expect(detector.handle(.otherKey, at: 25) == nil)
        #expect(detector.handle(.keyUp, at: 30) == .finish)
    }

    @Test func anyOtherKeyMeansACommandShortcut() {
        var detector = HoldKeyDetector(shortcutWindow: .infinity)
        _ = detector.handle(.keyDown, at: 10)
        #expect(detector.handle(.otherKey, at: 15) == .cancel)
        #expect(detector.handle(.keyUp, at: 16) == nil)
    }

    @Test func escapeAlwaysCancels() {
        var detector = HoldKeyDetector()
        _ = detector.handle(.keyDown, at: 10)
        #expect(detector.handle(.escape, at: 25) == .cancel)
        #expect(detector.handle(.keyUp, at: 26) == nil)
    }

    // MARK: Hands-free

    /// Presses the key at each time, for 0.1 seconds, and returns everything that came of it.
    private func tap(_ detector: inout HoldKeyDetector, at times: TimeInterval...) -> [HoldKeyDetector.Action] {
        times.flatMap {
            [detector.handle(.keyDown, at: $0), detector.handle(.keyUp, at: $0 + 0.1)].compactMap { $0 }
        }
    }

    private func handsFree(shortcutWindow: TimeInterval = 0.6) -> HoldKeyDetector {
        var detector = HoldKeyDetector(shortcutWindow: shortcutWindow, allowsHandsFree: true)
        #expect(tap(&detector, at: 10, 10.3) == [.start, .cancel, .start, .goHandsFree])
        #expect(detector.isHandsFree)
        return detector
    }

    @Test func twoTapsStartAndOneFinishes() {
        var detector = handsFree()
        #expect(tap(&detector, at: 60) == [.finish])
        #expect(tap(&detector, at: 70) == [.start, .cancel])
    }

    @Test func aDoubleTapAlsoFinishesWithoutStartingAgain() {
        var detector = handsFree()
        #expect(tap(&detector, at: 60, 60.3) == [.finish])
        #expect(detector.handle(.keyDown, at: 62) == .start)
        #expect(detector.handle(.keyUp, at: 64) == .finish)
    }

    @Test func slowTapsAndOtherKeysBetweenDoNotCount() {
        var detector = HoldKeyDetector(allowsHandsFree: true)
        #expect(tap(&detector, at: 10, 11) == [.start, .cancel, .start, .cancel])
        _ = detector.handle(.otherKey, at: 11.2)
        #expect(tap(&detector, at: 11.3) == [.start, .cancel])
    }

    @Test func holdingTheSecondTapIsAnOrdinaryDictation() {
        var detector = HoldKeyDetector(allowsHandsFree: true)
        _ = tap(&detector, at: 10)
        #expect(detector.handle(.keyDown, at: 10.3) == .start)
        #expect(detector.handle(.keyUp, at: 12) == .finish)
    }

    @Test(arguments: [0.6, .infinity])
    func typingAndShortcutsDoNotEndIt(shortcutWindow: TimeInterval) {
        var detector = handsFree(shortcutWindow: shortcutWindow)
        #expect(detector.handle(.otherKey, at: 10.5) == nil)
        // Such as fn and an arrow key.
        #expect(detector.handle(.keyDown, at: 20) == nil)
        #expect(detector.handle(.otherKey, at: 20.1) == nil)
        #expect(detector.handle(.keyUp, at: 20.2) == nil)
        #expect(tap(&detector, at: 30) == [.finish])
    }

    @Test func escapeCancelsHandsFree() {
        var detector = handsFree()
        #expect(detector.handle(.escape, at: 20) == .cancel)
        #expect(!detector.isHandsFree)
    }

    @Test func handsFreeCanBeTurnedOff() {
        var detector = HoldKeyDetector()
        #expect(tap(&detector, at: 10, 10.3) == [.start, .cancel, .start, .cancel])
    }

    @Test func otherKeysDoNothingWhenNotHeld() {
        var detector = HoldKeyDetector()
        #expect(detector.handle(.otherKey, at: 1) == nil)
        #expect(detector.handle(.escape, at: 2) == nil)
        #expect(detector.handle(.keyUp, at: 3) == nil)
    }
}
