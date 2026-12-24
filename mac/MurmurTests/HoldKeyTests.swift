import Foundation
import Testing

/// Settings that are never written to disk.
final class MemoryDefaults: UserDefaults, @unchecked Sendable {
    private var values: [String: Any] = [:]

    override func string(forKey name: String) -> String? { values[name] as? String }
    override func set(_ value: Any?, forKey name: String) { values[name] = value }
}

@MainActor
struct HoldKeyTests {
    private let defaults = MemoryDefaults()

    @Test func startsWithOptionAndCommand() {
        let keys = HoldKeys(defaults: defaults)
        #expect(keys.dictate == .rightOption)
        #expect(keys.edit == .rightCommand)
    }

    @Test func choicesAreRemembered() {
        HoldKeys(defaults: defaults).use(.globe, for: .dictate)
        let keys = HoldKeys(defaults: defaults)
        #expect(keys.dictate == .globe)
        #expect(keys.edit == .rightCommand)
    }

    @Test func takingTheOtherKeySwapsThem() {
        let keys = HoldKeys(defaults: defaults)
        keys.use(.rightCommand, for: .dictate)
        #expect(keys.dictate == .rightCommand)
        #expect(keys.edit == .rightOption)
        keys.use(.rightCommand, for: .edit)
        #expect(keys.dictate == .rightOption)
        #expect(keys.edit == .rightCommand)
    }

    @Test(arguments: [("nonsense", "nonsense"), ("rightCommand", "rightCommand"), ("globe", "globe")])
    func damagedSettingsStillGiveTwoKeys(dictate: String, edit: String) {
        defaults.set(dictate, forKey: "dictateKey")
        defaults.set(edit, forKey: "editKey")
        let keys = HoldKeys(defaults: defaults)
        #expect(keys.dictate != keys.edit)
    }
}
