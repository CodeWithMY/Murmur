import AppKit
import ApplicationServices
import Carbon.HIToolbox

@MainActor
protocol TextInserting {
    /// Types text at the cursor.
    func insert(_ text: String) async throws
    /// What the user has selected, or nil if nothing is.
    func selection() async throws -> Selection?
    /// Replaces the selection, unless the user has moved on since.
    func replace(_ selection: Selection, with text: String) async throws
}

struct Selection: Equatable {
    let text: String
    let app: pid_t
    /// Whether the app itself said what is selected, so that it can be asked again.
    let isReported: Bool
}

enum InsertError: LocalizedError {
    case secureField, selectionChanged

    var errorDescription: String? {
        switch self {
        case .secureField: "Can't type into a password field"
        case .selectionChanged: "Selection changed, so nothing was replaced"
        }
    }
}

/// Puts text at the cursor of whatever app is in front by pasting it, then puts the
/// user's clipboard back.
@MainActor
struct PasteInserter: TextInserting {
    /// Slow apps read the clipboard well after ⌘V arrives; restoring too early would
    /// paste the user's old clipboard instead.
    private static let restoreDelay = Duration.milliseconds(600)
    /// With nothing selected, copying does nothing, so this is how long that takes to notice.
    private static let copyTimeout = Duration.milliseconds(500)

    func insert(_ text: String) async throws {
        try await paste(Spacing.leadingSpace(after: FocusedText.characterBeforeCursor()) + text)
    }

    func selection() async throws -> Selection? {
        guard !IsSecureEventInputEnabled() else { throw InsertError.secureField }
        guard let app = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        if let text = FocusedText.selected() {
            return Selection(text: text, app: app, isReported: true)
        }
        // Many apps, such as Chrome and Slack, don't report their selection, but all can copy it.
        return await copySelection().map { Selection(text: $0, app: app, isReported: false) }
    }

    func replace(_ selection: Selection, with text: String) async throws {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == selection.app,
            !selection.isReported || FocusedText.selected() == selection.text
        else { throw InsertError.selectionChanged }
        try await paste(text)
    }

    /// Copies the selection, then puts the user's clipboard back.
    private func copySelection() async -> String? {
        let pasteboard = NSPasteboard.general
        let saved = await PasteboardSnapshot.take(of: pasteboard)
        let before = pasteboard.changeCount
        Self.pressCommand(kVK_ANSI_C)

        var text: String?
        let deadline = ContinuousClock.now + Self.copyTimeout
        while text == nil, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(20))
            if pasteboard.changeCount != before { text = pasteboard.copiedText }
        }
        if pasteboard.changeCount != before { saved?.restore(to: pasteboard) }
        return text
    }

    private func paste(_ text: String) async throws {
        guard !IsSecureEventInputEnabled() else { throw InsertError.secureField }

        let pasteboard = NSPasteboard.general
        let saved = await PasteboardSnapshot.take(of: pasteboard)
        pasteboard.writeTransient(text)
        let ownChange = pasteboard.changeCount

        Self.pressCommand(kVK_ANSI_V)
        try? await Task.sleep(for: Self.restoreDelay)

        // If something else was copied in the meantime, leave that alone.
        if pasteboard.changeCount == ownChange { saved?.restore(to: pasteboard) }
    }

    private static func pressCommand(_ key: Int) {
        let source = CGEventSource(stateID: .privateState)
        for isDown in [true, false] {
            let event = CGEvent(
                keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: isDown)
            event?.flags = .maskCommand
            event?.markAsFromMurmur()
            event?.post(tap: .cghidEventTap)
        }
    }
}

extension CGEvent {
    fileprivate static let murmurMark: Int64 = 0x4D75_726D

    func markAsFromMurmur() {
        setIntegerValueField(.eventSourceUserData, value: Self.murmurMark)
    }
}

extension NSEvent {
    /// Whether Murmur sent this key press, rather than the user.
    var isFromMurmur: Bool {
        cgEvent?.getIntegerValueField(.eventSourceUserData) == CGEvent.murmurMark
    }
}

/// A copy of everything on a pasteboard, including images and rich text.
struct PasteboardSnapshot: Sendable {
    private let items: [[NSPasteboard.PasteboardType: Data]]

    /// Many apps only hand over what they copied when it's asked for. If that app is frozen,
    /// asking never returns, so this does it in the background and gives up after a while.
    static func take(of pasteboard: NSPasteboard, limit: Duration = .seconds(2)) async -> Self? {
        let name = pasteboard.name
        return try? await withDeadline(limit, orThrow: CancellationError()) {
            await withCheckedContinuation { continuation in
                // Not a task, because a blocked task would hold up others.
                Thread.detachNewThread {
                    continuation.resume(returning: Self(of: NSPasteboard(name: name)))
                }
            }
        }
    }

    init(of pasteboard: NSPasteboard) {
        items = (pasteboard.pasteboardItems ?? []).map { item in
            var contents: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types { contents[type] = item.data(forType: type) }
            return contents
        }
    }

    func restore(to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        pasteboard.writeObjects(
            items.map { contents in
                let item = NSPasteboardItem()
                for (type, data) in contents { item.setData(data, forType: type) }
                return item
            })
    }
}

extension NSPasteboard {
    /// The text that was copied, or nil if there was no text selected to copy.
    var copiedText: String? {
        if types?.contains(.fileURL) == true { return nil }
        // With nothing selected, VS Code copies the whole line and leaves this note.
        let editorNote = data(forType: PasteboardType("org.chromium.web-custom-data"))
        let copiedLine = Data(#""isFromEmptySelection":true"#.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] })
        if editorNote?.range(of: copiedLine) != nil { return nil }
        return string(forType: .string)?.nilIfBlank
    }

    /// Writes text marked as temporary, which clipboard managers use to skip it.
    func writeTransient(_ text: String) {
        clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        for marker in ["org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType"] {
            item.setData(Data(), forType: PasteboardType(marker))
        }
        writeObjects([item])
    }
}

enum Spacing {
    /// Keeps back-to-back dictations from running together ("Done.Next").
    static func leadingSpace(after previous: Character?) -> String {
        guard let previous, !previous.isWhitespace, !"([{<\"'“‘/@#$".contains(previous) else {
            return ""
        }
        return " "
    }
}

extension String {
    fileprivate var nilIfBlank: String? {
        allSatisfy(\.isWhitespace) ? nil : self
    }
}

/// Asks the app in front about the text field being used. Many apps don't answer.
enum FocusedText {
    /// The selected text, or nil if there is none or the app won't say.
    static func selected() -> String? {
        guard let element = focusedElement() else { return nil }
        var text: CFTypeRef?
        guard
            AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &text)
                == .success
        else { return nil }
        return (text as? String)?.nilIfBlank
    }

    private static func focusedElement() -> AXUIElement? {
        // In Murmur's own windows, Murmur would be waiting for itself to answer.
        guard NSWorkspace.shared.frontmostApplication != .current else { return nil }
        let system = AXUIElementCreateSystemWide()
        // Without this, a frozen app would hold up the paste for several seconds.
        AXUIElementSetMessagingTimeout(system, 0.25)

        var focused: CFTypeRef?
        guard
            AXUIElementCopyAttributeValue(
                system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
            let focused, CFGetTypeID(focused) == AXUIElementGetTypeID()
        else { return nil }
        return (focused as! AXUIElement)
    }

    /// The character just before the cursor, or nil if there is none or the app won't say.
    static func characterBeforeCursor() -> Character? {
        beforeCursor(1)?.last
    }

    /// The end of what's written before the cursor, or nil if there is nothing or the app won't say.
    /// Never read from password fields, and never to be saved or logged.
    static func beforeCursor(_ count: Int = 400) -> String? {
        guard let element = readableElement(), let cursor = cursor(in: element), cursor > 0 else { return nil }
        let length = min(count, cursor)
        return text(in: element, from: cursor - length, length: length)
    }

    /// Finds text that was just pasted, and returns a way to read what has become of it. Nil if the app
    /// won't say. Never used in password fields, and what it reads is never to be saved or logged.
    @MainActor static func reader(of pasted: String) -> (@MainActor () -> String?)? {
        guard let element = readableElement(), let cursor = cursor(in: element), cursor > 0,
            let total = length(of: element)
        else { return nil }
        // The user may have typed a little already.
        let length = min(cursor, pasted.utf16.count + 50)
        guard let before = text(in: element, from: cursor - length, length: length) else { return nil }
        let found = (before as NSString).range(of: pasted, options: .backwards)
        guard found.location != NSNotFound else { return nil }
        let start = cursor - length + found.location
        let after = total - start - found.length
        return {
            // If there's more or less text now, that's because of what was typed here.
            guard !IsSecureEventInputEnabled(), let total = Self.length(of: element), total - after > start
            else { return nil }
            return text(in: element, from: start, length: min(total - after - start, pasted.utf16.count + 1000))
        }
    }

    private static func readableElement() -> AXUIElement? {
        guard !IsSecureEventInputEnabled(), let element = focusedElement() else { return nil }
        var subrole: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole)
        return subrole as? String == kAXSecureTextFieldSubrole ? nil : element
    }

    private static func length(of element: AXUIElement) -> Int? {
        var count: CFTypeRef?
        guard
            AXUIElementCopyAttributeValue(element, kAXNumberOfCharactersAttribute as CFString, &count) == .success
        else { return nil }
        return count as? Int
    }

    private static func cursor(in element: AXUIElement) -> Int? {
        var selection: CFTypeRef?
        guard
            AXUIElementCopyAttributeValue(
                element, kAXSelectedTextRangeAttribute as CFString, &selection) == .success,
            let selection, CFGetTypeID(selection) == AXValueGetTypeID()
        else { return nil }
        var range = CFRange()
        return AXValueGetValue(selection as! AXValue, .cfRange, &range) ? range.location : nil
    }

    private static func text(in element: AXUIElement, from start: Int, length: Int) -> String? {
        var range = CFRange(location: start, length: length)
        guard let parameter = AXValueCreate(.cfRange, &range) else { return nil }
        var text: CFTypeRef?
        guard
            AXUIElementCopyParameterizedAttributeValue(
                element, kAXStringForRangeParameterizedAttribute as CFString, parameter, &text)
                == .success
        else { return nil }
        return text as? String
    }
}
