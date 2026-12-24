import AppKit
import SwiftUI

/// The small pill near the bottom of the screen that shows when Murmur is listening.
/// It never takes focus or clicks from the app being dictated into.
@MainActor
final class HUDPanel {
    private let panel: NSPanel

    init(controller: DictationController) {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 60),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.contentView = NSHostingView(rootView: HUDView(controller: controller))
    }

    func update(for phase: DictationController.Phase) {
        guard phase != .idle else { return panel.orderOut(nil) }
        if !panel.isVisible, let screen = NSScreen.main {
            panel.setFrameOrigin(
                NSPoint(
                    x: screen.visibleFrame.midX - panel.frame.width / 2,
                    y: screen.visibleFrame.minY + 24))
        }
        panel.orderFrontRegardless()
    }
}

struct HUDView: View {
    let controller: DictationController

    var body: some View {
        Group {
            switch controller.phase {
            case .idle:
                EmptyView()
            case .listening:
                HStack(spacing: 10) {
                    if controller.mode == .edit { Image(systemName: "pencil") }
                    LevelBars(level: CGFloat(controller.level))
                }
            case .transcribing:
                ProgressView().controlSize(.small).tint(.white)
            case .message(let text):
                Text(text).font(.callout).lineLimit(1)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .frame(minWidth: 72, minHeight: 34)
        .background(.black.opacity(0.85), in: .capsule)
        .overlay(Capsule().strokeBorder(.white.opacity(0.15)))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.colorScheme, .dark)
    }
}

private struct LevelBars: View {
    private static let weights: [CGFloat] = [0.45, 0.75, 1, 0.85, 0.55]

    let level: CGFloat

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Self.weights.indices, id: \.self) { index in
                Capsule().frame(width: 4, height: 4 + 18 * level * Self.weights[index])
            }
        }
        .animation(.easeOut(duration: 0.12), value: level)
    }
}
