import AppKit
import SwiftUI

/// The small tag under the menu bar that shows when Murmur is listening.
/// It never takes focus or clicks from the app being dictated into.
@MainActor
final class HUDPanel {
    private let panel: NSPanel

    init(controller: DictationController, keys: HoldKeys) {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 64),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.contentView = NSHostingView(rootView: HUDView(controller: controller, keys: keys))
    }

    func update(for phase: DictationController.Phase) {
        guard phase != .idle else { return panel.orderOut(nil) }
        if !panel.isVisible, let screen = NSScreen.main {
            panel.setFrameOrigin(
                NSPoint(
                    x: screen.visibleFrame.midX - panel.frame.width / 2,
                    y: screen.visibleFrame.maxY - panel.frame.height))
        }
        panel.orderFrontRegardless()
    }
}

struct HUDView: View {
    let controller: DictationController
    let keys: HoldKeys

    var body: some View {
        Group {
            switch controller.phase {
            case .idle:
                EmptyView()
            case .listening:
                HStack(spacing: 9) {
                    RippleMark(reach: CGFloat(controller.level))
                        .frame(width: 26).foregroundStyle(Look.signal)
                        .animation(.easeOut(duration: 0.12), value: controller.level)
                    if let since = controller.handsFreeSince {
                        Text("Hands-free")
                        Text(since, style: .timer).monospacedDigit()
                        Text("Tap \(keys.dictate.name) to finish").foregroundStyle(.secondary)
                    } else {
                        Text(controller.mode == .edit ? "Say the change" : "Listening")
                    }
                }
            case .transcribing:
                HStack(spacing: 9) {
                    ProgressView().controlSize(.small).frame(width: 26)
                    Text(controller.mode == .edit ? "Editing" : "Writing")
                }
            case .message(let text):
                Text(text).lineLimit(1)
            }
        }
        .lineLimit(1).fixedSize()
        .font(.system(size: 13, weight: .medium))
        .padding(.horizontal, 12)
        .frame(minHeight: 38)
        .background(Look.raised, in: .rect(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Look.line) }
        .shadow(color: .black.opacity(0.22), radius: 6, y: 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
