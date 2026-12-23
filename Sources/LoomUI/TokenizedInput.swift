import AppKit
import LoomCore

public final class LoomTokenizedView: NSObject, NSTextViewDelegate {
    public struct Style {
        public var background: CGColor
        public var grayBackground: CGColor
        public var textColor: CGColor
        public var grayTextColor: CGColor
        public var underSelectColor: CGColor
        public var accentColor: CGColor
        public var accentSelectColor: CGColor
        public var redColor: CGColor
        public var clearImage: CGImage
        public var placeholder: String
        public var font: LoomFont
        public var inputFont: LoomFont
        public var imageScale: CGFloat

        public init(background: CGColor, grayBackground: CGColor, textColor: CGColor, grayTextColor: CGColor, underSelectColor: CGColor, accentColor: CGColor, accentSelectColor: CGColor, redColor: CGColor, clearImage: CGImage, placeholder: String, font: LoomFont = .systemFont(ofSize: 14), inputFont: LoomFont = .systemFont(ofSize: 13), imageScale: CGFloat = 2) {
            self.background = background
            self.grayBackground = grayBackground
            self.textColor = textColor
            self.grayTextColor = grayTextColor
            self.underSelectColor = underSelectColor
            self.accentColor = accentColor
            self.accentSelectColor = accentSelectColor
            self.redColor = redColor
            self.clearImage = clearImage
            self.placeholder = placeholder
            self.font = font
            self.inputFont = inputFont
            self.imageScale = imageScale
        }
    }

    final class TokenLayer: CALayer {
        var token: LoomInputToken
        let title = CALayer()
        let clear = CALayer()
        var fresh = true
        var isSelected = false
        var isFailed = false
        var toolTip: NSString?

        init(_ token: LoomInputToken) {
            self.token = token
            super.init()
            actions = LoomTokenizedView.noActions
            anchorPoint = .zero
            cornerRadius = LoomTokenFlow.tokenHeight / 2
            masksToBounds = true
            edgeAntialiasingMask = []
            for l in [title, clear] {
                l.actions = LoomTokenizedView.noActions
                l.anchorPoint = .zero
                l.edgeAntialiasingMask = []
                l.masksToBounds = true
                addSublayer(l)
            }
        }

        override init(layer: Any) {
            let other = layer as? TokenLayer
            token = other?.token ?? LoomInputToken(id: 0, title: "")
            super.init(layer: layer)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
    }

    public var style: Style {
        didSet { applyStyle() }
    }

    public private(set) var tokens: [LoomInputToken] = []
    public private(set) var isFocused = false
    public var onTokens: (([LoomInputToken]) -> Void)?
    public var onText: ((String) -> Void)?
    public var onHeight: ((CGFloat, Bool) -> Void)?
    public var onFocus: ((Bool) -> Void)?
    public var onDeleteAtStart: (() -> Void)?
    var onCommand: ((Selector) -> Bool)?

    public var isEnabled = true {
        didSet {
            guard isEnabled != oldValue else { return }
            input.isEditable = isEnabled
            input.isSelectable = isEnabled
            if !isEnabled {
                press.cancel()
                selectedIndex = nil
                if let window = input.window, window.firstResponder === input { window.makeFirstResponder(nil) }
            }
        }
    }
    public var query: String { input.string }
    public var responder: NSResponder? { input }

    static let noActions: [String: CAAction] = ["position": NSNull(), "bounds": NSNull(), "opacity": NSNull(), "contents": NSNull(), "hidden": NSNull(), "backgroundColor": NSNull(), "sublayers": NSNull(), "onOrderIn": NSNull(), "onOrderOut": NSNull()]

    public let layer = CALayer()
    public weak var host: NSView?
    var layerFollowsFrame = false
    private var scrolling: LoomTokenScroll
    private var size: NSSize { scrolling.size }
    private var scrollY: CGFloat { scrolling.offset }
    private var toolTipTags: [NSView.ToolTipTag] = []
    private var inputClip: CALayer?

    public var frame: NSRect {
        didSet {
            if frame.size != oldValue.size { setFrameSize(frame.size) }
            placeLayer()
            placeInput()
        }
    }

    public var bounds: NSRect { scrolling.bounds }

    let container = CALayer()
    let placeholder = CALayer()
    let placeholderText = CALayer()
    private var knob: CALayer?
    let input = LoomSingleLineEditor.make()
    private let editor = LoomSingleLineEditor()
    private var tokenLayers: [TokenLayer] = []
    private var failed: Set<Int64> = []
    private var contentHeight: CGFloat { scrolling.content }
    private var clearSize = NSSize.zero
    struct TitleRaster {
        let image: CGImage?
        let size: NSSize
        let fittingWidth: CGFloat?
    }

    private var titles = LoomTokenTitles<TitleRaster>()
    private var selectedIndex: Int? {
        didSet { if selectedIndex != oldValue { paintTokens() } }
    }

    public init(frame: NSRect, style: Style) {
        self.style = style
        self.frame = frame
        scrolling = LoomTokenScroll(size: frame.size)
        super.init()
        layer.actions = LoomTokenizedView.noActions
        layer.anchorPoint = .zero
        layer.masksToBounds = true
        layer.cornerRadius = 10
        layer.bounds = NSRect(origin: .zero, size: size)
        for l in [container, placeholder] {
            l.actions = LoomTokenizedView.noActions
            l.anchorPoint = .zero
        }
        container.cornerRadius = 10
        container.loomContinuousCorners = true
        container.masksToBounds = true
        container.edgeAntialiasingMask = []
        placeholder.edgeAntialiasingMask = []
        placeholderText.actions = LoomTokenizedView.noActions
        placeholderText.anchorPoint = .zero
        placeholderText.edgeAntialiasingMask = []
        placeholder.addSublayer(placeholderText)
        container.addSublayer(placeholder)
        layer.addSublayer(container)
        configureInput()
        applyStyle()
    }

    public func install(in view: NSView) {
        host = view
        layerFollowsFrame = true
        view.wantsLayer = true
        view.layer?.addSublayer(layer)
        view.addSubview(input)
        placeLayer()
        placeInput()
    }

    func attach(to superlayer: CALayer, in view: NSView) {
        host = view
        layerFollowsFrame = false
        if layer.superlayer !== superlayer || superlayer.sublayers?.last !== layer { superlayer.addSublayer(layer) }
        placeLayer()
    }

    public func detach() {
        removeToolTips()
        layer.removeFromSuperlayer()
        if layerFollowsFrame { input.removeFromSuperview() }
        host = nil
    }

    private var window: NSWindow? { host?.window ?? input.window }

    var scale: CGFloat { window?.loomRasterScale ?? NSScreen.main?.backingScaleFactor ?? 2 }

    public func backingPropertiesChanged() {
        titles.removeAll()
        applyStyle()
    }

    private func placeLayer() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let origin = layerFollowsFrame ? frame.origin : .zero
        if layer.position != origin { layer.position = origin }
        CATransaction.commit()
    }

    private var inputFrame = NSRect.zero
    private var caret = LoomTokenCaret()

    private func placeInput() {
        let local = inputFrame.offsetBy(dx: 0, dy: -scrollY)
        let target = local.offsetBy(dx: frame.minX, dy: frame.minY)
        if input.frame != target { input.frame = target }
        revealCaret()
        guard let visible = LoomTokenFlow.clip(of: local, in: size) else {
            if inputClip != nil {
                input.layer?.mask = nil
                inputClip = nil
            }
            return
        }
        input.wantsLayer = true
        let clip = inputClip ?? CALayer()
        clip.actions = LoomTokenizedView.noActions
        clip.backgroundColor = CGColor(gray: 0, alpha: 1)
        clip.frame = visible
        if inputClip == nil {
            inputClip = clip
            input.layer?.mask = clip
        }
    }

    private func revealCaret() {
        guard let manager = input.layoutManager, let container = input.textContainer, let text = input.textStorage else { return }
        let width = input.frame.width, padding = container.lineFragmentPadding
        let length = LoomTokenCaret.lineWidth(text: text.size().width, visible: width, padding: padding)
        if container.size.width != length { container.size.width = length }
        let character = caret.character(in: input.selectedRange(), focused: input.window?.firstResponder === input, length: text.length)
        let glyphs = manager.glyphRange(forCharacterRange: character, actualCharacterRange: nil)
        let offset = LoomTokenCaret.offset(showing: manager.boundingRect(forGlyphRange: glyphs, in: container), padding: padding,
                                           from: -input.textContainerInset.width, visible: width, line: length)
        if input.textContainerInset.width != -offset { input.textContainerInset.width = -offset }
    }

    public func localPoint(_ point: NSPoint) -> NSPoint {
        NSPoint(x: point.x - frame.minX, y: point.y - frame.minY + scrollY)
    }

    private func configureInput() {
        input.delegate = self
        editor.onBecome = { [weak self] in self?.setFocused(true) }
        input.textContainer?.widthTracksTextView = false
        input.clipsToBounds = true
        editor.onResign = { [weak self] in self?.setFocused(false) }
        editor.onBackingChange = { [weak self] in self?.backingPropertiesChanged() }
        editor.bind(input)
    }

    public var isBare = false {
        didSet { if isBare != oldValue { applyStyle() } }
    }

    var label = "" {
        didSet { if label != oldValue { input.setAccessibilityLabel(spokenLabel) } }
    }

    private var spokenLabel: String { label.isEmpty ? style.placeholder : label }

    private func applyStyle() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        titles.removeAll()
        layer.backgroundColor = isBare ? nil : style.background
        layer.cornerRadius = isBare ? 0 : 10
        container.backgroundColor = isBare ? nil : style.grayBackground
        container.cornerRadius = isBare ? 0 : 10
        input.font = style.inputFont
        input.textColor = style.textColor.native
        input.insertionPointColor = style.textColor.native
        input.setAccessibilityLabel(spokenLabel)
        input.setAccessibilityPlaceholderValue(style.placeholder)
        let image = LoomTokenizedView.lineImage(style.placeholder, font: style.font, color: style.grayTextColor, maxWidth: .greatestFiniteMagnitude, scale: scale)
        placeholderText.contents = image.image
        placeholderText.contentsScale = scale
        placeholderText.frame = LoomTokenizedView.padded(NSRect(origin: .zero, size: image.size))
        placeholder.backgroundColor = isBare ? nil : style.grayBackground
        placeholder.bounds = NSRect(origin: .zero, size: image.size)
        let imageScale = max(1, style.imageScale)
        clearSize = NSSize(width: CGFloat(style.clearImage.width) / imageScale, height: CGFloat(style.clearImage.height) / imageScale)
        for t in tokenLayers { renderToken(t) }
        paintTokens()
        CATransaction.commit()
        layoutContainer(animated: false)
    }

    static let pad = NSEdgeInsets(top: 3, left: 2, bottom: 3, right: 2)

    static func padded(_ frame: NSRect) -> NSRect {
        NSRect(x: frame.minX - pad.left, y: frame.minY - pad.top, width: frame.width + pad.left + pad.right, height: frame.height + pad.top + pad.bottom)
    }

    static func line(_ string: String, font: LoomFont, color: CGColor?, maxWidth: CGFloat) -> (line: CTLine, width: CGFloat, fullWidth: CGFloat) {
        var line = LoomCoreTextBackend.line(string, font: font, ink: color)
        let fullWidth = LoomTypesetter.lineWidth(line)
        var width = fullWidth
        if width > maxWidth {
            let token = LoomCoreTextBackend.line("\u{2026}", font: font, ink: color)
            if let cut = CTLineCreateTruncatedLine(line, Double(maxWidth), .end, token) {
                line = cut
                width = min(maxWidth, LoomTypesetter.lineWidth(line))
            }
        }
        return (line, ceil(width), fullWidth)
    }

    static func lineHeight(_ font: LoomFont) -> (height: CGFloat, baseline: CGFloat) {
        let ctFont = font as CTFont
        let lineHeight = floor(CTFontGetAscent(ctFont) + CTFontGetDescent(ctFont))
        let spacing = floor(lineHeight * 0.12)
        return (lineHeight + spacing, floor(lineHeight - spacing * 2) + LoomTextBaseline.lift(font, lineHeight: lineHeight, spacing: spacing))
    }

    static func lineImage(_ string: String, font: LoomFont, color: CGColor, maxWidth: CGFloat, scale: CGFloat) -> TitleRaster {
        let (line, width, fullWidth) = LoomTokenizedView.line(string, font: font, color: color, maxWidth: maxWidth)
        let metrics = lineHeight(font)
        let baseline = metrics.baseline
        let size = NSSize(width: width, height: metrics.height)
        let full = padded(NSRect(origin: .zero, size: size)).size
        let pw = Int((full.width * scale).rounded()), ph = Int((full.height * scale).rounded())
        guard pw > 0, ph > 0, let ctx = LoomRasterSpace.context(width: pw, height: ph) else {
            return TitleRaster(image: nil, size: size, fittingWidth: nil)
        }
        ctx.scaleBy(x: scale, y: scale)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setAllowsFontSubpixelPositioning(true)
        ctx.setShouldSubpixelPositionFonts(true)
        ctx.setAllowsFontSmoothing(scale == 1)
        ctx.setShouldSmoothFonts(scale == 1)
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: pad.left, y: pad.bottom + size.height - baseline)
        CTLineDraw(line, ctx)
        let image = ctx.makeImage()
        let fittingWidth = image != nil && fullWidth <= maxWidth ? fullWidth : nil
        return TitleRaster(image: image, size: size, fittingWidth: fittingWidth)
    }

    private var maxTokenWidth: CGFloat { bounds.width - 10 - LoomTokenFlow.tokenChrome }

    private func renderToken(_ t: TokenLayer) {
        let key = t.token.title
        let scale = self.scale
        let image: TitleRaster
        if let drawn = titles.raster(of: key, scale: scale) {
            image = drawn
        } else {
            image = LoomTokenizedView.lineImage(key, font: style.font, color: style.underSelectColor, maxWidth: maxTokenWidth, scale: scale)
            titles.store(image, of: key, fittingWidth: image.fittingWidth, scale: scale)
        }
        let placed = LoomTokenFlow.token(title: image.size, clear: clearSize)
        t.bounds = CGRect(origin: .zero, size: placed.size)
        t.cornerRadius = LoomTokenFlow.tokenHeight / 2
        t.title.contents = image.image
        t.title.contentsScale = scale
        t.title.frame = LoomTokenizedView.padded(placed.title)
        t.clear.contents = style.clearImage
        t.clear.contentsScale = scale
        t.clear.frame = placed.clear
    }

    private func tokenColor(_ t: TokenLayer) -> CGColor {
        switch LoomTokenInk(selected: t.isSelected, failed: t.isFailed) {
        case .accent: return style.accentColor
        case .accentSelected: return style.accentSelectColor
        case .failed: return style.redColor
        case .failedSelected:
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            (style.redColor.native.usingColorSpace(.sRGB) ?? style.redColor.native).getRed(&r, green: &g, blue: &b, alpha: &a)
            return NSColor(red: LoomTokenInk.lighter(r), green: LoomTokenInk.lighter(g), blue: LoomTokenInk.lighter(b), alpha: a).cgColor
        }
    }

    private func paintTokens() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let selected = selectedIndex.flatMap { $0 < tokens.count ? tokens[$0].id : nil }
        for t in tokenLayers {
            t.isSelected = selected == t.token.id
            t.isFailed = failed.contains(t.token.id)
            t.backgroundColor = tokenColor(t)
        }
        CATransaction.commit()
    }

    public func addTokens(_ added: [LoomInputToken], animated: Bool) {
        guard !added.isEmpty else { return }
        appendLayers(added)
        didAddTokens(animated: animated)
    }

    private func appendLayers(_ added: [LoomInputToken]) {
        tokens.append(contentsOf: added)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for token in added {
            let t = TokenLayer(token)
            renderToken(t)
            t.isFailed = failed.contains(token.id)
            t.backgroundColor = tokenColor(t)
            container.addSublayer(t)
            tokenLayers.append(t)
        }
        CATransaction.commit()
    }

    private func didAddTokens(animated: Bool, scrollLimit: CGFloat? = nil) {
        if !input.string.isEmpty { input.string = "" }
        textChanged()
        layoutContainer(animated: animated)
        scroll(to: scrollLimit ?? contentHeight)
        onTokens?(tokens)
    }

    public func removeTokens(_ ids: [Int64], animated: Bool) {
        guard let removal = LoomTokenRemoval(of: ids, from: tokens, selected: selectedIndex, sharesTitles: titles.count < tokens.count) else { return }
        tokens = removal.tokens
        removal.unusedTitles.forEach { titles.forget($0) }
        tokenLayers.removeAll { layer in
            guard removal.removed.contains(layer.token.id) else { return false }
            fadeOut(layer, animated: animated)
            return true
        }
        selectedIndex = removal.selected
        layoutContainer(animated: animated)
        onTokens?(tokens)
    }

    public func setTokens(_ list: [LoomInputToken], animated: Bool) {
        let previousScrollLimit = scrolling.limit
        let removed = LoomTokenChange.removed(from: tokens, to: list)
        if !removed.isEmpty { removeTokens(removed.map(\.id), animated: animated) }
        let change = LoomTokenChange(from: tokens, to: list)
        if !change.added.isEmpty { appendLayers(change.added) }
        if change.rearranged {
            let arrangement = LoomTokenArrangement(from: tokens, to: list, selected: selectedIndex)
            tokenLayers = arrangement.order.map { tokenLayers[$0] }
            for index in arrangement.renamed {
                let layer = tokenLayers[index]
                titles.forget(layer.token.title)
                layer.token = list[index]
                renderToken(layer)
            }
            tokens = list
            selectedIndex = arrangement.selected
        }
        if !change.added.isEmpty {
            didAddTokens(animated: animated, scrollLimit: previousScrollLimit)
        } else if change.rearranged {
            layoutContainer(animated: animated)
        }
        if change.rearranged, let host { NSAccessibility.post(element: host, notification: .layoutChanged) }
    }

    private func fadeOut(_ t: TokenLayer, animated: Bool) {
        guard animated else {
            t.removeFromSuperlayer()
            return
        }
        let from = t.presentation()?.opacity ?? t.opacity
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak t] in t?.removeFromSuperlayer() }
        t.opacity = 0
        t.add(LoomTokenMotion.ease.animation(keyPath: "opacity", from: from, to: Float(0)), forKey: "opacity")
        if !LoomTokenizedView.reducesMotion {
            let shrunk = CATransform3D(LoomTokenMotion.popped(t.bounds.size))
            let current = t.presentation()?.transform ?? t.transform
            t.transform = shrunk
            t.add(LoomTokenMotion.shrink.animation(keyPath: "transform", from: NSValue(caTransform3D: current), to: NSValue(caTransform3D: shrunk)), forKey: "transform")
        }
        CATransaction.commit()
    }

    static var reducesMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    public func markAsFailed(_ ids: [Int64], animated: Bool) {
        failed = Set(ids)
        paintTokens()
        let shaking = tokenLayers.filter { failed.contains($0.token.id) }
        shaking.forEach(shake)
        if !shaking.isEmpty { NSSound.beep() }
    }

    public func removeAllFailed(animated: Bool) {
        failed = []
        paintTokens()
    }

    private func shake(_ t: TokenLayer) {
        let a = CABasicAnimation(keyPath: "position")
        a.duration = 0.04
        a.repeatCount = 4
        a.autoreverses = true
        a.isRemovedOnCompletion = true
        a.fromValue = NSValue(point: NSPoint(x: t.position.x - 3, y: t.position.y))
        a.toValue = NSValue(point: NSPoint(x: t.position.x + 3, y: t.position.y))
        t.add(a, forKey: "position")
    }

    public func addTooltip(for id: Int64, text: String) {
        guard let t = tokenLayers.first(where: { $0.token.id == id }) else { return }
        t.toolTip = text as NSString?
        updateToolTips()
    }

    public func rect(forToken id: Int64) -> NSRect? {
        tokenLayers.first { $0.token.id == id }?.frame
    }

    public func hostRect(forToken id: Int64) -> NSRect? {
        rect(forToken: id).map(hostRect)
    }

    func hostRect(_ rect: NSRect) -> NSRect {
        scrolling.hostRect(rect, in: frame)
    }

    func visibleRect(_ rect: NSRect) -> NSRect? { scrolling.visibleRect(rect, in: frame) }

    private func removeToolTips() {
        for tag in toolTipTags { host?.removeToolTip(tag) }
        toolTipTags = []
    }

    private func updateToolTips() {
        removeToolTips()
        guard let host else { return }
        for t in tokenLayers {
            if let owner = t.toolTip { toolTipTags.append(host.addToolTip(hostRect(t.frame), owner: owner, userData: nil)) }
        }
    }

    public static func layout(widths: [CGFloat], width: CGFloat) -> (origins: [NSPoint], end: NSPoint, contentHeight: CGFloat) {
        LoomTokenFlow.layout(widths: widths, width: width)
    }

    public static func height(titles: [String], width: CGFloat, font: LoomFont = .systemFont(ofSize: 14)) -> CGFloat {
        let widths = titles.lazy.map { line($0, font: font, color: nil, maxWidth: width - 40).width + LoomTokenFlow.tokenChrome }
        return min(LoomTokenFlow.layout(widths: widths, width: width, heightOnly: true).contentHeight, LoomTokenFlow.maximumHeight)
    }

    private var appliedHeight = LoomTokenHeight()

    private func layoutContainer(animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let mainw = bounds.width
        let laid = LoomTokenFlow.layout(widths: tokenLayers.map(\.bounds.width), width: mainw)
        let reducesMotion = LoomTokenizedView.reducesMotion
        for (t, origin) in zip(tokenLayers, laid.origins) {
            let motion = LoomTokenMotion(isNew: t.fresh, animated: animated, reducesMotion: reducesMotion)
            move(t, to: origin, motion.move)
            if motion.fadesIn {
                let fadeIn = LoomTokenMotion.ease.animation(keyPath: "opacity", from: Float(0), to: Float(1))
                t.add(fadeIn, forKey: "opacity")
                t.clear.add(fadeIn, forKey: "opacity")
                if motion.pops {
                    let popped = CATransform3D(LoomTokenMotion.popped(t.bounds.size))
                    t.add(LoomTokenMotion.spring.animation(keyPath: "transform", from: NSValue(caTransform3D: popped), to: NSValue(caTransform3D: CATransform3DIdentity)), forKey: "transform")
                }
            }
            t.fresh = false
        }
        let placed = LoomTokenFlow.input(at: laid.end, width: mainw)
        inputFrame = placed.editor
        placeInput()
        move(placeholder, to: placed.placeholder, animated ? .slide : .jump)
        fade(placeholder, to: tokens.isEmpty ? 1 : 0, animated: animated)
        scrolling.content = laid.contentHeight
        resize(container, to: NSSize(width: mainw, height: contentHeight), animated: animated)
        CATransaction.commit()
        if let (height, isFirst) = appliedHeight.apply(contentHeight) {
            resizeSelf(height: height, animated: animated && !isFirst)
            if !isFirst || height != frame.height { onHeight?(height, animated) }
        }
        scroll(to: bounds.minY)
        if !toolTipTags.isEmpty || tokenLayers.contains(where: { $0.toolTip != nil }) { updateToolTips() }
    }

    private func move(_ l: CALayer, to p: NSPoint, _ move: LoomTokenMotion.Move) {
        guard l.position != p else { return }
        let from = l.presentation()?.position ?? l.position
        l.position = p
        guard move != .jump else { return }
        let curve = move == .spring ? LoomTokenMotion.spring : LoomTokenMotion.ease
        l.add(curve.animation(keyPath: "position", from: NSValue(point: from), to: NSValue(point: p)), forKey: "position")
    }

    private func fade(_ l: CALayer, to opacity: Float, animated: Bool) {
        guard l.opacity != opacity else { return }
        let from = l.presentation()?.opacity ?? l.opacity
        l.opacity = opacity
        if animated { l.add(LoomTokenMotion.ease.animation(keyPath: "opacity", from: from, to: opacity), forKey: "opacity") }
    }

    private func resize(_ l: CALayer, to size: NSSize, animated: Bool) {
        guard l.bounds.size != size else { return }
        let from = l.presentation()?.bounds ?? l.bounds
        l.bounds = NSRect(origin: .zero, size: size)
        if animated { l.add(LoomTokenMotion.ease.animation(keyPath: "bounds", from: NSValue(rect: from), to: NSValue(rect: l.bounds)), forKey: "bounds") }
    }

    private var shownBounds: NSRect?

    private func resizeSelf(height: CGFloat, animated: Bool) {
        let from = layer.presentation()?.bounds ?? shownBounds ?? bounds
        if frame.height != height { frame.size.height = height }
        if animated, from.height != layer.bounds.height {
            layer.add(LoomTokenMotion.ease.animation(keyPath: "bounds", from: NSValue(rect: from), to: NSValue(rect: layer.bounds)), forKey: "bounds")
        }
        shownBounds = bounds
    }

    private func setFrameSize(_ newSize: NSSize) {
        let widthChanged = newSize.width != size.width
        scrolling.size = newSize
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.bounds = bounds
        CATransaction.commit()
        if widthChanged {
            let previous = titles
            titles.removeAll()
            let width = maxTokenWidth
            let scale = self.scale
            for layer in tokenLayers where !titles.keep(layer.token.title, from: previous, width: width, scale: scale, drawnAt: layer.title.contentsScale) {
                renderToken(layer)
            }
            layoutContainer(animated: false)
        }
    }

    private func scroll(to y: CGFloat) {
        guard scrolling.move(to: y) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.bounds = bounds
        CATransaction.commit()
        placeInput()
        if !toolTipTags.isEmpty { updateToolTips() }
        flashKnob()
    }

    private func flashKnob() {
        guard let frame = scrolling.knob else {
            knob?.removeFromSuperlayer()
            knob = nil
            return
        }
        let knob = self.knob ?? {
            let l = CALayer()
            l.actions = LoomTokenizedView.noActions
            l.anchorPoint = .zero
            l.cornerRadius = 3
            l.loomContinuousCorners = true
            l.backgroundColor = NSColor(white: 0, alpha: 0.5).cgColor
            l.edgeAntialiasingMask = []
            l.opacity = 0
            layer.addSublayer(l)
            self.knob = l
            return l
        }()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        knob.frame = frame
        knob.opacity = 0
        let a = CAKeyframeAnimation(keyPath: "opacity")
        a.values = [1, 1, 0]
        a.keyTimes = [0, 0.64, 1]
        a.duration = 0.7
        a.isRemovedOnCompletion = true
        knob.add(a, forKey: "opacity")
        CATransaction.commit()
    }

    public var scrolls: Bool { scrolling.overflows }

    @discardableResult
    public func scrollWheel(with event: NSEvent) -> Bool {
        guard isEnabled, scrolls else { return false }
        scroll(to: scrolling.wheelTarget(event.scrollingDeltaY, precise: event.hasPreciseScrollingDeltas))
        return true
    }

    private func showPlaceholder() {
        let hidden = !input.string.isEmpty
        if placeholder.isHidden != hidden {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            placeholder.isHidden = hidden
            CATransaction.commit()
        }
    }

    private func textChanged() {
        showPlaceholder()
        revealCaret()
        if input.window?.firstResponder === input { setFocused(true) }
        onText?(input.string)
        selectedIndex = nil
    }

    private func setFocused(_ focused: Bool) {
        guard focused != isFocused else { return }
        isFocused = focused
        onFocus?(focused)
    }

    public func setString(_ string: String) {
        input.string = string
        textChanged()
    }

    public func textDidChange(_ notification: Notification) {
        LoomSingleLineEditor.normalize(input)
        textChanged()
        scroll(to: contentHeight)
    }

    public func textViewDidChangeSelection(_ notification: Notification) {
        if input.hasMarkedText() { showPlaceholder() }
        let previous = notification.userInfo?["NSOldSelectedCharacterRange"] as? NSRange
        caret.moved(from: previous, to: input.selectedRange())
        revealCaret()
    }

    public func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        isEnabled && onCommand?(commandSelector) == true || perform(command: commandSelector)
    }

    @discardableResult
    public func perform(command: Selector) -> Bool {
        let key: LoomTokenStep.Key?
        switch command {
        case #selector(NSResponder.moveLeft(_:)): key = selectedIndex == nil && LoomWritingDirection.resolvesRightToLeft(input.string) ? nil : .left
        case #selector(NSResponder.moveRight(_:)): key = .right
        case #selector(NSResponder.deleteBackward(_:)): key = .deleteBackward
        case #selector(NSResponder.insertNewline(_:)): key = .insertNewline
        default: key = nil
        }
        let step = LoomTokenStep(key, enabled: isEnabled, text: input.selectedRange(), selected: selectedIndex, count: tokens.count, removesAtStart: onDeleteAtStart != nil)
        apply(step.action)
        return step.handled
    }

    private func apply(_ action: LoomTokenStep.Action) {
        switch action {
        case .keep: break
        case let .select(index): selectedIndex = index
        case .edit:
            selectedIndex = nil
            input.setSelectedRange(NSRange(location: (input.string as NSString).length, length: 0))
        case let .remove(index):
            removeTokens([tokens[index].id], animated: true)
            apply(LoomTokenStep.afterRemoving(index, count: tokens.count))
        case .removeAtStart: onDeleteAtStart?()
        }
    }

    public func focus() {
        guard isEnabled else { return }
        input.window?.makeFirstResponder(input)
    }

    private var press = LoomTokenPress<TokenLayer>()

    private func hit(_ p: NSPoint) -> LoomTokenHit<TokenLayer>? {
        LoomTokenHit(at: p, in: tokenLayers, frame: \.frame, clear: \.clear.frame)
    }

    public func mouseDown(at p: NSPoint) {
        let onPlaceholder = placeholder.opacity > 0 && !placeholder.isHidden && placeholder.frame.contains(p)
        if press.press(hit(p), enabled: isEnabled, placeholder: onPlaceholder) { focus() }
    }

    public func mouseUp(at p: NSPoint) {
        switch press.release(hit(p), enabled: isEnabled) {
        case let .remove(layer): removeTokens([layer.token.id], animated: true)
        case let .select(layer):
            focus()
            selectedIndex = tokens.firstIndex(of: layer.token)
        case nil: break
        }
    }

    public func accessibilityChildren(parent: NSView) -> [Any] {
        var children: [Any] = tokenLayers.map { t in
            let e = LoomTokenAccessibility()
            e.setAccessibilityRole(.button)
            e.setAccessibilityParent(parent)
            e.field = self
            e.token = t
            return e
        }
        children.append(input)
        return children
    }
}

final class LoomTokenAccessibility: NSAccessibilityElement {
    weak var field: LoomTokenizedView?
    weak var token: LoomTokenizedView.TokenLayer?

    override func accessibilityLabel() -> String? { token?.token.title }
    override func isAccessibilitySelected() -> Bool { token?.isSelected == true }

    override func accessibilityFrame() -> NSRect {
        guard let field, let host = field.host, let token, token.superlayer != nil, token.opacity > 0 else { return .zero }
        guard let visible = field.visibleRect(token.frame) else { return .zero }
        return NSAccessibility.screenRect(fromView: host, rect: visible)
    }
}

extension LoomView {
    func tokenField(at p: CGPoint) -> LoomTokenizedView? {
        guard tokenFieldControls > 0, let e = hit(runtime.root, p, { $0.kind == .tokenField })?.0 else { return nil }
        return (natives[ObjectIdentifier(e)] as? LoomTokenFieldControl)?.field
    }

    func tokenFieldPoint(_ field: LoomTokenizedView, _ p: CGPoint) -> CGPoint {
        field.localPoint(field.input.superview.map { convert(p, to: $0) } ?? p)
    }

    func tokenFieldMouseDown(_ p: CGPoint) -> Bool {
        guard let field = tokenField(at: p) else { return false }
        tokenFieldTracking = field
        field.mouseDown(at: tokenFieldPoint(field, p))
        return true
    }

    func tokenFieldMouseUp(_ p: CGPoint) -> Bool {
        guard let field = tokenFieldTracking else { return false }
        tokenFieldTracking = nil
        field.mouseUp(at: tokenFieldPoint(field, p))
        return true
    }

    func tokenFieldScrollWheel(_ event: NSEvent) -> Bool {
        guard tokenFieldControls > 0, let field = tokenField(at: convert(event.locationInWindow, from: nil)) else { return false }
        return field.scrollWheel(with: event)
    }

    public func tokenRect(_ e: Element, token id: Int64) -> CGRect? {
        guard let field = (natives[ObjectIdentifier(e)] as? LoomTokenFieldControl)?.field, let rect = field.hostRect(forToken: id) else { return nil }
        return field.input.superview.map { convert(rect, from: $0) } ?? rect
    }
}
