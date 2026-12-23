import AppKit
import LoomCore

package class LoomKeyFieldResponder: NSResponder {
    package weak var target: LoomKeyFieldTarget?

    package override var nextResponder: NSResponder? {
        get { target?.fieldHost?.appKitView }
        set {}
    }

    package override var acceptsFirstResponder: Bool { target?.canTakeKeyFocus == true }

    package override func becomeFirstResponder() -> Bool {
        acceptsFirstResponder && target?.becameFocused() == true
    }

    package override func resignFirstResponder() -> Bool {
        target?.resignedFocus()
        return true
    }

    package override func keyDown(with event: NSEvent) {
        if target?.keyDown(event) != true { super.keyDown(with: event) }
    }

    package func interpret(_ event: LoomInputEvent) {
        if let event = event.appKitEvent { interpretKeyEvents([event]) }
    }
}

package final class LoomKeyEntryResponder: LoomKeyFieldResponder {
    private var entry: LoomKeyEntryTarget? { target as? LoomKeyEntryTarget }

    package override func insertText(_ insertString: Any) {
        entry?.insert((insertString as? NSAttributedString)?.string ?? (insertString as? String) ?? "")
    }

    package override func doCommand(by selector: Selector) {
        entry?.route(NSStringFromSelector(selector)) { nextResponder?.doCommand(by: selector) }
    }

    package override func selectAll(_ sender: Any?) { entry?.selectAll() }

    private func writeSelection(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @objc package func copy(_ sender: Any?) { entry?.copySelection(to: writeSelection) }

    @objc package func cut(_ sender: Any?) { entry?.cutSelection(to: writeSelection) }

    @objc package func paste(_ sender: Any?) {
        entry?.paste { NSPasteboard.general.string(forType: .string) }
    }

    @objc package func validateMenuItem(_ item: NSMenuItem) -> Bool {
        entry?.validates(item.action.map(NSStringFromSelector)) { NSPasteboard.general.string(forType: .string) != nil } ?? false
    }
}

package final class LoomCodeFieldResponder: LoomKeyFieldResponder {
    @objc package func paste(_ sender: Any?) {
        (target as? LoomPastingFieldTarget)?.paste { NSPasteboard.general.pasteboardItems?.map { $0.string(forType: .string) ?? "" } }
    }
}

package final class LoomKeyEntryAccessibility: NSAccessibilityElement {
    package weak var target: LoomKeyEntryTarget?

    package init(_ target: LoomKeyEntryTarget) {
        self.target = target
        super.init()
    }

    package func post(text: Bool, selection: Bool) {
        LoomKeyEntryChange.post(text: text, selection: selection) { change in
            NSAccessibility.post(element: self, notification: change == .value ? .valueChanged : .selectedTextChanged)
        }
    }

    private var fullRange: NSRange { target?.fullRange ?? NSRange(location: 0, length: 0) }

    package override func accessibilityParent() -> Any? { target?.fieldHost }
    package override func accessibilityFrame() -> NSRect { target?.screenFrame ?? .zero }
    package override func isAccessibilityElement() -> Bool { true }
    package override func accessibilityRole() -> NSAccessibility.Role? { .textField }
    package override func accessibilityLabel() -> String? { target?.spokenLabel }
    package override func accessibilityValue() -> Any? { target?.text ?? "" }
    package override func accessibilityValueDescription() -> String? { target?.spokenValue }
    package override func isAccessibilityEnabled() -> Bool { target?.isUnlocked ?? false }
    package override func isAccessibilityFocused() -> Bool { target?.isFocused ?? false }
    package override func accessibilityNumberOfCharacters() -> Int { fullRange.length }
    package override func accessibilityInsertionPointLineNumber() -> Int { 0 }
    package override func accessibilitySelectedTextRange() -> NSRange { target?.selectedRange ?? NSRange(location: 0, length: 0) }
    package override func accessibilitySelectedText() -> String? { target?.selectedText }
    package override func accessibilityVisibleCharacterRange() -> NSRange { fullRange }
    package override func accessibilityString(for range: NSRange) -> String? { target?.string(in: range) ?? "" }
    package override func accessibilityLine(for index: Int) -> Int { 0 }
    package override func accessibilityRange(forLine line: Int) -> NSRange { fullRange }

    package override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        if selector == #selector(setAccessibilityValue(_:)) || selector == #selector(setAccessibilitySelectedTextRange(_:)) { return isAccessibilityEnabled() }
        return super.isAccessibilitySelectorAllowed(selector)
    }

    package override func setAccessibilityFocused(_ focused: Bool) {
        if focused { target?.takeFocus() }
    }

    package override func setAccessibilityValue(_ value: Any?) {
        target?.replaceText(with: (value as? String) ?? (value as? NSAttributedString)?.string ?? "")
    }

    package override func setAccessibilitySelectedTextRange(_ range: NSRange) { target?.select(range) }

    package override func accessibilityPerformConfirm() -> Bool { target?.confirm() ?? false }
}

package final class LoomTimePickerAccessibility: NSAccessibilityElement {
    package weak var target: LoomFieldGroupTarget?

    package init(_ target: LoomFieldGroupTarget) {
        self.target = target
        super.init()
    }

    package override func isAccessibilityElement() -> Bool { true }
    package override func isAccessibilityEnabled() -> Bool { target?.isEnabled ?? false }
    package override func accessibilityRole() -> NSAccessibility.Role? { .group }
    package override func accessibilityLabel() -> String? { target?.spokenLabel }
    package override func accessibilityValue() -> Any? { target?.spokenValue }
    package override func accessibilityChildren() -> [Any]? { target?.spokenFields }
    package override func accessibilityFrame() -> NSRect { target?.screenFrame ?? .zero }
    package override func accessibilityParent() -> Any? { target?.fieldHost }
}

package final class LoomCodeFieldAccessibility: NSAccessibilityElement {
    package weak var target: LoomFieldGroupTarget?

    package init(_ target: LoomFieldGroupTarget) {
        self.target = target
        super.init()
    }

    package override func isAccessibilityElement() -> Bool { true }
    package override func accessibilityRole() -> NSAccessibility.Role? { .group }
    package override func accessibilityLabel() -> String? { target?.spokenLabel }
    package override func accessibilityValue() -> Any? { target?.spokenValue }
    package override func accessibilityChildren() -> [Any]? { target?.spokenFields }
    package override func accessibilityFrame() -> NSRect { target?.screenFrame ?? .zero }
    package override func accessibilityParent() -> Any? { target?.fieldHost }
}

package class LoomFieldPartElement: NSAccessibilityElement {
    package weak var target: LoomFieldPartTarget?
    package let index: Int

    package init(_ target: LoomFieldPartTarget, index: Int) {
        self.target = target
        self.index = index
        super.init()
    }

    package func announceFocus() { NSAccessibility.post(element: self, notification: .focusedUIElementChanged) }

    package override func accessibilityParent() -> Any? { target?.spokenGroup }
    package override func accessibilityLabel() -> String? { target?.spokenLabel(at: index) }
    package override func accessibilityValue() -> Any? { target?.spokenValue(at: index) }
    package override func accessibilityFrame() -> NSRect { target?.screenFrame(at: index) ?? .zero }
    package override func isAccessibilityFocused() -> Bool { target?.isFocused(at: index) ?? false }
    package override func setAccessibilityFocused(_ focused: Bool) {
        if focused { target?.focus(index) }
    }
}

package final class LoomTimeFieldElement: LoomFieldPartElement {
    package override func accessibilityRole() -> NSAccessibility.Role? { .incrementor }
    package override func isAccessibilityEnabled() -> Bool { target?.isEnabled == true }
    package override func accessibilityPerformIncrement() -> Bool { target?.adjust(index, up: true) ?? false }
    package override func accessibilityPerformDecrement() -> Bool { target?.adjust(index, up: false) ?? false }
}

package final class LoomCodeCellElement: LoomFieldPartElement {
    package override func accessibilityRole() -> NSAccessibility.Role? { .textField }
}

extension NSTextField: LoomSecretTextHost {}

public enum LoomTextContentType {
    public static func apply(_ name: String, to field: NSTextField) {
        guard #available(macOS 11.0, *) else { return }
        let type: NSTextContentType?
        switch name {
        case "username": type = .username
        case "password": type = .password
        case "oneTimeCode": type = .oneTimeCode
        default: type = nil
        }
        if field.contentType != type { field.contentType = type }
    }
}

package enum LoomSecureField {
    package static func configure(_ field: NSTextField, secure: Bool) {
        let value = field.stringValue
        let enabled = field.isEnabled
        let cell: NSTextFieldCell = secure ? NSSecureTextFieldCell(textCell: value) : NSTextFieldCell(textCell: value)
        cell.isEditable = true
        cell.isSelectable = true
        cell.isEnabled = enabled
        cell.isBordered = false
        cell.drawsBackground = false
        cell.focusRingType = .none
        cell.usesSingleLineMode = true
        cell.isScrollable = true
        field.cell = cell
        if field is NSSecureTextField { field.setAccessibilitySubrole(.secureTextField) }
    }
}
