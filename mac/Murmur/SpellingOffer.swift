import AppKit
import SwiftUI

/// Asks whether to remember a spelling. Like the tag that shows Murmur is listening, it never takes the
/// keyboard from the app being used, but it can be clicked.
@MainActor
final class SpellingOffer {
    private static let time = Duration.seconds(12)

    private let panel: NSPanel
    private var hiding: Task<Void, Never>?

    var isVisible: Bool { panel.isVisible }

    init() {
        panel = NSPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    }

    func show(_ correction: Correction, save: @escaping () -> Void) {
        let view = ClickableView(
            rootView: SpellingOfferView(correction: correction) { [weak self] isWanted in
                if isWanted { save() }
                self?.hide()
            })
        panel.contentView = view
        panel.setContentSize(view.fittingSize)
        if let screen = NSScreen.main {
            // Below the tag, so that both fit.
            panel.setFrameOrigin(
                NSPoint(
                    x: screen.visibleFrame.midX - panel.frame.width / 2,
                    y: screen.visibleFrame.maxY - 64 - panel.frame.height))
        }
        panel.orderFrontRegardless()
        hiding?.cancel()
        hiding = Task { [weak self] in
            try? await Task.sleep(for: Self.time)
            if !Task.isCancelled { self?.hide() }
        }
    }

    func hide() {
        hiding?.cancel()
        panel.orderOut(nil)
    }

    /// Otherwise the first click would only be for the window.
    private final class ClickableView: NSHostingView<SpellingOfferView> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
}

struct SpellingOfferView: View {
    let correction: Correction
    let answer: (Bool) -> Void

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Remember “\(correction.word)”?")
                if !correction.heardAs.isEmpty {
                    Text("Always used instead of “\(correction.heardAs)”")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            HStack(spacing: 6) {
                Button("No") { answer(false) }
                Button("Save") { answer(true) }.buttonStyle(.borderedProminent).tint(Look.fill)
            }
        }
        .font(.system(size: 13, weight: .medium))
        .padding(EdgeInsets(top: 9, leading: 14, bottom: 9, trailing: 10))
        .background(Look.raised, in: .rect(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Look.line) }
        .shadow(color: .black.opacity(0.22), radius: 6, y: 2)
        .padding(10)
        .fixedSize()
    }
}
