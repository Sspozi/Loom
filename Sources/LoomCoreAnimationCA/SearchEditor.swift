import AppKit
import LoomCore

open class LoomSearchEditor: NSObject, NSTextViewDelegate, LoomSlotField {
    package struct Setup {
        let frame: CGRect
        let font: LoomFont
        let ink: CGColor
        let title: String
        let hidden: Bool

        package init(frame: CGRect, font: LoomFont, ink: CGColor, title: String, hidden: Bool) {
            self.frame = frame
            self.font = font
            self.ink = ink
            self.title = title
            self.hidden = hidden
        }
    }

    public var onScroll: ((NSEvent) -> Void)?
    public var onCommand: ((Selector) -> Bool)?
    public var clearAccessibilityLabel: String?
    public let layer = CALayer()
    public private(set) weak var host: NSView?
    public private(set) lazy var holder = CALayer()
    public private(set) lazy var icon = CALayer()
    public private(set) lazy var placeholder = CALayer()
    public private(set) lazy var clear = CALayer()
    public private(set) lazy var spinner = CALayer()
    public private(set) var scroll: NSClipView?
    public private(set) var input: NSTextView?
    package private(set) lazy var accessibilityField = LoomSearchAccessibility(field: self)
    package private(set) lazy var clearElement = LoomSearchClearElement(field: self)

    package let editorOnly: Bool
    package weak var presentation: NSView?
    package var setup: (() -> Setup)?
    package var bidi: ((NSTextStorage, NSRange) -> (rightToLeft: Bool, neighbor: (_ index: Int, _ right: Bool) -> Int?)?)?
    package var pressedClear: Bool?
    package var selectionAnchor: Int?
    private var installed = false
    private let editor = LoomSingleLineEditor()
    private var measured: (string: String, size: CGSize)?

    public var frame: CGRect {
        didSet { if frame != oldValue { frameChanged(from: oldValue) } }
    }

    public var bounds: CGRect { CGRect(origin: .zero, size: frame.size) }
    public var window: NSWindow? { presentation?.window ?? host?.window ?? scroll?.window }
    public var textInput: NSTextView { makeInput() }
    public var text: String { input?.string ?? "" }

    public var isEnabled = true {
        didSet {
            guard isEnabled != oldValue else { return }
            input?.isEditable = isEnabled
            input?.isSelectable = isEnabled
            if !isEnabled {
                pressedClear = nil
                resignInput()
            }
        }
    }

    package init(frame: CGRect, editorOnly: Bool) {
        self.frame = frame
        self.editorOnly = editorOnly
        super.init()
        guard !editorOnly else { return }
        layer.actions = Self.layerActions
        layer.anchorPoint = .zero
        layer.bounds = bounds
        layer.masksToBounds = true
        layer.edgeAntialiasingMask = []
        layer.loomContinuousCorners = true
        for l in [holder, icon, placeholder, clear, spinner] {
            l.actions = Self.noActions
            l.anchorPoint = .zero
            l.edgeAntialiasingMask = []
            l.masksToBounds = true
        }
        holder.addSublayer(placeholder)
        holder.addSublayer(icon)
        layer.addSublayer(holder)
        layer.addSublayer(clear)
        layer.addSublayer(spinner)
        spinner.isHidden = true
        clear.isHidden = true
        clear.opacity = 0
    }

    private static let noActions: [String: CAAction] = ["position": NSNull(), "bounds": NSNull(), "opacity": NSNull(), "contents": NSNull(), "hidden": NSNull(), "backgroundColor": NSNull()]
    private static let layerActions: [String: CAAction] = noActions.merging(["cornerRadius": NSNull(), "borderWidth": NSNull(), "borderColor": NSNull(), "sublayers": NSNull(), "onOrderIn": NSNull(), "onOrderOut": NSNull()]) { $1 }

    open var inputFrame: CGRect { .zero }
    open var accessibilityShowsField: Bool { scroll?.isHidden != false }
    open var showsClearForAccessibility: Bool { false }
    open var clearScreenFrame: CGRect { .zero }
    open var screenFrame: CGRect { .zero }
    open var accessibleText: String { text }
    open var accessibleTitle: String { "" }
    open func frameChanged(from old: CGRect) {}
    open func backingPropertiesChanged() {}
    open func editorFocused(_ focused: Bool) {}
    open func editorEditing(_ began: Bool) {}
    open func editorChanged() {}
    open func editorMoved() {}
    open func editorCancelled() {}
    open func editorHandles(_ command: Selector) -> Bool { false }
    open func editorAccepts(_ replacement: String?, in range: NSRange, isEmpty: Bool) -> Bool { true }
    open func editorLeaves(for window: LoomHostWindow?) {}
    open func requestCancel() {}
    open func mouseDown(at p: CGPoint) {}
    open func mouseUp(at p: CGPoint) {}
    open func accessibilityPress() -> Bool { false }
    open func accessibilityFocusChanged(_ focused: Bool) {}
    open func accessibilitySetValue(_ value: Any?) {}

    public lazy var slot: LoomLayerSlot = {
        let slot = LoomLayerSlot(interactive: true)
        slot.view.frame = frame
        frame.origin = .zero
        slot.view.layerContentsRedrawPolicy = .never
        slot.onResize = { [weak self] size in self?.frame.size = size }
        slot.bind(self)
        install(in: slot.view)
        return slot
    }()

    public func install(in view: NSView) {
        precondition(!editorOnly)
        host = view
        installed = true
        view.wantsLayer = true
        view.layer?.addSublayer(layer)
        clearElement.setAccessibilityParent(view)
        _ = makeInput()
        placeParts()
    }

    package func attach(to superlayer: CALayer, in view: NSView) {
        guard host !== view || installed || layer.superlayer !== superlayer || superlayer.sublayers?.last !== layer else { return }
        host = view
        installed = false
        if layer.superlayer !== superlayer || superlayer.sublayers?.last !== layer { superlayer.addSublayer(layer) }
        placeParts()
    }

    public func detach() {
        layer.removeFromSuperlayer()
        if installed { scroll?.removeFromSuperview() }
        host = nil
    }

    package func placeParts() {
        guard !editorOnly else { return }
        let origin = installed ? frame.origin : .zero
        if layer.position != origin {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.position = origin
            CATransaction.commit()
        }
        layoutInput()
    }

    public func hostRect(_ rect: CGRect) -> CGRect {
        rect.offsetBy(dx: frame.minX, dy: frame.minY)
    }

    package func makeInput() -> NSTextView {
        if let input { return input }
        guard let setup = setup?() else { preconditionFailure("search field has no setup") }
        let scroll = NSClipView(frame: setup.frame)
        scroll.drawsBackground = false
        let input = LoomSingleLineEditor.make()
        input.frame = CGRect(origin: .zero, size: scroll.frame.size)
        input.wantsLayer = true
        input.font = setup.font
        scroll.documentView = input
        color(input, setup.ink)
        input.delegate = self
        editor.onBecome = { [weak self] in self?.editorFocused(true) }
        editor.onResign = { [weak self] in self?.editorFocused(false) }
        input.setAccessibilityRole(.textField)
        input.setAccessibilitySubrole(.searchField)
        title(input, setup.title)
        scroll.isHidden = setup.hidden
        if !editorOnly {
            editor.onBackingChange = { [weak self] in self?.backingPropertiesChanged() }
            editor.onWindowWillChange = { [weak self] next in self?.editorLeaves(for: next) }
            if installed { host?.addSubview(scroll) }
        }
        editor.bind(input)
        self.scroll = scroll
        self.input = input
        layoutInput()
        return input
    }

    private func color(_ input: NSTextView, _ ink: CGColor) {
        input.textColor = ink.native
        input.insertionPointColor = ink.native
    }

    private func title(_ input: NSTextView, _ title: String) {
        input.setAccessibilityLabel(accessibleTitle)
        input.setAccessibilityPlaceholderValue(title)
    }

    package func styleInput(ink: CGColor, title: String) {
        guard let input else { return }
        color(input, ink)
        self.title(input, title)
    }

    package func releaseScroll() -> NSView? {
        scroll?.removeFromSuperview()
        scroll?.isHidden = false
        return scroll
    }

    package func focusInput() {
        window?.makeFirstResponder(makeInput())
    }

    package func resignInput() {
        if let input, window?.firstResponder === input { window?.makeFirstResponder(nil) }
    }

    package func layoutInput() {
        guard let scroll else { return }
        if !editorOnly {
            let frame = hostRect(inputFrame)
            if scroll.frame != frame { scroll.frame = frame }
        }
        sizeEditor(for: scroll.frame.size)
    }

    package func sizeEditor(for size: CGSize) {
        guard let input else { return }
        let used = usedSize(input)
        let target = CGRect(x: 0, y: 0, width: max(used.width + 10, size.width), height: used.height)
        if input.frame != target { input.frame = target }
    }

    private func usedSize(_ input: NSTextView) -> CGSize {
        let string = input.string
        if let measured, measured.string == string { return measured.size }
        let size = input.textStorage?.size() ?? .zero
        measured = (string, size)
        return size
    }

    package func fillInput(_ string: String) {
        makeInput().string = string
        textDidChange(Notification(name: NSText.didChangeNotification))
    }

    package func animateResize(_ resize: () -> Void) {
        let bounds = layer.presentation()?.bounds ?? layer.bounds
        let position = clear.presentation()?.position ?? clear.position
        resize()
        for (target, keyPath, from, to) in [(layer, "bounds", NSValue(rect: bounds), NSValue(rect: layer.bounds)), (clear, "position", NSValue(point: position), NSValue(point: clear.position))] {
            let a = CABasicAnimation(keyPath: keyPath)
            a.fromValue = from
            a.toValue = to
            a.duration = 0.2
            a.timingFunction = CAMediaTimingFunction(name: .easeOut)
            target.add(a, forKey: "search.resize." + keyPath)
        }
    }

    package func slideHolder(by distance: CGFloat, editor: Bool) {
        let slide = CABasicAnimation(keyPath: "transform.translation.x")
        slide.fromValue = distance
        slide.toValue = 0
        slide.duration = 0.2
        slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
        holder.add(slide, forKey: "search.slide")
        if editor { input?.layer?.add(slide, forKey: "search.slide") }
    }

    package func fadeClear(from: Float, to: Float) {
        let a = CASpringAnimation(keyPath: "opacity")
        a.fromValue = from
        a.toValue = to
        a.mass = 3
        a.stiffness = 1000
        a.damping = 500
        a.duration = 0.5
        a.speed = Float(0.5 / 0.3)
        a.timingFunction = CAMediaTimingFunction(name: .linear)
        a.isRemovedOnCompletion = true
        clear.add(a, forKey: "opacity")
    }

    public func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
        editorAccepts(replacementString, in: affectedCharRange, isEmpty: textView.textStorage.map { $0.length == 0 } ?? textView.string.isEmpty)
    }

    public func textDidChange(_ notification: Notification) {
        guard let input else { return }
        selectionAnchor = nil
        LoomSingleLineEditor.normalize(input)
        editorChanged()
    }

    public func textViewDidChangeSelection(_ notification: Notification) {
        selectionAnchor = nil
        if input?.hasMarkedText() == true { editorMoved() }
    }

    private func moveVisually(_ input: NSTextView, command: Selector) -> Bool {
        let right = command == #selector(NSResponder.moveRight(_:)) || command == #selector(NSResponder.moveRightAndModifySelection(_:))
        guard right || command == #selector(NSResponder.moveLeft(_:)) || command == #selector(NSResponder.moveLeftAndModifySelection(_:)),
              !input.hasMarkedText(), input.selectedRanges.count == 1, let storage = input.textStorage else { return false }
        guard let line = bidi?(storage, NSRange(location: 0, length: storage.length)) else { return false }
        let extending = command == #selector(NSResponder.moveLeftAndModifySelection(_:)) || command == #selector(NSResponder.moveRightAndModifySelection(_:))
        let move = LoomSearchFieldCaretMove(from: input.selectedRange(), anchor: selectionAnchor, forward: right != line.rightToLeft, extending: extending) {
            line.neighbor($0, right)
        }
        input.setSelectedRange(move.selection)
        selectionAnchor = move.anchor
        input.scrollRangeToVisible(NSRange(location: move.head, length: 0))
        return true
    }

    public func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard isEnabled else { return true }
        if let onCommand, onCommand(commandSelector) { return true }
        if editorHandles(commandSelector) { return true }
        if #available(macOS 27.0, *), moveVisually(textView, command: commandSelector) { return true }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            editorCancelled()
            return true
        }
        return false
    }

    public func textDidBeginEditing(_ notification: Notification) { editorEditing(true) }
    public func textDidEndEditing(_ notification: Notification) { editorEditing(false) }

    public func accessibilityClearChildren(parent: Any) -> [Any] {
        guard showsClearForAccessibility else { return [] }
        if (clearElement.accessibilityParent() as AnyObject?) !== (parent as AnyObject) { clearElement.setAccessibilityParent(parent) }
        return [clearElement]
    }

    package func accessibilityFieldChildren(parent: Any) -> [Any] {
        if (accessibilityField.accessibilityParent() as AnyObject?) !== (parent as AnyObject) { accessibilityField.setAccessibilityParent(parent) }
        return [accessibilityField]
    }

    package func accessibilityChildren(parent: Any) -> [Any] {
        if !isEnabled || accessibilityShowsField { return accessibilityFieldChildren(parent: parent) }
        return (scroll.map { [$0] } ?? []) + accessibilityClearChildren(parent: parent)
    }
}

extension LoomHost {
    private var searchMotionKey: String { "loom.search.editor.slide" }

    package func slideDocument(to frame: CGRect, curve: LoomCurve?) {
        guard let clip = self as? NSClipView else { return }
        let previousX = clip.frame.minX
        clip.frame = frame
        guard previousX != frame.minX, let layer = clip.documentView?.layer else { return }
        let renderedOffset = layer.presentation()?.transform.m41 ?? 0
        layer.removeAnimation(forKey: searchMotionKey)
        guard let curve else { return }
        layer.add(curve.animation(keyPath: "transform.translation.x", from: previousX + renderedOffset - frame.minX, to: 0), forKey: searchMotionKey)
    }
}

extension CGColor {
    package var searchHex: String {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let components = converted(to: space, intent: .defaultIntent, options: nil)?.components,
              components.count == 4 else { return "#00000000" }
        let channels = components.map { Int((min(1, max(0, $0)) * 255).rounded()) }
        return String(format: "#%02x%02x%02x%02x", channels[0], channels[1], channels[2], channels[3])
    }

    package var inSRGB: CGColor { native.usingColorSpace(.sRGB)?.cgColor ?? self }
}

extension CGContext {
    package func drawPlaceholder(_ line: CTLine, at point: CGPoint, height: Int, scale: CGFloat) {
        translateBy(x: 0, y: CGFloat(height))
        scaleBy(x: scale, y: -scale)
        setAllowsFontSubpixelPositioning(true)
        setShouldSubpixelPositionFonts(true)
        setAllowsAntialiasing(true)
        setShouldAntialias(true)
        setAllowsFontSmoothing(scale == 1)
        setShouldSmoothFonts(scale == 1)
        textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        textPosition = point
        CTLineDraw(line, self)
    }

    package func recolor(_ image: CGImage, _ color: CGColor) {
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        draw(image, in: rect)
        setBlendMode(.sourceIn)
        setFillColor(color)
        fill(rect)
    }

    package func drawSearchGlyph(_ shape: LoomSearchFieldIcon, color: CGColor, factor: CGFloat) {
        scaleBy(x: factor, y: factor)
        setStrokeColor(color)
        setFillColor(color)
        setLineCap(.round)
        setLineWidth(LoomSearchFieldIcon.lineWidth)
        if shape.isSolid {
            fillEllipse(in: shape.circle)
            setBlendMode(.clear)
        } else {
            strokeEllipse(in: shape.circle)
        }
        for line in shape.lines {
            move(to: line.start)
            addLine(to: line.end)
        }
        strokePath()
    }
}

package final class LoomSearchClearElement: NSAccessibilityElement {
    weak var field: LoomSearchEditor?

    init(field: LoomSearchEditor) {
        self.field = field
        super.init()
    }

    package override func accessibilityRole() -> NSAccessibility.Role? { .button }
    package override func accessibilityLabel() -> String? { field?.clearAccessibilityLabel }
    package override func accessibilityFrame() -> NSRect { field?.clearScreenFrame ?? .zero }
    package override func isAccessibilityEnabled() -> Bool { field?.isEnabled == true }
    package override func accessibilityPerformPress() -> Bool {
        guard let field, field.isEnabled else { return false }
        field.requestCancel()
        return true
    }
}

package final class LoomSearchAccessibility: NSAccessibilityElement {
    weak var field: LoomSearchEditor?

    init(field: LoomSearchEditor) {
        self.field = field
        super.init()
    }

    package override func isAccessibilityElement() -> Bool { true }
    package override func accessibilityRole() -> NSAccessibility.Role? { .textField }
    package override func accessibilitySubrole() -> NSAccessibility.Subrole? { .searchField }
    package override func isAccessibilityEnabled() -> Bool { field?.isEnabled == true }
    package override func accessibilityValue() -> Any? { field?.accessibleText }
    package override func accessibilityLabel() -> String? { field?.accessibleTitle }
    package override func accessibilityFrame() -> NSRect { field?.screenFrame ?? .zero }
    package override func accessibilityChildren() -> [Any]? { field?.accessibilityClearChildren(parent: self) ?? [] }
    package override func accessibilityPerformPress() -> Bool { field?.accessibilityPress() ?? false }

    package override func setAccessibilityFocused(_ accessibilityFocused: Bool) {
        super.setAccessibilityFocused(accessibilityFocused)
        field?.accessibilityFocusChanged(accessibilityFocused)
    }

    package override func setAccessibilityValue(_ accessibilityValue: Any?) {
        field?.accessibilitySetValue(accessibilityValue)
    }

    package override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        if selector == #selector(setAccessibilityValue(_:)) { return isAccessibilityEnabled() }
        return super.isAccessibilitySelectorAllowed(selector)
    }
}

package final class LoomSingleLineEditor {
    package init() {}

    package var onBecome: (() -> Void)?
    package var onResign: (() -> Void)?
    package var onBackingChange: (() -> Void)?
    package var onWindowWillChange: ((NSWindow?) -> Void)?
    private var attachment: NSKeyValueObservation?
    private var focus: NSKeyValueObservation?
    private var scale: NSKeyValueObservation?
    private var active = false

    package func bind(_ input: NSTextView) {
        attachment = input.observe(\.window, options: [.initial, .old]) { [weak self] editor, change in
            guard let self else { return }
            if let old = change.oldValue ?? nil, old !== editor.window { onWindowWillChange?(editor.window) }
            focus = editor.window?.observe(\.firstResponder, options: [.initial]) { [weak self, weak editor] window, _ in
                self?.setActive(window.firstResponder === editor)
            }
            scale = editor.window?.observe(\.backingScaleFactor, options: [.initial]) { [weak self] _, _ in self?.onBackingChange?() }
            if editor.window == nil { setActive(false) }
        }
    }

    private func setActive(_ value: Bool) {
        guard value != active else { return }
        active = value
        if value { onBecome?() } else { onResign?() }
    }

    package static func normalize(_ input: NSTextView) {
        guard !input.hasMarkedText(),
              let normalized = LoomSingleLineText(input.string, selection: input.selectedRange()) else { return }
        input.string = normalized.text
        input.setSelectedRange(normalized.selection)
    }

    package static func make() -> NSTextView {
        let input: NSTextView
        if #available(macOS 13.0, *) {
            input = NSTextView(usingTextLayoutManager: false)
        } else {
            input = NSTextView(frame: .zero)
        }
        input.focusRingType = .none
        input.backgroundColor = .clear
        input.drawsBackground = false
        input.isRichText = false
        input.allowsUndo = false
        input.isAutomaticTextCompletionEnabled = false
        input.isContinuousSpellCheckingEnabled = false
        input.isGrammarCheckingEnabled = false
        input.isAutomaticSpellingCorrectionEnabled = false
        input.isAutomaticTextReplacementEnabled = false
        input.isAutomaticQuoteSubstitutionEnabled = false
        input.isAutomaticDashSubstitutionEnabled = false
        if #available(macOS 14.0, *) {
            input.inlinePredictionType = .no
        }
        if #available(macOS 15.0, *) {
            input.writingToolsBehavior = .none
        }
        input.textContainer?.maximumNumberOfLines = 1
        input.textContainer?.widthTracksTextView = true
        input.textContainer?.heightTracksTextView = false
        input.isHorizontallyResizable = false
        input.isVerticallyResizable = false
        return input
    }
}
