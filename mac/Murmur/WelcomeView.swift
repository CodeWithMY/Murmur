import SwiftUI

/// Opens the first time Murmur runs, and whenever it's missing a permission.
struct WelcomeView: View {
    static let windowID = "welcome"
    static let seenKey = "hasSeenWelcome"

    let permissions: Permissions
    let keys: HoldKeys
    let plan: ClaudePlan
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Self.seenKey) private var hasSeenWelcome = false
    @State private var practice = ""

    var body: some View {
        HStack(spacing: 0) {
            introduction
            setup
        }
        .tint(Look.accent)
        .fixedSize(horizontal: false, vertical: true)
        .onDisappear { hasSeenWelcome = true }
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 14) {
            RippleMark().frame(width: 72)
            Text("Say it, and it's written.").font(.system(size: 26, weight: .semibold))
            Text("Hold a key, speak, and let go. Your words appear at the cursor, in any app.")
            Spacer()
            Text("Murmur keeps running in the menu bar. Look for this mark.").font(.callout).opacity(0.85)
        }
        .foregroundStyle(.white)
        .padding(28)
        .frame(width: 250, alignment: .leading)
        .frame(maxHeight: .infinity)
        .background(Look.fill)
    }

    private var setup: some View {
        VStack(spacing: 0) {
            Form {
                Section("Permissions") {
                    PermissionRow(
                        title: "Microphone", reason: "To hear you, only while you hold the key.",
                        isGranted: permissions.microphone
                    ) { Task { await permissions.requestMicrophone() } }
                    PermissionRow(
                        title: "Accessibility", reason: "To notice the key and paste your words.",
                        isGranted: permissions.accessibility
                    ) { permissions.requestAccessibility() }
                    if keys.dictate == .globe || keys.edit == .globe { GlobeKeyStatus() }
                }
                Section("Voice edits (optional)") {
                    PlanStatus(plan: plan)
                    Text("Dictation is free and stays on this Mac. Changing text you select uses Claude Code and "
                        + "your own Claude plan, at no extra cost. Claude gets that text, never your voice.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Section("Try it") {
                    TextField(
                        "Practice", text: $practice,
                        prompt: Text("Click here, hold \(keys.dictate.name), speak, then let go.")
                            .foregroundStyle(.secondary),
                        axis: .vertical
                    )
                    .labelsHidden().textFieldStyle(.roundedBorder).lineLimit(3...6)
                    .disabled(!permissions.allGranted)
                    Text("To change text, select it, hold \(keys.edit.name) and say what to do, such as "
                        + "“make this shorter”.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Section { LoginToggle() }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 500)
    }
}

private struct PermissionRow: View {
    let title: String
    let reason: String
    let isGranted: Bool
    let request: () -> Void

    var body: some View {
        LabeledContent {
            if isGranted {
                Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                Button("Allow…", action: request)
            }
        } label: {
            Text(title)
            Text(reason)
        }
    }
}
