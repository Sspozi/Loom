import Foundation

package protocol LoomKeyFieldTarget: AnyObject {
    var fieldHost: LoomHost? { get }
    var isPassivePreview: Bool { get }
    var acceptsFocus: Bool { get }
    func becameFocused() -> Bool
    func resignedFocus()
    func keyDown(_ event: LoomInputEvent) -> Bool
}

package protocol LoomKeyEntryTarget: LoomKeyFieldTarget {
    var text: String { get }
    var selectedText: String { get }
    var selectedRange: NSRange { get }
    var fullRange: NSRange { get }
    var spokenLabel: String? { get }
    var spokenValue: String? { get }
    var isUnlocked: Bool { get }
    var isFocused: Bool { get }
    var screenFrame: CGRect { get }
    func string(in range: NSRange) -> String
    func insert(_ text: String)
    func perform(command: String) -> Bool
    func selectAll()
    func cut() -> (() -> Void)?
    func paste(_ text: () -> String?)
    func validates(_ command: String?, pasteboardHasText: () -> Bool) -> Bool
    func replaceText(with text: String)
    func select(_ range: NSRange)
    func takeFocus()
    func confirm() -> Bool
}

package protocol LoomPastingFieldTarget: LoomKeyFieldTarget {
    func paste(_ texts: () -> [String]?)
}

package protocol LoomFieldGroupTarget: AnyObject {
    var fieldHost: LoomHost? { get }
    var isEnabled: Bool { get }
    var spokenLabel: String? { get }
    var spokenValue: String { get }
    var spokenFields: [AnyObject] { get }
    var screenFrame: CGRect { get }
}

package protocol LoomFieldPartTarget: AnyObject {
    var spokenGroup: AnyObject { get }
    var isEnabled: Bool { get }
    func spokenLabel(at index: Int) -> String?
    func spokenValue(at index: Int) -> String?
    func screenFrame(at index: Int) -> CGRect
    func isFocused(at index: Int) -> Bool
    func focus(_ index: Int)
    func adjust(_ index: Int, up: Bool) -> Bool
}
