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

    @Test func otherKeysDoNothingWhenNotHeld() {
        var detector = HoldKeyDetector()
        #expect(detector.handle(.otherKey, at: 1) == nil)
        #expect(detector.handle(.escape, at: 2) == nil)
        #expect(detector.handle(.keyUp, at: 3) == nil)
    }
}
