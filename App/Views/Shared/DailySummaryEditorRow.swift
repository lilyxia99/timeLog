import SwiftUI
import SwiftData

struct DailySummaryEditorRow: View {
    @Bindable var summary: DailySummary
    let timestamp: Date
    @Environment(\.modelContext) private var context
    @State private var editing = false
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

                NotesEditor(
                    text: $draft,
                    isEditing: $editing,
                    placeholder: summary.kind.prompt,
                    onSubmit: commit
                )
                .frame(minHeight: 34)
            }
        }
        .padding(10)
        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 9))
        .onAppear { draft = summary.text }
        .onChange(of: summary.id) { draft = summary.text }
        .onChange(of: editing) { _, isEditing in
            if !isEditing { commit() }
        }
        .onDisappear { commit() }
    }

    private func commit() {
        guard draft != summary.text else { return }
        summary.text = draft
        try? context.save()
    }
}
