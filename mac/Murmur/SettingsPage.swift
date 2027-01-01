import ServiceManagement
import SwiftData
import SwiftUI

struct SettingsPage: View {
    let keys: HoldKeys
    let plan: ClaudePlan
    @Environment(\.modelContext) private var context
    @AppStorage(HotkeyMonitor.handsFreeKey) private var isHandsFreeOn = true
    @AppStorage(Hindi.isOnKey) private var speaksHindi = false
    @AppStorage(TextPolisher.cleanUpKey) private var isCleanupOn = true
    @AppStorage(CleanupModel.isOnKey) private var isSmart = true
    @AppStorage(CorrectionWatcher.isOnKey) private var isLearning = true
    @AppStorage(Library.keepHistoryKey) private var keepHistory = true
    @AppStorage(Library.keepInsightsKey) private var keepInsights = true
    @State private var isConfirmingReset = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PageIntro(page: .settings).padding(EdgeInsets(top: 28, leading: 20, bottom: 0, trailing: 20))
            form
        }
        .frame(maxWidth: 720).frame(maxWidth: .infinity)
    }

    private var form: some View {
        Form {
            Section("Keys") {
                KeyPicker(title: "Dictate", mode: .dictate, keys: keys)
                KeyPicker(title: "Edit selected text", mode: .edit, keys: keys)
                Toggle(isOn: $isHandsFreeOn) {
                    Text("Double-tap to dictate hands-free")
                    Text("Tap \(keys.dictate.name) twice to start and once to finish. Esc cancels. "
                        + "Stops by itself after 10 minutes, or when you lock the Mac.")
                }
                if keys.dictate == .globe || keys.edit == .globe { GlobeKeyStatus() }
            }
            if WhisperModel.Files.inApp != nil {
                Section("Languages") {
                    Toggle(isOn: $speaksHindi) {
                        Text("I also speak Hindi")
                        Text("Writes Hindi as हिन्दी, and leaves English words in between in English. You can switch "
                            + "whenever you like.")
                    }
                }
            }
            Section("Cleanup") {
                Toggle(isOn: $isCleanupOn) {
                    Text("Clean up what I say")
                    Text("Removes “um”s and repeats, and applies corrections such as “no wait, Friday”. "
                        + "Free, and everything stays on this Mac.")
                }
                if isCleanupOn { SmartCleanupToggle(isOn: $isSmart) }
                if isCleanupOn, !AppleModel.isAvailable {
                    Label("Longer corrections need Apple Intelligence, which is off in System Settings.",
                        systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                }
            }
            Section("Spellings") {
                Toggle(isOn: $isLearning) {
                    Text("Offer to remember names I put right")
                    Text("Looks at what it pasted for up to 90 seconds, to see if you fix a name. That text is never "
                        + "saved or sent. Some apps, such as Slack and Chrome, may not let Murmur see it.")
                }
            }
            Section("Voice edits") {
                PlanStatus(plan: plan)
                Text("Edits run through Claude Code and use your Claude plan's normal limits. Murmur never uses paid "
                    + "API access. Claude gets the text you select, what you ask for, the app's name and "
                    + "your spellings, but never your voice.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("General") {
                LoginToggle()
                Toggle("Keep the journal for \(Library.historyDays) days", isOn: $keepHistory)
                Toggle(isOn: $keepInsights) {
                    Text("Keep Patterns")
                    Text("Counts, times and app names. Never what you said.")
                }
                LabeledContent("Start Patterns again from zero") {
                    Button("Reset…", role: .destructive) { isConfirmingReset = true }
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .contentMargins(.top, 0, for: .scrollContent)
        .confirmationDialog("Reset Patterns?", isPresented: $isConfirmingReset) {
            Button("Reset", role: .destructive) {
                try? context.delete(model: Activity.self)
                try? context.save()
            }
        } message: {
            Text("This deletes your daily run and totals, and can't be undone. Your journal is kept.")
        }
    }
}

private struct SmartCleanupToggle: View {
    @Binding var isOn: Bool
    private let isInstalled = CleanupModel.Files.onThisMac != nil

    var body: some View {
        Toggle(isOn: isInstalled ? $isOn : .constant(false)) {
            Text("Smarter cleanup")
            Text(isInstalled
                ? "Puts right misheard words and lays out lists, with Google's Gemma model on this Mac. Free. "
                    + "Uses about 5 GB of memory until 10 minutes after you last dictate."
                : "Needs a free 5 GB model, 16 GB of memory and macOS 27. The guide on GitHub shows how to add it.")
        }
        .disabled(!isInstalled)
    }
}

private struct KeyPicker: View {
    let title: String
    let mode: DictationController.Mode
    let keys: HoldKeys

    var body: some View {
        Picker(title, selection: Binding { keys[mode] } set: { keys.use($0, for: mode) }) {
            ForEach(HoldKey.allCases) { Text($0.name).tag($0) }
        }
    }
}

/// Shows whether macOS also reacts to the Globe key, and where to change that.
struct GlobeKeyStatus: View {
    @State private var isFree = HoldKey.isGlobeFree

    var body: some View {
        LabeledContent {
            if isFree {
                Label("Ready", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                Button("Keyboard Settings…") {
                    NSWorkspace.shared.open(
                        URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!)
                }
            }
        } label: {
            Text("\(HoldKey.globe.name) key")
            Text(
                isFree
                    ? "macOS leaves this key to Murmur."
                    : "Set “Press 🌐 key to” to “Do Nothing”, or macOS will react to it too.")
        }
        .task {
            while !Task.isCancelled {
                isFree = HoldKey.isGlobeFree
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

/// Shows whether voice edits work, and what to do if they don't.
struct PlanStatus: View {
    let plan: ClaudePlan

    var body: some View {
        LabeledContent {
            if case .problem = plan.state {
                Button("How to Set Up…") { NSWorkspace.shared.open(ClaudePlan.installPage) }
            }
            Button("Check Again") { Task { await plan.check() } }
        } label: {
            switch plan.state {
            case .checking:
                Label("Checking…", systemImage: "ellipsis.circle").foregroundStyle(.secondary)
            case .ready(let name):
                Label("Included in your Claude \(name) plan", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            case .problem(let reason):
                Label(reason, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text("Open Terminal, run “claude”, sign in with your Claude account, then check again.")
            }
        }
        .task { await plan.check() }
    }
}

struct LoginToggle: View {
    @State private var status = SMAppService.mainApp.status
    @State private var problem: String?

    var body: some View {
        Toggle("Open Murmur when you log in", isOn: Binding { status == .enabled } set: { set($0) })
            .onAppear { status = SMAppService.mainApp.status }
        if status == .requiresApproval {
            LabeledContent("macOS needs you to allow this") {
                Button("Open Settings…") { SMAppService.openSystemSettingsLoginItems() }
            }
        } else if let problem {
            Text(problem).font(.callout).foregroundStyle(.orange)
        }
    }

    private func set(_ isOn: Bool) {
        problem = nil
        do {
            if isOn { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            problem = error.localizedDescription
        }
        status = SMAppService.mainApp.status
    }
}
