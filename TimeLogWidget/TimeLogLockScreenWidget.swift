import WidgetKit
import SwiftUI
import AppIntents

// MARK: - Widget Declaration

struct TimeLogLockScreenWidget: Widget {
    let kind = AppGroup.lockScreenWidgetKind

    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: kind,
            intent: NoteButtonConfigurationIntent.self,
            provider: TimeLogWidgetProvider()
        ) { entry in
            TimeLogLockScreenView(entry: entry)
        }
        .configurationDisplayName("TimeLog 锁屏")
        .description("快速切换计时分类，随时可见。")
        .supportedFamilies([.accessoryRectangular, .accessoryCircular])
    }
}

// MARK: - Entry Point View

struct TimeLogLockScreenView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TimeLogWidgetEntry

    var body: some View {
        Group {
            switch family {
            case .accessoryRectangular:
                LockRectangularView(entry: entry)
            default:
                LockCircularView(entry: entry)
            }
        }
        .containerBackground(for: .widget) {
            Color.clear
        }
    }
}

// MARK: - Rectangular (two rows: status + category buttons)

struct LockRectangularView: View {
    let entry: TimeLogWidgetEntry

    // Four columns make long category names legible while three rows still
    // accommodate all twelve selected categories.
    private var displayCategories: [(id: UUID, name: String, colorHex: String)] {
        Array(entry.lockCategories.prefix(WidgetStylePreferences.maximumLockScreenCategoryCount))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            // ── Row 1: current status ─────────────────────────────
            HStack(spacing: 5) {
                Circle()
                    .fill(Color(hex: entry.categoryColorHex))
                    .frame(width: 7, height: 7)
                Text(entry.categoryName)
                    .font(.caption2)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                Spacer()
                if entry.isRunning {
                    Text(entry.startTs ?? entry.date, style: .timer)
                        .font(.caption2)
                        .monospacedDigit()
                } else {
                    Text("未记录")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                // Same affordance and placement as the home widget.
                Link(destination: NoteShortcut.url(shortcutName: entry.shortcutName)) {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 11, weight: .semibold))
                }
                .accessibilityLabel("记备注")
            }

            // ── Rows 2–3: category quick-launch buttons ───────────
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 4), spacing: 2) {
                ForEach(displayCategories, id: \.id) { cat in
                    Button(intent: makeIntent(for: cat)) {
                        Text(cat.name)
                            .font(.system(size: 8, weight: .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                            .padding(.vertical, 1)
                            .frame(maxWidth: .infinity)
                            .background(
                                cat.id == entry.runningCategoryId
                                    ? Color(hex: cat.colorHex)
                                    : Color(hex: cat.colorHex).opacity(0.55)
                            )
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .overlay(
                                RoundedRectangle(cornerRadius: 4)
                                    .strokeBorder(.white.opacity(0.6),
                                                  lineWidth: cat.id == entry.runningCategoryId ? 1.5 : 0)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func makeIntent(for category: (id: UUID, name: String, colorHex: String)) -> StartCategoryIntent {
        var intent = StartCategoryIntent()
        intent.category = CategoryEntity(id: category.id, name: category.name, colorHex: category.colorHex)
        return intent
    }
}

// MARK: - Circular (status indicator)

struct LockCircularView: View {
    let entry: TimeLogWidgetEntry

    var body: some View {
        ZStack {
            Circle()
                .fill(Color(hex: entry.categoryColorHex)
                    .opacity(entry.isRunning ? 0.85 : 0.22))

            VStack(spacing: 1) {
                if entry.isRunning {
                    Text(String(entry.categoryName.prefix(2)))
                        .font(.system(size: 13, weight: .bold))
                        .lineLimit(1)
                    Text(entry.startTs ?? entry.date, style: .timer)
                        .font(.system(size: 8))
                        .monospacedDigit()
                } else {
                    Image(systemName: "timer")
                        .font(.system(size: 18, weight: .light))
                }
            }
            .foregroundStyle(.white)
        }
    }
}
