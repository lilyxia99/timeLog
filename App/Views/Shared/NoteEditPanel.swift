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
    @Environment(NoteEditCenter.self) private var noteEditCenter
    @State private var text: String
    /// Start focused so the sheet and keyboard are requested in the same
    /// presentation turn. Waiting for the half-sheet animation made every
    /// note edit feel like two separate taps.
    @State private var isEditing: Bool
    /// Guards against committing twice when 完成 is followed by `onDisappear`.
    @State private var committed = false
    /// An explicit control is more dependable than relying on Shift+Return,
    /// which is not consistently delivered by every hardware keyboard.
    @State private var newlineRequest = 0

    init(request: NoteEditRequest) {
        self.request = request
        _text = State(initialValue: request.initialText)
        _isEditing = State(initialValue: true)
    }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                // The sheet's available height contracts when the keyboard
                // arrives. Keep the text view inside that live height so its
                // own UIKit scroll view — not the sheet — reaches the last
                // line without bouncing against a clipped parent.
                let fixedChrome = request.subtitle.isEmpty ? CGFloat(76) : CGFloat(102)
                let editorHeight = min(300, max(96, proxy.size.height - fixedChrome))
                ZStack {
                // Do not let NavigationStack supply an opaque system
                // background over the sheet material.
                Color.clear

                VStack(alignment: .leading, spacing: 8) {
                if !request.subtitle.isEmpty {
                    Text(request.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 16)
                }

                // The editor, rather than the whole sheet, owns scrolling so
                // the save action always remains directly above the keyboard.
                NotesEditor(
                    text: $text,
                    isEditing: $isEditing,
                    placeholder: request.placeholder,
                    textStyle: .body,
                    maximumHeight: 300,
                    newlineRequest: newlineRequest,
                    onSubmit: { commitAndClose() }
                )
                .frame(maxWidth: .infinity, minHeight: editorHeight, maxHeight: editorHeight, alignment: .topLeading)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        // A slightly denser material than the panel keeps
                        // typed notes readable over the blurred schedule.
                        .fill(.regularMaterial)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .fill(Color(.secondarySystemGroupedBackground).opacity(0.78))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                        )
                )
                .padding(.horizontal, 12)

                HStack {
                    Button("换行") {
                        newlineRequest += 1
                    }
                    .buttonStyle(.bordered)
                    Spacer()
                    Button("保存") { commitAndClose() }
                        .buttonStyle(.borderedProminent)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            }
            .padding(.top, 8)
            .navigationTitle("备注")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
        }
        // Keep the editing context visible: a faint view of the timetable
        // behind the panel makes it easier to remember which block is being
        // annotated without sacrificing the text field's contrast.
        .presentationBackground(.ultraThinMaterial)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        // The note field is a real UITextView scroll view. Without this the
        // sheet's interactive detent gesture wins when a pre-filled long note
        // is reopened, so an upward drag expands/bounces the sheet instead of
        // revealing the final lines of text.
        .presentationContentInteraction(.scrolls)
        // Swiping the panel away is a save, not a cancel — the inline editors
        // this replaces also saved whatever had been typed.
        .onDisappear {
            commit()
            // `dismiss()` does not reliably invoke the presenting sheet's
            // binding setter when this panel is nested under another sheet.
            // Leaving the request in the shared center then made every later
            // single-tap or double-tap look like a duplicate and get ignored.
            noteEditCenter.close()
        }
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

    /// Replaces a stale request as well as accepting a new one. A nested sheet
    /// can dismiss without sending its binding callback, so rejecting every
    /// open while `request` is non-nil left later single/double taps inert.
    func open(_ request: NoteEditRequest, host: UUID?) {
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
