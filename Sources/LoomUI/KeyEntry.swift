import LoomCore

extension LoomView {
    public var focusesKeyEntry: Bool {
        guard let responder = window?.firstResponder as? LoomKeyFieldResponder else { return false }
        return responder.field is KeyEntryLayer && responder.view === self
    }

    func keyEntry(at p: CGPoint) -> KeyEntryLayer? {
        guard renderer.keyEntriesCount > 0, let e = hit(runtime.root, p, { $0.kind == .keyEntry })?.0 else { return nil }
        return e.renderObject as? KeyEntryLayer
    }

    func keyEntryMouseDown(_ event: LoomInputEvent, _ p: CGPoint) -> Bool {
        guard let entry = keyEntry(at: p) else { return false }
        entry.view = self
        let wasFocused = entry.isFocused
        if !wasFocused, window?.makeFirstResponder(entry.responder) != true { return true }
        keyEntryTracking = entry
        entry.pointer("click", event, at: entry.convert(p, from: content), wasFocused: wasFocused)
        return true
    }

    func keyEntryMouseDragged(_ event: LoomInputEvent) -> Bool {
        guard let entry = keyEntryTracking else { return false }
        if entry.isFocused { entry.pointer("drag", event, at: entry.convert(convert(event.locationInWindow, from: nil), from: content), wasFocused: true) }
        return true
    }

    func keyEntryMouseUp() -> Bool {
        guard keyEntryTracking != nil else { return false }
        keyEntryTracking = nil
        return true
    }

    func keyFieldSubmitted(_ e: Element, _ text: String) {
        if !e.style.secretField.isEmpty {
            performSecretSubmit(e, text)
            return
        }
        guard let a = e.style.onTap else { return }
        runtime.perform(action: a, on: e, arguments: [.string(text)])
    }

    func moveFocus(from entry: LoomLayer, forward: Bool) {
        if let element = focusables().first(where: { $0.renderObject === entry }) {
            focused = element
        }
        moveFocus(forward: forward)
    }
}

final class KeyEntryLayer: LoomLayer {
    weak var view: LoomView?
    let responder = LoomKeyEntryResponder()
    private(set) lazy var accessibilityEntry = LoomKeyEntryAccessibility(self)
    private(set) var state = LoomKeyEntryState()

    override init() {
        super.init()
        responder.field = self
    }

    override init(layer: Any) { super.init(layer: layer) }

    required init?(coder: NSCoder) { fatalError() }

    var acceptsFocus: Bool { true }
    var isFocused: Bool { view?.window?.firstResponder === responder }
    var text: String { state.entry.text }
    var selection: Range<Int> { state.entry.selection }

    func reset() {
        if isFocused { view?.window?.makeFirstResponder(nil) }
        if view?.keyEntryTracking === self { view?.keyEntryTracking = nil }
        state = LoomKeyEntryState()
    }

    override func configure(_ e: Element, theme: LoomTheme) {
        let change = state.show(e.style)
        if isFocused { accessibilityEntry.post(text: change.text, selection: change.selection) }
    }

    func send(_ record: Value?) {
        guard let record, let view, let e = owner else { return }
        view.nativeChanged(e, record)
    }

    func submit() {
        guard let view, let e = owner else { return }
        view.keyFieldSubmitted(e, text)
    }

    func becameFocused() -> Bool {
        send(LoomKeyEntry.focus(true))
        return true
    }

    func resignedFocus() {
        send(LoomKeyEntry.focus(false))
    }

    func pointer(_ kind: String, _ event: LoomInputEvent, at point: CGPoint, wasFocused: Bool) {
        send(state.pointer(kind, at: point, clicks: event.clickCount, shift: event.eventModifiers.contains(.shift), wasFocused: wasFocused, busy: isBusy))
    }

    func perform(_ action: LoomKeyEntryState.Action) -> Bool {
        switch action {
        case .submit: submit()
        case let .moveFocus(forward): moveFocus(forward: forward)
        case let .send(record): send(record)
        case .pass: return false
        case .ignored: break
        }
        return true
    }

    func moveFocus(forward: Bool) {
        view?.moveFocus(from: self, forward: forward)
    }

    var screenFrame: CGRect {
        view?.screenRect(bounds, in: self) ?? .zero
    }
}
