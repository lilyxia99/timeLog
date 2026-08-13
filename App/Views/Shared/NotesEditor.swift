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
    /// When set, long notes scroll inside the field instead of growing the
    /// surrounding sheet or list row indefinitely.
    var maximumHeight: CGFloat? = nil
    /// Return (or the software keyboard's return key) finished the edit.
    var onSubmit: () -> Void = {}

    func makeUIView(context: Context) -> ShiftReturnTextView {
        let view = ShiftReturnTextView()
        view.delegate = context.coordinator
        view.onShiftReturn = { [weak view] in
            guard let view else { return }
            // Insert at the caret, not at the end.
            view.insertShiftNewline()
        }
        view.font = UIFont.preferredFont(forTextStyle: textStyle)
        view.textColor = .label
        view.backgroundColor = .clear
        view.isScrollEnabled = maximumHeight != nil
        view.alwaysBounceVertical = maximumHeight != nil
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
        // `sizeThatFits` can run before the final width is known. In
        // particular, a scrolling editor otherwise retains an effectively
        // unlimited text container and looks like it refuses to wrap.
        uiView.updateWrappingWidth()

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
        let height = ceil(fitting.height)
        if let maximumHeight {
            return CGSize(width: width, height: min(height, maximumHeight))
        }
        return CGSize(width: width, height: height)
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
            // The Shift+Return handler inserts through UITextView so that it
            // lands at the caret. That path still reaches this delegate; it
            // must be explicitly allowed rather than mistaken for Save.
            if (textView as? ShiftReturnTextView)?.isInsertingShiftNewline == true {
                return true
            }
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
    fileprivate var isInsertingShiftNewline = false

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

    func insertShiftNewline() {
        isInsertingShiftNewline = true
        defer { isInsertingShiftNewline = false }
        insertText("\n")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateWrappingWidth()
    }

    /// Keep the text container tied to the actual rendered width, not a prior
    /// `sizeThatFits` proposal. This is essential for the scrollable variant
    /// used by morning/evening summaries.
    func updateWrappingWidth() {
        let width = max(0, bounds.width - textContainerInset.left - textContainerInset.right)
        guard width.isFinite, width > 0 else { return }
        let target = CGSize(width: width, height: .greatestFiniteMagnitude)
        guard textContainer.size.width != target.width || textContainer.size.height != target.height else { return }
        textContainer.size = target
        placeholderLabel.preferredMaxLayoutWidth = width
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

    /// `UIKeyCommand` is not consistently invoked by UITextView on every
    /// hardware keyboard layout. Intercepting the press here makes
    /// Shift+Return reliably mean a newline before the delegate sees it as a
    /// plain Return (which commits).
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if presses.contains(where: { press in
            guard let key = press.key else { return false }
            let isReturn = key.charactersIgnoringModifiers == "\r" || key.charactersIgnoringModifiers == "\n"
            return isReturn && key.modifierFlags.contains(.shift)
        }) {
            onShiftReturn?()
            return
        }
        super.pressesBegan(presses, with: event)
    }
}
