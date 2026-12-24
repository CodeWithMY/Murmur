import Foundation

/// Totals worked out from `Activity`, which holds counts but never what was said.
struct Insights: Equatable {
    struct Use: Equatable, Sendable {
        var date: Date, app: String, words: Int, seconds: Double
        var isEdit = false
    }

    struct Share: Equatable, Identifiable {
        let kind: AppKind
        let fraction: Double
        let apps: [String]
        var id: AppKind { kind }
    }

    /// A common estimate of how fast people type.
    static let typingSpeed = 40.0
    /// With less than this, the speed would jump around.
    private static let wordsNeededForSpeed = 20

    private(set) var words = 0
    private(set) var wordsToday = 0
    private(set) var dictations = 0
    private(set) var edits = 0
    /// Days in a row up to today, or up to yesterday if today hasn't started yet.
    private(set) var streak = 0
    private(set) var longestStreak = 0
    private(set) var wordsByDay: [Date: Int] = [:]
    /// Words per minute, or nil if there isn't enough to go on.
    private(set) var speed: Int?
    /// Compared with typing the same words.
    private(set) var secondsSaved = 0.0
    /// Largest first.
    private(set) var shares: [Share] = []

    init(_ uses: [Use] = [], now: Date = .now, calendar: Calendar = .current) {
        var timedWords = 0, timedSeconds = 0.0
        var wordsByApp: [String: Int] = [:]
        for use in uses {
            let day = calendar.startOfDay(for: use.date)
            wordsByDay[day, default: 0] += use.words
            guard !use.isEdit else {
                edits += 1
                continue
            }
            dictations += 1
            words += use.words
            wordsByApp[use.app, default: 0] += use.words
            if use.seconds > 0 {
                timedWords += use.words
                timedSeconds += use.seconds
            }
        }
        let today = calendar.startOfDay(for: now)
        wordsToday = wordsByDay[today] ?? 0
        if timedWords >= Self.wordsNeededForSpeed {
            speed = Int((Double(timedWords) / timedSeconds * 60).rounded())
            secondsSaved = max(0, Double(timedWords) / Self.typingSpeed * 60 - timedSeconds)
        }

        var run = 0
        var previous: Date?
        for day in wordsByDay.keys.sorted() {
            let isNext = previous.flatMap { calendar.date(byAdding: .day, value: 1, to: $0) } == day
            run = isNext ? run + 1 : 1
            longestStreak = max(longestStreak, run)
            previous = day
        }
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)
        if previous == today || previous == yesterday { streak = run }

        shares = Dictionary(grouping: wordsByApp, by: { AppKind.of($0.key) })
            .map { kind, apps in
                Share(
                    kind: kind,
                    fraction: Double(apps.map(\.value).reduce(0, +)) / Double(max(words, 1)),
                    apps: apps.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map(\.key))
            }
            .sorted { ($1.fraction, $0.kind.name) < ($0.fraction, $1.kind.name) }
    }
}

/// How the user talks, worked out on this Mac from the history that's still kept.
struct SpeechHabits: Equatable, Sendable {
    struct Entry: Sendable {
        var date: Date, heard: String, text: String
    }

    private(set) var topWords: [String] = []
    private(set) var averageWords = 0
    /// The hour of the day, from 0 to 23, with the most words.
    private(set) var busiestHour: Int?
    /// Words that were said but left out of the finished text, such as "um".
    private(set) var wordsRemoved = 0
    private(set) var dictations = 0

    init(_ entries: [Entry] = [], calendar: Calendar = .current) {
        var counts: [String: Int] = [:]
        var hours: [Int: Int] = [:]
        var total = 0
        for entry in entries {
            let heard = entry.heard.wordCount
            total += heard
            wordsRemoved += max(0, heard - entry.text.wordCount)
            hours[calendar.component(.hour, from: entry.date), default: 0] += heard
            for word in entry.text.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "'" && $0 != "’" })
            where word.count > 3 && !Self.common.contains(String(word)) {
                counts[String(word), default: 0] += 1
            }
        }
        dictations = entries.count
        averageWords = entries.isEmpty ? 0 : Int((Double(total) / Double(entries.count)).rounded())
        busiestHour = hours.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
        topWords = counts.filter { $0.value > 1 }
            .sorted { ($1.value, $0.key) < ($0.value, $1.key) }.prefix(10).map(\.key)
    }

    private static let common = Set(
        """
        about after again also always another anything back because been before being both cannot
        could didn't does doesn't doing don't done down each even every everything first from give
        going gonna good have having here into it's i'll i'm i've just keep know let's like little
        look made make many maybe more most much need never next okay only other over please really
        right same should some something still such sure take than thank thanks that that's their
        them then there there's these they they're thing things think this those through time very
        want wants well went were what what's when where which while will with without won't work
        would yeah your you're
        """.split(whereSeparator: \.isWhitespace).map(String.init))
}
