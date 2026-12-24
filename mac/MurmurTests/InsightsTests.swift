import Foundation
import Testing

struct InsightsTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    private func date(_ month: Int, _ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    private func use(_ date: Date, _ app: String = "Mail", words: Int = 10, seconds: Double = 5) -> Insights.Use {
        .init(date: date, app: app, words: words, seconds: seconds)
    }

    @Test func nothingYet() {
        let insights = Insights()
        #expect((insights.words, insights.streak, insights.longestStreak) == (0, 0, 0))
        #expect(insights.speed == nil && insights.shares.isEmpty)
    }

    @Test func streaksSurviveClockChanges() {
        // The clocks go forward on 8 March 2026 in New York, so that day has 23 hours.
        let uses = [date(3, 1), date(3, 6), date(3, 7, hour: 23), date(3, 8, hour: 1), date(3, 9)].map { use($0) }
        let insights = Insights(uses, now: date(3, 9, hour: 18), calendar: calendar)
        #expect((insights.streak, insights.longestStreak) == (4, 4))
    }

    @Test func aStreakLastsUntilTheNextDayIsOver() {
        let uses = [use(date(5, 1)), use(date(5, 2))]
        #expect(Insights(uses, now: date(5, 3), calendar: calendar).streak == 2)
        let later = Insights(uses, now: date(5, 4), calendar: calendar)
        #expect((later.streak, later.longestStreak) == (0, 2))
    }

    @Test func speedCountsOnlyTimedDictations() {
        var edit = use(date(5, 1), words: 500, seconds: 1)
        edit.isEdit = true
        let uses = [use(date(5, 1), words: 60, seconds: 30), use(date(5, 1), words: 100, seconds: 0), edit]
        let insights = Insights(uses, now: date(5, 1), calendar: calendar)
        #expect(insights.speed == 120)
        #expect(insights.words == 160)
        #expect(insights.secondsSaved == 60)  // 60 words take 90 seconds to type.
    }

    @Test func groupsAppsByWhatTheyAreFor() {
        let uses = [
            use(date(5, 1), "Slack", words: 60), use(date(5, 1), "Mail", words: 30),
            use(date(5, 1), "Microsoft Teams", words: 10),
        ]
        let shares = Insights(uses, now: date(5, 1), calendar: calendar).shares
        #expect(shares.map(\.kind) == [.workChat, .email])
        #expect(shares.map(\.fraction) == [0.7, 0.3])
        #expect(shares.first?.apps == ["Slack", "Microsoft Teams"])
    }

    @Test func findsHabits() {
        let entries = [
            SpeechHabits.Entry(date: date(5, 1, hour: 9), heard: "um the release the release", text: "The release"),
            .init(date: date(5, 1, hour: 15), heard: "release notes", text: "Release notes"),
        ]
        let habits = SpeechHabits(entries, calendar: calendar)
        #expect(habits.topWords == ["release"])
        #expect((habits.averageWords, habits.wordsRemoved, habits.busiestHour) == (4, 3, 9))
    }
}

@MainActor
struct WritingStyleTests {
    @Test(arguments: [
        ("Slack", AppKind.workChat), ("\u{200E}WhatsApp", .personalChat), ("Xcode", .code), ("Mail", .email),
        ("Google Chrome", .other),
    ])
    func knowsWhatAppsAreFor(app: String, kind: AppKind) {
        #expect(AppKind.of(app) == kind)
    }

    @Test func remembersStylesButNeverChangesCode() {
        let defaults = MemoryDefaults()
        let styles = WritingStyles(defaults: defaults)
        for kind in WritingStyles.kinds { styles[kind] = .veryCasual }
        let reopened = WritingStyles(defaults: defaults)
        #expect(reopened.style(for: "Messages") == .veryCasual)
        #expect(reopened.style(for: "Notes") == .veryCasual)
        #expect(reopened.style(for: "Terminal") == .automatic)
        #expect(reopened.style(for: "Claude") == .automatic)
    }
}
