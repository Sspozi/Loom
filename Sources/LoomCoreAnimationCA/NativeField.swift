import AppKit
import LoomCore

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

public enum LoomFieldCommand: Equatable {
    case cancel, deleteBackward, submit

    package init?(_ selector: Selector) {
        switch selector {
        case #selector(NSResponder.cancelOperation(_:)): self = .cancel
        case #selector(NSResponder.deleteBackward(_:)): self = .deleteBackward
        case #selector(NSResponder.insertNewline(_:)): self = .submit
        default: return nil
        }
    }

    package static func keyName(_ selector: Selector) -> String? {
        switch selector {
        case #selector(NSResponder.moveUp(_:)): return "up"
        case #selector(NSResponder.moveDown(_:)): return "down"
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)): return "tab"
        case #selector(NSResponder.scrollPageUp(_:)), #selector(NSResponder.pageUp(_:)): return "pageUp"
        case #selector(NSResponder.scrollPageDown(_:)), #selector(NSResponder.pageDown(_:)): return "pageDown"
        case #selector(NSResponder.cancelOperation(_:)): return "escape"
        default: return nil
        }
    }
}
