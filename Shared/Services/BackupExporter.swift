import Foundation

enum BackupExporter {
    enum Format {
        case json, excel
    }

    static func data(for payload: BackupPayload, format: Format) throws -> Data {
        switch format {
        case .json:
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            return try encoder.encode(payload)
        case .excel:
            return try XlsxWriter.makeWorkbook(sheets: workbookSheets(for: payload))
        }
    }

    static func payload(from data: Data, format: Format) throws -> BackupPayload {
        switch format {
        case .json:
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(BackupPayload.self, from: data)
        case .excel:
            return try ExcelBackupParser.parse(data)
        }
    }

    static func workbookSheets(for payload: BackupPayload) -> [(name: String, rows: [[String]])] {
        [
            ("导出概览", [
                ["项目", "内容"],
                ["导出时间", dateTimeString(.now)],
                ["格式", "TimeLog"],
                ["时间记录数", "\(payload.entries.count)"],
                ["待办事项数", "\(payload.plans.count + payload.memos.count)"]
            ]),
            ("时间记录", timeRows(payload)),
            ("待办事项", todoRows(payload)),
            ("分类清单", categoryRows(payload)),
            ("重复待办完成记录", planCompletionRows(payload)),
            ("总结日志", dailySummaryRows(payload)),
            ("小目标", habitGoalRows(payload))
        ]
    }

    /// The workbook is the human-readable view of a backup; goals round-trip
    /// through the JSON payload, so this sheet is written but not parsed back.
    private static func habitGoalRows(_ payload: BackupPayload) -> [[String]] {
        let categories = Dictionary(uniqueKeysWithValues: payload.categories.map { ($0.id, $0.name) })
        let body = payload.habitGoals.sorted { $0.createdAt < $1.createdAt }.map { goal in
            let extras = goal.additionalCategoryIDsRaw
                .split(separator: ",")
                .compactMap { UUID(uuidString: String($0)) }
                .compactMap { categories[$0] }
            return [
                goal.title,
                (HabitGoalKind(rawValue: goal.kindRaw) ?? .dailyMinimum).title,
                "\(goal.targetMinutes)",
                categories[goal.categoryId] ?? "",
                extras.joined(separator: "、"),
                goal.customColorHex ?? "",
                goal.enabled ? "启用中" : "已停用",
                goal.startDate.map(dateString) ?? "",
                goal.endDate.map(dateString) ?? ""
            ]
        }
        return [["名称", "类型", "目标（分钟）", "主分类", "附加分类", "自定义颜色", "状态", "开始日期", "结束日期"]] + body
    }

    private static func timeRows(_ payload: BackupPayload) -> [[String]] {
        let categories = Dictionary(uniqueKeysWithValues: payload.categories.map { ($0.id, $0.name) })
        let plans = Dictionary(uniqueKeysWithValues: payload.plans.map { ($0.id, $0.todo) })
        let body = payload.entries.sorted { $0.startTs < $1.startTs }.map { entry in
            [
                dateString(entry.startTs),
                weekdayString(entry.startTs),
                dateTimeString(entry.startTs),
                entry.endTs.map(dateTimeString) ?? "",
                TimeFormatting.fmtDur(max(0, (entry.endTs ?? .now).timeIntervalSince(entry.startTs) * 1000)),
                entry.categoryId.flatMap { categories[$0] } ?? "",
                "",
                entry.linkedPlanId.flatMap { plans[$0] } ?? "",
                entry.notes
            ]
        }
        return [["日期", "星期", "开始时间", "结束时间", "时长", "分类", "标签", "关联待办", "备注"]] + body
    }

    private static func todoRows(_ payload: BackupPayload) -> [[String]] {
        let categories = Dictionary(uniqueKeysWithValues: payload.categories.map { ($0.id, $0.name) })
        let entries = payload.entries
        let body = payload.plans.sorted { $0.date < $1.date }.map { plan in
            let total = entries
                .filter { $0.linkedPlanId == plan.id }
                .reduce(0.0) { $0 + max(0, ($1.endTs ?? .now).timeIntervalSince($1.startTs) * 1000) }
            return [
                plan.todo,
                plan.done ? "已完成" : "进行中",
                "",
                "",
                "\(dateString(plan.date)) \(minuteToHHMM(plan.startMin)) - \(minuteToHHMM(plan.endMin))",
                repeatText(plan),
                plan.categoryId.flatMap { categories[$0] } ?? "",
                "",
                TimeFormatting.fmtDur(total),
                plan.todo,
                "",
                ""
            ]
        }
        let memos = payload.memos.map { memo in
            [memo.text, memo.done ? "已完成" : "进行中", "", "", dateString(memo.date), "备忘", "", "", "0秒", memo.text, "", ""]
        }
        return [["标题", "状态", "所属分组", "优先级", "时间安排", "重复规则", "关联分类", "关联标签", "累计记录时长", "备注", "创建时间", "更新时间"]] + body + memos
    }

    private static func categoryRows(_ payload: BackupPayload) -> [[String]] {
        [["分类名称", "层级路径", "状态", "默认标签", "备注", "颜色", "创建时间"]] +
        payload.categories.sorted { $0.sortOrder < $1.sortOrder }.map {
            [$0.name, $0.name, "启用中", "", "", $0.colorHex, ""]
        }
    }

    private static func planCompletionRows(_ payload: BackupPayload) -> [[String]] {
        let plans = Dictionary(uniqueKeysWithValues: payload.plans.map { ($0.id, $0.todo) })
        let body = payload.planCompletions.sorted { $0.date > $1.date }.map { completion in
            [plans[completion.planId] ?? "", dateString(completion.date)]
        }
        return [["待办标题", "完成日期"]] + body
    }

    private static func dailySummaryRows(_ payload: BackupPayload) -> [[String]] {
        let body = payload.dailySummaries.sorted { lhs, rhs in
            if lhs.date == rhs.date { return lhs.kindRaw < rhs.kindRaw }
            return lhs.date < rhs.date
        }.map { summary in
            let kind = DailySummaryKind(rawValue: summary.kindRaw) ?? .morning
            return [dateString(summary.date), kind.title, summary.text]
        }
        return [["日期", "总结类型", "备注"]] + body
    }

    private static func repeatText(_ plan: BackupPayload.PlanDTO) -> String {
        (PlanRepeatType(rawValue: plan.repeatType) ?? .none).label
    }

    private static func dateString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private static func dateTimeString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }

    private static func weekdayString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEEE"
        return formatter.string(from: date)
    }

    private static func minuteToHHMM(_ minute: Int) -> String {
        String(format: "%02d:%02d", (minute / 60) % 24, minute % 60)
    }
}

enum ExcelBackupParser {
    static func parse(_ data: Data) throws -> BackupPayload {
        let files = try ZipStoreReader.files(in: data)
        let timeRows = parseRows(files["xl/worksheets/sheet2.xml"] ?? Data())
        let todoRows = parseRows(files["xl/worksheets/sheet3.xml"] ?? Data())
        let categoryRows = parseRows(files["xl/worksheets/sheet4.xml"] ?? Data())
        let completionRows = parseRows(files["xl/worksheets/sheet5.xml"] ?? Data())
        let summaryRows = parseRows(files["xl/worksheets/sheet6.xml"] ?? Data())

        var categories: [BackupPayload.CategoryDTO] = []
        var categoryByName: [String: UUID] = [:]
        for row in categoryRows.dropFirst() where !row.isEmpty && !row[0].isEmpty {
            let id = UUID()
            categoryByName[row[0]] = id
            categories.append(BackupPayload.CategoryDTO(
                id: id,
                name: row[0],
                colorHex: row.count > 5 && !row[5].isEmpty ? normalizedHex(row[5]) : "#8B8F97",
                sortOrder: categories.count
            ))
        }

        var plans: [BackupPayload.PlanDTO] = []
        var planByTitle: [String: UUID] = [:]
        for row in todoRows.dropFirst() where !row.isEmpty && !row[0].isEmpty {
            let id = UUID()
            let schedule = row.count > 4 ? row[4] : ""
            let minutes = parseSchedule(schedule)
            let title = row[0]
            planByTitle[title] = id
            plans.append(BackupPayload.PlanDTO(
                id: id,
                categoryId: row.count > 6 ? categoryByName[row[6]] : nil,
                date: minutes.date,
                startMin: minutes.startMin,
                endMin: minutes.endMin,
                todo: title,
                done: row.count > 1 && row[1].contains("完成"),
                repeatType: PlanRepeatType.none.rawValue,
                everyN: 1,
                weekdayMask: 0,
                monthlyDay: 1,
                monthlyNth: 1,
                monthlyWeekday: 1
            ))
        }

        var entries: [BackupPayload.EntryDTO] = []
        for row in timeRows.dropFirst() where row.count >= 4 && !row[2].isEmpty {
            guard let start = parseDateTime(row[2]) else { continue }
            let end = parseDateTime(row[3])
            let categoryId = row.count > 5 ? categoryByName[row[5]] : nil
            let linkedPlanId = row.count > 7 ? planByTitle[row[7]] : nil
            entries.append(BackupPayload.EntryDTO(
                id: UUID(),
                categoryId: categoryId,
                linkedPlanId: linkedPlanId,
                startTs: start,
                endTs: end,
                notes: row.count > 8 ? row[8] : ""
            ))
        }

        let planCompletions: [BackupPayload.PlanCompletionDTO] = completionRows.dropFirst().compactMap { row in
            guard row.count >= 2,
                  let planId = planByTitle[row[0]],
                  let date = parseDate(row[1])
            else { return nil }
            return BackupPayload.PlanCompletionDTO(id: UUID(), planId: planId, date: date)
        }

        let dailySummaries: [BackupPayload.DailySummaryDTO] = summaryRows.dropFirst().compactMap { row in
            guard row.count >= 3, let date = parseDate(row[0]) else { return nil }
            let kind: DailySummaryKind = row[1].contains("夜") ? .evening : .morning
            return BackupPayload.DailySummaryDTO(id: UUID(), date: date, kindRaw: kind.rawValue, text: row[2])
        }

        return BackupPayload(
            categories: categories,
            entries: entries,
            plans: plans,
            memos: [],
            planCompletions: planCompletions,
            dailySummaries: dailySummaries
        )
    }

    private static func parseRows(_ data: Data) -> [[String]] {
        guard let xml = String(data: data, encoding: .utf8) else { return [] }
        return xml.matches(of: /<row[^>]*>(.*?)<\/row>/).map { rowMatch in
            rowMatch.1.matches(of: /<c[^>]*>(.*?)<\/c>/).map { cellMatch in
                let cell = String(cellMatch.1)
                if let text = cell.firstMatch(of: /<t>(.*?)<\/t>/)?.1 {
                    return unescape(String(text))
                }
                return ""
            }
        }
    }

    private static func parseSchedule(_ text: String) -> (date: Date, startMin: Int, endMin: Int) {
        let parts = text.split(separator: " ").map(String.init)
        let date = parts.first.flatMap(parseDate) ?? Calendar.current.startOfDay(for: .now)
        let times = text.matches(of: /(\d{1,2}):(\d{2})/).map { match in
            (Int(match.1) ?? 0) * 60 + (Int(match.2) ?? 0)
        }
        return (date, times.first ?? 9 * 60, times.dropFirst().first ?? 10 * 60)
    }

    private static func parseDate(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: text)
    }

    private static func parseDateTime(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: text)
    }

    private static func normalizedHex(_ raw: String) -> String {
        let cleaned = raw.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        if cleaned.count == 8 {
            return "#" + String(cleaned.suffix(6))
        }
        return "#" + cleaned
    }

    private static func unescape(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}

private enum ZipStoreReader {
    static func files(in data: Data) throws -> [String: Data] {
        var offset = 0
        var result: [String: Data] = [:]
        while offset + 30 <= data.count {
            guard data.uint32LE(at: offset) == 0x04034b50 else { break }
            let method = data.uint16LE(at: offset + 8)
            let compressedSize = Int(data.uint32LE(at: offset + 18))
            let nameLength = Int(data.uint16LE(at: offset + 26))
            let extraLength = Int(data.uint16LE(at: offset + 28))
            let nameStart = offset + 30
            let dataStart = nameStart + nameLength + extraLength
            let dataEnd = dataStart + compressedSize
            guard dataEnd <= data.count else { throw CocoaError(.fileReadCorruptFile) }
            guard method == 0 else { throw CocoaError(.fileReadUnsupportedScheme) }
            let name = String(data: data[nameStart..<nameStart + nameLength], encoding: .utf8) ?? ""
            result[name] = Data(data[dataStart..<dataEnd])
            offset = dataEnd
        }
        return result
    }
}

private extension Data {
    func uint16LE(at offset: Int) -> UInt16 {
        UInt16(self[offset]) | (UInt16(self[offset + 1]) << 8)
    }

    func uint32LE(at offset: Int) -> UInt32 {
        UInt32(self[offset])
            | (UInt32(self[offset + 1]) << 8)
            | (UInt32(self[offset + 2]) << 16)
            | (UInt32(self[offset + 3]) << 24)
    }
}
