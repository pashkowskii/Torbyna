import AppKit
import SwiftUI

/// The search field. The model drives its focus: SwiftUI `FocusState` does not always return the cursor to a field in a popover.
struct SearchField: NSViewRepresentable {
    let placeholder: String
    let text: String
    let isFocused: Bool
    let onChange: (String) -> Void
    let onFocus: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> FocusableTextField {
        let field = FocusableTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.font = .systemFont(ofSize: 14)
        field.textColor = NSColor(named: "text")
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: FocusableTextField, context: Context) {
        context.coordinator.onChange = onChange
        field.onFocus = onFocus
        if field.placeholderAttributedString?.string != placeholder {
            field.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [
                .font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor(named: "textSecondary") ?? .secondaryLabelColor,
            ])
            field.setAccessibilityLabel(placeholder)
        }
        if field.stringValue != text { field.stringValue = text }
        field.wantsFocus = isFocused
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var onChange: (String) -> Void = { _ in }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            onChange(field.stringValue)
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
