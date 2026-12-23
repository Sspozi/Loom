import Foundation
import LoomCore

public protocol LoomSecretHolder: AnyObject {
    var secretText: String { get }
    func setSecretText(_ text: String)
    func submitSecretText()
}

public final class LoomSecretField {
    public var onSubmit: ((String) -> Void)?
    public var onAttach: (() -> Void)?
    private weak var holder: LoomSecretHolder?
    private var takeFocus: (() -> Bool)?

    public init() {}

    public var isAttached: Bool { holder != nil }

    public var text: String { holder?.secretText ?? "" }

    public func set(_ text: String) { holder?.setSecretText(text) }

    public func clear() {
        guard !text.isEmpty else { return }
        set("")
    }

    public func submit() { holder?.submitSecretText() }

    @discardableResult
    public func focus() -> Bool { isAttached && takeFocus?() == true }

    func attach(_ holder: LoomSecretHolder, focus: @escaping () -> Bool) {
        self.holder = holder
        takeFocus = focus
        onAttach?()
    }

    func isAttached(_ holder: LoomSecretHolder) -> Bool { self.holder === holder }

    func detach(_ holder: LoomSecretHolder) {
        guard isAttached(holder) else { return }
        self.holder = nil
        takeFocus = nil
    }
}

protocol LoomSecretTextHost: LoomHost, LoomFocusTarget {
    var stringValue: String { get set }
}

final class LoomFieldSecretInput: LoomSecretHolder {
    let field: LoomSecretTextHost
    private let submit: (String) -> Void

    init(field: LoomSecretTextHost, submit: @escaping (String) -> Void) {
        self.field = field
        self.submit = submit
    }

    var secretText: String { field.stringValue }

    func setSecretText(_ text: String) { field.stringValue = text }

    func submitSecretText() { submit(field.stringValue) }
}

enum LoomSecretText {
    static func change(_ name: String, in root: Element, stored: @autoclosure () -> Bool, reshape: (Element) -> Void) -> Bool {
        guard !name.isEmpty, stored() else { return false }
        var isShown = false
        func refresh(_ e: Element) {
            guard e.kind == .text, e.style.secretText == name else { return }
            e.textStamp = .max
            reshape(e)
            isShown = true
        }
        refresh(root)
        root.forEachDescendant(refresh)
        return isShown
    }
}
