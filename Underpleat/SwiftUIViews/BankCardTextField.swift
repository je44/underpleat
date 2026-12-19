import SwiftUI

/// SwiftUI owns the draft. The native field editor keeps the selection stable while
/// inserting separators, including when the user edits in the middle of a number.
struct BankCardTextField: NSViewRepresentable {
    let format: BankCardInput
    let placeholder: String
    @Binding var text: String

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.delegate = context.coordinator
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.font = .monospacedDigitSystemFont(ofSize: 13.5, weight: .regular)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        field.placeholderString = placeholder
        let display = format.display(text)
        guard (field.currentEditor() as? NSTextView)?.hasMarkedText() != true, field.stringValue != display else { return }
        field.stringValue = display
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: BankCardTextField

        init(_ parent: BankCardTextField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField,
                  let editor = field.currentEditor() as? NSTextView, !editor.hasMarkedText() else { return }
            let value = editor.string
            let display = parent.format.display(value)
            if display != value {
                let prefix = (value as NSString).substring(to: editor.selectedRange().location)
                let caret = parent.format.caret(in: display, after: prefix)
                editor.string = display
                editor.setSelectedRange(NSRange(location: caret, length: 0))
            }
            parent.text = display
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            // Deleting just an automatic separator would immediately reinsert it.
            let range = textView.selectedRange()
            guard range.length == 0, !textView.hasMarkedText() else { return false }
            let value = textView.string as NSString
            let backward = command == #selector(NSText.deleteBackward(_:))
            guard backward || command == #selector(NSText.deleteForward(_:)) else { return false }
            let index = range.location - (backward ? 1 : 0)
            guard index >= 0, index < value.length,
                  value.substring(with: NSRange(location: index, length: 1)) == (parent.format == .number ? " " : "/")
            else { return false }
            let start = index - (backward ? 1 : 0)
            guard start >= 0, start + 2 <= value.length else { return false }
            // Keep the slash when correcting the month so year digits stay on their side.
            let keepSlash = parent.format == .expiry && backward && index + 1 < value.length
            textView.setSelectedRange(NSRange(location: start, length: keepSlash ? 1 : 2))
            textView.deleteBackward(nil)
            return true
        }
    }
}
