import Foundation
import LoomCore

public final class LoomSearchField: LoomSearchEditor {
    public typealias State = LoomSearchFieldState
    public typealias Snapshot = LoomSearchFieldSnapshot

    public struct Style {
        public var background: CGColor
        public var searchImage: CGImage
        public var clearImage: CGImage
        public var placeholder: String
        public var textColor: CGColor
        public var placeholderColor: CGColor
        public var font: LoomFont
        public var cornerRadius: CGFloat
        public var imageScale: CGFloat

        public init(background: CGColor, searchImage: CGImage, clearImage: CGImage, placeholder: String, textColor: CGColor, placeholderColor: CGColor, font: LoomFont = .systemFont(ofSize: 13), cornerRadius: CGFloat = 15, imageScale: CGFloat = 2) {
            self.background = background
            self.searchImage = searchImage
            self.clearImage = clearImage
            self.placeholder = placeholder
            self.textColor = textColor
            self.placeholderColor = placeholderColor
            self.font = font
            self.cornerRadius = cornerRadius
            self.imageScale = imageScale
        }
    }

    public private(set) var state: State = .none
    public var onState: ((State, String?, Bool) -> Void)?
    public var onText: ((String) -> Void)?
    public var onResponder: ((Bool) -> Void)?
    public var onSnapshot: ((Snapshot) -> Void)?
    public var onEditCommand: ((LoomFieldCommand) -> Bool)?
    public var onCancel: (() -> Void)?
    public var onWindowDeparture: (() -> Void)?
    public private(set) var snapshot = Snapshot(state: .none, query: "", responder: false)

    public var isLoading = false {
        didSet { if isLoading != oldValue { updateLoading() } }
    }

    public private(set) var isResponder = false
    public var isLeftOriented = false {
        didSet { if isLeftOriented != oldValue { layoutParts(animated: false) } }
    }

    public var style: Style {
        didSet { applyStyle() }
    }

    public var query: String { text }
    public var isEmpty: Bool { query.isEmpty && !hasTokens }
    public var hasTokens = false

    private weak var loomPresentation: LoomView?
    private var loomImages: LoomSearchImages?
    private var loomEditor: LoomSearchEditorControl?
    private var chrome = LoomSearchChromeState()
    private var loomStateChanging = false
    private var loomEditorPolicy: LoomRuntime?

    public override func frameChanged(from old: CGRect) {
        if frame.size != old.size { layoutParts(animated: false) } else { placeParts() }
    }

    public func installEditorPolicy(_ document: Document) {
        guard editorOnly else { return }
        loomEditorPolicy = LoomRuntime(document: document, trust: .app)
    }

    public func makeLoomPresentation(document: Document) -> LoomView {
        precondition(editorOnly)
        if let loomPresentation { return loomPresentation }
        let assets = LoomSearchImages()
        let presentation = LoomView(document: document, initialState: ["width": .double(frame.width), "height": .double(frame.height)], frame: frame,
                                    images: assets, trust: .app, rendersInitially: false)
        loomPresentation = presentation
        self.presentation = presentation
        loomImages = assets
        presentation.backgroundToken = "clear"
        presentation.acceptsFocus = false
        presentation.usesAppKitAccessibility = true
        presentation.pointerTrackingRects = []
        presentation.onHostPrimaryPointer = { [weak presentation] event, point in
            guard let presentation else { return false }
            if event.eventKind == .primaryDown {
                _ = presentation.handle("searchPointerDown", [.double(point.x), .double(point.y)])
            } else if event.eventKind == .primaryUp {
                _ = presentation.handle("searchPointerUp", [.double(point.x), .double(point.y)])
            }
            return true
        }
        presentation.onHostScrollWheel = { [weak self] event in
            guard let onScroll = self?.onScroll else { return false }
            onScroll(event)
            return true
        }
        clearElement.setAccessibilityParent(presentation)
        _ = makeInput()
        if let scroll = releaseScroll() {
            loomEditor = LoomSearchEditorControl(view: scroll) { [weak self] size in
                self?.sizeEditor(for: size)
            }
        }
        presentation.media = { [weak self] element, _ in
            element.style.image == "search.editor" ? self?.loomEditor : nil
        }
        presentation.onWindowWillChange = { [weak self] next in
            guard let self else { return }
            if let window, window !== next { onWindowDeparture?() }
            if next == nil { answerEditor(.windowDetached) }
        }
        presentation.onWindowChange = { [weak self] _ in self?.applyStyle() }
        presentation.hostHitTest = { [weak self, weak presentation] point, fallback in
            let hit = fallback()
            guard let self, let presentation, let hit else { return hit }
            if !model.showsText, let scroll, hit === scroll || hit.isDescendant(of: scroll) {
                return presentation.bounds.contains(presentation.convert(point, from: presentation.superview)) ? presentation : nil
            }
            return hit
        }
        presentation.hostAccessibilityChildren = { [weak self, weak presentation] defaults in
            guard let self, let presentation else { return defaults() }
            if !model.showsText { return accessibilityFieldChildren(parent: presentation) }
            let children = defaults() ?? []
            guard clearAccessibilityLabel != nil, loomClearFrame(in: presentation) != nil else { return children }
            return children + [clearElement]
        }
        presentation.onEmit = { [weak self] event, _ in
            guard let self else { return }
            if event == "searchClear" {
                requestCancel()
            } else if event == "searchFocus" {
                answerEditor(.pointer)
            }
        }
        applyStyle()
        presentation.updateNow()
        return presentation
    }

    private func answerEditor(_ event: LoomSearchEditorEvent) {
        switch event.answer(model, responder: isResponder, policy: loomEditorPolicy) {
        case let .change(state, animated): change(state: state, animated: animated)
        case .refocus: focusInput()
        case .clear: setString("")
        case nil: break
        }
    }

    private func publishLoomChrome(animated: Bool) {
        guard let loomPresentation else { return }
        guard let value = chrome.update(model: model, layout: layout, isLeftOriented: isLeftOriented,
                                        placeholder: loomImages?.placeholder ?? "", icon: loomImages?.search ?? "", clear: loomImages?.clear ?? "",
                                        background: style.background.searchHex, radius: style.cornerRadius,
                                        spinnerColor: style.textColor.inSRGB.searchHex) else { return }
        input?.isHidden = !model.showsText
        _ = loomPresentation.handle("searchChrome", [value, .bool(animated)])
    }

    private func loomClearFrame(in view: LoomView) -> CGRect? {
        guard let element = view.element(id: "search-clear"), !element.style.hidden else { return nil }
        let frame = view.rect(of: element)
        return frame.isEmpty ? nil : frame
    }

    public var tokensWidth: CGFloat = 0 {
        didSet { if tokensWidth != oldValue { layoutParts(animated: false) } }
    }

    public var isClearHidden = false {
        didSet { if isClearHidden != oldValue { updateLoading() } }
    }

    public var bareInsets: LoomSearchFieldLayout.BareInsets? {
        didSet {
            guard bareInsets != oldValue else { return }
            if (bareInsets == nil) != (oldValue == nil) { applyStyle() } else { layoutParts(animated: false) }
        }
    }

    var isBare: Bool { bareInsets != nil }
    private var placeholderSize = CGSize.zero
    private var searchImageSize: CGSize { imageSize(style.searchImage) }
    private var clearSize: CGSize { imageSize(style.clearImage) }
    private var lock = false
    private var becoming = false

    public convenience init(frame: CGRect, style: Style) {
        self.init(frame: frame, style: style, editorOnly: false)
    }

    public init(frame: CGRect, style: Style, editorOnly: Bool) {
        self.style = style
        super.init(frame: frame, editorOnly: editorOnly)
        setup = { [unowned self] in
            Setup(frame: editorOnly ? .zero : hostRect(inputFrame), font: self.style.font, ink: self.style.textColor, title: self.style.placeholder,
                  hidden: !editorOnly && state != .focus)
        }
        bidi = { storage, range in
            LoomTextKitEditor.bidiLine(storage, range: range, full: range).map { line in
                (line.rightToLeftBase, { line.neighbor(of: $0, right: $1, text: storage.string as NSString) })
            }
        }
        if !editorOnly { applyStyle() }
    }

    public override func backingPropertiesChanged() { applyStyle() }

    var scale: CGFloat { window?.loomRasterScale ?? LoomMenuScreen.main?.scale ?? 2 }

    private func applyStyle() {
        if editorOnly && loomPresentation == nil { return }
        let image = LoomSearchField.placeholderImage(style.placeholder, font: style.font, color: style.placeholderColor, scale: scale)
        if let loomImages {
            placeholderSize = image.size
            loomImages.update(search: style.searchImage, clear: style.clearImage, placeholder: image.image)
            styleInput(ink: style.textColor, title: style.placeholder)
            publishLoomChrome(animated: false)
            return
        }
        layer.backgroundColor = isBare ? nil : style.background
        layer.cornerRadius = isBare ? 0 : style.cornerRadius
        placeholderSize = image.size
        placeholder.contents = isBare ? nil : image.image
        placeholder.contentsScale = scale
        icon.contents = isBare ? nil : style.searchImage
        icon.contentsScale = scale
        clear.contents = isBare ? nil : style.clearImage
        clear.contentsScale = scale
        styleInput(ink: style.textColor, title: style.placeholder)
        spinnerKey = nil
        updateLoading()
        layoutParts(animated: false)
    }

    private var spinnerKey: SpinnerLayer.SpinnerKey?

    var spinnerFrame: CGRect { layout.spinnerFrame }

    private func updateLoading() {
        if editorOnly {
            if !loomStateChanging { publishLoomChrome(animated: false) }
            return
        }
        let model = self.model, loading = model.showsSpinner
        spinner.isHidden = !loading
        clear.isHidden = !model.showsClear
        guard loading else {
            spinner.removeAnimation(forKey: "spin")
            spinner.contents = nil
            spinnerKey = nil
            return
        }
        let color = style.textColor.inSRGB
        let key = SpinnerLayer.SpinnerKey(color: ImageLayer.colorKey(color), width: LoomSearchFieldLayout.spinnerSize.width, height: LoomSearchFieldLayout.spinnerSize.height, scale: scale)
        if key == spinnerKey, spinner.animation(forKey: "spin") != nil { return }
        spinnerKey = key
        spinner.contentsScale = scale
        guard let frames = SpinnerLayer.frames(key, color: color) else { return }
        spin(frames, step: SpinnerLayer.step)
    }

    private func report() {
        let next = Snapshot.reported(state: state, text: query, responder: isResponder)
        guard next != snapshot else { return }
        snapshot = next
        onSnapshot?(next)
    }

    static func placeholderImage(_ string: String, font: LoomFont, color: CGColor, scale: CGFloat) -> (image: CGImage?, size: CGSize) {
        let line = LoomCoreTextBackend.line(string, font: font, ink: color)
        let lineHeight = LoomTextBaseline.lineHeight(font)
        let spacing = LoomTextBaseline.spacing(lineHeight: lineHeight)
        let lift = LoomTextBaseline.lift(font, lineHeight: lineHeight, spacing: spacing)
        let raster = LoomSearchPlaceholderRasterPlan(lineWidth: LoomTypesetter.lineWidth(line), lineHeight: lineHeight, baselineLift: lift)
        guard let pixels = raster.pixelSize(scale: scale),
              let ctx = LoomRasterSpace.context(width: pixels.width, height: pixels.height) else { return (nil, raster.size) }
        ctx.drawPlaceholder(line, at: raster.textOrigin, height: pixels.height, scale: scale)
        return (ctx.makeImage(), raster.size)
    }

    private func imageSize(_ image: CGImage) -> CGSize {
        let scale = max(1, style.imageScale)
        return CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
    }

    private var model: LoomSearchFieldModel {
        LoomSearchFieldModel(state: state, hasText: !query.isEmpty, hasTokens: hasTokens, isLoading: isLoading, isClearHidden: isClearHidden, isBare: isBare)
    }

    private var layout: LoomSearchFieldLayout {
        LoomSearchFieldLayout(size: bounds.size, placeholderSize: placeholderSize, searchImageSize: searchImageSize, clearSize: clearSize, tokensWidth: tokensWidth,
                              alignsLeft: isLeftOriented || model.showsText, bareInsets: bareInsets)
    }

    func clearFrame(scale: CGFloat) -> CGRect { layout.clearFrame(scale: scale) }
    public override var inputFrame: CGRect { layout.inputFrame }

    public func setSize(_ size: CGSize, animated: Bool) {
        if editorOnly {
            guard let loomPresentation, loomPresentation.frame.size != size else { return }
            _ = loomPresentation.handle("searchResize", [.bool(animated)])
            loomPresentation.setFrameSize(size)
            return
        }
        guard animated, size != frame.size else {
            frame.size = size
            return
        }
        animateResize { frame.size = size }
    }

    private func layoutParts(animated: Bool) {
        if editorOnly {
            if !loomStateChanging { publishLoomChrome(animated: animated) }
            return
        }
        if layer.bounds.size != frame.size { layer.bounds = bounds }
        let layout = self.layout, h = layout.holderFrame
        icon.frame = layout.iconFrame
        placeholder.frame = layout.placeholderFrame
        let moves = holder.frame.minX != h.minX
        let slides = animated && moves
        let previousX = slides ? (holder.presentation()?.frame.minX ?? holder.frame.minX) : h.minX
        holder.frame = h
        clear.frame = layout.clearFrame(scale: scale)
        spinner.frame = layout.spinnerFrame
        placeParts()
        if slides {
            slideHolder(by: previousX - h.minX, editor: state == .focus)
        } else if moves {
            holder.removeAnimation(forKey: "search.slide")
        }
        if moves && (!animated || state == .none) {
            input?.layer?.removeAnimation(forKey: "search.slide")
        }
    }

    public override func editorFocused(_ focused: Bool) {
        guard isResponder != focused else { return }
        isResponder = focused
        onResponder?(focused)
        if focused {
            becoming = true
            answerEditor(.became)
            becoming = false
        } else if !lock {
            answerEditor(.resigned)
        }
        report()
    }

    public func change(state: State, animated: Bool) {
        guard state != self.state, !lock, isEnabled || state == .none else { return }
        self.state = state
        loomStateChanging = true
        lock = true
        if state == .focus {
            let input = makeInput()
            if scroll?.isHidden == true { scroll?.isHidden = false }
            input.isHidden = false
            if !becoming { focusInput() }
            lock = false
            if !isEnabled, isEmpty {
                change(state: .none, animated: false)
                return
            }
            if !editorOnly {
                clear.isHidden = false
                clear.opacity = 1
                if animated { fadeClear(from: 0, to: 1) }
            }
        } else {
            resignInput()
            if !editorOnly { scroll?.isHidden = true }
            if let input, !input.string.isEmpty { input.string = "" }
            lock = false
            if !editorOnly {
                placeholder.isHidden = false
                clear.isHidden = true
                if animated { fadeClear(from: 1, to: 0) }
                clear.opacity = 0
            }
        }
        let text = LoomSearchFieldText.query(query)
        updateLoading()
        onState?(state, state == .none ? nil : text, animated)
        report()
        loomStateChanging = false
        layoutParts(animated: animated)
    }

    public func setString(_ string: String) {
        if string.isEmpty, input == nil { return }
        fillInput(LoomSearchFieldText.singleLine(string))
    }

    public func cancel(_ animated: Bool) {
        change(state: .none, animated: animated)
    }

    public override func requestCancel() {
        if let onCancel { onCancel() } else { cancelSearch() }
    }

    public func cancelSearch() {
        answerEditor(.cancel)
    }

    public func focus(animated: Bool = true) {
        guard isEnabled else { return }
        if state == .focus { cancelSearch() } else { change(state: .focus, animated: animated) }
    }

    public override func editorAccepts(_ string: String?, in range: NSRange, isEmpty: Bool) -> Bool {
        let replacement = LoomSearchFieldReplacement(string, range: range, fieldIsEmpty: isEmpty)
        guard let policy = loomEditorPolicy else { return replacement.isAccepted }
        guard policy.handle("searchValidateReplacement", [.bool(replacement.insertsAtStart), .bool(replacement.isBlank), .bool(replacement.isNewline), .bool(replacement.fieldIsEmpty)]),
              case let .bool(allowed)? = policy.value(of: "allowsReplacement") else { return false }
        return allowed
    }

    public override func editorChanged() {
        guard let input else { return }
        if !input.hasMarkedText(), let storage = input.textStorage {
            LoomWritingDirection.alignParagraphs(storage, around: NSRange(location: 0, length: storage.length))
        }
        let trimmed = LoomSearchChromeState.trimmed(input.string)
        if trimmed != input.string {
            setString(trimmed)
            return
        }
        onText?(LoomSearchFieldText.query(trimmed))
        report()
        showTypedText()
    }

    private func showTypedText() {
        guard input != nil else { return }
        switch LoomSearchChromeState.typedText(model, editorOnly: editorOnly, changing: loomStateChanging) {
        case let .editor(publish):
            layoutInput()
            if publish { publishLoomChrome(animated: false) }
        case let .focused(hidden):
            if placeholder.isHidden != hidden { placeholder.isHidden = hidden }
            layoutInput()
        case let .unfocused(hidden, shown):
            if placeholder.isHidden != hidden { placeholder.isHidden = hidden }
            if scroll?.isHidden != !shown { scroll?.isHidden = !shown }
            clear.opacity = shown ? 1 : 0
            updateLoading()
            layoutParts(animated: false)
        }
    }

    public override func editorMoved() { showTypedText() }

    public override func editorHandles(_ command: Selector) -> Bool {
        guard let onEditCommand, let command = LoomFieldCommand(command) else { return false }
        return onEditCommand(command)
    }

    public override func editorCancelled() {
        setString("")
        focus()
    }

    public override func editorEditing(_ began: Bool) {
        answerEditor(began ? .editingBegan : .editingEnded)
    }

    public override func editorLeaves(for newWindow: LoomHostWindow?) {
        if window !== newWindow { onWindowDeparture?() }
        if newWindow == nil { answerEditor(.windowDetached) }
    }

    public override func mouseDown(at p: CGPoint) {
        guard isEnabled, !editorOnly else { return }
        pressedClear = model.pressesClear(at: p, in: layout, scale: scale)
    }

    public override func mouseUp(at p: CGPoint) {
        guard let pressedClear else { return }
        self.pressedClear = nil
        switch model.release(at: p, pressedClear: pressedClear, isResponder: isResponder, in: layout, scale: scale) {
        case .ignore: break
        case .cancel: requestCancel()
        case .focus: change(state: .focus, animated: true)
        case .refocus: focusInput()
        }
    }

    public override var accessibilityShowsField: Bool { editorOnly ? !model.showsText : scroll?.isHidden != false }

    public override func accessibilityPress() -> Bool {
        guard isEnabled else { return false }
        answerEditor(.accessibility)
        return true
    }

    public override func accessibilityFocusChanged(_ focused: Bool) {
        if focused, accessibilityShowsField { _ = accessibilityPress() }
    }

    public override func accessibilitySetValue(_ value: Any?) {
        guard isEnabled else { return }
        if accessibilityShowsField { _ = accessibilityPress() }
        makeInput().setAccessibilityValue((value as? NSAttributedString)?.string ?? (value as? String) ?? "")
    }

    public override var showsClearForAccessibility: Bool {
        isEnabled && !editorOnly && clearAccessibilityLabel != nil && (!clear.isHidden || model.showsSpinner)
    }

    public override var accessibleTitle: String { label.isEmpty ? style.placeholder : label }

    var label = "" {
        didSet { if label != oldValue { styleInput(ink: style.textColor, title: style.placeholder) } }
    }

    public override var clearScreenFrame: CGRect {
        guard window != nil else { return .zero }
        if editorOnly {
            guard let loomPresentation, let frame = loomClearFrame(in: loomPresentation) else { return .zero }
            return loomPresentation.screenRect(frame)
        }
        return host?.screenRect(hostRect(model.showsSpinner ? spinner.frame : clear.frame)) ?? .zero
    }

    public override var screenFrame: CGRect {
        guard window != nil else { return .zero }
        if let loomPresentation { return loomPresentation.screenRect(loomPresentation.bounds) }
        return host?.screenRect(hostRect(bounds)) ?? .zero
    }
}

extension LoomView {
    func searchField(at p: CGPoint) -> LoomSearchField? {
        guard searchFieldControls > 0, let e = hit(runtime.root, p, { $0.kind == .searchField })?.0 else { return nil }
        return (natives[ObjectIdentifier(e)] as? LoomSearchFieldControl)?.search
    }

    public func searchField(for e: Element) -> LoomSearchField? {
        (natives[ObjectIdentifier(e)] as? LoomSearchFieldControl)?.search
    }

    func searchFieldPoint(_ field: LoomSearchField, _ p: CGPoint) -> CGPoint {
        let host = field.host.map { convert(p, to: $0) } ?? p
        return CGPoint(x: host.x - field.frame.minX, y: host.y - field.frame.minY)
    }

    func searchFieldMouseDown(_ p: CGPoint) -> Bool {
        guard let field = searchField(at: p) else { return false }
        searchFieldTracking = field
        field.mouseDown(at: searchFieldPoint(field, p))
        return true
    }

    func searchFieldMouseUp(_ p: CGPoint) -> Bool {
        guard let field = searchFieldTracking else { return false }
        searchFieldTracking = nil
        field.mouseUp(at: searchFieldPoint(field, p))
        return true
    }
}

private final class LoomSearchEditorControl: LoomNativeMotionControl, LoomHostProvider {
    let nativeHost: LoomHost
    private let resize: (CGSize) -> Void

    init(view: LoomHost, resize: @escaping (CGSize) -> Void) {
        nativeHost = view
        self.resize = resize
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        resize(element.frame.size)
    }

    func move(to frame: CGRect, curve: LoomCurve?) {
        nativeHost.slideDocument(to: frame, curve: curve)
    }
}

private final class LoomSearchImages: LoomImageSource {
    private var images: [String: CGImage] = [:]
    private var revision = 0
    private(set) var search = ""
    private(set) var clear = ""
    private(set) var placeholder = ""

    func update(search: CGImage, clear: CGImage, placeholder: CGImage?) {
        revision += 1
        self.search = "loom.search.icon.\(revision)"
        self.clear = "loom.search.clear.\(revision)"
        self.placeholder = placeholder == nil ? "" : "loom.search.placeholder.\(revision)"
        images = [self.search: search, self.clear: clear]
        images[self.placeholder] = placeholder
    }

    func handles(_ name: String) -> Bool { name.hasPrefix("loom.search.") }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        update(images[name], false)
        return nil
    }
}
