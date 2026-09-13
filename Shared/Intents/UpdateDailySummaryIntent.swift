import AppIntents
import SwiftData
import Foundation

/// Which of the day's two summaries a Shortcut is writing to.
enum DailySummarySlot: String, AppEnum {
    case morning
    case evening

    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "总结")
    static var caseDisplayRepresentations: [DailySummarySlot: DisplayRepresentation] = [
        .morning: "早上总结",
        .evening: "夜间总结"
    ]

    var kind: DailySummaryKind {
        switch self {
        case .morning: return .morning
        case .evening: return .evening
        }
    }
}

/// Writes today's morning or evening summary from a Shortcut, without opening
/// the app — the same field the timeline shows at the bottom of the day.
struct UpdateDailySummaryIntent: AppIntent {
    static var title: LocalizedStringResource = "修改今日总结"
    static var description = IntentDescription("修改今天的早上总结或夜间总结。")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "总结", default: .morning)
    var slot: DailySummarySlot

    @Parameter(title: "内容")
    var text: String

    @Parameter(title: "追加到原内容", default: false)
    var appendToExisting: Bool

    var testContainer: ModelContainer?

    init() {}

    static var parameterSummary: some ParameterSummary {
        Summary("把今天的 \(\.$slot) 改为 \(\.$text)") {
            \.$appendToExisting
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let container = testContainer ?? ModelContainerFactory.makeShared()
        let context = ModelContext(container)
        let summary = DailySummaryWriter.summary(for: slot.kind, on: .now, in: context)

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        summary.text = DailySummaryWriter.merged(
            existing: summary.text, adding: trimmed, append: appendToExisting
        )
        try context.save()
        AppGroup.markDataChanged()
        WidgetRefresher.reloadWidgetTimelines()
        return .result(dialog: "已经更新今天的\(slot == .morning ? "早上" : "夜间")总结。")
    }
}

/// Reads a summary back, so a Shortcut can show it or build on it.
struct ReadDailySummaryIntent: AppIntent {
    static var title: LocalizedStringResource = "读取今日总结"
    /// This remains available to saved shortcuts, but is not offered as a new
    /// action because the refresh control is more useful in the limited list.
    static var isDiscoverable: Bool = false
    static var description = IntentDescription("返回今天的早上总结或夜间总结的内容。")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "总结", default: .morning)
    var slot: DailySummarySlot

    var testContainer: ModelContainer?

    init() {}

    static var parameterSummary: some ParameterSummary {
        Summary("读取今天的 \(\.$slot)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let container = testContainer ?? ModelContainerFactory.makeShared()
        let context = ModelContext(container)
        let summary = DailySummaryWriter.summary(for: slot.kind, on: .now, in: context)
        return .result(value: summary.text)
    }
}

/// Shared, testable pieces of the two intents above.
enum DailySummaryWriter {
    /// Today's summary of that kind, created on the spot if the day has none —
    /// a Shortcut run before the app has opened today must still have
    /// something to write to.
    @MainActor
    static func summary(
        for kind: DailySummaryKind,
        on day: Date,
        in context: ModelContext,
        calendar: Calendar = .current
    ) -> DailySummary {
        let dayStart = calendar.startOfDay(for: day)
        let existing = ((try? context.fetch(FetchDescriptor<DailySummary>())) ?? [])
            .first { calendar.isDate($0.date, inSameDayAs: dayStart) && $0.kind == kind }
        if let existing { return existing }
        let created = DailySummary(date: dayStart, kind: kind)
        context.insert(created)
        return created
    }

    /// Appending to an empty summary must not leave a leading blank line.
    static func merged(existing: String, adding: String, append: Bool) -> String {
        guard append, !existing.isEmpty, !adding.isEmpty else {
            return append && adding.isEmpty ? existing : adding
        }
        return "\(existing)\n\(adding)"
    }
}
