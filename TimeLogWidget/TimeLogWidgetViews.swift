import SwiftUI
import WidgetKit

struct TimeLogWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TimeLogWidgetEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Circle().fill(Color(hex: entry.categoryColorHex)).frame(width: 8, height: 8)
                Text(entry.categoryName).font(.subheadline).bold()
                Spacer()
                Text(TimeFormatting.fmtClock(entry.elapsedMs)).font(.subheadline).monospacedDigit()
            }
            Text("今剩 \(TimeFormatting.fmtDur(entry.remainingMs))")
                .font(.caption2)
                .foregroundStyle(.secondary)

            if family == .systemMedium {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                    ForEach(entry.categories, id: \.id) { category in
                        Button(intent: makeIntent(categoryId: category.id)) {
                            Text(category.name)
                                .font(.caption2)
                                .lineLimit(1)
                                .padding(4)
                                .frame(maxWidth: .infinity)
                                .background(Color(hex: category.colorHex))
                                .foregroundStyle(.white)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding()
    }

    private func makeIntent(categoryId: UUID) -> StartCategoryIntent {
        var intent = StartCategoryIntent()
        intent.categoryId = categoryId.uuidString
        return intent
    }
}
