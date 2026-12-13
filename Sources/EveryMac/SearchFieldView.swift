import AppKit
import SwiftUI

/// Native AppKit text field for the search bar with rock-solid CJK IME support
/// (Apple Pinyin, WeType, Sogou, Rime, etc.):
/// - `updateNSView` ONLY mutates `stringValue` when `text` changes programmatically from outside
///   (e.g. Clear button / Escape), never during typing or IME composition.
/// - `doCommandBy` always yields to active IME marked text for arrows, Return, and Escape.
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
        field.isEditable = true
        field.isSelectable = true
        field.font = .systemFont(ofSize: 18, weight: .regular)
        field.placeholderString = placeholder
        field.lineBreakMode = .byTruncatingTail
        field.usesSingleLineMode = true
        field.delegate = context.coordinator
        field.setAccessibilityLabel("文件搜索框")

        context.coordinator.textField = field
        context.coordinator.lastSyncedText = text

        onRegisterFocusHandler { [weak field] in
            guard let field else { return }
            field.window?.makeFirstResponder(field)
            if let editor = field.currentEditor() as? NSTextView, !editor.hasMarkedText() {
                editor.selectAll(nil)
            }
        }

        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        context.coordinator.parent = self

        // Never touch the text field while IME composition is active.
        if let editor = nsView.currentEditor() as? NSTextView, editor.hasMarkedText() {
            return
        }

        // Only overwrite the field when `text` changed programmatically from outside
        // (for example, clicking the Clear button or pressing Escape).
        if text != context.coordinator.lastSyncedText {
            context.coordinator.lastSyncedText = text
            if nsView.stringValue != text {
                nsView.stringValue = text
            }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: SearchFieldView
        weak var textField: NSTextField?
        var lastSyncedText: String = ""

        init(parent: SearchFieldView) {
            self.parent = parent
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }

            if let editor = field.currentEditor() as? NSTextView, editor.hasMarkedText() {
                // Some third-party IMEs unmark right after didChange; re-check on next runloop tick.
                DispatchQueue.main.async { [weak self, weak field] in
                    guard let self, let field else { return }
                    if let ed = field.currentEditor() as? NSTextView, ed.hasMarkedText() {
                        return
                    }
                    self.commitFieldText(field.stringValue)
                }
                return
            }

            commitFieldText(field.stringValue)
        }

        private func commitFieldText(_ newValue: String) {
            guard newValue != lastSyncedText else { return }
            lastSyncedText = newValue
            if parent.text != newValue {
                parent.text = newValue
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            // Let the active IME handle arrows, Return, and Escape during composition.
            if textView.hasMarkedText() {
                return false
            }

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
