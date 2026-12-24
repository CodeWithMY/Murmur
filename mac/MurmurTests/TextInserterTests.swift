import AppKit
import Testing

@MainActor
struct TextInserterTests {
    @Test func clipboardComesBackWithEveryFormat() {
        let pasteboard = NSPasteboard(name: .init("murmur-tests-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let first = NSPasteboardItem()
        first.setString("plain", forType: .string)
        first.setString("<b>rich</b>", forType: .html)
        let second = NSPasteboardItem()
        second.setData(Data([1, 2, 3]), forType: .png)
        pasteboard.clearContents()
        pasteboard.writeObjects([first, second])

        let snapshot = PasteboardSnapshot(of: pasteboard)
        pasteboard.writeTransient("dictated")
        #expect(pasteboard.string(forType: .string) == "dictated")
        snapshot.restore(to: pasteboard)

        let items = pasteboard.pasteboardItems ?? []
        #expect(items.count == 2)
        #expect(items.first?.string(forType: .string) == "plain")
        #expect(items.first?.string(forType: .html) == "<b>rich</b>")
        #expect(items.last?.data(forType: .png) == Data([1, 2, 3]))
    }

    @Test func emptyClipboardStaysEmpty() {
        let pasteboard = NSPasteboard(name: .init("murmur-tests-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        let snapshot = PasteboardSnapshot(of: pasteboard)
        pasteboard.writeTransient("dictated")
        snapshot.restore(to: pasteboard)
        #expect(pasteboard.string(forType: .string) == nil)
    }

    @Test(arguments: [
        (nil, ""), (".", " "), ("a", " "), (" ", ""), ("\n", ""), ("(", ""), ("@", ""),
    ] as [(Character?, String)])
    func spacing(previous: Character?, expected: String) {
        #expect(Spacing.leadingSpace(after: previous) == expected)
    }
}
