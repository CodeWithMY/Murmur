import SwiftData
import SwiftUI

@main
struct MurmurApp: App {
    @NSApplicationDelegateAdaptor private var app: AppDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuContent(controller: app.controller, permissions: app.permissions)
        } label: {
            MenuIcon(controller: app.controller, permissions: app.permissions)
        }
        Window("Murmur", id: LibraryView.windowID) {
            LibraryView().modelContainer(app.library.container)
        }
        .defaultSize(width: 640, height: 480)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let permissions = Permissions()
    let library = Library.openOrTemporary()
    let controller: DictationController
    private let engine = AppleSpeechEngine()
    private let polisher: TextPolisher
    private let hud: HUDPanel
    private let hotkey: HotkeyMonitor

    override init() {
        let defaults = UserDefaults.standard
        defaults.register(defaults: [TextPolisher.cleanupKey: true, Library.keepHistoryKey: true])
        polisher = TextPolisher(
            cleaner: BrainClient(),
            isCleanupOn: { defaults.bool(forKey: TextPolisher.cleanupKey) },
            rules: { [library] in library.rules })
        let controller = DictationController(
            engine: engine, polisher: polisher, inserter: PasteInserter(),
            makeRecorder: { AudioRecorder() })
        let hud = HUDPanel(controller: controller)
        controller.onPhaseChange = { hud.update(for: $0) }
        controller.onTranscript = { [library] app, heard, text in
            guard defaults.bool(forKey: Library.keepHistoryKey) else { return }
            library.record(app: app, heard: heard, text: text)
        }
        self.controller = controller
        self.hud = hud
        hotkey = HotkeyMonitor { controller.handle($0) }
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Load the speech model and cleanup service now, so the first dictation isn't slow.
        Task { _ = try? await engine.audioFormat() }
        Task { await polisher.warmUp() }
        library.deleteOldHistory()
        Task {
            await permissions.requestAll()
            hotkey.start()
        }
    }
}

private struct MenuIcon: View {
    let controller: DictationController
    let permissions: Permissions

    var body: some View {
        if !permissions.allGranted {
            Image(systemName: "exclamationmark.triangle").accessibilityLabel("Murmur needs permission")
        } else if controller.phase == .listening {
            Image(systemName: "waveform.circle.fill").accessibilityLabel("Murmur is listening")
        } else {
            Image(systemName: "waveform").accessibilityLabel("Murmur")
        }
    }
}

private struct MenuContent: View {
    let controller: DictationController
    let permissions: Permissions
    @Environment(\.openWindow) private var openWindow
    @AppStorage(TextPolisher.cleanupKey) private var isCleanupOn = true

    var body: some View {
        if permissions.allGranted {
            Text("Hold Right Option (⌥) to dictate")
        } else {
            Text("Murmur needs permission to work")
            if !permissions.microphone {
                Button("Allow Microphone…") { permissions.openSettings(.microphone) }
            }
            if !permissions.accessibility {
                Button("Allow Accessibility…") { permissions.openSettings(.accessibility) }
            }
        }
        Divider()
        Button("History, Dictionary and Snippets…") {
            openWindow(id: LibraryView.windowID)
            NSApp.activate()
        }
        Toggle("Clean Up with Claude", isOn: $isCleanupOn)
        Button("Copy Last Transcript") {
            guard let text = controller.lastTranscript else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
        .disabled(controller.lastTranscript == nil)
        Divider()
        Button("Quit Murmur") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}
