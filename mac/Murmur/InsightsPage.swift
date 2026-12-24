import SwiftData
import SwiftUI

struct InsightsPage: View {
    let keys: HoldKeys
    @AppStorage(Library.keepInsightsKey) private var keepInsights = true
    @Query private var activities: [Activity]
    @Query private var entries: [HistoryEntry]
    @State private var insights = Insights()
    @State private var habits = SpeechHabits()

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if activities.isEmpty {
                    ContentUnavailableView(
                        keepInsights ? "Nothing to show yet" : "Insights are off", systemImage: "chart.bar",
                        description: Text(
                            keepInsights
                                ? "Hold \(keys.dictate.name) in any app and speak. Your totals show up here."
                                : "Turn them on in Settings. Only counts are kept, never what you say.")
                    )
                    .padding(.vertical, 80).frame(maxWidth: .infinity)
                } else {
                    HStack(spacing: 16) {
                        StreakCard(insights: insights)
                        SpeedCard(speed: insights.speed)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 16) {
                        Tile(value: insights.words.formatted(), label: "words dictated",
                            detail: "\(insights.wordsToday.formatted()) today")
                        Tile(value: insights.dictations.formatted(), label: "dictations",
                            detail: insights.edits == 1 ? "and 1 voice edit" : "and \(insights.edits.formatted()) voice edits")
                        Tile(value: timeSaved, label: "saved",
                            detail: "compared with typing at \(Int(Insights.typingSpeed)) wpm")
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    HStack(alignment: .top, spacing: 16) {
                        PlacesCard(shares: insights.shares)
                        HabitsCard(habits: habits)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(EdgeInsets(top: 0, leading: 32, bottom: 32, trailing: 32))
        }
        .task(id: activities.count) { insights = Insights(activities.map(\.use)) }
        .task(id: entries.count) {
            habits = SpeechHabits(
                entries.filter { !$0.isEdit }.map { .init(date: $0.date, heard: $0.heard, text: $0.text) })
        }
    }

    private var timeSaved: String {
        let minutes = Int(insights.secondsSaved / 60)
        return minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
    }
}

private struct CardTitle: View {
    let text: String

    var body: some View { Text(text).font(.headline) }
}

private struct Tile: View {
    let value: String
    let label: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(value).font(.system(size: 28, weight: .bold))
                Text(label).foregroundStyle(.secondary)
            }
            Text(detail).font(.callout).foregroundStyle(.secondary)
        }
        .lineLimit(1).minimumScaleFactor(0.8)
        .frame(maxHeight: .infinity, alignment: .top)
        .card()
    }
}

private struct StreakCard: View {
    let insights: Insights

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                CardTitle(text: insights.streak == 1 ? "1 day streak" : "\(insights.streak) day streak")
                Spacer()
                Text("Longest: \(insights.longestStreak)").font(.callout).foregroundStyle(.secondary)
            }
            Heatmap(wordsByDay: insights.wordsByDay)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .card()
    }
}

/// Words per day for the last few months. Each column is a week.
private struct Heatmap: View {
    let wordsByDay: [Date: Int]
    @State private var hovered: Date?
    private static let weeks = 16
    private static let gap: CGFloat = 4

    var body: some View {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let thisWeek = calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        let days = (0..<Self.weeks * 7).map {
            calendar.date(byAdding: .day, value: $0 - (Self.weeks - 1) * 7, to: thisWeek) ?? today
        }
        let most = days.compactMap { wordsByDay[$0] }.max() ?? 0
        VStack(alignment: .leading, spacing: 10) {
            Grid(horizontalSpacing: Self.gap, verticalSpacing: Self.gap) {
                GridRow {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    ForEach(0..<Self.weeks, id: \.self) { week in
                        // Month names are wider than a column, so they hang over the next one.
                        Color.clear.frame(height: 14).overlay(alignment: .leading) {
                            Text(month(startingIn: days[week * 7..<week * 7 + 7], calendar)).fixedSize()
                        }
                    }
                }
                ForEach(0..<7, id: \.self) { weekday in
                    GridRow {
                        Text(weekday % 2 == 1 ? days[weekday].formatted(.dateTime.weekday(.abbreviated)) : "")
                            .gridColumnAlignment(.leading).frame(height: 10)
                        ForEach(0..<Self.weeks, id: \.self) { week in
                            cell(days[week * 7 + weekday], today: today, most: most)
                        }
                    }
                }
            }
            HStack(spacing: 4) {
                Text(caption(today: today))
                Spacer()
                Text("Less")
                ForEach(Look.heat.indices, id: \.self) { level in
                    RoundedRectangle(cornerRadius: 3).fill(Look.heat[level]).frame(width: 11, height: 11)
                }
                Text("More")
            }
        }
        .font(.caption).foregroundStyle(.secondary)
    }

    private func cell(_ day: Date, today: Date, most: Int) -> some View {
        let words = wordsByDay[day] ?? 0
        return RoundedRectangle(cornerRadius: 3)
            .fill(day > today ? .clear : Look.heat[Self.level(words, most: most)])
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if hovered == day { RoundedRectangle(cornerRadius: 3).strokeBorder(.primary) }
            }
            .onHover { isOver in
                if isOver, day <= today { hovered = day } else if hovered == day { hovered = nil }
            }
            .accessibilityElement()
            .accessibilityLabel(caption(for: day, words: words))
            .accessibilityHidden(day > today)
    }

    static func level(_ words: Int, most: Int) -> Int {
        words == 0 ? 0 : min(4, 1 + words * 4 / max(most, 1))
    }

    private func caption(today: Date) -> String {
        let day = hovered ?? today
        return caption(for: day, words: wordsByDay[day] ?? 0)
    }

    private func caption(for day: Date, words: Int) -> String {
        let name = Calendar.current.isDateInToday(day) ? "Today" : day.formatted(.dateTime.day().month(.wide))
        return "\(name): \(words.formatted()) \(words == 1 ? "word" : "words")"
    }

    private func month(startingIn week: ArraySlice<Date>, _ calendar: Calendar) -> String {
        week.first { calendar.component(.day, from: $0) == 1 }?.formatted(.dateTime.month(.abbreviated)) ?? ""
    }
}

private struct SpeedCard: View {
    let speed: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Dictation speed").font(.headline)
            if let speed {
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(speed)").font(.system(size: 54, weight: .bold))
                    Text(comparison(speed)).opacity(0.85)
                }
                Spacer(minLength: 0)
                let longest = max(Double(speed), Insights.typingSpeed)
                bar("You, speaking", Double(speed), longest)
                bar("Typical typing", Insights.typingSpeed, longest).opacity(0.75)
            } else {
                Text("Dictate a few more sentences to see your speed.").opacity(0.85)
                Spacer(minLength: 0)
            }
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(width: 280, alignment: .leading)
        .frame(maxHeight: .infinity)
        .background(Look.banner, in: .rect(cornerRadius: 12))
    }

    private func comparison(_ speed: Int) -> String {
        let times = Double(speed) / Insights.typingSpeed
        guard times >= 1.1 else { return "words a minute" }
        return "words a minute, \(times.formatted(.number.precision(.fractionLength(1))))× typing"
    }

    private func bar(_ name: String, _ value: Double, _ longest: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(name)
                Spacer()
                Text("\(Int(value)) wpm").monospacedDigit()
            }
            .font(.callout)
            ProportionBar(fraction: value / longest, fill: .white, track: .white.opacity(0.2))
        }
        .accessibilityElement(children: .combine)
    }
}

private struct ProportionBar: View {
    let fraction: Double
    let fill: Color
    let track: Color

    var body: some View {
        GeometryReader { space in
            Capsule().fill(track)
            Capsule().fill(fill).frame(width: max(8, space.size.width * fraction))
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}

private struct PlacesCard: View {
    let shares: [Insights.Share]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            CardTitle(text: "Where you dictate")
            ForEach(shares) { share in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        Image(systemName: share.kind.icon).foregroundStyle(.secondary).frame(width: 20)
                        Text(share.kind.name)
                        Text(share.apps.prefix(3).joined(separator: ", "))
                            .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                        Spacer()
                        Text(share.fraction.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit()
                    }
                    ProportionBar(fraction: share.fraction, fill: Look.heat[3], track: Look.heat[0])
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .card()
    }
}

private struct HabitsCard: View {
    let habits: SpeechHabits

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            CardTitle(text: "How you talk")
            if habits.dictations == 0 {
                Text("This is worked out from your history, which is empty.").foregroundStyle(.secondary)
            } else {
                row("Average dictation", habits.averageWords == 1 ? "1 word" : "\(habits.averageWords) words")
                if let hour = habits.busiestHour { row("Busiest hour", Self.name(ofHour: hour)) }
                row("Words tidied away", habits.wordsRemoved.formatted())
                Divider()
                Text("Words you use most").foregroundStyle(.secondary)
                if habits.topWords.isEmpty {
                    Text("Nothing stands out yet.")
                } else {
                    Text(habits.topWords.joined(separator: "  ·  ")).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Text("From the last \(Library.historyDays) days of history, on this Mac.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .card()
        .frame(width: 320)
    }

    private func row(_ name: String, _ value: String) -> some View {
        HStack {
            Text(name).foregroundStyle(.secondary)
            Spacer()
            Text(value).fontWeight(.medium)
        }
    }

    private static func name(ofHour hour: Int) -> String {
        let calendar = Calendar.current
        let start = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: .now) ?? .now
        let end = calendar.date(byAdding: .hour, value: 1, to: start) ?? start
        return "\(start.formatted(date: .omitted, time: .shortened)) to \(end.formatted(date: .omitted, time: .shortened))"
    }
}
