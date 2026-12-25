import AppKit
import Carbon.HIToolbox
import Observation

/// A key that can be held down to talk. The Option, Command and Control keys on the left aren't
/// offered, because people use those for shortcuts all the time.
enum HoldKey: String, CaseIterable, Identifiable {
    case globe, rightOption, rightCommand, rightControl

    var id: Self { self }

    var name: String {
        switch self {
        case .rightOption: "Right Option (⌥)"
        case .rightCommand: "Right Command (⌘)"
        case .rightControl: "Right Control (⌃)"
        case .globe: "fn (🌐)"
        }
    }

    var keyCode: Int {
        switch self {
        case .rightOption: kVK_RightOption
        case .rightCommand: kVK_RightCommand
        case .rightControl: kVK_RightControl
        case .globe: kVK_Function
        }
    }

    /// Set in an event's flags while this key, or its twin on the left, is down.
    var modifier: NSEvent.ModifierFlags {
        switch self {
        case .rightOption: .option
        case .rightCommand: .command
        case .rightControl: .control
        case .globe: .function
        }
    }

    /// Set in an event's flags while this key, and not its twin on the left, is down.
    var flag: UInt {
        switch self {
        case .rightOption: 0x40  // NX_DEVICERALTKEYMASK
        case .rightCommand: 0x10  // NX_DEVICERCMDKEYMASK
        case .rightControl: 0x2000  // NX_DEVICERCTLKEYMASK
        case .globe: NSEvent.ModifierFlags.function.rawValue  // It has no twin.
        }
    }

    var otherModifiers: NSEvent.ModifierFlags {
        NSEvent.ModifierFlags([.command, .option, .control, .shift]).subtracting(modifier)
    }

    /// Whether macOS says this key, or its twin on the left, is down right now.
    var isDown: Bool {
        CGEventSource.flagsState(.combinedSessionState).rawValue & UInt64(modifier.rawValue) != 0
    }

    /// Whether macOS leaves the Globe key alone. Unless the user chose "Do Nothing" for it in Keyboard
    /// settings, macOS opens the emoji picker, its own dictation or another keyboard layout.
    static var isGlobeFree: Bool {
        let app = "com.apple.HIToolbox" as CFString
        CFPreferencesAppSynchronize(app)
        return CFPreferencesCopyAppValue("AppleFnUsageType" as CFString, app) as? Int == 0
    }

    /// Command and Control are for shortcuts, so any other key means that's what the press was.
    var isForShortcuts: Bool { self == .rightCommand || self == .rightControl }
}

/// Which key does what. Always two different keys.
@MainActor
@Observable
final class HoldKeys {
    typealias Mode = DictationController.Mode

    private(set) var dictate: HoldKey
    private(set) var edit: HoldKey
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let dictate = Self.saved("dictateKey", in: defaults) ?? .globe
        let edit = Self.saved("editKey", in: defaults) ?? .rightCommand
        self.dictate = dictate
        self.edit = edit != dictate ? edit : dictate == .rightCommand ? .globe : .rightCommand
    }

    subscript(mode: Mode) -> HoldKey {
        switch mode {
        case .dictate: dictate
        case .edit: edit
        }
    }

    /// If the other mode already uses this key, the two swap.
    func use(_ key: HoldKey, for mode: Mode) {
        let previous = self[mode]
        switch mode {
        case .dictate:
            if edit == key { edit = previous }
            dictate = key
        case .edit:
            if dictate == key { dictate = previous }
            edit = key
        }
        defaults.set(dictate.rawValue, forKey: "dictateKey")
        defaults.set(edit.rawValue, forKey: "editKey")
    }

    private static func saved(_ name: String, in defaults: UserDefaults) -> HoldKey? {
        defaults.string(forKey: name).flatMap(HoldKey.init)
    }
}
