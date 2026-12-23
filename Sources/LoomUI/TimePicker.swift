import AppKit
import LoomCore
@_exported import struct LoomCore.LoomTimeValue

extension LoomView {
    public var focusesKeyField: Bool {
        guard let responder = window?.firstResponder as? LoomKeyFieldResponder else { return false }
        return responder.view === self
    }

    public static let keyFieldKeyCodes: [UInt16] = [48, 123, 124]

    public func keyFieldTakes(_ keyCode: UInt16) -> Bool {
        LoomView.keyFieldKeyCodes.contains(keyCode) && focusesKeyField
    }

    var timePickerNames: TimePickerLayer.Names {
        func text(_ key: String, _ fallback: String) -> String {
            let s = runtime.environment?.localized(key) ?? key
            return s == key ? fallback : s
        }
        return TimePickerLayer.Names(time: text("VoiceOver.Common.Time", "Time"), units: [text("VoiceOver.Common.Hours", "Hours"), text("VoiceOver.Common.Minutes", "Minutes"), text("VoiceOver.Common.Seconds", "Seconds")])
    }

    func timePicker(at p: CGPoint) -> TimePickerLayer? {
        guard renderer.timePickersCount > 0, let e = hit(runtime.root, p, { $0.kind == .timePicker })?.0 else { return nil }
        return e.renderObject as? TimePickerLayer
    }

    func keyFieldResponder(_ e: Element) -> NSResponder? {
        if e.kind == .timePicker, let layer = e.renderObject as? TimePickerLayer {
            layer.view = self
            return layer.responder
        }
        if e.kind == .codeField, let layer = e.renderObject as? CodeFieldLayer {
            layer.view = self
            return layer.responder
        }
        if e.kind == .keyEntry, let layer = e.renderObject as? KeyEntryLayer {
            layer.view = self
            return layer.responder
        }
        return nil
    }

    func keyEntryCursor(at p: CGPoint) -> NSCursor? {
        keyEntry(at: p) != nil ? .iBeam : nil
    }

    func resignKeyFieldFocus() {
        guard let window, let responder = window.firstResponder as? LoomKeyFieldResponder, responder.view === self else { return }
        window.makeFirstResponder(nil)
    }

    func timePickerMouseDown(_ p: CGPoint) -> Bool {
        guard let layer = timePicker(at: p) else { return false }
        layer.view = self
        if layer.isEnabled, let index = layer.field(at: layer.convert(p, from: content)) { layer.focus(index) }
        return true
    }

    func timePickerChanged(_ picker: TimePickerLayer, _ e: Element, _ time: LoomTimeValue) {
        if !editedKeyFields.contains(where: { $0 === picker }) { editedKeyFields.append(picker) }
        nativeChanged(e, time.value)
    }

    func resyncEditedKeyFields() {
        let edited = editedKeyFields
        editedKeyFields.removeAll()
        for field in edited {
            if let e = field.owner { field.configure(e, theme: renderer.theme) }
        }
    }

    func screenRect(_ rect: CGRect, in layer: CALayer) -> CGRect {
        guard let window else { return .zero }
        return window.convertToScreen(convert(content.convert(rect, from: layer), to: nil))
    }
}

protocol LoomKeyFieldLayer: AnyObject {
    var view: LoomView? { get }
    var owner: Element? { get }
    var acceptsFocus: Bool { get }
    func becameFocused() -> Bool
    func resignedFocus()
    func keyDown(_ event: NSEvent) -> Bool
}

extension LoomKeyFieldLayer {
    var isBusy: Bool {
        guard let view, let owner else { return false }
        return view.isBusy(owner)
    }
}

class LoomKeyFieldResponder: NSResponder {
    weak var field: LoomKeyFieldLayer?
    var view: LoomView? { field?.view }

    override var nextResponder: NSResponder? {
        get { view }
        set {}
    }

    override var acceptsFirstResponder: Bool { field?.acceptsFocus == true && view?.isPassivePreview != true }

    override func becomeFirstResponder() -> Bool {
        acceptsFirstResponder && field?.becameFocused() == true
    }

    override func resignFirstResponder() -> Bool {
        field?.resignedFocus()
        return true
    }

    override func keyDown(with event: NSEvent) {
        if field?.keyDown(event) != true { super.keyDown(with: event) }
    }
}

extension KeyEntryLayer: LoomKeyFieldLayer {
    func keyDown(_ event: NSEvent) -> Bool {
        switch state.key(event.keyCode, shift: event.modifierFlags.contains(.shift), busy: isBusy) {
        case let .moveFocus(forward): moveFocus(forward: forward)
        case let .send(record): send(record)
        case .interpret: responder.interpretKeyEvents([event])
        case .ignored: break
        }
        return true
    }
}

final class LoomKeyEntryResponder: LoomKeyFieldResponder {
    private var entry: KeyEntryLayer? { field as? KeyEntryLayer }

    override func insertText(_ insertString: Any) {
        guard let entry else { return }
        entry.send(entry.state.insert((insertString as? NSAttributedString)?.string ?? (insertString as? String) ?? "", busy: entry.isBusy))
    }

    override func doCommand(by selector: Selector) {
        guard let entry else { return }
        if !entry.perform(entry.state.action(for: NSStringFromSelector(selector), busy: entry.isBusy)) { nextResponder?.doCommand(by: selector) }
    }

    override func selectAll(_ sender: Any?) {
        guard let entry else { return }
        entry.send(entry.state.selectAll(busy: entry.isBusy))
    }

    @objc func copy(_ sender: Any?) {
        guard let selected = entry?.state.entry.selected, !selected.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(selected, forType: .string)
    }

    @objc func cut(_ sender: Any?) {
        guard let entry, let record = entry.state.cut(busy: entry.isBusy) else { return }
        copy(sender)
        entry.send(record)
    }

    @objc func paste(_ sender: Any?) {
        guard let entry else { return }
        entry.send(entry.state.paste(busy: entry.isBusy) { NSPasteboard.general.string(forType: .string) })
    }

    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let entry else { return false }
        return entry.state.validates(item.action.map(NSStringFromSelector), busy: entry.isBusy) { NSPasteboard.general.string(forType: .string) != nil }
    }
}

final class LoomKeyEntryAccessibility: NSAccessibilityElement {
    weak var entry: KeyEntryLayer?

    init(entry: KeyEntryLayer) {
        self.entry = entry
        super.init()
    }

    private var state: LoomKeyEntryState { entry?.state ?? LoomKeyEntryState() }

    func post(_ change: LoomKeyEntryState.Change) {
        if change.text { NSAccessibility.post(element: self, notification: .valueChanged) }
        if change.text || change.selection { NSAccessibility.post(element: self, notification: .selectedTextChanged) }
    }

    override func accessibilityParent() -> Any? { entry?.view }
    override func accessibilityFrame() -> NSRect { entry?.screenFrame ?? .zero }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .textField }
    override func accessibilityLabel() -> String? { state.accessibilityLabel }
    override func accessibilityValue() -> Any? { state.entry.text }
    override func accessibilityValueDescription() -> String? { state.accessibilityValueDescription }
    override func isAccessibilityEnabled() -> Bool { entry?.state.locked == false }
    override func isAccessibilityFocused() -> Bool { entry?.isFocused ?? false }
    override func accessibilityNumberOfCharacters() -> Int { state.fullRange.length }
    override func accessibilityInsertionPointLineNumber() -> Int { 0 }
    override func accessibilitySelectedTextRange() -> NSRange { state.selectedRange }
    override func accessibilitySelectedText() -> String? { entry?.state.entry.selected }
    override func accessibilityVisibleCharacterRange() -> NSRange { state.fullRange }
    override func accessibilityString(for range: NSRange) -> String? { state.string(in: range) }
    override func accessibilityLine(for index: Int) -> Int { 0 }
    override func accessibilityRange(forLine line: Int) -> NSRange { state.fullRange }

    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        if selector == #selector(setAccessibilityValue(_:)) || selector == #selector(setAccessibilitySelectedTextRange(_:)) { return isAccessibilityEnabled() }
        return super.isAccessibilitySelectorAllowed(selector)
    }

    override func setAccessibilityFocused(_ focused: Bool) {
        guard focused, let entry, !entry.isFocused, entry.responder.acceptsFirstResponder else { return }
        entry.view?.window?.makeFirstResponder(entry.responder)
    }

    override func setAccessibilityValue(_ value: Any?) {
        guard let entry else { return }
        entry.send(entry.state.set((value as? String) ?? (value as? NSAttributedString)?.string ?? "", busy: entry.isBusy))
    }

    override func setAccessibilitySelectedTextRange(_ range: NSRange) {
        guard let entry else { return }
        entry.send(entry.state.select(range, busy: entry.isBusy))
    }

    override func accessibilityPerformConfirm() -> Bool {
        guard let entry, entry.state.accepts(busy: entry.isBusy) else { return false }
        entry.submit()
        return true
    }
}

final class TimePickerLayer: LoomLayer, LoomKeyFieldLayer {
    struct Style: Equatable {
        var text: CGColor
        var separator: CGColor
        var accent: CGColor
        var selected: CGColor

        init(_ theme: LoomTheme) {
            text = theme.color(nil, default: "text")
            separator = theme.color(nil, default: "secondary")
            accent = theme.color(nil, default: "accent")
            selected = theme.color(nil, default: "accentText")
        }
    }

    struct Names {
        var time: String
        var units: [String]
    }

    static let font = LoomFont.systemFont(ofSize: 13)

    weak var view: LoomView?
    private var input: LoomKeyFieldResponder?
    var responder: LoomKeyFieldResponder {
        if let input { return input }
        let responder = LoomKeyFieldResponder()
        responder.field = self
        input = responder
        return responder
    }
    private(set) var palette = Style(.light)
    var names: Names { view?.timePickerNames ?? Names(time: "Time", units: ["Hours", "Minutes", "Seconds"]) }
    private(set) var label = ""
    private(set) var isEnabled = true
    private var state = LoomTimePickerState()
    private var layout: LoomTimePickerLayout?
    private(set) var fieldLayers: [LoomTimeTextLayer] = []
    private(set) var separators = [LoomTimeTextLayer(), LoomTimeTextLayer()]
    private var fieldElements: [LoomTimeFieldElement] = []
    private var group: LoomTimePickerAccessibility?
    var accessibilityGroup: LoomTimePickerAccessibility {
        if let group { return group }
        let group = LoomTimePickerAccessibility(picker: self)
        self.group = group
        return group
    }

    var time: LoomTimeValue { state.time }
    var focusedField: Int? { state.focusedField }

    override init() {
        super.init()
        for s in separators { addSublayer(s) }
    }

    override init(layer: Any) { super.init(layer: layer) }

    required init?(coder: NSCoder) { fatalError() }

    override var contentsScale: CGFloat {
        didSet { if contentsScale != oldValue { setNeedsLayout() } }
    }

    func reset() {
        if isFocused { view?.window?.makeFirstResponder(nil) }
        state.end()
        input?.field = nil
        input = nil
        group?.picker = nil
        group = nil
        for field in fieldElements { field.picker = nil }
        fieldElements.removeAll()
    }

    override func configure(_ e: Element, theme: LoomTheme) {
        let palette = Style(theme)
        let paletteChanged = palette != self.palette
        self.palette = palette
        label = e.style.accessibilityLabel
        let enabled = !e.style.disabled
        if enabled != isEnabled {
            isEnabled = enabled
            if !enabled, isFocused { view?.window?.makeFirstResponder(nil) }
        }
        if state.show(LoomTimeValue(e.style.markers)) || fieldLayers.isEmpty {
            showTime()
        } else if paletteChanged {
            redraw()
        }
    }

    private func showTime() {
        if fieldLayers.count != time.fields.count { rebuildFields() }
        redraw()
    }

    private func rebuildFields() {
        let count = time.fields.count
        while fieldLayers.count > count { fieldLayers.removeLast().removeFromSuperlayer() }
        while fieldLayers.count < count {
            let l = LoomTimeTextLayer()
            l.radius = 4
            l.inset = CGSize(width: 6, height: 4)
            l.centered = true
            addSublayer(l)
            fieldLayers.append(l)
        }
        while fieldElements.count > count { fieldElements.removeLast().picker = nil }
        separators[1].isHidden = count < 3
    }

    var fieldAccessibilityElements: [LoomTimeFieldElement] {
        while fieldElements.count < fieldLayers.count {
            fieldElements.append(LoomTimeFieldElement(picker: self, index: fieldElements.count))
        }
        return fieldElements
    }

    var isFocused: Bool { input != nil && view?.window?.firstResponder === input }

    private func redraw() {
        let scale = max(1, contentsScale)
        let focused = isFocused || becoming ? focusedField : nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, (l, digits)) in zip(fieldLayers, time.digits).enumerated() {
            l.configure(string: digits, color: focused == i ? palette.selected : palette.text, fill: focused == i ? palette.accent : nil, scale: scale)
        }
        for s in separators {
            s.configure(string: ":", color: palette.separator, fill: nil, scale: scale)
        }
        layoutFields()
        for layer in fieldLayers { layer.displayIfNeeded() }
        for layer in separators { layer.displayIfNeeded() }
        CATransaction.commit()
    }

    override func layoutSublayers() {
        super.layoutSublayers()
        if let last = fieldLayers.last, sublayers?.last !== last {
            for l in separators + fieldLayers { addSublayer(l) }
        }
        if fieldLayers.first?.contentsScale != max(1, contentsScale) {
            redraw()
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layoutFields()
        CATransaction.commit()
    }

    private func layoutFields() {
        layout = LoomTimePickerLayout(size: bounds.size, fields: fieldLayers.map { $0.measure() }, separator: separators[0].measure())
        guard let layout else { return }
        for (l, frame) in zip(fieldLayers + separators, layout.fields + layout.separators) { l.frame = frame }
    }

    func field(at point: CGPoint) -> Int? { layout?.field(at: point) }

    func focus(_ index: Int) {
        guard responder.acceptsFirstResponder, fieldLayers.indices.contains(index) else { return }
        if isFocused {
            guard state.select(index) else { return }
            redraw()
            NSAccessibility.post(element: fieldAccessibilityElements[index], notification: .focusedUIElementChanged)
        } else {
            state.aim(at: index)
            if view?.window?.makeFirstResponder(responder) != true { state.aim(at: nil) }
        }
    }

    private var becoming = false

    func becameFocused() -> Bool {
        guard isEnabled else { return false }
        state.begin()
        becoming = true
        redraw()
        becoming = false
        return true
    }

    func resignedFocus() {
        state.end()
        redraw()
    }

    var acceptsFocus: Bool { isEnabled }

    func keyDown(_ event: NSEvent) -> Bool {
        guard isEnabled else { return true }
        switch LoomTimePickerState.key(event.keyCode, shift: event.modifierFlags.contains(.shift), busy: isBusy) {
        case let .digit(digit): type(digit)
        case let .move(right): focus(state.neighbor(right: right))
        case .leave:
            view?.focus(nil)
            view?.window?.makeFirstResponder(view?.acceptsFocus == true ? view : nil)
        case .ignored: break
        }
        return true
    }

    func type(_ digit: Int) {
        guard let entry = state.type(digit) else { return }
        if entry.advances { focus(state.neighbor(right: true)) }
        apply(entry.time)
    }

    func apply(_ value: LoomTimeValue) {
        state.apply(value)
        showTime()
        if let view, let e = owner { view.timePickerChanged(self, e, value) }
    }

    func adjust(_ index: Int, up: Bool) -> Bool {
        guard isEnabled, !isBusy, let value = state.adjust(index, up: up) else { return false }
        apply(value)
        return true
    }

    var accessibilityTimeValue: String { time.digits.joined(separator: ":") }

    func isFieldFocused(_ index: Int) -> Bool { isFocused && focusedField == index }

    func fieldFrame(_ index: Int) -> CGRect {
        guard index < fieldLayers.count, let view else { return .zero }
        return view.screenRect(fieldLayers[index].frame, in: self)
    }

    var screenFrame: CGRect {
        view?.screenRect(bounds, in: self) ?? .zero
    }
}

final class LoomTimePickerAccessibility: NSAccessibilityElement {
    weak var picker: TimePickerLayer?

    init(picker: TimePickerLayer) {
        self.picker = picker
        super.init()
    }

    override func isAccessibilityElement() -> Bool { true }
    override func isAccessibilityEnabled() -> Bool { picker?.isEnabled ?? false }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? {
        guard let picker else { return nil }
        return picker.label.isEmpty ? picker.names.time : picker.label
    }
    override func accessibilityValue() -> Any? { picker?.accessibilityTimeValue }
    override func accessibilityChildren() -> [Any]? { picker?.fieldAccessibilityElements }
    override func accessibilityFrame() -> NSRect { picker?.screenFrame ?? .zero }
    override func accessibilityParent() -> Any? { picker?.view }
}

final class LoomTimeFieldElement: NSAccessibilityElement {
    weak var picker: TimePickerLayer?
    let index: Int

    init(picker: TimePickerLayer, index: Int) {
        self.picker = picker
        self.index = index
        super.init()
    }

    override func accessibilityParent() -> Any? { picker?.accessibilityGroup }
    override func accessibilityRole() -> NSAccessibility.Role? { .incrementor }
    override func isAccessibilityEnabled() -> Bool { picker?.isEnabled == true }
    override func accessibilityLabel() -> String? {
        guard let names = picker?.names.units, index < names.count else { return nil }
        return names[index]
    }
    override func accessibilityValue() -> Any? {
        guard let p = picker, index < p.time.fields.count else { return nil }
        return "\(p.time.fields[index])"
    }
    override func accessibilityFrame() -> NSRect { picker?.fieldFrame(index) ?? .zero }
    override func isAccessibilityFocused() -> Bool { picker?.isFieldFocused(index) ?? false }
    override func setAccessibilityFocused(_ focused: Bool) {
        if focused { picker?.focus(index) }
    }
    override func accessibilityPerformIncrement() -> Bool {
        picker?.adjust(index, up: true) ?? false
    }
    override func accessibilityPerformDecrement() -> Bool {
        picker?.adjust(index, up: false) ?? false
    }
}

final class LoomTimeTextLayer: CALayer {
    private(set) var string = ""
    private(set) var color: CGColor = .black
    private(set) var fill: CGColor?
    var radius: CGFloat = 0
    var inset: CGSize = .zero
    var centered = false
    var font: LoomFont = TimePickerLayer.font

    override init() {
        super.init()
        needsDisplayOnBoundsChange = true
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func action(forKey event: String) -> CAAction? { nil }

    func configure(string: String, color: CGColor, fill: CGColor?, scale: CGFloat) {
        guard string != self.string || color != self.color || fill != self.fill || scale != contentsScale else { return }
        self.string = string
        self.color = color
        self.fill = fill
        contentsScale = scale
        setNeedsDisplay()
    }

    private struct Metrics {
        let line: CTLine
        let width: CGFloat
        let size: CGSize
        let baseline: CGFloat
    }

    private var cached: (String, Metrics)?

    private func metrics() -> Metrics {
        if let (s, m) = cached, s == string { return m }
        let font = self.font
        let line = LoomCoreTextBackend.line(string, font: font, fromContext: true)
        let width = LoomTypesetter.lineWidth(line)
        let lineHeight = floor(font.ascender - font.descender)
        let spacing = floor(lineHeight * 0.12)
        let m = Metrics(line: line, width: width, size: CGSize(width: ceil(width), height: ceil(lineHeight + spacing)), baseline: floor(lineHeight - spacing * 2) + LoomTextBaseline.lift(font, lineHeight: lineHeight, spacing: spacing))
        cached = (string, m)
        return m
    }

    func measure() -> CGSize {
        let s = metrics().size
        return CGSize(width: s.width + inset.width, height: s.height + inset.height)
    }

    override func draw(in ctx: CGContext) {
        let m = metrics()
        if !contentsAreFlipped() {
            ctx.translateBy(x: 0, y: bounds.height)
            ctx.scaleBy(x: 1, y: -1)
        }
        if let fill {
            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.clip()
            ctx.setFillColor(fill)
            ctx.fill(bounds)
            ctx.restoreGState()
        }
        let x = ((bounds.width - m.size.width) / 2).rounded()
        let y = ((bounds.height - m.size.height) / 2).rounded()
        let pen = centered ? (m.size.width - m.width) / 2 : 0
        ctx.setAllowsFontSubpixelPositioning(true)
        ctx.setShouldSubpixelPositionFonts(true)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setAllowsFontSmoothing(contentsScale == 1)
        ctx.setShouldSmoothFonts(contentsScale == 1)
        ctx.setFillColor(color)
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = CGPoint(x: x + pen, y: y + m.baseline)
        CTLineDraw(m.line, ctx)
    }
}

final class LoomCodeCell {
    private static let font: LoomFont = {
        if #available(macOS 10.15, *) { return .monospacedSystemFont(ofSize: 24, weight: .medium) }
        return LoomFont.named("Menlo-Regular", size: 24) ?? .systemFont(ofSize: 24)
    }()

    let layer = CALayer()
    private var text: LoomTimeTextLayer?

    init() {
        layer.anchorPoint = .zero
        layer.cornerRadius = 10
        if #available(macOS 10.15, *) { layer.cornerCurve = .continuous }
        layer.masksToBounds = true
        layer.borderWidth = 1
        layer.delegate = LoomActionlessDelegate.shared
    }

    func place(in frame: CGRect, scale: CGFloat) {
        layer.bounds = CGRect(origin: .zero, size: frame.size)
        layer.position = frame.origin
        if let text { place(text, in: LoomCodeDigitMotion(size: text.measure(), scale: scale).frame) }
    }

    private func place(_ text: LoomTimeTextLayer, in frame: CGRect) {
        text.bounds = CGRect(origin: .zero, size: frame.size)
        text.position = frame.origin
    }

    func paint(_ digit: Int?, fill: CGColor, border: CGColor, color: CGColor, scale: CGFloat) {
        layer.backgroundColor = fill
        layer.borderColor = border
        if let text, let digit { text.configure(string: "\(digit)", color: color, fill: nil, scale: scale) }
    }

    func show(_ digit: Int?, color: CGColor, scale: CGFloat, animated: Bool) {
        if let old = text {
            text = nil
            if animated { leave(old, scale: scale) } else { old.removeFromSuperlayer() }
        }
        guard let digit else { return }
        let next = LoomTimeTextLayer()
        next.font = Self.font
        next.anchorPoint = .zero
        next.configure(string: "\(digit)", color: color, fill: nil, scale: scale)
        let motion = LoomCodeDigitMotion(size: next.measure(), scale: scale)
        place(next, in: motion.frame)
        layer.addSublayer(next)
        text = next
        if animated { appear(next, motion) }
    }

    private func appear(_ text: LoomTimeTextLayer, _ motion: LoomCodeDigitMotion) {
        let ease = LoomCodeDigitMotion.ease
        text.add(ease.animation(keyPath: "opacity", from: 0, to: 1), forKey: "opacity")
        text.add(ease.animation(keyPath: "position", from: NSValue(point: motion.start), to: NSValue(point: motion.frame.origin)), forKey: "position")
        let spring = LoomCodeDigitMotion.spring.animation(keyPath: "transform", from: NSValue(caTransform3D: CATransform3D(motion.small)), to: NSValue(caTransform3D: CATransform3D(motion.full)))
        spring.speed = LoomCodeDigitMotion.springSpeed(settling: spring.duration)
        text.add(spring, forKey: "transform")
    }

    private func leave(_ text: LoomTimeTextLayer, scale: CGFloat) {
        let ease = LoomCodeDigitMotion.ease, motion = LoomCodeDigitMotion(size: text.bounds.size, scale: scale)
        let fade = ease.animation(keyPath: "opacity", from: text.presentation()?.opacity ?? text.opacity, to: 0)
        fade.delegate = LoomAnimationCompletion { [weak text] _ in text?.removeFromSuperlayer() }
        let shrink = ease.animation(keyPath: "transform", from: NSValue(caTransform3D: CATransform3D(motion.full)), to: NSValue(caTransform3D: CATransform3D(motion.gone)))
        for (key, animation) in [("opacity", fade), ("transform", shrink)] {
            animation.isRemovedOnCompletion = false
            animation.fillMode = .forwards
            text.add(animation, forKey: key)
        }
    }
}

final class LoomCodeFieldResponder: LoomKeyFieldResponder {
    @objc func paste(_ sender: Any?) {
        (field as? CodeFieldLayer)?.paste()
    }
}

extension CodeFieldLayer: LoomKeyFieldLayer {
    var cellLayers: [CALayer] { cells.map(\.layer) }

    func keyDown(_ event: NSEvent) -> Bool {
        switch LoomCodeFieldKey(event, locked: locked, busy: isBusy) {
        case let .digit(digit): type(digit)
        case .delete: delete()
        case let .move(right): move(right: right, wrap: true)
        case .submit: invoke()
        case let .leave(forward): view?.moveFocus(from: self, forward: forward)
        case .refuse:
            if let i = focusedCell, i < cells.count { shake(i) }
            NSSound.beep()
        case .ignore: break
        case .pass: return false
        }
        return true
    }

    func paste() {
        guard !locked, !isBusy, let items = NSPasteboard.general.pasteboardItems,
              let digits = LoomCodeEntry.pasted(items.map { $0.string(forType: .string) ?? "" }) else { return }
        insert(digits)
    }
}

final class LoomCodeFieldAccessibility: NSAccessibilityElement {
    weak var field: CodeFieldLayer?

    init(field: CodeFieldLayer) {
        self.field = field
        super.init()
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? {
        guard let label = field?.label, !label.isEmpty else { return nil }
        return label
    }
    override func accessibilityValue() -> Any? { field?.code }
    override func accessibilityChildren() -> [Any]? { field?.accessibilityCells }
    override func accessibilityFrame() -> NSRect { field?.screenFrame ?? .zero }
    override func accessibilityParent() -> Any? { field?.view }
}

final class LoomCodeCellElement: NSAccessibilityElement {
    weak var field: CodeFieldLayer?
    let index: Int

    init(field: CodeFieldLayer, index: Int) {
        self.field = field
        self.index = index
        super.init()
    }

    func announceFocus() { NSAccessibility.post(element: self, notification: .focusedUIElementChanged) }

    override func accessibilityParent() -> Any? { field?.accessibilityGroup }
    override func accessibilityRole() -> NSAccessibility.Role? { .textField }
    override func accessibilityLabel() -> String? {
        field?.cellName(index)
    }
    override func accessibilityValue() -> Any? { field?.cellValue(index) }
    override func accessibilityFrame() -> NSRect { field?.screenFrame(index) ?? .zero }
    override func isAccessibilityFocused() -> Bool { field?.isCellFocused(index) ?? false }
    override func setAccessibilityFocused(_ focused: Bool) {
        if focused { field?.focus(index) }
    }
}
