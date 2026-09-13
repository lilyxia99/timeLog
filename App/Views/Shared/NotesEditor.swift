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
    /// Incremented by an explicit UI control to insert a newline at the
    /// current caret position. This provides a reliable alternative to
    /// Shift+Return on keyboards that do not pass modifier state through.
    var newlineRequest: Int = 0
    /// Return (or the software keyboard's return key) finished the edit.
    var onSubmit: () -> Void = {}

    func makeUIView(context: Context) -> NotesEditorContainer {
        let container = NotesEditorContainer()
        container.isScrollable = maximumHeight != nil
        let view = container.textView
        view.delegate = context.coordinator
        view.onShiftReturn = { [weak view] in
            guard let view else { return }
            // Insert at the caret, not at the end.
            view.insertShiftNewline()
        }
        view.font = UIFont.preferredFont(forTextStyle: textStyle)
        view.textColor = .label
        view.backgroundColor = .clear
        // The text view renders the complete document. A separate surrounding
        // UIScrollView owns scrolling so TextKit cannot reset the user's
        // offset when a saved note is presented again.
        view.isScrollEnabled = false
        view.alwaysBounceVertical = false
        view.contentInsetAdjustmentBehavior = .never
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        // Wrap rather than run off the edge; `sizeThatFits` supplies the width
        // the container tracks.
        view.textContainer.widthTracksTextView = true
        view.textContainer.heightTracksTextView = false
        view.textContainer.lineBreakMode = .byWordWrapping
        view.setContentHuggingPriority(.defaultHigh, for: .vertical)
        view.setContentCompressionResistancePriority(.defaultHigh, for: .vertical)

        view.placeholderLabel.font = UIFont.preferredFont(forTextStyle: textStyle)
        view.placeholderLabel.textColor = .placeholderText
        view.placeholderLabel.text = placeholder

        view.text = text
        view.refreshPlaceholder()
        return container
    }

    func updateUIView(_ uiView: NotesEditorContainer, context: Context) {
        context.coordinator.parent = self
        let textView = uiView.textView
        let shouldScroll = maximumHeight != nil
        if uiView.isScrollable != shouldScroll {
            uiView.isScrollable = shouldScroll
        }
        if textView.text != text {
            textView.text = text
            textView.refreshPlaceholder()
            uiView.textDidChange()
        }
        if context.coordinator.lastNewlineRequest != newlineRequest {
            context.coordinator.lastNewlineRequest = newlineRequest
            textView.insertShiftNewline()
        }
        textView.placeholderLabel.text = placeholder

        // Drive first-responder state from SwiftUI, but never fight the user:
        // only act when the two disagree.
        if isEditing, !textView.isFirstResponder {
            DispatchQueue.main.async { textView.becomeFirstResponder() }
        } else if !isEditing, textView.isFirstResponder {
            DispatchQueue.main.async { textView.resignFirstResponder() }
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
        uiView: NotesEditorContainer,
        context: Context
    ) -> CGSize? {
        guard let width = proposal.width, width > 0, width.isFinite else { return nil }
        if let maximumHeight {
            // The panel supplies an explicit live viewport height as the
            // keyboard changes. Crucially, this path must not mutate the
            // UITextView at all: SwiftUI invokes sizeThatFits during a scroll,
            // and even a width/container recalculation can reset contentOffset
            // on a pre-filled note. `layoutSubviews` handles wrapping once the
            // actual viewport width is known.
            let viewport = proposal.height ?? maximumHeight
            return CGSize(width: width, height: max(1, min(maximumHeight, viewport)))
        }
        // The autosizing (non-scroll) editor still needs the proposed width to
        // calculate a wrapped intrinsic height.
        let textView = uiView.textView
        textView.updateWrappingWidth(proposedWidth: width)
        textView.placeholderLabel.preferredMaxLayoutWidth = width
        let fitting = textView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let height = ceil(fitting.height)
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
        var lastNewlineRequest: Int

        init(_ parent: NotesEditor) {
            self.parent = parent
            self.lastNewlineRequest = parent.newlineRequest
        }

        func textViewDidChange(_ textView: UITextView) {
            parent.text = textView.text
            if let textView = textView as? ShiftReturnTextView {
                textView.refreshPlaceholder()
                textView.noteContainer?.textDidChange()
            }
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

/// A stable scrolling viewport around a content-height text view.
///
/// UITextView's own content size is repeatedly reconciled with SwiftUI sheet
/// layout. On a pre-filled long note that reconciliation reset contentOffset
/// to zero. Keeping editing and scrolling in separate UIKit views prevents
/// timer-driven SwiftUI updates from touching the outer scroll position.
final class NotesEditorContainer: UIView {
    let scrollView = UIScrollView()
    let textView = ShiftReturnTextView()

    var isScrollable = false {
        didSet {
            scrollView.isScrollEnabled = isScrollable
            scrollView.alwaysBounceVertical = isScrollable
            setNeedsLayout()
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.delaysContentTouches = false
        scrollView.keyboardDismissMode = .interactive
        addSubview(scrollView)
        scrollView.addSubview(textView)
        textView.noteContainer = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        scrollView.frame = bounds
        let width = max(0, bounds.width)
        guard width > 0 else { return }

        textView.updateWrappingWidth(proposedWidth: width)
        let fitting = textView.sizeThatFits(
            CGSize(width: width, height: .greatestFiniteMagnitude)
        )
        let contentHeight = max(bounds.height, ceil(fitting.height))
        let targetFrame = CGRect(x: 0, y: 0, width: width, height: contentHeight)
        if textView.frame != targetFrame {
            textView.frame = targetFrame
        }
        let targetSize = targetFrame.size
        if scrollView.contentSize != targetSize {
            scrollView.contentSize = targetSize
        }
    }

    func textDidChange() {
        setNeedsLayout()
        DispatchQueue.main.async { [weak self] in self?.layoutIfNeeded() }
    }
}

/// UITextView that routes Shift+Return to a closure instead of letting it fall
/// through as an ordinary newline insertion.
final class ShiftReturnTextView: UITextView {
    var onShiftReturn: (() -> Void)?
    weak var noteContainer: NotesEditorContainer?
    fileprivate var isInsertingShiftNewline = false

    let placeholderLabel = UILabel()
    private var keyboardObserver: NSObjectProtocol?
    private var keyboardBottomInset: CGFloat = 0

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
        // RootTabView deliberately ignores the keyboard safe area so the tab
        // bar stays anchored. A sheet presented from it may therefore not
        // shrink its SwiftUI layout. Give the text view its own keyboard-aware
        // scroll inset so a long note can always reach its final line.
        keyboardObserver = NotificationCenter.default.addObserver(
            forName: UIResponder.keyboardWillChangeFrameNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            self?.updateKeyboardInset(notification)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let keyboardObserver { NotificationCenter.default.removeObserver(keyboardObserver) }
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
        // The scrollable editor uses UITextView's native TextKit layout.
        // Changing its container here is what made a saved long note lose its
        // scroll range on the second presentation.
        if !isScrollEnabled {
            updateWrappingWidth()
        }
        applyScrollInsets()
    }

    /// Keep the text container tied to the actual rendered width, not a prior
    /// `sizeThatFits` proposal. This is essential for the scrollable variant
    /// used by morning/evening summaries.
    func updateWrappingWidth(proposedWidth: CGFloat? = nil) {
        let renderedWidth = bounds.width - textContainerInset.left - textContainerInset.right
        let width = max(0, proposedWidth ?? renderedWidth)
        guard width.isFinite, width > 0 else { return }
        // Autosizing fields need an explicit unbounded container. Fixed-height
        // scrolling fields never call this method and remain native.
        guard abs(textContainer.size.width - width) > 0.5 else { return }
        textContainer.size = CGSize(width: width, height: .greatestFiniteMagnitude)
        placeholderLabel.preferredMaxLayoutWidth = width
    }

    private func updateKeyboardInset(_ notification: Notification) {
        guard
            let rawFrame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
            let window
        else { return }
        let keyboardFrame = window.convert(rawFrame, from: nil)
        let editorFrame = convert(bounds, to: window)
        let coveredHeight = max(0, editorFrame.maxY - keyboardFrame.minY)
        keyboardBottomInset = max(0, coveredHeight) + 8
        applyScrollInsets()
    }

    /// Keep only the keyboard clearance after the final line. A former large
    /// reading tail made UITextView's internal caret-following leap beyond the
    /// note whenever a new wrapped line was entered.
    private func applyScrollInsets() {
        guard isScrollEnabled else { return }
        let bottom = keyboardBottomInset
        guard contentInset.bottom != bottom || verticalScrollIndicatorInsets.bottom != bottom else { return }
        contentInset.bottom = bottom
        verticalScrollIndicatorInsets.bottom = bottom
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
