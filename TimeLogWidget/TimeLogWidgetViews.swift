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
        // Four columns lets the medium widget show eight categories in two
        // compact rows, while long names still shrink rather than truncate.
        4
    }

    private var buttonHeight: CGFloat {
        switch buttonSize {
        case .small: return 21
        case .medium: return 23
        case .large: return 27
        }
    }

    private var buttonFont: Font {
        switch buttonSize {
        case .small: return .system(size: 9)
        case .medium: return .system(size: 10)
        case .large: return .system(size: 11, weight: .semibold)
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
                            .minimumScaleFactor(0.55)
                            .padding(.horizontal, 1)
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
        .padding(.vertical, 10)
        .padding(.horizontal, 8)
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
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                Text("计划与变化")
                    .font(.headline)
                Text(entry.date, format: .dateTime.month().day())
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }

            if let title = entry.nextPlanTitle, let start = entry.nextPlanStart {
                HStack(spacing: 4) {
                    Circle()
                        .fill(Color(hex: entry.nextPlanColorHex ?? "#8B8F97"))
                        .frame(width: 6, height: 6)
                    Text("下一项")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(start, format: .dateTime.hour().minute())
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text("没有下一项待办")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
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
                ZStack(alignment: .topLeading) {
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
                    currentTimeRuler(columnWidth: columnWidth, hourHeight: hourHeight)
                }
            }
        }
        .padding(7)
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

    /// The large widget receives prebuilt hourly entries for this marker. Its
    /// plan data remains unchanged until a user action explicitly refreshes it.
    private func currentTimeRuler(columnWidth: CGFloat, hourHeight: CGFloat) -> some View {
        let calendar = Calendar.current
        let minute = calendar.component(.hour, from: entry.date) * 60
            + calendar.component(.minute, from: entry.date)
        let hour = min(23, max(0, minute / 60))
        let minutePosition = CGFloat(minute % 60) / 60
        let y = CGFloat(hour) * hourHeight + 0.5
        let planX = columnWidth * minutePosition
        let actualX = columnWidth + 35 + columnWidth * minutePosition

        return ZStack(alignment: .topLeading) {
            currentTimeMarker(x: planX, y: y, hourHeight: hourHeight)
            currentTimeMarker(x: actualX, y: y, hourHeight: hourHeight)
        }
        .frame(
            width: columnWidth * 2 + 35,
            height: hourHeight * 24,
            alignment: .topLeading
        )
        .accessibilityLabel("当前时间")
    }

    private func currentTimeMarker(x: CGFloat, y: CGFloat, hourHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(.red)
                .frame(width: 5, height: 3)
            Rectangle()
                .fill(.red)
                .frame(width: 1.5, height: max(1, hourHeight - 3))
        }
        .offset(x: x - 2.5, y: y)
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
