import AppKit

/// Accessory apps have no Edit menu, and an NSAlert has its own window.
/// Forward only the active secure editor's input commands. AppKit retains
/// control of selection, paste permissions, and secure-field restrictions.
@MainActor final class SecureInputField: NSSecureTextField {
    var pasteSelection: @MainActor (NSTextView) -> Void = { $0.paste(nil) }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard event.type == .keyDown, modifiers == .command, isEnabled, isEditable,
            let editor = currentEditor() as? NSTextView, window?.firstResponder === editor
        else { return super.performKeyEquivalent(with: event) }

        switch event.charactersIgnoringModifiers?.lowercased() {
        case "a": editor.selectAll(self)
        case "v": pasteSelection(editor)
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}
