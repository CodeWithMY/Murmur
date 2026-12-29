import SwiftData
import SwiftUI

struct PatternsPage: View {
    let keys: HoldKeys
    @AppStorage(Library.keepInsightsKey) private var keepInsights = true
    @Query private var activities: [Activity]
    @Query private var entries: [HistoryEntry]
    @State private var insights = Insights()
    @State private var habits = SpeechHabits()

    var body: some View {
        Group {
            if activities.isEmpty {
                ContentUnavailableView(
                    keepInsights ? "Nothing to show yet" : "Patterns are off",
                    systemImage: "chart.xyaxis.line",
                    description: Text(
                        keepInsights
                            ? "Hold \(keys.dictate.name) in any app and speak. Your totals show up here."
                            : "Turn them on in Settings. Only counts are kept, never what you say.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 26) {
                        summary
                        DayTrace(insights: insights)
                        Divider().overlay(Look.line)
                        HStack(alignment: .top, spacing: 40) {
                            Pace(speed: insights.speed)
                            Habits(habits: habits)
                        }
                        Divider().overlay(Look.line)
                        Places(shares: insights.shares)
                    }
                    .padding(28)
                    .frame(maxWidth: 1000).frame(maxWidth: .infinity)
                }
            }
        }
        .task(id: activities.count) { insights = Insights(activities.map(\.use)) }
        .task(id: entries.count) {
            habits = SpeechHabits(
                entries.filter { !$0.isEdit }.map { .init(date: $0.date, heard: $0.heard, text: $0.text) })
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("You've spoken \(insights.words.formatted()) words, \(insights.wordsToday.formatted()) of them today.")
                .font(.system(size: 24, weight: .semibold))
            Text("That's \(Self.count(insights.dictations, "dictation")) and "
                + "\(Self.count(insights.edits, "voice edit")). Typing it all at "
                + "\(Int(Insights.typingSpeed)) wpm would have taken \(timeSaved) longer.")
                .foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private static func count(_ number: Int, _ noun: String) -> String {
        number == 1 ? "1 \(noun)" : "\(number.formatted()) \(noun)s"
    }

    private var timeSaved: String {
        let minutes = Int(insights.secondsSaved / 60)
        return minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
    }
}

/// Words per day for the last 16 weeks, drawn like a sound recording.
private struct DayTrace: View {
    let insights: Insights
    @State private var hovered: Int?
    private static let count = 112
    private static let height: CGFloat = 120

    var body: some View {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let days = (0..<Self.count).map {
            calendar.date(byAdding: .day, value: $0 - Self.count + 1, to: today) ?? today
        }
        let words = days.map { insights.wordsByDay[$0] ?? 0 }
        let most = max(words.max() ?? 0, 1)
        let shown = hovered ?? Self.count - 1
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(insights.streak == 1 ? "1 day in a row" : "\(insights.streak) days in a row")
                    .font(.headline)
                Text("Longest run: \(insights.longestStreak)").foregroundStyle(.secondary)
                Spacer()
                Text(Self.caption(days[shown], words[shown])).monospacedDigit().foregroundStyle(.secondary)
            }
            GeometryReader { space in
                let step = space.size.width / CGFloat(Self.count)
                HStack(spacing: 0) {
                    ForEach(days.indices, id: \.self) { index in
                        Capsule()
                            .fill(index == shown ? Look.signal : words[index] == 0 ? Look.line : Look.accent)
                            .frame(
                                width: max(2, step * 0.55),
                                height: words[index] == 0
                                    ? 3 : 8 + (Self.height - 8) * sqrt(Double(words[index]) / Double(most)))
                            .frame(width: step, height: Self.height)
                            .accessibilityElement()
                            .accessibilityLabel(Self.caption(days[index], words[index]))
                    }
                }
                .contentShape(.rect)
                .onContinuousHover { phase in
                    if case .active(let point) = phase {
                        hovered = min(Self.count - 1, max(0, Int(point.x / step)))
                    } else {
                        hovered = nil
                    }
                }
                ForEach(days.indices.filter { calendar.component(.day, from: days[$0]) == 1 }, id: \.self) {
                    Text(days[$0].formatted(.dateTime.month(.abbreviated)))
                        .font(.caption).foregroundStyle(.secondary).fixedSize()
                        .offset(x: min(step * CGFloat($0), space.size.width - 26), y: Self.height + 6)
                }
            }
            .frame(height: Self.height + 22)
        }
    }

    private static func caption(_ day: Date, _ words: Int) -> String {
        let name = Calendar.current.isDateInToday(day) ? "Today" : day.formatted(.dateTime.day().month(.wide))
        return "\(name): \(words.formatted()) \(words == 1 ? "word" : "words")"
    }
}

/// Speaking and typing speed as two points on one scale.
private struct Pace: View {
    let speed: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Pace").font(.headline)
            if let speed {
                Text(sentence(speed)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                scale(Double(speed)).padding(.top, 26)
            } else {
                Text("Dictate a few more sentences to see your speed.").foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sentence(_ speed: Int) -> String {
        let times = Double(speed) / Insights.typingSpeed
        guard times >= 1.1 else { return "You speak \(speed) words a minute." }
        return "You speak \(speed) words a minute, "
            + "\(times.formatted(.number.precision(.fractionLength(1)))) times typical typing."
    }

    private func scale(_ speed: Double) -> some View {
        let end = max(200, (speed / 50).rounded(.up) * 50)
        return GeometryReader { space in
            let width = space.size.width
            Rectangle().fill(Look.line).frame(height: 2).offset(y: 6)
            ForEach(Array(stride(from: 0, through: end, by: 50)), id: \.self) { mark in
                Text("\(Int(mark))").font(.caption).foregroundStyle(.secondary).monospacedDigit().fixedSize()
                    .position(x: 10 + (width - 20) * mark / end, y: 28)
            }
            point("Typing", Look.accent, at: 10 + (width - 20) * Insights.typingSpeed / end)
            point("You", Look.signal, at: 10 + (width - 20) * speed / end)
        }
        .frame(height: 40)
        .accessibilityHidden(true)
    }

    private func point(_ name: String, _ color: Color, at x: CGFloat) -> some View {
        Circle().fill(color).frame(width: 14, height: 14)
            .overlay(alignment: .top) {
                Text(name).font(.callout.weight(.medium)).fixedSize().offset(y: -22)
            }
            .position(x: x, y: 7)
    }
}

private struct Habits: View {
    let habits: SpeechHabits

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("How you talk").font(.headline)
            if habits.dictations == 0 {
                Text("This is worked out from your journal, which is empty.").foregroundStyle(.secondary)
            } else {
                row("Average dictation", habits.averageWords == 1 ? "1 word" : "\(habits.averageWords) words")
                if let hour = habits.busiestHour { row("Busiest hour", Self.name(ofHour: hour)) }
                row("Words tidied away", habits.wordsRemoved.formatted())
                row("Words you use most",
                    habits.topWords.isEmpty ? "Nothing stands out yet" : habits.topWords.joined(separator: ", "))
                Text("From the last \(Library.historyDays) days of your journal, on this Mac.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ name: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(name).foregroundStyle(.secondary).frame(width: 140, alignment: .leading)
            Text(value).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private static func name(ofHour hour: Int) -> String {
        let calendar = Calendar.current
        let start = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: .now) ?? .now
        let end = calendar.date(byAdding: .hour, value: 1, to: start) ?? start
        return "\(start.formatted(date: .omitted, time: .shortened)) to \(end.formatted(date: .omitted, time: .shortened))"
    }
}

/// A column for each kind of app.
private struct Places: View {
    let shares: [Insights.Share]
    private static let height = 90.0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Where you talk").font(.headline)
            HStack(alignment: .top, spacing: 14) {
                ForEach(shares) { share in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(share.fraction.formatted(.percent.precision(.fractionLength(0))))
                            .fontWeight(.semibold).monospacedDigit()
                        Rectangle().fill(Look.accent)
                            .frame(height: max(2, Self.height * share.fraction / (shares.first?.fraction ?? 1)))
                        Text(share.kind.name).font(.callout)
                        Text(share.apps.prefix(3).joined(separator: ", "))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    .frame(maxWidth: 170, alignment: .leading)
                    // Lines the columns up along their feet.
                    .padding(.top, Self.height * (1 - share.fraction / (shares.first?.fraction ?? 1)))
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}
