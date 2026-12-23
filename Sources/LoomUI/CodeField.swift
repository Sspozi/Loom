import Foundation
import LoomCore

extension LoomView {
    public var focusesCodeField: Bool {
        guard let responder = window?.firstResponder as? LoomKeyFieldResponder else { return false }
        return responder.field is CodeFieldLayer && responder.view === self
    }

    var codeFieldNames: LoomCodeFieldNames { LoomCodeFieldNames { runtime.environment?.localized($0) } }

    func codeField(at p: CGPoint) -> (CodeFieldLayer, Int)? {
        guard renderer.codeFieldsCount > 0, let e = hit(runtime.root, p, { $0.kind == .codeField })?.0, let layer = e.renderObject as? CodeFieldLayer else { return nil }
        guard let index = layer.cell(at: layer.convert(p, from: content)) else { return nil }
        return (layer, index)
    }

    func codeFieldMouseDown(_ p: CGPoint) -> Bool {
        guard let (layer, index) = codeField(at: p) else { return false }
        layer.view = self
        layer.focus(index)
        return true
    }

    func codeFieldEdited(_ field: CodeFieldLayer, _ e: Element, kind: String) {
        if !editedKeyFields.contains(where: { $0 === field }) { editedKeyFields.append(field) }
        nativeChanged(e, .record(["code": .string(field.code), "kind": .string(kind)]))
    }

}

final class CodeFieldLayer: LoomLayer {
    struct Style: Equatable {
        var text: CGColor
        var locked: CGColor
        var fill: CGColor
        var accent: CGColor

        init(_ theme: LoomTheme) {
            text = theme.color(nil, default: "text")
            locked = theme.color(nil, default: "secondary")
            fill = theme.color(nil, default: "surface")
            accent = theme.color(nil, default: "accent")
        }
    }

    weak var view: LoomView?
    let responder = LoomCodeFieldResponder()
    private(set) var palette = Style(.light)
    private(set) var label = ""
    private weak var secret: LoomSecretField?

    private var entry = LoomCodeEntry()
    private(set) var locked = false
    private(set) var cells: [LoomCodeCell] = []
    private var axCells: [LoomCodeCellElement] = []
    private(set) lazy var accessibilityGroup = LoomCodeFieldAccessibility(self)

    override init() {
        super.init()
        responder.field = self
    }

    override init(layer: Any) { super.init(layer: layer) }

    required init?(coder: NSCoder) { fatalError() }

    override var contentsScale: CGFloat {
        didSet { if contentsScale != oldValue { restyle() } }
    }

    var acceptsFocus: Bool { true }
    var digits: [Int?] { entry.digits }
    var focusedCell: Int? { entry.focused }
    var code: String { entry.code }
    var isFocused: Bool { view?.window?.firstResponder === responder }
    var names: LoomCodeFieldNames { view?.codeFieldNames ?? LoomCodeFieldNames { _ in nil } }
    private var places: LoomCodeCells { LoomCodeCells(count: cells.count, in: bounds.size) }
    private var scale: CGFloat { max(1, contentsScale) }

    func reset() {
        if isFocused { view?.window?.makeFirstResponder(nil) }
        secret?.detach(self)
        secret = nil
        LoomLayerTransaction.still { cells.forEach { $0.layer.removeFromSuperlayer() } }
        cells = []
        entry = LoomCodeEntry()
        axCells = []
        locked = false
        label = ""
    }

    override func configure(_ e: Element, theme: LoomTheme) {
        let palette = Style(theme)
        if palette != self.palette {
            self.palette = palette
            restyle()
        }
        label = e.style.accessibilityLabel
        let code = e.style.secretField.isEmpty ? e.style.text : self.code
        configure(count: max(1, e.style.columns), locked: e.style.disabled, code: code, animated: !digits.isEmpty)
        let name = e.style.secretField
        if !name.isEmpty, let view {
            let field = view.secretField(name)
            if field !== secret || !field.isAttached(self) {
                secret = field
                field.attach(self)
            }
        }
    }

    func configure(count: Int, locked: Bool, code: String, animated: Bool) {
        LoomLayerTransaction.still {
            if count != digits.count {
                rebuild(count)
                layoutCells()
            }
            if locked != self.locked {
                self.locked = locked
                restyle()
            }
            if code != self.code { apply(code: code, animated: animated) }
        }
    }

    private func rebuild(_ count: Int) {
        while cells.count > count { cells.removeLast().layer.removeFromSuperlayer() }
        while cells.count < count {
            let cell = LoomCodeCell()
            addSublayer(cell.layer)
            cells.append(cell)
        }
        entry.resize(to: count)
        axCells = (0..<count).map { LoomCodeCellElement(self, index: $0) }
        restyle()
        setNeedsLayout()
    }

    private func apply(code: String, animated: Bool) {
        let incoming = LoomCodeEntry.digits(in: code)
        for i in digits.indices {
            set(i, i < incoming.count ? incoming[i] : nil, animated: animated)
        }
        if entry.focused != nil { entry.focused = entry.restingFocus }
        restyle()
    }

    private func restyle() {
        let outlined = entry.outlined(isFocused: isFocused || becoming, locked: locked)
        LoomLayerTransaction.still {
            for (i, cell) in cells.enumerated() {
                cell.paint(digits[i], fill: palette.fill, border: outlined == i ? palette.accent : .clear, color: digitColor, scale: scale)
            }
        }
    }

    private var digitColor: CGColor { locked ? palette.locked : palette.text }

    func cellFrame(_ i: Int) -> CGRect { places.frame(i) }

    override func layoutSublayers() {
        super.layoutSublayers()
        if let last = cells.last, sublayers?.last !== last.layer {
            for cell in cells { addSublayer(cell.layer) }
        }
        layoutCells()
    }

    private func layoutCells() {
        LoomLayerTransaction.still {
            let places = self.places
            for (i, cell) in cells.enumerated() { cell.place(in: places.frame(i), scale: scale) }
        }
    }

    private func set(_ i: Int, _ digit: Int?, animated: Bool) {
        guard entry.set(digit, at: i) else { return }
        cells[i].show(digit, color: digitColor, scale: scale, animated: animated)
    }

    func cell(at point: CGPoint) -> Int? {
        places.index(at: point)
    }

    func focus(_ index: Int) {
        guard cells.indices.contains(index), responder.acceptsFirstResponder else { return }
        if isFocused {
            guard focusedCell != index else { return }
            entry.focused = index
            restyle()
            axCells[index].announceFocus()
        } else {
            entry.focused = index
            if view?.window?.makeFirstResponder(responder) != true { entry.focused = nil }
        }
    }

    private var becoming = false

    func becameFocused() -> Bool {
        if entry.focused == nil { entry.focused = entry.restingFocus }
        becoming = true
        restyle()
        becoming = false
        return true
    }

    func resignedFocus() {
        entry.focused = nil
        restyle()
    }

    private func edited(_ kind: String) {
        if let view, let e = owner { view.codeFieldEdited(self, e, kind: kind) }
    }

    private func submit() {
        if let view, let e = owner { view.keyFieldSubmitted(e, code) }
    }

    func type(_ digit: Int) {
        guard let i = focusedCell, i < digits.count else { return }
        set(i, digit, animated: true)
        edited("type")
        advance(from: i)
    }

    func delete() {
        guard let i = focusedCell, i < digits.count else { return }
        let had = digits[i] != nil
        set(i, nil, animated: true)
        if had { edited("delete") }
        if i > 0 { focus(i - 1) }
    }

    private func advance(from i: Int) {
        let next = entry.advance(from: i)
        if let index = next.focus { focus(index) }
        if next.submits { submit() }
    }

    func move(right: Bool, wrap: Bool) {
        guard let next = entry.move(right: right) else { return }
        focus(next.focus)
        if next.submits { submit() }
    }

    func invoke() {
        guard !locked else { return }
        if entry.isComplete {
            submit()
        } else {
            focusAndShakeEmpty()
        }
    }

    func shake(_ index: Int) { LoomView.addShake(to: cells[index].layer) }

    func focusAndShakeEmpty() {
        guard let i = entry.firstEmpty else { return }
        focus(i)
        shake(i)
    }

    func setSecretText(_ text: String) {
        configure(count: digits.count, locked: locked, code: text, animated: true)
    }

    func insert(_ values: [Int]) {
        guard values.count == digits.count, !locked else { return }
        for (i, v) in values.enumerated() { set(i, v, animated: true) }
        edited("paste")
        focus(digits.count - 1)
        submit()
    }

    func isCellFocused(_ index: Int) -> Bool { isFocused && focusedCell == index }

    func screenFrame(_ index: Int) -> CGRect {
        guard index < cells.count, let view else { return .zero }
        return view.screenRect(cellFrame(index), in: self)
    }

    var screenFrame: CGRect {
        view?.screenRect(bounds, in: self) ?? .zero
    }

    func cellValue(_ index: Int) -> String { entry.text(at: index) }

    func cellName(_ index: Int) -> String { names.cell(index, of: digits.count) }

    var accessibilityCells: [LoomCodeCellElement] { axCells }
}
