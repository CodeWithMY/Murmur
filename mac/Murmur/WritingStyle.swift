import Foundation
import Observation

/// What an app is for, judged by its name. Pages open in a browser can't be told apart.
enum AppKind: String, CaseIterable, Identifiable {
    case ai, code, workChat, personalChat, email, documents, other

    var id: Self { self }

    var name: String {
        switch self {
        case .ai: "AI prompts"
        case .code: "Code"
        case .workChat: "Work messages"
        case .personalChat: "Personal messages"
        case .email: "Email"
        case .documents: "Documents"
        case .other: "Everything else"
        }
    }

    var icon: String {
        switch self {
        case .ai: "sparkles"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .workChat: "bubble.left.and.bubble.right"
        case .personalChat: "message"
        case .email: "envelope"
        case .documents: "doc.text"
        case .other: "square.grid.2x2"
        }
    }

    private static let apps: [(AppKind, [String])] = [
        (.ai, ["claude", "chatgpt", "gemini", "perplexity", "copilot", "ollama", "lm studio"]),
        (.code, [
            "cursor", "visual studio code", "code", "xcode", "terminal", "iterm2", "warp", "ghostty",
            "zed", "windsurf", "sublime text", "intellij idea", "pycharm", "webstorm", "android studio",
        ]),
        (.workChat, ["slack", "microsoft teams", "discord", "zoom", "zoom.us", "google chat"]),
        (.personalChat, ["messages", "whatsapp", "telegram", "signal", "messenger", "facetime"]),
        (.email, ["mail", "microsoft outlook", "outlook", "spark", "superhuman", "airmail"]),
        (.documents, [
            "notes", "pages", "microsoft word", "notion", "obsidian", "bear", "craft", "textedit",
            "keynote", "microsoft powerpoint", "numbers", "microsoft excel", "google docs", "murmur",
        ]),
    ]

    static func of(_ app: String) -> AppKind {
        // WhatsApp puts an invisible character in front of its name.
        let name = app.lowercased().trimmingCharacters(in: .alphanumerics.inverted)
        return apps.first { $0.1.contains(name) }?.0 ?? .other
    }
}

/// How dictated text is capitalised and punctuated. It never changes the words.
enum WritingStyle: String, CaseIterable, Identifiable {
    case automatic, formal, casual, veryCasual

    var id: Self { self }

    var name: String {
        switch self {
        case .automatic: "As spoken"
        case .formal: "Formal"
        case .casual: "Casual"
        case .veryCasual: "Very casual"
        }
    }

    var explanation: String {
        switch self {
        case .automatic: "Capitals and punctuation as heard"
        case .formal: "Always ends with a full stop"
        case .casual: "No full stop at the end"
        case .veryCasual: "No capitals, no full stop at the end"
        }
    }

    var example: String {
        Tidy.styled("Hey, are you free for lunch? Let's do 12.", self, keeping: [])
    }
}

/// The style the user picked for each kind of app.
@MainActor
@Observable
final class WritingStyles {
    /// Code and AI apps always get precise, neutral text.
    static let kinds: [AppKind] = [.personalChat, .workChat, .email, .other]

    private var chosen: [AppKind: WritingStyle] = [:]
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        for kind in Self.kinds {
            chosen[kind] = defaults.string(forKey: Self.key(kind)).flatMap(WritingStyle.init)
        }
    }

    subscript(kind: AppKind) -> WritingStyle {
        get { chosen[kind] ?? .automatic }
        set {
            chosen[kind] = newValue
            defaults.set(newValue.rawValue, forKey: Self.key(kind))
        }
    }

    func style(for app: String) -> WritingStyle {
        switch AppKind.of(app) {
        case .ai, .code: .automatic
        case .documents: self[.other]
        case let kind: self[kind]
        }
    }

    private static func key(_ kind: AppKind) -> String { "style.\(kind.rawValue)" }
}
