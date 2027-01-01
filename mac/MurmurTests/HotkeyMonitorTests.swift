import AppKit
import Carbon.HIToolbox
import Testing

@MainActor
struct HotkeyMonitorTests {
    private static let rightOption: UInt64 = 0x40, rightCommand: UInt64 = 0x10
    private static let leftOption: UInt64 = 0x20, leftCommand: UInt64 = 0x08

    /// What the monitor does while the Globe key is held for 1.2 seconds and then released.
    private func actions(
        whileSystemSays isKeyDown: @escaping (TimeInterval) -> Bool, sendsRelease: Bool = true
    ) async throws -> [HoldKeyDetector.Action] {
        var actions: [HoldKeyDetector.Action] = []
        let pressed = ProcessInfo.processInfo.systemUptime
        let monitor = HotkeyMonitor(
            keys: HoldKeys(defaults: MemoryDefaults()),
            isKeyDown: { _ in isKeyDown(ProcessInfo.processInfo.systemUptime - pressed) },
            onAction: { action, _ in actions.append(action) })
        monitor.handle(try key(kVK_Function, .maskSecondaryFn))
        monitor.handle(try key(179, .maskSecondaryFn, isModifier: false))
        try await Task.sleep(for: .milliseconds(1200))
        if sendsRelease {
            #expect(actions == [.start])
            monitor.handle(try key(kVK_Function))
        }
        return actions
    }

    @Test func aLongHoldIsNotCutShort() async throws {
        #expect(try await actions(whileSystemSays: { _ in true }) == [.start, .finish])
    }

    @Test func aLongHoldIsNotCutShortEvenIfMacOSNeverReportsTheKey() async throws {
        #expect(try await actions(whileSystemSays: { _ in false }) == [.start, .finish])
    }

    @Test func aMissedReleaseStillStopsTheMicrophone() async throws {
        #expect(
            try await actions(whileSystemSays: { $0 < 0.6 }, sendsRelease: false) == [.start, .finish])
    }

    private func key(_ code: Int, _ flags: CGEventFlags = [], device: UInt64 = 0, isModifier: Bool = true)
        throws -> NSEvent
    {
        let event = try #require(
            CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: true))
        if isModifier { event.type = .flagsChanged }
        event.flags = CGEventFlags(rawValue: flags.rawValue | device)
        event.timestamp = CGEventTimestamp(ProcessInfo.processInfo.systemUptime * 1_000_000_000)
        return try #require(NSEvent(cgEvent: event))
    }

    @Test func eachKeyOnlyReactsToItself() throws {
        let option = try key(kVK_RightOption, .maskAlternate, device: Self.rightOption)
        #expect(HotkeyMonitor.meaning(of: option, for: .rightOption) == .keyDown)
        #expect(HotkeyMonitor.meaning(of: option, for: .rightCommand) == .otherKey)
        let command = try key(kVK_RightCommand, .maskCommand, device: Self.rightCommand)
        #expect(HotkeyMonitor.meaning(of: command, for: .rightCommand) == .keyDown)
        #expect(HotkeyMonitor.meaning(of: command, for: .rightOption) == .otherKey)
    }

    @Test func releasesAreNoticedEvenWithTheLeftKeyDown() throws {
        let option = try key(kVK_RightOption, .maskAlternate, device: Self.leftOption)
        #expect(HotkeyMonitor.meaning(of: option, for: .rightOption) == .keyUp)
        let command = try key(kVK_RightCommand, .maskCommand, device: Self.leftCommand)
        #expect(HotkeyMonitor.meaning(of: command, for: .rightCommand) == .keyUp)
    }

    @Test(arguments: [
        (HoldKey.rightControl, CGEventFlags.maskControl, 0x2000 as UInt64),
        (.globe, .maskSecondaryFn, 0),
    ])
    func otherKeysCanBeChosen(hold: HoldKey, flag: CGEventFlags, device: UInt64) throws {
        let press = try key(hold.keyCode, flag, device: device)
        #expect(HotkeyMonitor.meaning(of: press, for: hold) == .keyDown)
        #expect(HotkeyMonitor.meaning(of: try key(hold.keyCode), for: hold) == .keyUp)
        // An arrow key also carries the Globe flag.
        let arrow = try key(kVK_LeftArrow, .maskSecondaryFn, isModifier: false)
        #expect(HotkeyMonitor.meaning(of: arrow, for: hold) == .otherKey)
    }

    @Test func changingTheKeyWhileHoldingItStillStopsTheMicrophone() throws {
        let keys = HoldKeys(defaults: MemoryDefaults())
        keys.use(.rightOption, for: .dictate)
        var actions: [HoldKeyDetector.Action] = []
        let monitor = HotkeyMonitor(keys: keys, isKeyDown: { _ in true }) { action, _ in
            actions.append(action)
        }
        monitor.handle(try key(kVK_RightOption, .maskAlternate, device: Self.rightOption))
        keys.use(.globe, for: .dictate)
        monitor.handle(try key(kVK_RightOption))
        #expect(actions == [.start, .cancel])
        monitor.handle(try key(kVK_RightOption, .maskAlternate, device: Self.rightOption))
        #expect(actions.count == 2)
        monitor.handle(try key(kVK_Function, .maskSecondaryFn))
        #expect(actions == [.start, .cancel, .start])
        monitor.handle(try key(kVK_Function))
    }

    private func tapGlobe(_ monitor: HotkeyMonitor) throws {
        monitor.handle(try key(kVK_Function, .maskSecondaryFn))
        monitor.handle(try key(kVK_Function))
    }

    @Test func shortcutsWithTheEditKeyLeaveHandsFreeAlone() async throws {
        var actions: [String] = []
        let monitor = HotkeyMonitor(
            keys: HoldKeys(defaults: MemoryDefaults()), allowsHandsFree: { true }, isKeyDown: { _ in false }
        ) { actions.append("\($1) \($0)") }
        try tapGlobe(monitor)
        try tapGlobe(monitor)
        #expect(actions.last == "dictate goHandsFree")
        actions = []
        monitor.handle(try key(kVK_RightCommand, .maskCommand, device: Self.rightCommand))
        monitor.handle(try key(kVK_ANSI_C, .maskCommand, device: Self.rightCommand, isModifier: false))
        monitor.handle(try key(kVK_RightCommand))
        // The watch for a missed release mustn't end it either.
        try await Task.sleep(for: .milliseconds(500))
        #expect(actions.isEmpty)
        try tapGlobe(monitor)
        #expect(actions == ["dictate finish"])
    }

    @Test func worksAgainAfterARecordingEndedByItself() throws {
        var isRecording = true
        var actions: [HoldKeyDetector.Action] = []
        let monitor = HotkeyMonitor(
            keys: HoldKeys(defaults: MemoryDefaults()), allowsHandsFree: { true }, isRecording: { isRecording },
            isKeyDown: { _ in false }
        ) { action, _ in actions.append(action) }
        try tapGlobe(monitor)
        try tapGlobe(monitor)
        isRecording = false
        actions = []
        monitor.handle(try key(kVK_Function, .maskSecondaryFn))
        #expect(actions == [.start])
        monitor.handle(try key(kVK_Function))
    }

    @Test func theKeyCanBeChangedAfterUsingIt() throws {
        let keys = HoldKeys(defaults: MemoryDefaults())
        var actions: [HoldKeyDetector.Action] = []
        let monitor = HotkeyMonitor(keys: keys, isKeyDown: { _ in true }) { action, _ in actions.append(action) }
        try tapGlobe(monitor)
        keys.use(.rightOption, for: .dictate)
        actions = []
        try tapGlobe(monitor)
        #expect(actions.isEmpty)
        monitor.handle(try key(kVK_RightOption, .maskAlternate, device: Self.rightOption))
        #expect(actions == [.start])
        monitor.handle(try key(kVK_RightOption))
    }

    @Test func combinationsDoNotStartAnything() throws {
        let both = try key(
            kVK_RightCommand, [.maskCommand, .maskShift], device: Self.rightCommand)
        #expect(HotkeyMonitor.meaning(of: both, for: .rightCommand) == nil)
    }

    @Test func recognisesItsOwnKeyPresses() throws {
        let event = try #require(
            CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true))
        #expect(try !#require(NSEvent(cgEvent: event)).isFromMurmur)
        event.markAsFromMurmur()
        #expect(try #require(NSEvent(cgEvent: event)).isFromMurmur)
    }
}
