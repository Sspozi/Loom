import LoomCore

extension LoomView {
    static let focusedFieldSlot = "$focusedField"

    func publishFocusedField() {
        guard runtime.document.slot(named: LoomView.focusedFieldSlot) != nil else { return }
        guard let id = FocusPlan.published(focusedInputElement, after: publishedFocusedField) else { return }
        publishedFocusedField = id
        runtime.set(LoomView.focusedFieldSlot, .string(id))
    }

    var focusedInputElement: Element? {
        FocusPlan.input(isInWindow: isInWindow, responding: respondingInputElement, focused: focused)
    }
}
