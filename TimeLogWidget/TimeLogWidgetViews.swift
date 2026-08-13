import SwiftUI
import WidgetKit

struct TimeLogWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TimeLogWidgetEntry

    private var colorScheme: ColorScheme? {
        (AppAppearance(rawValue: entry.appearanceRaw) ?? .system).colorScheme
    }

    private var buttonSize: WidgetButtonSize {
        WidgetButtonSize(rawValue: entry.buttonSizeRaw) ?? .medium
    }

    private var gridColumnCount: Int {
        buttonSize == .small ? 4 : 3
    }

    private var buttonHeight: CGFloat {
        switch buttonSize {
        case .small: return 22
        case .medium: return 27
        case .large: return 32
        }
    }

    private var buttonFont: Font {
        switch buttonSize {
        case .small: return .caption2
        case .medium: return .caption
        case .large: return .footnote.weight(.semibold)
        }
    }

    var body: some View {
        Group {
            if family == .systemLarge {
                LargePlanActualWidgetView(entry: entry)
                    .widgetURL(URL(string: "timelog://plan-and-actual"))
            } else {
                compactContent
            }
        }
        .modifier(WidgetColorSchemeModifier(colorScheme: colorScheme))
        .containerBackground(for: .widget) {
            Color(.systemBackground)
        }
    }

    private var compactContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Keep status and remaining time on separate rows so hh:mm:ss is
            // never truncated in the narrow small-widget layout.
            HStack(alignment: .center, spacing: 5) {
                Circle()
                    .fill(Color(hex: entry.categoryColorHex))
                    .frame(width: 8, height: 8)

                Text(entry.categoryName)
                    .font(.subheadline)
                    .bold()
                    .lineLimit(1)

                if entry.isRunning {
                    Text(entry.startTs ?? entry.date, style: .timer)
                        .font(.subheadline)
                        .monospacedDigit()
                } else {
                    Text(TimeFormatting.fmtClock(entry.elapsedMs))
                        .font(.subheadline)
                        .monospacedDigit()
                }

                Spacer(minLength: 0)

                // A widget has no keyboard, so this opens the app straight on
                // the running entry's note field.
                Link(destination: URL(string: "timelog://note")!) {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(4)
                        .background(Color.secondary.opacity(0.18), in: Circle())
                }
                .accessibilityLabel("记备注")
            }
            .invalidatableContent()

            HStack(spacing: 4) {
                Text("今日还剩")
                Spacer(minLength: 4)
                Text(timerInterval: entry.date...entry.remainingEndTs, countsDown: true)
                    .monospacedDigit()

                if family == .systemMedium, entry.categoryPageCount > 1 {
                    Button(intent: ToggleWidgetPageIntent()) {
                        HStack(spacing: 2) {
                            Text("\(entry.categoryPage + 1)/\(entry.categoryPageCount)")
                            Image(systemName: "chevron.right.circle.fill")
                        }
                        .font(.caption2.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("切换分类页")
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)

            if family == .systemMedium {
                if entry.categories.isEmpty {
                    Text("请在设置中选择要显示的分类")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: gridColumnCount), spacing: 4) {
                        ForEach(entry.categories, id: \.id) { category in
                            Button(intent: makeIntent(for: category)) {
                                ZStack(alignment: .topTrailing) {
                                    Text(category.name)
                                        .font(buttonFont)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.7)
                                        .padding(.horizontal, 3)
                                        .frame(maxWidth: .infinity, minHeight: buttonHeight, maxHeight: buttonHeight)
                                        .background(Color(hex: category.colorHex))
                                        .foregroundStyle(.white)
                                        .clipShape(RoundedRectangle(cornerRadius: buttonSize == .small ? 6 : 8))
                                    if category.id == entry.runningCategoryId {
                                        Circle().fill(.red).frame(width: 6, height: 6).padding(3)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .invalidatableContent()
                }
            }
        }
        .padding()
    }

    private func makeIntent(for category: (id: UUID, name: String, colorHex: String)) -> StartCategoryIntent {
        var intent = StartCategoryIntent()
        intent.category = CategoryEntity(id: category.id, name: category.name, colorHex: category.colorHex)
        return intent
    }
}

private struct LargePlanActualWidgetView: View {
    let entry: TimeLogWidgetEntry

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Text("计划与变化")
                    .font(.headline)
                Text(entry.date, format: .dateTime.month().day())
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if let title = entry.nextPlanTitle, let start = entry.nextPlanStart {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(Color(hex: entry.nextPlanColorHex ?? "#8B8F97"))
                            .frame(width: 6, height: 6)
                        Text("下一项")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(title)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        Text(start, format: .dateTime.hour().minute())
                            .font(.caption.monospacedDigit())
                    }
                    .frame(maxWidth: 185, alignment: .trailing)
                } else {
                    Text("没有下一项待办")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 4) {
                Text("计划")
                    .frame(maxWidth: .infinity)
                Text("时间")
                    .frame(width: 27)
                Text("变化")
                    .frame(maxWidth: .infinity)
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)

            GeometryReader { geometry in
                let hourHeight = max(1, geometry.size.height / 24)
                let columnWidth = max(1, (geometry.size.width - 35) / 2)
                HStack(spacing: 4) {
                    timelineColumn(
                        blocks: entry.planBlocks,
                        width: columnWidth,
                        hourHeight: hourHeight
                    )
                    hourLabels(hourHeight: hourHeight)
                        .frame(width: 27)
                    timelineColumn(
                        blocks: entry.actualBlocks,
                        width: columnWidth,
                        hourHeight: hourHeight
                    )
                }
            }
        }
        .padding()
    }

    private func timelineColumn(
        blocks: [WidgetTimelineBlock],
        width: CGFloat,
        hourHeight: CGFloat
    ) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<24, id: \.self) { hour in
                Rectangle()
                    .fill(hour.isMultiple(of: 2) ? Color.secondary.opacity(0.045) : Color.clear)
                    .overlay(alignment: .top) {
                        Divider().opacity(0.35)
                    }
                    .frame(width: width, height: hourHeight)
                    .offset(y: CGFloat(hour) * hourHeight)
            }
            ForEach(blocks) { block in
                ForEach(Array(minutesToSegments(startMin: block.startMin, endMin: block.endMin).enumerated()), id: \.offset) { _, segment in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color(hex: block.colorHex).opacity(0.82))
                        .overlay(alignment: .leading) {
                            if segment.isFirst, segment.widthFrac > 0.22 {
                                Text(block.title)
                                    .font(.system(size: 6.5, weight: .semibold))
                                    .lineLimit(1)
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 2)
                            }
                        }
                        .frame(
                            width: max(2, width * segment.widthFrac),
                            height: max(2, hourHeight - 1)
                        )
                        .offset(
                            x: width * segment.leftFrac,
                            y: CGFloat(segment.hour) * hourHeight + 0.5
                        )
                }
            }
        }
        // Offsets do not contribute to a ZStack's intrinsic size. Without an
        // explicit 24-hour height, the column is only one row tall and
        // `.clipped()` hides every block except the row near its center.
        .frame(
            width: width,
            height: hourHeight * 24,
            alignment: .topLeading
        )
        .clipped()
    }

    private func hourLabels(hourHeight: CGFloat) -> some View {
        ZStack(alignment: .top) {
            ForEach(0...24, id: \.self) { hour in
                Text(String(format: "%02d", hour))
                    .font(.system(size: 6.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .offset(y: min(CGFloat(hour) * hourHeight, 24 * hourHeight - 7))
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

private struct WidgetColorSchemeModifier: ViewModifier {
    let colorScheme: ColorScheme?

    func body(content: Content) -> some View {
        if let colorScheme {
            content.environment(\.colorScheme, colorScheme)
        } else {
            content
        }
    }
}
