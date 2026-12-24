import SwiftData
import SwiftUI

enum Page: String, CaseIterable, Identifiable {
    case home, insights, dictionary, snippets, style, transforms, scratchpad, settings

    static let main = allCases.filter { $0 != .settings }

    var id: Self { self }

    var name: String { rawValue.capitalized }

    var icon: String {
        switch self {
        case .home: "house"
        case .insights: "chart.bar"
        case .dictionary: "character.book.closed"
        case .snippets: "text.badge.plus"
        case .style: "textformat"
        case .transforms: "wand.and.stars"
        case .scratchpad: "square.and.pencil"
        case .settings: "gearshape"
        }
    }

    var subtitle: String {
        switch self {
        case .home: "Everything you've dictated lately."
        case .insights: "How much you dictate, how fast, and where."
        case .dictionary: "Names and terms Murmur should spell your way."
        case .snippets: "Say a short phrase, and Murmur types the long text."
        case .style: "Choose how your words look in each kind of app."
        case .transforms: "Name an edit you make often, then just say its name."
        case .scratchpad: "A place to think out loud. It's saved as you go."
        case .settings: "Everything here applies right away."
        }
    }
}

/// Which page the main window shows.
@MainActor
@Observable
final class Navigation {
    var page = Page.home
}

struct MainWindow: View {
    static let windowID = "main"

    let navigation: Navigation
    let keys: HoldKeys
    let styles: WritingStyles
    let plan: ClaudePlan

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(navigation: navigation)
            VStack(alignment: .leading, spacing: 0) {
                if navigation.page != .home {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(navigation.page.name).font(.system(size: 26, weight: .bold))
                        Text(navigation.page.subtitle).foregroundStyle(.secondary)
                    }
                    .padding(EdgeInsets(top: 32, leading: 32, bottom: 20, trailing: 32))
                }
                page.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .background(Look.page, in: .rect(cornerRadius: 14))
            .clipShape(.rect(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Look.line) }
            .padding([.vertical, .trailing], 10)
        }
        .background(Look.window)
        .ignoresSafeArea()
        .frame(minWidth: 900, minHeight: 600)
        .tint(Look.accent)
    }

    @ViewBuilder private var page: some View {
        switch navigation.page {
        case .home: HomePage(keys: keys, navigation: navigation)
        case .insights: InsightsPage(keys: keys)
        case .dictionary: DictionaryPage()
        case .snippets: SnippetsPage()
        case .style: StylePage(styles: styles)
        case .transforms: TransformsPage(keys: keys)
        case .scratchpad: ScratchpadPage(keys: keys)
        case .settings: SettingsPage(keys: keys, plan: plan)
        }
    }
}

private struct Sidebar: View {
    let navigation: Navigation
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Image(systemName: "waveform").foregroundStyle(Look.accent)
                Text("Murmur")
            }
            .font(.system(size: 18, weight: .bold))
            .padding(EdgeInsets(top: 0, leading: 10, bottom: 18, trailing: 0))
            ForEach(Page.main) { page in
                SidebarButton(title: page.name, icon: page.icon, isSelected: navigation.page == page) {
                    navigation.page = page
                }
            }
            Spacer()
            SidebarButton(
                title: Page.settings.name, icon: Page.settings.icon, isSelected: navigation.page == .settings
            ) { navigation.page = .settings }
            SidebarButton(title: "Welcome guide", icon: "questionmark.circle", isSelected: false) {
                openWindow(id: WelcomeView.windowID)
            }
        }
        // Leaves room for the window's close button.
        .padding(EdgeInsets(top: 48, leading: 12, bottom: 16, trailing: 12))
        .frame(width: 204)
    }
}

private struct SidebarButton: View {
    let title: String
    let icon: String
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).frame(width: 20)
                    .foregroundStyle(isSelected ? AnyShapeStyle(Look.accent) : AnyShapeStyle(.secondary))
                Text(title).fontWeight(isSelected ? .semibold : .regular)
                Spacer(minLength: 0)
            }
            .padding(EdgeInsets(top: 7, leading: 10, bottom: 7, trailing: 10))
            .background(
                isSelected ? Look.selection : isHovered ? Look.selection.opacity(0.5) : .clear,
                in: .rect(cornerRadius: 8)
            )
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Murmur's colors, for light and dark mode.
enum Look {
    static let accent = color(0x5746DB, 0x9A8DF5)
    static let window = color(0xF1EFF9, 0x141417)
    static let page = color(0xFBFAFE, 0x1A1A1E)
    static let card = color(0xFFFFFF, 0x212126)
    static let line = color(0xE4E1F0, 0x303038)
    static let selection = color(0xE2DDF8, 0x2C2A3D)
    /// The background for white text.
    static let banner = LinearGradient(
        colors: [color(0x5746DB, 0x4E3FC0), color(0x4132B0, 0x3A2D94)], startPoint: .top, endPoint: .bottom)
    /// No activity, then from a little to a lot.
    static let heat = [
        color(0xEDEBF4, 0x2B2B32), color(0xCFC9FA, 0x3D3679), color(0xA79DF4, 0x5A4DB8),
        color(0x7A6AEE, 0x8577EE), color(0x4B39C8, 0xBBB3FA),
    ]

    private static func color(_ light: Int, _ dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(
                srgbRed: Double(hex >> 16) / 255, green: Double(hex >> 8 & 0xFF) / 255,
                blue: Double(hex & 0xFF) / 255, alpha: 1)
        })
    }
}

extension View {
    func card(padding: CGFloat = 20) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Look.card, in: .rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Look.line) }
    }
}

extension NSPasteboard {
    static func copy(_ text: String) {
        general.clearContents()
        general.setString(text, forType: .string)
    }
}
