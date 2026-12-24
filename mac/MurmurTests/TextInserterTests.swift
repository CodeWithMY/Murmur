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

    @Test func aFrozenAppCannotFreezeThePaste() async {
        final class Frozen: NSObject, NSPasteboardItemDataProvider {
            func pasteboard(
                _ pasteboard: NSPasteboard?, item: NSPasteboardItem,
                provideDataForType type: NSPasteboard.PasteboardType
            ) { Thread.sleep(forTimeInterval: 3) }
        }
        let pasteboard = NSPasteboard(name: .init("murmur-tests-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let item = NSPasteboardItem()
        let frozen = Frozen()
        item.setDataProvider(frozen, forTypes: [.string])
        pasteboard.clearContents()
        pasteboard.writeObjects([item])

        let snapshot = await PasteboardSnapshot.take(of: pasteboard, limit: .milliseconds(200))
        #expect(snapshot == nil)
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

    @Test func readsCopiedTextButNotFilesOrUnselectedLines() {
        let pasteboard = NSPasteboard(name: .init("murmur-tests-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        func copy(_ text: String, _ type: NSPasteboard.PasteboardType? = nil, _ data: Data = Data()) {
            pasteboard.clearContents()
            let item = NSPasteboardItem()
            item.setString(text, forType: .string)
            if let type { item.setData(data, forType: type) }
            pasteboard.writeObjects([item])
        }
        let editorNote = NSPasteboard.PasteboardType("org.chromium.web-custom-data")
        let note = #"{"version":1,"isFromEmptySelection":IS_EMPTY,"multicursorText":null}"#
        func encoded(_ isEmpty: String) -> Data {
            note.replacing("IS_EMPTY", with: isEmpty).data(using: .utf16LittleEndian)!
        }

        copy("hello")
        #expect(pasteboard.copiedText == "hello")
        copy(" \n")
        #expect(pasteboard.copiedText == nil)
        copy("notes.txt", .fileURL, Data("file:///notes.txt".utf8))
        #expect(pasteboard.copiedText == nil)
        copy("let a = 1\n", editorNote, encoded("true"))
        #expect(pasteboard.copiedText == nil)
        copy("let a = 1\n", editorNote, encoded("false"))
        #expect(pasteboard.copiedText == "let a = 1\n")
    }

    @Test(arguments: [
        (nil, ""), (".", " "), ("a", " "), (" ", ""), ("\n", ""), ("(", ""), ("@", ""),
    ] as [(Character?, String)])
    func spacing(previous: Character?, expected: String) {
        #expect(Spacing.leadingSpace(after: previous) == expected)
    }
}
