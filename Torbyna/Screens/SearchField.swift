import AppKit
import SwiftUI

/// The search field and the name fields of the editors. The model drives its focus: SwiftUI `FocusState` does not always return the cursor to a field in a popover.
struct SearchField: NSViewRepresentable {
    let placeholder: String
    let text: String
    let isFocused: Bool
    var size: CGFloat = 14
    /// The search field of the history. Typing in the list goes there.
    var isMain = false
    let onChange: (String) -> Void
    let onFocus: () -> Void
    /// Return in the field. The panel shortcuts handle it in the search field.
    var onSubmit: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> FocusableTextField {
        let field = FocusableTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.font = .systemFont(ofSize: size)
        field.textColor = NSColor(named: "text")
        field.delegate = context.coordinator
        if isMain { field.identifier = Self.main }
        return field
    }

    private static let main = NSUserInterfaceItemIdentifier("search")

    /// The next key goes to the search field of the history, after what is already there.
    static func takeKeys(in window: NSWindow) {
        func find(_ view: NSView) -> NSTextField? {
            view.identifier == main ? view as? NSTextField : view.subviews.lazy.compactMap(find).first
        }
        guard let field = window.contentView.flatMap(find), field.currentEditor() == nil, window.makeFirstResponder(field) else { return }
        field.currentEditor()?.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
    }

    func updateNSView(_ field: FocusableTextField, context: Context) {
        context.coordinator.onChange = onChange
        context.coordinator.onSubmit = onSubmit
        field.onFocus = onFocus
        if field.placeholderAttributedString?.string != placeholder {
            field.placeholderAttributedString = NSAttributedString(
                string: placeholder,
                attributes: [
                    .font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor(named: "textSecondary") ?? .secondaryLabelColor
                ]
            )
            field.setAccessibilityLabel(placeholder)
        }
        if field.stringValue != text { field.stringValue = text }
        // Tab does not get under an editor.
        field.isEnabled = context.environment.isEnabled
        field.wantsFocus = isFocused
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var onChange: (String) -> Void = { _ in }
        var onSubmit: () -> Void = {}

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            onChange(field.stringValue)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline) else { return false }
            onSubmit()
            return true
        }
    }

    final class FocusableTextField: NSTextField {
        var onFocus: () -> Void = {}
        var wantsFocus = false {
            didSet { if wantsFocus != oldValue { scheduleFocus() } }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            scheduleFocus()
        }

        override func becomeFirstResponder() -> Bool {
            let accepted = super.becomeFirstResponder()
            // A click into the field moves the panel focus too.
            if accepted, !wantsFocus { DispatchQueue.main.async { [weak self] in self?.onFocus() } }
            return accepted
        }

        /// Never changes focus in the middle of a SwiftUI update.
        private func scheduleFocus() {
            DispatchQueue.main.async { [weak self] in
                guard let self, let window else { return }
                let isEditing = currentEditor() != nil
                if wantsFocus, !isEditing {
                    window.makeFirstResponder(self)
                } else if !wantsFocus, isEditing {
                    window.makeFirstResponder(nil)
                }
            }
        }
    }
}
