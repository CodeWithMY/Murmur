import AppKit
import SwiftUI

/// Murmur's colors, for light and dark mode: ink blue on cool paper, and coral for anything live.
enum Look {
    static let accent = color(0x1F4E8C, 0x86B4EE)
    /// A background for white text.
    static let fill = color(0x1F4E8C, 0x2C62A8)
    static let signal = color(0xC93F26, 0xFF7F63)
    static let bar = color(0xE4E9EE, 0x1A2027)
    static let page = color(0xF6F8FA, 0x12161B)
    static let raised = color(0xFFFFFF, 0x1D242C)
    static let line = color(0xD0D8E0, 0x303A45)

    private static func color(_ light: Int, _ dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(
                srgbRed: Double(hex >> 16) / 255, green: Double(hex >> 8 & 0xFF) / 255,
                blue: Double(hex & 0xFF) / 255, alpha: 1)
        })
    }
}

/// Murmur's mark: a dot with rings drifting away from it, like a sound that's moving.
struct RippleMark: View {
    /// How far out the rings reach, from 0 to 1. The mark at rest shows all of them.
    var reach: CGFloat = 1
    var rings = 3

    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            context.fill(Path(ellipseIn: Self.dot(in: side)), with: .foreground)
            for ring in 1...rings {
                let shown = min(1, max(0, reach * CGFloat(rings) - CGFloat(ring - 1)))
                context.opacity = 0.15 + 0.85 * shown
                context.stroke(
                    Path(ellipseIn: Self.ring(ring, of: rings, in: side)), with: .foreground,
                    lineWidth: side * 0.055)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private static func dot(in side: CGFloat) -> CGRect {
        CGRect(x: side * 0.24, y: side * 0.41, width: side * 0.18, height: side * 0.18)
    }

    /// Every ring is a little further to the right than the one inside it.
    private static func ring(_ ring: Int, of rings: Int, in side: CGFloat) -> CGRect {
        let step = CGFloat(ring) / CGFloat(rings)
        let radius = side * (0.12 + 0.34 * step)
        let center = CGPoint(x: side * (0.33 + 0.17 * step), y: side / 2)
        return CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
    }

    /// The mark for the menu bar. It turns coral while Murmur listens.
    @MainActor static func menuBarImage(isListening: Bool) -> NSImage {
        let side: CGFloat = 18
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
            let color = isListening ? NSColor(Look.signal) : .black
            color.set()
            NSBezierPath(ovalIn: dot(in: side)).fill()
            for ring in 1...2 {
                let path = NSBezierPath(ovalIn: self.ring(ring, of: 2, in: side))
                path.lineWidth = 1.4
                path.stroke()
            }
            return true
        }
        image.isTemplate = !isListening
        return image
    }
}

/// The name of a key, drawn like one.
struct KeyCap: View {
    let key: HoldKey

    var body: some View {
        Text(key.name)
            .font(.system(size: 11, weight: .medium))
            .padding(EdgeInsets(top: 2, leading: 6, bottom: 2, trailing: 6))
            .background(Look.raised, in: .rect(cornerRadius: 4))
            .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(Look.line) }
    }
}

struct PageIntro: View {
    let page: Page

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(page.name).font(.system(size: 20, weight: .semibold))
            Text(page.subtitle).foregroundStyle(.secondary)
        }
    }
}

extension NSPasteboard {
    static func copy(_ text: String) {
        general.clearContents()
        general.setString(text, forType: .string)
    }
}
