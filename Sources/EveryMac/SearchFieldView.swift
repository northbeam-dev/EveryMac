import AppKit
import SwiftUI

/// Native AppKit text field for the search bar with instant keyboard ergonomics:
/// - Up/Down arrows navigate the result table directly while typing
/// - Return opens the selected file; Cmd+Return reveals in Finder
/// - Escape clears the query first, or hides the window if already empty
struct SearchFieldView: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var onMoveSelection: (Int) -> Void
    var onSubmit: () -> Void
    var onReveal: () -> Void
    var onQuickLook: () -> Void
    var onEscape: () -> Void
    var onRegisterFocusHandler: (@escaping () -> Void) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 18, weight: .regular)
        field.placeholderString = placeholder
        field.lineBreakMode = .byTruncatingTail
        field.usesSingleLineMode = true
        field.delegate = context.coordinator
        field.setAccessibilityLabel("文件搜索框")

        context.coordinator.textField = field
        onRegisterFocusHandler { [weak field] in
            guard let field else { return }
            field.window?.makeFirstResponder(field)
            field.currentEditor()?.selectAll(nil)
        }

        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        context.coordinator.parent = self
        if nsView.stringValue != text {
            nsView.stringValue = text
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: SearchFieldView
        weak var textField: NSTextField?

        init(parent: SearchFieldView) {
            self.parent = parent
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            let flags = NSApp.currentEvent?.modifierFlags.intersection(.deviceIndependentFlagsMask) ?? []

            if commandSelector == #selector(NSResponder.moveDown(_:)) {
                parent.onMoveSelection(1)
                return true
            }
            if commandSelector == #selector(NSResponder.moveUp(_:)) {
                parent.onMoveSelection(-1)
                return true
            }
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                if flags.contains(.command) {
                    parent.onReveal()
                } else {
                    parent.onSubmit()
                }
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                parent.onEscape()
                return true
            }
            return false
        }
    }
}
