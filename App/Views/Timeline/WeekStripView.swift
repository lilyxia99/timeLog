import SwiftUI
import SwiftData

struct WeekStripView: View {
    @Binding var selectedDay: Date
    @Query private var allPlans: [PlanEntry]
    @Query private var allCompletions: [PlanCompletion]
    @Query private var allSummaries: [DailySummary]
    @Query private var allMemos: [Memo]
    @Query private var allSubscribedTodos: [SubscribedTodo]
    @Query private var allSkippedOccurrences: [PlanSkippedOccurrence]

    private var weekDays: [Date] {
        let calendar = Calendar.current
        let weekday = calendar.component(.weekday, from: selectedDay) // 1 = Sunday
        let mondayOffset = (weekday + 5) % 7
        guard let monday = calendar.date(byAdding: .day, value: -mondayOffset, to: calendar.startOfDay(for: selectedDay)) else { return [] }
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: monday) }
    }

    var body: some View {
        HStack(spacing: 2) {
            // Jump to the *edge* of the adjacent week, independent of which
            // day is selected: left always means last Sunday's view, right
            // always means next Monday's view.
            Button("‹") {
                guard let monday = weekDays.first,
                      let previousSunday = Calendar.current.date(byAdding: .day, value: -1, to: monday)
                else { return }
                selectedDay = previousSunday
            }
            ForEach(weekDays, id: \.self) { day in
                let isSelected = Calendar.current.isDate(day, inSameDayAs: selectedDay)
                let progress = todoProgress(on: day)
                Button {
                    selectedDay = day
                } label: {
                    VStack(spacing: 1) {
                        Text(day.formatted(.dateTime.weekday(.narrow)))
                            .font(.caption2)
                            .foregroundStyle(isSelected ? .white : .secondary)
                        Text(day.formatted(.dateTime.day()))
                            .font(.caption)
                            .fontWeight(isSelected ? .bold : .regular)
                            .foregroundStyle(isSelected ? .white : .primary)

                        HStack(spacing: 3) {
                            if progress.total > 0 {
                                Text("\(progress.done)/\(progress.total)")
                                    .font(.system(size: 8, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(progress.done == progress.total ? Color.green : Color.red)
                                    .clipShape(Capsule())
                            }
                            VStack(spacing: 2) {
                                if hasSummary(.morning, on: day) {
                                    summaryDot(.orange)
                                }
                                if hasSummary(.evening, on: day) {
                                    summaryDot(Color(red: 0.34, green: 0.12, blue: 0.58))
                                }
                            }
                            .frame(width: 6, height: 12)
                        }
                        .frame(height: 12)
                    }
                    .frame(width: 42, height: 55)
                    .background(
                        RoundedRectangle(cornerRadius: 18)
                            .fill(isSelected ? Color.accentColor : Color.clear)
                    )
                }
            }
            Button("›") {
                guard let monday = weekDays.first,
                      let nextMonday = Calendar.current.date(byAdding: .day, value: 7, to: monday)
                else { return }
                selectedDay = nextMonday
            }
        }
    }

    private func summaryDot(_ color: Color) -> some View {
        Circle()
            .fill(color)
            .frame(width: 5.5, height: 5.5)
            .overlay(Circle().stroke(.white.opacity(0.8), lineWidth: 0.5))
    }

    /// Counts plans *and* plain memos — both are todos the user ticks off, so
    /// leaving memos out made the badge disagree with the todo list.
    private func todoProgress(on day: Date) -> (done: Int, total: Int) {
        let plans = allPlans.filter { PlanOccurrenceService.occurs($0, on: day, skipped: allSkippedOccurrences) }
        let memos = allMemos.filter { Calendar.current.isDate($0.date, inSameDayAs: day) }
        // Events hidden from the plan are hidden from the tally too — a count
        // that includes rows the user cannot see reads as permanently wrong.
        let subscribed = allSubscribedTodos.filter {
            $0.showsInPlan && Calendar.current.isDate($0.date, inSameDayAs: day)
        }
        let donePlans = plans.filter {
            PlanCompletionService.isDone($0, on: day, completions: allCompletions)
        }.count
        return (
            donePlans + memos.filter(\.done).count + subscribed.filter(\.done).count,
            plans.count + memos.count + subscribed.count
        )
    }

    private func hasSummary(_ kind: DailySummaryKind, on day: Date) -> Bool {
        allSummaries.contains {
            Calendar.current.isDate($0.date, inSameDayAs: day) &&
                $0.kind == kind &&
                !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
}
