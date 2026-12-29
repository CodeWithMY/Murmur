import SwiftData
import SwiftUI

enum Page: CaseIterable, Identifiable {
    case journal, spellings, shorthand, recipes, tone, patterns, notepad, settings

    static let main = allCases.filter { $0 != .settings }
    /// Everything Murmur is taught. These share one tab.
    static let phrasebook: [Page] = [.spellings, .shorthand, .recipes]

    var id: Self { self }

    var name: String {
        switch self {
        case .journal: "Journal"
        case .spellings: "Spellings"
        case .shorthand: "Shorthand"
        case .recipes: "Recipes"
        case .tone: "Tone"
        case .patterns: "Patterns"
        case .notepad: "Notepad"
        case .settings: "Settings"
        }
    }

    var subtitle: String {
        switch self {
        case .journal: "Everything you've said lately."
        case .spellings: "Names and terms Murmur should spell your way."
        case .shorthand: "Say a few words, and Murmur types the long version."
        case .recipes: "Name a change you make often, then just say its name."
        case .tone: "Capitals and full stops, for each kind of app."
        case .patterns: "How much you talk, how fast, and where."
        case .notepad: "A place to think out loud."
        case .settings: "Everything here applies right away."
        }
    }
}

/// Which page the main window shows.
@MainActor
@Observable
final class Navigation {
    var page = Page.journal {
        didSet { if Page.phrasebook.contains(page) { lastInPhrasebook = page } }
    }
    /// Where the Phrasebook tab goes back to.
    private(set) var lastInPhrasebook = Page.spellings
}

struct MainWindow: View {
    static let windowID = "main"

    let navigation: Navigation
    let keys: HoldKeys
    let styles: WritingStyles
    let plan: ClaudePlan

    var body: some View {
        VStack(spacing: 0) {
            TopBar(navigation: navigation)
            Divider().overlay(Look.line)
            page.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Look.page)
            Divider().overlay(Look.line)
            StatusBar(navigation: navigation, keys: keys)
        }
        .background(Look.bar)
        .ignoresSafeArea()
        .frame(minWidth: 900, minHeight: 600)
        .tint(Look.accent)
    }

    @ViewBuilder private var page: some View {
        switch navigation.page {
        case .journal: JournalPage(keys: keys)
        case .spellings, .shorthand, .recipes: PhrasebookPage(navigation: navigation, keys: keys)
        case .tone: TonePage(styles: styles)
        case .patterns: PatternsPage(keys: keys)
        case .notepad: NotepadPage(keys: keys)
        case .settings: SettingsPage(keys: keys, plan: plan)
        }
    }
}

private struct TopBar: View {
    let navigation: Navigation
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ZStack {
            HStack(spacing: 4) {
                tab("Journal", .journal)
                tab("Phrasebook", navigation.lastInPhrasebook, isSelected: Page.phrasebook.contains(navigation.page))
                tab("Tone", .tone)
                tab("Patterns", .patterns)
                tab("Notepad", .notepad)
            }
            HStack(spacing: 7) {
                RippleMark(rings: 2).frame(width: 20).foregroundStyle(Look.accent)
                Text("Murmur").font(.system(size: 14, weight: .semibold))
                Spacer()
                icon("Welcome guide", "questionmark") { openWindow(id: WelcomeView.windowID) }
                icon("Settings", "slider.horizontal.3", isSelected: navigation.page == .settings) {
                    navigation.page = .settings
                }
            }
        }
        // Leaves room for the window's buttons.
        .padding(EdgeInsets(top: 0, leading: 84, bottom: 0, trailing: 16))
        .frame(height: 44)
    }

    private func tab(_ title: String, _ page: Page, isSelected: Bool? = nil) -> some View {
        let isSelected = isSelected ?? (navigation.page == page)
        return Button { navigation.page = page } label: {
            Text(title).font(.system(size: 13, weight: .medium))
                .foregroundStyle(isSelected ? .white : .primary)
                .padding(EdgeInsets(top: 6, leading: 13, bottom: 6, trailing: 13))
                .background(isSelected ? Look.fill : .clear, in: .rect(cornerRadius: 6))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func icon(
        _ title: String, _ image: String, isSelected: Bool = false, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: image).font(.system(size: 13, weight: .medium))
                .foregroundStyle(isSelected ? .white : .primary)
                .frame(width: 28, height: 28)
                .background(isSelected ? Look.fill : .clear, in: .rect(cornerRadius: 6))
                .contentShape(.rect)
        }
        .buttonStyle(.plain).help(title).accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The two keys, and the totals so far.
private struct StatusBar: View {
    let navigation: Navigation
    let keys: HoldKeys
    @Query private var activities: [Activity]
    @State private var insights = Insights()

    var body: some View {
        HStack(spacing: 8) {
            KeyCap(key: keys.dictate)
            Text("hold and speak")
            KeyCap(key: keys.edit).padding(.leading, 12)
            Text("select text, hold and say the change")
            Spacer()
            if !activities.isEmpty {
                Button(totals) { navigation.page = .patterns }
                    .buttonStyle(.plain).monospacedDigit().help("Open Patterns")
            }
        }
        .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
        .padding(.horizontal, 16)
        .frame(height: 34)
        .task(id: activities.count) { insights = Insights(activities.map(\.use)) }
    }

    private var totals: String {
        var parts = [
            insights.streak == 1 ? "1 day in a row" : "\(insights.streak) days in a row",
            "\(insights.words.formatted()) words",
        ]
        if let speed = insights.speed { parts.append("\(speed) wpm") }
        return parts.joined(separator: "   ")
    }
}
