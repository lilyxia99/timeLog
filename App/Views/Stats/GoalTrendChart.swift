import SwiftUI
import Charts

/// The third page of a goal card: how the goal has actually gone over the last
/// stretch of periods, against the target line.
///
/// Bars rather than a line: each period is a discrete bucket that was either
/// met or not, and colouring the missed ones is the point of the chart.
struct GoalTrendChart: View {
    let goal: HabitGoal
    let entries: [TimeEntry]
    let plans: [PlanEntry]
    let completions: [PlanCompletion]
    let anchor: Date
    let color: Color

    /// Enough history to show a pattern without turning the bars into hairlines.
    private var bucketCount: Int {
        switch HabitGoalTrend.granularity(for: goal) {
        case .day: return 14
        case .week: return 10
        case .month: return 6
        }
    }

    private var points: [HabitGoalTrend.Point] {
        HabitGoalTrend.series(
            for: goal,
            endingAt: anchor,
            buckets: bucketCount,
            entries: entries,
            plans: plans,
            completions: completions
        )
    }

    private var unit: String { HabitGoalTrend.countsCompletions(goal) ? "次" : "分" }

    var body: some View {
        let points = points
        let summary = HabitGoalTrend.summary(points)

        VStack(alignment: .leading, spacing: 8) {
            if points.isEmpty {
                Text("还没有可以统计的周期")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 110)
            } else {
                HStack(spacing: 14) {
                    stat("平均", "\(summary.average)\(unit)")
                    stat("最高", "\(summary.best)\(unit)")
                    stat("达成", "\(summary.metCount)/\(summary.total)")
                    stat("连续", "\(summary.streak)")
                }

                Chart {
                    ForEach(points) { point in
                        BarMark(
                            x: .value("周期", point.start, unit: calendarUnit),
                            y: .value(unit, point.value)
                        )
                        // A missed period stays visible but recedes, so the
                        // eye lands on the run of met ones.
                        .foregroundStyle(point.met ? color : color.opacity(0.28))
                        .cornerRadius(2)
                    }
                    RuleMark(y: .value("目标", goal.targetMinutes))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .foregroundStyle(.secondary)
                        .annotation(position: .top, alignment: .trailing) {
                            Text("目标 \(goal.targetMinutes)\(unit)")
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                        }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { value in
                        AxisValueLabel {
                            if let date = value.as(Date.self) {
                                Text(date, format: HabitGoalTrend.granularity(for: goal).format)
                                    .font(.system(size: 9))
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { _ in
                        AxisGridLine()
                        AxisValueLabel().font(.system(size: 9))
                    }
                }
                .frame(height: 110)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var calendarUnit: Calendar.Component {
        HabitGoalTrend.granularity(for: goal).component
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundStyle(color)
            Text(label)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
        }
    }
}
