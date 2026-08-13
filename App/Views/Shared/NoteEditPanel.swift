import SwiftUI

/// What the note panel is currently editing.
///
/// Carrying the commit closure with the request means every caller edits notes
/// the same way — the panel never needs to know whether it is writing to a
/// `TimeEntry`, a `PlanEntry`, or a `Memo`.
struct NoteEditRequest: Identifiable {
    /// The edited object's own id, so re-tapping the same thing reuses the
    /// panel rather than stacking a second one.
    let id: UUID
    /// Context line above the field, e.g. `09:00–10:00 · 创作`.
    let subtitle: String
    let placeholder: String
    let initialText: String
    /// Called on 完成 / Return, and on dismissal, with the trimmed text.
    let onCommit: (String) -> Void

    init(
        id: UUID,
        subtitle: String = "",
        placeholder: String = "备注…",
        initialText: String,
        onCommit: @escaping (String) -> Void
    ) {
        self.id = id
        self.subtitle = subtitle
        self.placeholder = placeholder
        self.initialText = initialText
        self.onCommit = onCommit
    }
}

/// The one note editor in the app: a half-height panel that rises from the
/// bottom. Return commits, Shift+Return breaks the line, and dismissing by any
/// route — 完成, swipe down, tapping outside — saves what was typed.
struct NoteEditPanel: View {
    let request: NoteEditRequest
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    /// Focus is taken only after the panel has finished rising. Grabbing it
    /// immediately made the keyboard re-lay-out a sheet that was still
    /// animating, so the field flashed as a single line before settling.
    @State private var isEditing = false
    /// Guards against committing twice when 完成 is followed by `onDisappear`.
    @State private var committed = false

    init(request: NoteEditRequest) {
        self.request = request
        _text = State(initialValue: request.initialText)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 8) {
                if !request.subtitle.isEmpty {
                    Text(request.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 16)
                }

                // Fills the panel from the start: sized to its content, the
                // field would appear one line tall and then jump.
                ScrollView {
                    NotesEditor(
                        text: $text,
                        isEditing: $isEditing,
                        placeholder: request.placeholder,
                        textStyle: .body,
                        onSubmit: { commitAndClose() }
                    )
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color(.secondarySystemGroupedBackground))
                )
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
            .padding(.top, 8)
            .navigationTitle("备注")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { commitAndClose() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .task {
            // Long enough for the presentation animation to finish.
            try? await Task.sleep(for: .milliseconds(350))
            isEditing = true
        }
        .presentationDragIndicator(.visible)
        // Swiping the panel away is a save, not a cancel — the inline editors
        // this replaces also saved whatever had been typed.
        .onDisappear { commit() }
    }

    private func commit() {
        guard !committed else { return }
        committed = true
        request.onCommit(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func commitAndClose() {
        commit()
        dismiss()
    }
}

extension View {
    /// Presents the shared note panel for `request`.
    func noteEditPanel(_ request: Binding<NoteEditRequest?>) -> some View {
        sheet(item: request) { NoteEditPanel(request: $0) }
    }
}


/// Routes every note edit to one panel, presented by the innermost host.
///
/// Two problems shaped this. Rows live in lazy stacks that are destroyed as
/// soon as they scroll out of view, so a panel presented from a row could lose
/// its host mid-transition and flash open and closed again. But hosting only
/// at the root is not enough either: iOS presents one sheet per presenter, so
/// a note opened from inside a half-sheet would silently wait until that sheet
/// was dismissed. Each `NoteEditHost` therefore claims requests made inside it,
/// and only the host that was asked presents.
@Observable
final class NoteEditCenter {
    private(set) var request: NoteEditRequest?
    private(set) var host: UUID?

    /// Ignores a second open while one is already up: a double tap fires the
    /// gesture twice, and replacing the request mid-presentation is what made
    /// the panel flicker.
    func open(_ request: NoteEditRequest, host: UUID?) {
        guard self.request == nil else { return }
        self.host = host
        self.request = request
    }

    func close() {
        request = nil
        host = nil
    }
}

private struct NoteEditHostKey: EnvironmentKey {
    static let defaultValue: UUID? = nil
}

extension EnvironmentValues {
    /// The nearest host that can present the note panel.
    var noteEditHost: UUID? {
        get { self[NoteEditHostKey.self] }
        set { self[NoteEditHostKey.self] = newValue }
    }
}

/// Wrap any view that can present a sheet — the root, and each sheet that
/// itself contains note fields.
struct NoteEditHost<Content: View>: View {
    @Environment(NoteEditCenter.self) private var center
    @State private var id = UUID()
    @ViewBuilder var content: Content

    var body: some View {
        // Read during body evaluation so Observation registers the dependency:
        // a hand-written binding reads it too late and the host never
        // re-renders when a request arrives.
        let request = center.host == id ? center.request : nil
        content
            .environment(\.noteEditHost, id)
            .sheet(
                isPresented: Binding(
                    get: { request != nil },
                    set: { if !$0 { center.close() } }
                )
            ) {
                if let request { NoteEditPanel(request: request) }
            }
    }
}
