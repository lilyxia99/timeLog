import SwiftUI
import UIKit

/// Multi-line notes field where **Return commits** and **Shift+Return inserts
/// a newline**.
///
/// SwiftUI cannot express this on its own: a vertical-axis `TextField` swallows
/// Return as "insert newline" and never fires `onSubmit`, and `.onKeyPress`
/// never sees key events that the focused text input has already consumed —
/// which is why the SwiftUI attempt made Shift+Return submit instead of break
/// the line. Driving a `UITextView` is the only place the two can be told
/// apart, and it also puts the newline at the caret rather than at the end.
struct NotesEditor: UIViewRepresentable {
    @Binding var text: String
    /// Two-way: set true to raise the keyboard, false to dismiss it. Also
    /// flipped to false by the text view itself when editing ends.
    @Binding var isEditing: Bool
    var placeholder: String = ""
    var textStyle: UIFont.TextStyle = .caption1
    /// Return (or the software keyboard's return key) finished the edit.
    var onSubmit: () -> Void = {}

    func makeUIView(context: Context) -> ShiftReturnTextView {
        let view = ShiftReturnTextView()
        view.delegate = context.coordinator
        view.onShiftReturn = { [weak view] in
            guard let view else { return }
            // Insert at the caret, not at the end.
            view.insertText("\n")
        }
        view.font = UIFont.preferredFont(forTextStyle: textStyle)
        view.textColor = .label
        view.backgroundColor = .clear
        // Non-scrolling text views report an intrinsic size, so SwiftUI can
        // grow the row as lines are added.
        view.isScrollEnabled = false
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        // Wrap rather than run off the edge; `sizeThatFits` supplies the width
        // the container tracks.
        view.textContainer.widthTracksTextView = true
        view.textContainer.lineBreakMode = .byWordWrapping
        view.setContentHuggingPriority(.defaultHigh, for: .vertical)
        view.setContentCompressionResistancePriority(.defaultHigh, for: .vertical)

        view.placeholderLabel.font = UIFont.preferredFont(forTextStyle: textStyle)
        view.placeholderLabel.textColor = .placeholderText
        view.placeholderLabel.text = placeholder

        view.text = text
        view.refreshPlaceholder()
        return view
    }

    func updateUIView(_ uiView: ShiftReturnTextView, context: Context) {
        context.coordinator.parent = self
        if uiView.text != text {
            uiView.text = text
            uiView.refreshPlaceholder()
        }
        uiView.placeholderLabel.text = placeholder

        // Drive first-responder state from SwiftUI, but never fight the user:
        // only act when the two disagree.
        if isEditing, !uiView.isFirstResponder {
            DispatchQueue.main.async { uiView.becomeFirstResponder() }
        } else if !isEditing, uiView.isFirstResponder {
            DispatchQueue.main.async { uiView.resignFirstResponder() }
        }
    }

    /// Wraps the text to the width SwiftUI offers, and reports the height that
    /// wrapped text needs.
    ///
    /// Without this a non-scrolling UITextView answers the layout with its
    /// *unwrapped* intrinsic width — one very long line — because nothing ever
    /// told it how wide it is allowed to be. Pinning `textContainer.size` to the
    /// proposed width is what actually forces the wrap.
    func sizeThatFits(
        _ proposal: ProposedViewSize,
        uiView: ShiftReturnTextView,
        context: Context
    ) -> CGSize? {
        guard let width = proposal.width, width > 0, width.isFinite else { return nil }
        uiView.textContainer.size = CGSize(width: width, height: .greatestFiniteMagnitude)
        uiView.placeholderLabel.preferredMaxLayoutWidth = width
        let fitting = uiView.sizeThatFits(
            CGSize(width: width, height: .greatestFiniteMagnitude)
        )
        return CGSize(width: width, height: ceil(fitting.height))
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        /// Refreshed from `updateUIView`; a coordinator created once would
        /// otherwise keep writing through the bindings of the first view
        /// instance forever.
        var parent: NotesEditor

        init(_ parent: NotesEditor) {
            self.parent = parent
        }

        func textViewDidChange(_ textView: UITextView) {
            parent.text = textView.text
            (textView as? ShiftReturnTextView)?.refreshPlaceholder()
        }

        /// Without this, tapping straight into the field leaves `isEditing`
        /// false, and the next `updateUIView` reads that as "SwiftUI wants no
        /// keyboard" and resigns first responder — the keyboard pops up and
        /// immediately retracts.
        func textViewDidBeginEditing(_ textView: UITextView) {
            if !parent.isEditing { parent.isEditing = true }
        }

        func textView(
            _ textView: UITextView,
            shouldChangeTextIn range: NSRange,
            replacementText text: String
        ) -> Bool {
            // A bare newline here is a plain Return — Shift+Return is
            // intercepted by the key command and never reaches this method.
            // Software keyboards have no Shift+Return, so their return key
            // lands here too and likewise means "done".
            guard text == "\n" else { return true }
            parent.isEditing = false
            parent.onSubmit()
            return false
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            parent.text = textView.text
            if parent.isEditing { parent.isEditing = false }
            parent.onSubmit()
        }
    }
}

/// UITextView that routes Shift+Return to a closure instead of letting it fall
/// through as an ordinary newline insertion.
final class ShiftReturnTextView: UITextView {
    var onShiftReturn: (() -> Void)?

    let placeholderLabel = UILabel()

    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        placeholderLabel.numberOfLines = 0
        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(placeholderLabel)
        NSLayoutConstraint.activate([
            placeholderLabel.topAnchor.constraint(equalTo: topAnchor),
            placeholderLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            placeholderLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func refreshPlaceholder() {
        placeholderLabel.isHidden = !text.isEmpty
    }

    /// Key commands only fire for hardware keyboards, which is exactly the only
    /// place Shift+Return exists.
    override var keyCommands: [UIKeyCommand]? {
        [
            UIKeyCommand(
                input: "\r",
                modifierFlags: .shift,
                action: #selector(handleShiftReturn)
            )
        ]
    }

    @objc private func handleShiftReturn() {
        onShiftReturn?()
    }
}
