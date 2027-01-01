import SwiftData
import SwiftUI
import os

@main
struct MurmurApp: App {
    @NSApplicationDelegateAdaptor private var app: AppDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuContent(app: app)
        } label: {
            MenuIcon(controller: app.controller, permissions: app.permissions)
                .modifier(WindowOpener(app: app))
        }
        Window("Murmur", id: MainWindow.windowID) {
            MainWindow(navigation: app.navigation, keys: app.keys, styles: app.styles, plan: app.plan)
                .modelContainer(app.library.container)
                // A Dock icon and menus, but only while there's a window for them.
                .onAppear { NSApp.setActivationPolicy(.regular) }
                .onDisappear { NSApp.setActivationPolicy(.accessory) }
        }
        .windowStyle(.hiddenTitleBar)
        .windowBackgroundDragBehavior(.enabled)
        .defaultSize(width: 1080, height: 740)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { app.show(.settings) }.keyboardShortcut(",")
            }
            CommandMenu("Go") {
                ForEach(Array(Page.main.enumerated()), id: \.element) { index, page in
                    Button(page.name) { app.show(page) }
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
                }
            }
        }
        Window("Welcome to Murmur", id: WelcomeView.windowID) {
            WelcomeView(permissions: app.permissions, keys: app.keys, plan: app.plan)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let permissions = Permissions()
    let keys = HoldKeys()
    let styles = WritingStyles()
    let navigation = Navigation()
    let library = Library.openOrTemporary()
    let plan: ClaudePlan
    let controller: DictationController
    /// Set once the menu bar icon exists. A window asked for before that opens then.
    fileprivate var openWindow: ((String) -> Void)? {
        didSet {
            if let waitingWindow { open(waitingWindow) }
            waitingWindow = nil
        }
    }
    private var waitingWindow: String?
    private let engine: any SpeechEngine
    private let whisper = WhisperModel.Files.inApp.map(WhisperModel.init)
    private let cleanupModel = CleanupModel.Files.onThisMac.map(CleanupModel.init)
    private let polisher: TextPolisher
    private let recorders = RecorderSupply()
    private let hud: HUDPanel
    private let corrections: CorrectionWatcher
    private let hotkey: HotkeyMonitor

    override init() {
        let defaults = UserDefaults.standard
        defaults.register(defaults: [
            TextPolisher.cleanUpKey: true, CleanupModel.isOnKey: true, CorrectionWatcher.isOnKey: true,
            HotkeyMonitor.handsFreeKey: true, Hindi.isOnKey: Hindi.isLikely,
            Library.keepHistoryKey: true, Library.keepInsightsKey: true,
        ])
        let claude = ClaudeCode()
        plan = ClaudePlan(claude: claude)
        polisher = TextPolisher(
            cleaner: LocalCleaner(model: { [cleanupModel] in
                UserDefaults.standard.bool(forKey: CleanupModel.isOnKey) ? cleanupModel : nil
            }), editor: claude,
            isCleanupOn: { defaults.bool(forKey: TextPolisher.cleanUpKey) },
            rules: { [library] in library.rules }, style: { [styles] in styles.style(for: $0) })
        let apple = AppleSpeechEngine()
        engine = whisper.map { [library, polisher] in
            WhisperEngine(apple: apple, whisper: $0, words: { library.rules.words },
                written: { FocusedText.beforeCursor() },
                expectsHindi: { UserDefaults.standard.bool(forKey: Hindi.isOnKey) },
                onPiece: { text in
                    Task { @MainActor in
                        let app = NSWorkspace.shared.frontmostApplication?.localizedName ?? "Unknown"
                        await polisher.prepare(text, app: app)
                    }
                })
        } ?? apple
        let controller = DictationController(
            engine: engine, polisher: polisher, inserter: PasteInserter(),
            isForShortcuts: { [keys] in keys[$0].isForShortcuts },
            makeRecorder: { [recorders] in recorders.take() })
        let hud = HUDPanel(controller: controller, keys: keys)
        let spellingOffer = SpellingOffer()
        let corrections = CorrectionWatcher { [library] correction in
            guard !spellingOffer.isVisible, library.learn(correction, save: false) else { return false }
            spellingOffer.show(correction) { library.learn(correction) }
            return true
        }
        controller.onPhaseChange = { phase in
            hud.update(for: phase)
            if phase == .listening {
                corrections.stop()
                spellingOffer.hide()
            }
        }
        controller.onInsert = { if defaults.bool(forKey: CorrectionWatcher.isOnKey) { corrections.watch($0) } }
        self.corrections = corrections
        controller.onTranscript = { [library] in
            library.record(
                $0, keepHistory: defaults.bool(forKey: Library.keepHistoryKey),
                keepInsights: defaults.bool(forKey: Library.keepInsightsKey))
        }
        self.controller = controller
        self.hud = hud
        hotkey = HotkeyMonitor(
            keys: keys, allowsHandsFree: { defaults.bool(forKey: HotkeyMonitor.handsFreeKey) },
            isRecording: { controller.isRecording }
        ) { controller.handle($0, mode: $1) }
        super.init()

        let workspace = NSWorkspace.shared.notificationCenter
        let locked = Notification.Name("com.apple.screenIsLocked")
        for (center, name) in [
            (workspace, NSWorkspace.willSleepNotification), (workspace, NSWorkspace.screensDidSleepNotification),
            (workspace, NSWorkspace.sessionDidResignActiveNotification), (DistributedNotificationCenter.default(), locked),
        ] {
            center.addObserver(self, selector: #selector(userLeft), name: name, object: nil)
        }
    }

    @objc private func userLeft() { controller.userLeft() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Two copies would both listen, and paste everything twice.
        let copies = NSRunningApplication.runningApplications(
            withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
        guard copies.allSatisfy({ $0 == .current }) else { return NSApp.terminate(nil) }

        let defaults = UserDefaults.standard
        if !permissions.allGranted || !defaults.bool(forKey: WelcomeView.seenKey) {
            open(WelcomeView.windowID)
        } else if !Self.wasOpenedAtLogin {
            open(MainWindow.windowID)
        }
        // Load the speech and language models now, so the first dictation isn't slow.
        Task { _ = try? await engine.audioFormat() }
        Task { try? await whisper?.load() }
        if UserDefaults.standard.bool(forKey: TextPolisher.cleanUpKey), UserDefaults.standard.bool(forKey: CleanupModel.isOnKey) {
            Task { try? await cleanupModel?.load() }
        }
        Task { await polisher.warmUp(for: .dictate) }
        if !defaults.bool(forKey: Library.hasStartedInsightsKey) {
            library.startInsights()
            defaults.set(true, forKey: Library.hasStartedInsightsKey)
        }
        library.deleteOldHistory()
        Task {
            await permissions.waitUntilGranted()
            await recorders.refill()
            hotkey.start()
            Logger.murmur.notice("Ready to dictate")
        }
    }

    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows {
            open(permissions.allGranted ? MainWindow.windowID : WelcomeView.windowID)
        }
        NSApp.activate()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        cleanupModel?.close()
        whisper?.close()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { false }

    func show(_ page: Page) {
        navigation.page = page
        open(MainWindow.windowID)
    }

    func open(_ window: String) {
        guard let openWindow else { return waitingWindow = window }
        openWindow(window)
        NSApp.activate()
    }

    /// Someone who just logged in didn't ask to see a window.
    private static var wasOpenedAtLogin: Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.eventID == kAEOpenApplication
            && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }
}

/// Only views can open windows, and the menu bar icon is the one view that's always there.
private struct WindowOpener: ViewModifier {
    let app: AppDelegate
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.onAppear { app.openWindow = { openWindow(id: $0) } }
    }
}

private struct MenuIcon: View {
    private static let resting = RippleMark.menuBarImage(isListening: false)
    private static let listening = RippleMark.menuBarImage(isListening: true)

    let controller: DictationController
    let permissions: Permissions

    var body: some View {
        if !permissions.allGranted {
            Image(systemName: "exclamationmark.triangle").accessibilityLabel("Murmur needs permission")
        } else if controller.phase == .listening {
            Image(nsImage: Self.listening).accessibilityLabel("Murmur is listening")
        } else {
            Image(nsImage: Self.resting).accessibilityLabel("Murmur")
        }
    }
}

private struct MenuContent: View {
    let app: AppDelegate
    @AppStorage(TextPolisher.cleanUpKey) private var isCleanupOn = true
    @AppStorage(HotkeyMonitor.handsFreeKey) private var isHandsFreeOn = true

    var body: some View {
        if app.permissions.allGranted {
            Text("Hold \(app.keys.dictate.name) to dictate" + (isHandsFreeOn ? ", or double-tap for hands-free" : ""))
            Text("Hold \(app.keys.edit.name) to edit selected text")
        } else {
            Text("Murmur needs permission to work")
            Button("Finish Setting Up…") { app.open(WelcomeView.windowID) }
        }
        Divider()
        Button("Open Murmur") { app.open(MainWindow.windowID) }
        Button("Copy Last Transcript") {
            if let text = app.controller.lastTranscript { NSPasteboard.copy(text) }
        }
        .disabled(app.controller.lastTranscript == nil)
        Toggle("Clean Up What I Say", isOn: $isCleanupOn)
        Divider()
        Button("Settings…") { app.show(.settings) }.keyboardShortcut(",")
        Button("Quit Murmur") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}
