import SwiftUI
import SwiftData

struct DailySummaryEditorRow: View {
    @Bindable var summary: DailySummary
    let timestamp: Date
    @Environment(NoteEditCenter.self) private var noteEditCenter
    @Environment(\.noteEditHost) private var noteEditHost
    @Environment(\.modelContext) private var context
    /// Typing goes here, not straight into the model.
    ///
    /// Binding the editor to `summary.text` wrote to SwiftData on every
    /// keystroke, and each write invalidated the `@Query` behind the whole
    /// timeline list — so every character rebuilt the list. That is what made
    /// the summary field crawl, and the constant teardown also kept the text
    /// view from settling on a wrapped height.
    @State private var draft = ""

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: summary.kind.symbol)
                .foregroundStyle(summary.kind == .morning ? .orange : .indigo)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(summary.kind.title)
                        .font(.caption.bold())
                    Spacer()
                    Text(timestamp.formatted(date: .omitted, time: .shortened))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Text(draft.isEmpty ? summary.kind.prompt : draft)
                    .font(.caption)
                    .foregroundStyle(draft.isEmpty ? .secondary : .primary)
                    .lineLimit(nil)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    // The frame has to come *after* fixedSize, or the text
                    // shrinks to fit itself and everything to the right of a
                    // short prompt becomes a dead zone that ignores taps.
                    .frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading)
                    .layoutPriority(1)
            }
        }
        .padding(10)
        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 9))
        .contentShape(Rectangle())
        // Double tap, like every other notes field. With a single-tap gesture
        // the first tap opened the panel and the second one landed on the
        // freshly presented sheet and dismissed it again — which read as the
        // editor flashing open and vanishing.
        .onTapGesture(count: 2) { startEditing() }
        .onAppear { draft = summary.text }
        .onChange(of: summary.id) { draft = summary.text }
    }

    private func startEditing() {
        noteEditCenter.open(
            NoteEditRequest(
                id: summary.id,
                subtitle: "\(summary.kind.title) · \(timestamp.formatted(date: .omitted, time: .shortened))",
                placeholder: summary.kind.prompt,
                initialText: summary.text,
                onCommit: { commit($0) }
            ),
            host: noteEditHost
        )
    }

    private func commit(_ text: String) {
        draft = text
        guard text != summary.text else { return }
        summary.text = text
        try? context.save()
        AppGroup.markDataChanged()
        WidgetRefresher.reloadWaterfallWidget()
    }
}
