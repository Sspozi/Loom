import AppKit
import LoomCore
import LoomCoreAnimationCA
import LoomGeometry
import LoomLayoutPlans

public protocol LoomInteractionSnapshotSource: AnyObject {
    var interactionSnapshot: CGImage? { get }
}

public final class LoomInteractionView: NSView {
    weak var host: LoomView?
    let elementId: String
    var capturesSnapshot = true

    init(host: LoomView, elementId: String) {
        self.host = host
        self.elementId = elementId
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override var isFlipped: Bool { true }

    public override var isHidden: Bool {
        didSet { if isHidden != oldValue { syncHold() } }
    }

    public override func makeBackingLayer() -> CALayer {
        let layer = LoomInteractionLayer()
        layer.onOpacity = { [weak self] in self?.syncHold() }
        return layer
    }

    fileprivate private(set) var isHeld = false

    private func syncHold() {
        let hold = LoomInteractionRules.isHeld(isHidden: isHidden, opacity: layer?.opacity)
        guard hold != isHeld, let host else { return }
        isHeld = hold
        host.setInteractionHeld(hold, id: elementId)
    }

    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    public override func accessibilityIsIgnored() -> Bool { true }

    public var elementSnapshot: CGImage? {
        capturesSnapshot ? host?.snapshot(id: elementId) : nil
    }

    public override func copy() -> Any {
        let view = NSView(frame: bounds)
        view.wantsLayer = true
        view.layer?.contents = elementSnapshot
        view.layer?.contentsGravity = .resize
        view.layer?.masksToBounds = true
        if let host = host, let e = host.element(id: elementId), let layer = e.renderObject as? CALayer {
            view.layer?.cornerRadius = layer.cornerRadius
        }
        return view
    }
}

final class LoomInteractionLayer: CALayer {
    var onOpacity: (() -> Void)?

    override var opacity: Float {
        didSet { if opacity != oldValue { onOpacity?() } }
    }
}

public extension LoomView {
    func interactionView(id: String) -> NSView? {
        interactionView(id: id, capturesSnapshot: true)
    }

    func interactionView(id: String, capturesSnapshot: Bool) -> NSView? {
        guard let e = element(id: id) else {
            dropInteractionProxy(id: id)
            return nil
        }
        let frame = rect(of: e)
        guard LoomInteractionRules.hasProxy(frame, in: bounds) else {
            dropInteractionProxy(id: id)
            return nil
        }
        let proxy: LoomInteractionView
        if let current = interactionProxies[id] {
            proxy = current
        } else {
            pruneDetachedInteractionProxies()
            proxy = LoomInteractionView(host: self, elementId: id)
            interactionProxies[id] = proxy
        }
        proxy.capturesSnapshot = capturesSnapshot
        if proxy.frame != frame { proxy.frame = frame }
        let cornerRadius = Self.interactionCornerRadius(e, frame: frame)
        if proxy.layer?.cornerRadius != cornerRadius { proxy.layer?.cornerRadius = cornerRadius }
        if proxy.superview !== self { addSubview(proxy, positioned: .below, relativeTo: nil) }
        return proxy
    }

    internal static func interactionCornerRadius(_ e: Element, frame: CGRect) -> CGFloat {
        LoomInteractionRules.cornerRadius(e.style, layer: (e.renderObject as? CALayer)?.cornerRadius ?? 0, size: frame.size)
    }

    internal func dropInteractionProxy(id: String) {
        guard let proxy = interactionProxies[id], LoomInteractionRules.canDrop(isHeld: proxy.isHeld, isHidden: interactionHidden.contains(id)) else { return }
        proxy.host = nil
        proxy.removeFromSuperview()
        interactionProxies[id] = nil
    }

    internal func pruneDetachedInteractionProxies() {
        guard !interactionProxies.isEmpty else { return }
        let live = LoomInteractionRules.liveIDs(under: runtime.root, among: Set(interactionProxies.keys))
        for id in Array(interactionProxies.keys) where !live.contains(id) { dropInteractionProxy(id: id) }
    }

    func setInteractionHidden(_ hidden: Bool, id: String) {
        invalidateRenderedText()
        concealInteraction(hidden, id: id)
        if !hidden, let proxy = interactionProxies[id] {
            proxy.host = nil
            proxy.removeFromSuperview()
            interactionProxies[id] = nil
        }
        concealInteractionLayer(hidden, id: id)
    }

    internal func setInteractionHeld(_ held: Bool, id: String) {
        invalidateRenderedText()
        concealInteraction(held, id: id)
        concealInteractionLayer(held, id: id)
    }

    private func concealInteraction(_ hidden: Bool, id: String) {
        var ids: Set<String> = []
        swap(&ids, &interactionHidden)
        LoomInteractionRules.conceal(id, hidden, in: &ids)
        swap(&ids, &interactionHidden)
    }

    private func concealInteractionLayer(_ hidden: Bool, id: String) {
        guard let layer = element(id: id)?.renderObject as? CALayer, layer.isHidden != hidden else { return }
        LoomLayerTransaction.still { layer.isHidden = hidden }
    }

    func snapshot(id: String) -> CGImage? {
        guard let e = element(id: id) else { return nil }
        if let source = (e.renderObject as? LoomLayer)?.hosted as? LoomInteractionSnapshotSource {
            return source.interactionSnapshot
        }
        if let layer = e.renderObject as? CALayer, layer.sublayers?.isEmpty ?? true, let contents = layer.contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID {
            return (contents as! CGImage)
        }
        let frame = rect(of: e)
        let scale = window?.loomRasterScale ?? 2
        guard let (width, height) = LoomInteractionRules.pixels(frame.size, scale: scale), let root = layer else { return nil }
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: LoomBitmap.rowBytes(width), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: 0, y: frame.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.translateBy(x: -frame.minX, y: -frame.minY)
        let hiddenLayer = e.renderObject as? CALayer
        let wasHidden = hiddenLayer?.isHidden ?? false
        if wasHidden { hiddenLayer?.isHidden = false }
        root.render(in: ctx)
        if wasHidden { hiddenLayer?.isHidden = true }
        return ctx.makeImage()
    }

    internal func applyInteractionHidden() {
        for id in interactionHidden {
            guard let layer = element(id: id)?.renderObject as? CALayer, !layer.isHidden else { continue }
            layer.isHidden = true
        }
    }
}

typealias LoomPressedGlass = GlassPressEntry<Element, CALayer, CATransform3D, NSView>

extension LoomView {
    func followGlassPress(_ glass: Element, press: CATransform3D?, spring: LoomSpring?) {
        guard let change = LoomPressedGlass.update(&pressedGlass, element: glass, layer: glass.renderObject as? CALayer, press: press, collect: { entry in
            for e in renderer.controls.values where LoomView.isInside(e, glass) {
                if let view = nativeView(for: e) { entry.views.insert(view) }
            }
        }) else { return }
        for view in change.views { followPress(view.layer, fallback: view.superview?.layer, change.entry, spring: spring) }
    }

    func dropReleasedGlass() {
        for (key, entry) in pressedGlass where entry.released {
            pressedGlass[key] = nil
            for view in entry.views.live { followPress(view.layer, fallback: nil, nil, spring: nil) }
        }
    }
}

extension LoomHostedSubviewPressModel.Change {
    func animate(in view: LoomView, key: String) {
        let center = view.convertToLayer(CGPoint(x: region.rect.midX, y: region.rect.midY))
        for subview in view.subviews where region.rect.contains(subview.frame) {
            guard let layer = subview.layer else { continue }
            let target = CATransform3D(region.transform(center: center, anchor: layer.position))
            let spring = LoomView.pressSpring(keyPath: "transform", on: pressed)
            let values = GlassPressDispatchPolicy.endpoints(pressed: pressed, identity: CATransform3DIdentity, target: target)
            spring.fromValue = NSValue(caTransform3D: values.from)
            spring.toValue = NSValue(caTransform3D: values.to)
            layer.add(spring, forKey: key)
        }
    }
}

extension LoomView {
    public func hostedGlassView(id: String) -> NSView? {
        guard let e = element(id: id), let l = e.renderObject as? LoomLayer else { return nil }
        return l.surface?.hostedGlass?.glass.view
    }
}

final class LoomDropSession {
    let contents: LoomDropContents
    var targets = LoomDropTargets()

    init(_ board: NSPasteboard) {
        let types = Set(board.types ?? [])
        var fileURLPaths: [String] = []
        if types.contains(.fileURL), let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] {
            fileURLPaths = urls.map { $0.path }
        }
        var legacyFilenames: [String] = []
        if fileURLPaths.isEmpty, types.contains(LoomDropSession.filenames), let list = board.propertyList(forType: LoomDropSession.filenames) as? [String] {
            legacyFilenames = list
        }
        let hasString = types.contains(.string)
        contents = LoomDropPlan.makeContents(
            fileURLPaths: fileURLPaths,
            legacyFilenames: legacyFilenames,
            hasImageType: types.contains(.tiff) || types.contains(.png),
            hasStringType: hasString,
            stringValue: hasString ? board.string(forType: .string) : nil,
            boardName: board.name.rawValue
        )
    }

    static let filenames = NSPasteboard.PasteboardType("NSFilenamesPboardType")
    static let types: [NSPasteboard.PasteboardType] = [.fileURL, filenames, .tiff, .png, .string]

    static func types(_ kinds: UInt8) -> [NSPasteboard.PasteboardType] {
        var types: [NSPasteboard.PasteboardType] = []
        if LoomDropPlan.acceptsKind(kinds, DropKinds.files) { types += [.fileURL, filenames] }
        if LoomDropPlan.acceptsKind(kinds, DropKinds.image) { types += [.tiff, .png] }
        if LoomDropPlan.acceptsKind(kinds, DropKinds.text) { types.append(.string) }
        return types
    }
}

public protocol LoomHostDropTarget: AnyObject {
    var dropTypes: [NSPasteboard.PasteboardType] { get }
    func update(_ sender: NSDraggingInfo) -> NSDragOperation
    func perform(_ sender: NSDraggingInfo) -> Bool
    func exit()
}

final class LoomDropShieldView: NSView {
    weak var owner: LoomView?
    var kinds: UInt8 = 0

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { owner?.draggingEntered(sender) ?? [] }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { owner?.draggingUpdated(sender) ?? [] }
    override func draggingExited(_ sender: NSDraggingInfo?) { owner?.draggingExited(sender) }
    override func draggingEnded(_ sender: NSDraggingInfo) { owner?.draggingEnded(sender) }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { owner?.prepareForDragOperation(sender) ?? false }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { owner?.performDragOperation(sender) ?? false }
}

extension LoomView {
    func hostDropTarget(for board: NSPasteboard) -> LoomHostDropTarget? {
        guard let hostDrop, board.availableType(from: hostDrop.dropTypes) != nil else { return nil }
        return hostDrop
    }

    func syncDropShield() {
        var union = CGRect.null
        var kinds: UInt8 = 0
        for anchor in renderer.raised.values {
            guard let e = anchor.element, e.rendered, e.style.onDrop != nil || e.style.onDropHover != nil, !e.style.disabled, !e.style.hidden else { continue }
            union = union.union(rect(of: e))
            kinds |= e.style.dropKinds
        }
        guard let area = LoomDropPlan.clampedShieldArea(union: union, bounds: bounds) else {
            if let shield = dropShield {
                dropShield = nil
                shield.unregisterDraggedTypes()
                shield.removeFromSuperview()
            }
            return
        }
        let shield: LoomDropShieldView
        if let existing = dropShield {
            shield = existing
        } else {
            shield = LoomDropShieldView(frame: area)
            shield.owner = self
            dropShield = shield
        }
        if shield.kinds != kinds {
            shield.kinds = kinds
            shield.unregisterDraggedTypes()
            shield.registerForDraggedTypes(LoomDropSession.types(kinds))
        }
        if shield.frame != area { shield.frame = area }
        if shield.superview !== self || subviews.last !== shield { addSubview(shield, positioned: .above, relativeTo: nil) }
    }

    func registerDropTypesIfNeeded() {
        guard runtime.dropTargets, !dropRegistered else { return }
        dropRegistered = true
        registerForDraggedTypes(LoomDropSession.types)
    }

    @discardableResult
    private func retarget(_ session: LoomDropSession, at p: CGPoint?) -> Bool {
        let kinds = session.contents.kinds
        let top = p.flatMap { hit(runtime.root, $0, { LoomDropTargets.accepts($0, kinds: kinds) })?.0 }
        let (left, entered) = session.targets.move(to: LoomDropTargets.chain(from: top, kinds: kinds))
        let arguments = session.contents.hoverArguments(revealed: trust >= .app)
        for e in left {
            if let action = e.style.onDropHover { runtime.perform(action: action, on: e, arguments: [.bool(false)] + arguments) }
        }
        for e in entered {
            if let action = e.style.onDropHover { runtime.perform(action: action, on: e, arguments: [.bool(true)] + arguments) }
        }
        return !left.isEmpty || !entered.isEmpty
    }

    private func dragOperation(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let session = dropSession, session.contents.kinds != 0 else { return [] }
        let p = convert(sender.draggingLocation, from: nil)
        if retarget(session, at: p) {
            updateNow()
            if retarget(session, at: p) { updateNow() }
        }
        return LoomDropPlan.shouldShowCopyOperation(hasTargets: !session.targets.isEmpty) ? .copy : []
    }

    private func endDropSession() {
        guard let session = dropSession else { return }
        dropSession = nil
        if retarget(session, at: nil) { updateNow() }
    }

    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if let host = hostDropTarget(for: sender.draggingPasteboard) { return host.update(sender) }
        if let operation = documentTextInput?.dragOperation(sender, at: convert(sender.draggingLocation, from: nil)) { return operation }
        endDropSession()
        dropSession = LoomDropSession(sender.draggingPasteboard)
        return dragOperation(sender)
    }

    public override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if let host = hostDropTarget(for: sender.draggingPasteboard) { return host.update(sender) }
        if let operation = documentTextInput?.dragOperation(sender, at: convert(sender.draggingLocation, from: nil)) { return operation }
        return dragOperation(sender)
    }

    public override func draggingExited(_ sender: NSDraggingInfo?) {
        hostDrop?.exit()
        documentTextInput?.endDrag()
        endDropSession()
    }

    public override func draggingEnded(_ sender: NSDraggingInfo) {
        hostDrop?.exit()
        documentTextInput?.endDrag()
        endDropSession()
    }

    public override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if let host = hostDropTarget(for: sender.draggingPasteboard) { return !host.update(sender).isEmpty }
        return dropSession != nil || documentTextInput != nil
    }

    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if let host = hostDropTarget(for: sender.draggingPasteboard) { return host.perform(sender) }
        if let input = documentTextInput, let handled = input.performDrop(sender, at: convert(sender.draggingLocation, from: nil)) {
            input.endDrag()
            return handled
        }
        guard let session = dropSession else { return false }
        let p = convert(sender.draggingLocation, from: nil)
        let contents = session.contents
        let target = hit(runtime.root, p, { LoomDropTargets.accepts($0, kinds: contents.kinds) && $0.style.onDrop != nil })?.0
        if let e = target, let action = e.style.onDrop {
            runtime.perform(action: action, on: e, arguments: contents.dropArguments)
        }
        endDropSession()
        return target != nil
    }
}

enum LoomCheckboxMotion {
    static let fadeDuration: CFTimeInterval = LoomCheckboxMotionPlan.fadeDuration
    static let scaleDuration: CFTimeInterval = LoomCheckboxMotionPlan.scaleDuration
    static let mass: CGFloat = LoomCheckboxMotionPlan.mass
    static let stiffness: CGFloat = LoomCheckboxMotionPlan.stiffness
    static let damping: CGFloat = LoomCheckboxMotionPlan.damping
    static let hiddenScale: CGFloat = LoomCheckboxMotionPlan.hiddenScale
    static let settlingDuration: CFTimeInterval = {
        let s = CASpringAnimation()
        s.mass = mass
        s.stiffness = stiffness
        s.damping = damping
        return s.settlingDuration
    }()
    static let easeOut = CAMediaTimingFunction(name: .easeOut)
    static let linear = CAMediaTimingFunction(name: .linear)

    static let fadeIn = fade(from: 0, to: 1)
    static let fadeOut = fade(from: 1, to: 0)
    private struct Pivot: Hashable { let x: CGFloat, y: CGFloat }
    private static var bounces: [Pivot: (in: CASpringAnimation, out: CASpringAnimation)] = [:]

    static func hidden(pivot: CGPoint) -> CATransform3D {
        CATransform3D(LoomCheckboxMotionPlan.hiddenTransform(pivot: pivot))
    }

    static func bounces(pivot: CGPoint) -> (in: CASpringAnimation, out: CASpringAnimation) {
        let key = Pivot(x: pivot.x, y: pivot.y)
        if let b = bounces[key] { return b }
        let h = hidden(pivot: pivot)
        let b = (in: bounce(from: h, to: CATransform3DIdentity), out: bounce(from: CATransform3DIdentity, to: h))
        if LoomCheckboxMotionPlan.shouldResetCache(currentCount: bounces.count) { bounces.removeAll() }
        bounces[key] = b
        return b
    }

    static func fade(from: Float, to: Float) -> CABasicAnimation {
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = from
        a.toValue = to
        a.duration = fadeDuration
        a.timingFunction = easeOut
        return a
    }

    static func bounce(from: CATransform3D, to: CATransform3D) -> CASpringAnimation {
        let a = CASpringAnimation(keyPath: "transform")
        a.mass = mass
        a.stiffness = stiffness
        a.damping = damping
        a.duration = settlingDuration
        a.speed = LoomCheckboxMotionPlan.springSpeed(settlingDuration: settlingDuration)
        a.timingFunction = linear
        a.fromValue = NSValue(caTransform3D: from)
        a.toValue = NSValue(caTransform3D: to)
        return a
    }
}

final class CheckboxLayer: LoomLayer {
    final class Mark: CALayer {
        override func action(forKey event: String) -> CAAction? { NSNull() }
    }

    let mark = Mark()
    private(set) var selected = false
    private var configured = false
    private var pivot = CGPoint.zero
    private var hiddenTransform = LoomCheckboxMotion.hidden(pivot: .zero)

    override func commonInit() {
        super.commonInit()
        edgeAntialiasingMask = []
        contentsGravity = .center
        mark.contentsGravity = .center
        mark.opacity = 0
        mark.transform = hiddenTransform
        addSublayer(mark)
    }

    private func image(_ name: String, _ e: Element, theme: LoomTheme) -> (CGImage?, CGFloat) {
        guard !name.isEmpty else { return (nil, contentsScale) }
        if let img = theme.images?(name) { return (img, theme.resolvedImageScale(fallback: contentsScale)) }
        let scale = contentsScale
        let size = bounds.size == .zero ? CGSize(width: 20, height: 20) : bounds.size
        let color = theme.color(e.effectiveForeground, default: "accent")
        let k = ImageLayer.renderKey(name, size: size, color: ImageLayer.colorKey(color), scale: scale, element: e)
        if let cached = ImageLayer.cache.get(k) { return (cached, scale) }
        let img = ImageLayer.render(name, size: size, color: color, scale: scale, weight: k.weight, symbolSize: k.symbolSize, hidesMissingSymbol: k.hidesMissingSymbol)
        ImageLayer.cache.set(k, img)
        return (img, scale)
    }

    override func configure(_ e: Element, theme: LoomTheme) {
        let s = e.style
        let (base, baseScale) = image(s.image, e, theme: theme)
        if contentsScale != baseScale { contentsScale = baseScale }
        contents = base
        let (check, checkScale) = image(s.checkmark, e, theme: theme)
        if mark.contentsScale != checkScale { mark.contentsScale = checkScale }
        mark.contents = check
        let size = check.map { CGSize(width: CGFloat($0.width) / checkScale, height: CGFloat($0.height) / checkScale) } ?? bounds.size
        let p = LoomCheckboxMotionPlan.pivot(imageSize: size, scale: checkScale)
        if p != pivot {
            pivot = p
            hiddenTransform = LoomCheckboxMotion.hidden(pivot: p)
            if !selected && mark.animationKeys() == nil { mark.transform = hiddenTransform }
        }
        layoutContent()
        setSelected(s.value != 0, animated: configured)
        configured = true
    }

    func setSelected(_ on: Bool, animated: Bool) {
        guard on != selected else { return }
        selected = on
        let opacity: Float = on ? 1 : 0
        let target = on ? CATransform3DIdentity : hiddenTransform
        if animated {
            if mark.animation(forKey: "opacity") != nil || mark.animation(forKey: "transform") != nil, let p = mark.presentation() {
                mark.add(LoomCheckboxMotion.fade(from: p.opacity, to: opacity), forKey: "opacity")
                mark.add(LoomCheckboxMotion.bounce(from: p.transform, to: target), forKey: "transform")
            } else {
                let b = LoomCheckboxMotion.bounces(pivot: pivot)
                mark.add(on ? LoomCheckboxMotion.fadeIn : LoomCheckboxMotion.fadeOut, forKey: "opacity")
                mark.add(on ? b.in : b.out, forKey: "transform")
            }
        } else {
            mark.removeAllAnimations()
        }
        mark.opacity = opacity
        mark.transform = target
    }

    func reset() {
        configured = false
        selected = false
        contents = nil
        mark.removeAllAnimations()
        mark.contents = nil
        mark.opacity = 0
        mark.transform = hiddenTransform
    }

    override func layoutContent() {
        let b = CGRect(origin: .zero, size: bounds.size)
        if mark.bounds != b { mark.bounds = b }
        let c = CGPoint(x: b.midX, y: b.midY)
        if mark.position != c { mark.position = c }
    }
}

public enum LoomEasing {
    public static var easeOutCirc: CAMediaTimingFunction { CAMediaTimingFunction(controlPoints: 0, 0.55, 0.45, 1) }
    public static var easeInCirc: CAMediaTimingFunction { CAMediaTimingFunction(controlPoints: 0.55, 0, 1, 0.45) }
}

private extension LoomDrawerCurvePlan {
    var timingFunction: CAMediaTimingFunction {
        switch self {
        case .linear: return CAMediaTimingFunction(name: .linear)
        case .easeIn: return CAMediaTimingFunction(name: .easeIn)
        case .easeOut: return CAMediaTimingFunction(name: .easeOut)
        case .easeInOut: return CAMediaTimingFunction(name: .easeInEaseOut)
        case let .cubic(c1x, c1y, c2x, c2y): return CAMediaTimingFunction(controlPoints: c1x, c1y, c2x, c2y)
        }
    }
}

public struct LoomDrawerMotion: Equatable {
    public var duration: TimeInterval
    public var enter: CAMediaTimingFunction
    public var exit: CAMediaTimingFunction
    public var scrimEnter: CAMediaTimingFunction
    public var scrimExit: CAMediaTimingFunction

    public init(duration: TimeInterval, enter: CAMediaTimingFunction, exit: CAMediaTimingFunction, scrimEnter: CAMediaTimingFunction? = nil, scrimExit: CAMediaTimingFunction? = nil) {
        self.duration = duration.isFinite ? max(0, duration) : 0
        self.enter = enter
        self.exit = exit
        self.scrimEnter = scrimEnter ?? enter
        self.scrimExit = scrimExit ?? exit
    }

    public static func named(_ curve: String?, milliseconds: Double? = nil) -> LoomDrawerMotion {
        let plan = LoomDrawerMotionPlan.named(curve, milliseconds: milliseconds)
        return LoomDrawerMotion(
            duration: plan.duration,
            enter: plan.enter.timingFunction,
            exit: plan.exit.timingFunction,
            scrimEnter: plan.scrimEnter.timingFunction,
            scrimExit: plan.scrimExit.timingFunction
        )
    }
}

extension LoomView {
    static let liveDrawers = NSHashTable<LoomDrawer>.weakObjects()
}

private final class LoomDrawerSlot: LoomHostFramedControl {
    let view: NSView

    init(_ view: NSView) {
        self.view = view
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

private final class LoomDrawerSource {
    weak var drawer: LoomDrawer?
    var presented: LoomDrawer?
}

public final class LoomDrawer {
    public let view: LoomView
    public private(set) var content: LoomView
    public let motion: LoomDrawerMotion
    public var maximumPanelWidth: CGFloat = 304 { didSet { view.needsLayout = true } }
    public var minimumGap: CGFloat = 36 { didSet { view.needsLayout = true } }
    public var scrimOpacity: CGFloat = 0.32
    public var rightToLeft: Bool = LoomView.interfaceRightToLeft
    public var onDismiss: (() -> Void)?
    public static var reducesMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    public private(set) var isClosing = false
    private var keyMonitor: Any?
    private var slot = 0
    private let source = LoomDrawerSource()

    public init(content: LoomView, motion: LoomDrawerMotion = .named(nil)) {
        self.content = content
        self.motion = motion
        let source = self.source
        view = LoomView(document: LoomPlans.drawer, frame: .zero, media: { _, _ in source.drawer.map { LoomDrawerSlot($0.content) } }, trust: .app)
        source.drawer = self
        view.wantsLayer = true
        view.backgroundToken = "clear"
        view.autoresizingMask = [.width, .height]
        view.acceptsFocus = false
        view.onHostLayout = { [weak self] in self?.layout() }
        view.hostHitTest = { [weak self] _, fallback in self?.isClosing == true ? nil : fallback() }
        view.onHostPrimaryPointer = { [weak self] event, point in self?.pointer(event, at: point) ?? false }
        view.onWindowChange = { [weak self] change in
            guard case .attachment(nil) = change else { return }
            self?.removeKeyMonitor()
        }
        LoomView.liveDrawers.add(self)
        render()
    }

    deinit {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
    }

    public static func hosting(_ view: NSView) -> LoomDrawer? {
        LoomView.liveDrawers.allObjects.first { $0.view === view }
    }

    public var bounds: NSRect { view.bounds }

    private var geometry: DrawerGeometry {
        DrawerGeometry(size: bounds.size, maximumPanelWidth: maximumPanelWidth, minimumGap: minimumGap, rightToLeft: rightToLeft)
    }

    public var panelWidth: CGFloat { geometry.panelWidth }
    public var panelFrame: CGRect { geometry.panelFrame }

    private func render() {
        view.runtime.set("view", .record(["panels": .list([.string("panel:\(slot)")])]))
        view.updateNow()
    }

    private func layout() {
        if content.frame != panelFrame { content.frame = panelFrame }
    }

    public func present(in parent: NSView) {
        LoomView.liveDrawers.allObjects.filter { $0 !== self && $0.view.superview === parent }.forEach { $0.removeImmediately() }
        source.presented = self
        isClosing = false
        view.frame = parent.bounds
        parent.addSubview(view)
        content.frame = panelFrame
        content.layoutSubtreeIfNeeded()
        installKeyMonitor()
        animate(entering: true)
    }

    public func replaceContent(_ next: LoomView) {
        guard next !== content else { return }
        let transform = content.layer?.transform
        content = next
        next.frame = panelFrame
        slot += 1
        render()
        if let transform { next.layer?.transform = transform }
    }

    public func dismiss() {
        guard !isClosing else { return }
        isClosing = true
        removeKeyMonitor()
        animate(entering: false)
    }

    public func removeImmediately() {
        isClosing = true
        removeKeyMonitor()
        finish()
    }

    private func pointer(_ event: NSEvent, at point: CGPoint) -> Bool {
        switch event.type {
        case .leftMouseDown:
            if !panelFrame.contains(point) { dismiss() }
        case .leftMouseDragged:
            view.nextResponder?.mouseDragged(with: event)
        case .leftMouseUp:
            view.nextResponder?.mouseUp(with: event)
        default:
            return false
        }
        return true
    }

    func handleKeyDown(_ event: NSEvent) -> NSEvent? {
        switch LoomDrawerMotionPlan.keyDisposition(
            isClosing: isClosing,
            sameWindow: view.window != nil && event.window === view.window,
            keyCode: event.keyCode,
            hasCommand: event.modifierFlags.contains(.command)
        ) {
        case .passThrough:
            return event
        case .dismiss:
            dismiss()
            return nil
        case .swallow:
            return nil
        }
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self else { return event }
            return self.handleKeyDown(event)
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    private func finish() {
        view.removeFromSuperview()
        let callback = onDismiss
        onDismiss = nil
        source.presented = nil
        callback?()
    }

    static let slideKey = "loom.drawer.slide"
    static let scrimKey = "loom.drawer.scrim"

    private func animate(entering: Bool) {
        let duration = LoomDrawer.reducesMotion() ? 0 : motion.duration
        let slide = entering ? motion.enter : motion.exit
        let scrim = entering ? motion.scrimEnter : motion.scrimExit
        let offset = geometry.closedOffset
        let closed = NSColor.black.withAlphaComponent(0).cgColor
        let open = NSColor.black.withAlphaComponent(scrimOpacity).cgColor
        content.wantsLayer = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if !entering {
            if duration > 0 {
                CATransaction.setCompletionBlock { [weak self] in if self?.isClosing == true { self?.finish() } }
            }
        }
        func change(_ layer: CALayer?, _ keyPath: String, key: String, from: Any, to: Any, timing: CAMediaTimingFunction) {
            guard let layer else { return }
            let start = entering ? from : (layer.presentation()?.value(forKeyPath: keyPath) ?? layer.value(forKeyPath: keyPath) ?? to)
            let end = entering ? to : from
            layer.setValue(end, forKeyPath: keyPath)
            guard duration > 0 else { return }
            let animation = CABasicAnimation(keyPath: keyPath)
            animation.duration = duration
            animation.fromValue = start
            animation.toValue = end
            animation.timingFunction = timing
            layer.add(animation, forKey: key)
        }
        change(content.layer, "transform.translation.x", key: LoomDrawer.slideKey, from: offset, to: CGFloat.zero, timing: slide)
        change(view.layer, "backgroundColor", key: LoomDrawer.scrimKey, from: closed, to: open, timing: scrim)
        CATransaction.commit()
        if !entering, duration == 0 { finish() }
    }
}

public final class LoomDocumentModalView: LoomPresentationSlot {
    final class ContentSlot: LoomNativeSlot {
        let view: NSView

        init(wrapper: NSView) {
            view = wrapper
        }
    }

    public final class HostedControl: LoomNativeControl {
        public let view: NSView

        public init(view: NSView) {
            self.view = view
        }

        public func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    typealias Carrier = LoomDocumentModalCarrier

    public let loomView: LoomView
    public let containerHost = LoomPresentationHost(frame: .zero)
    public let contentView = LoomLayerSlot(interactive: true).view
    let contentControl: ContentSlot
    public var isOverlay = false
    public var redirectsMouse = false
    var isPassivePreview = false
    public var isMorphing = false
    public var onEvent: ((String, [Value]) -> Void)?
    public var onParentResize: ((NSSize) -> Void)?
    public var footerView: NSView?
    private let imageStore = LoomDocumentModalImageStore<CGImage>()
    private var containerBinding = ModalContainerBinding()
    private var context: LoomUIContext

    public var images: [String: CGImage] {
        get { imageStore.images }
        set { imageStore.images = newValue }
    }

    public init(frame: NSRect, chrome: LoomDocumentModal.Chrome) {
        contentView.autoresizesSubviews = false
        contentView.setAccessibilityElement(false)
        contentView.layerContentsRedrawPolicy = .never
        contentControl = ContentSlot(wrapper: contentView)
        imageStore.images = chrome.images
        footerView = chrome.footerView
        let chromeContext = imageStore.context(chrome.context)
        context = chromeContext
        loomView = LoomView(document: chrome.document, context: chromeContext, initialState: chrome.state, frame: NSRect(origin: .zero, size: frame.size), trust: .app, rendersInitially: false)
        super.init(frame: frame)
        route = { [weak self] hit, _ in
            guard let self else { return hit }
            return LoomDocumentModalViewPolicy.passesThrough(redirectsMouse: redirectsMouse, hitsChrome: hit === view || hit === loomView) ? nil : hit
        }
        view.layerContentsRedrawPolicy = .never
        view.autoresizingMask = [.width, .height]
        cursor = { LoomDocumentModal.host.arrowCursor() }
        loomView.autoresizingMask = [.width, .height]
        loomView.backgroundToken = "clear"
        loomView.acceptsFocus = false
        containerHost.followsElementFrame = true
        loomView.nativesFollowPaintOrder = true
        loomView.usesWindowPointerForPressTarget = { $0.kind == .button }
        loomView.media = { [weak self] element, _ in
            self?.makeMedia(element)
        }
        loomView.onEmit = { [weak self] event, args in
            self?.onEvent?(event, args)
        }
        loomView.onUpdate = { [weak self] _ in
            self?.syncContainer()
        }
        view.addSubview(loomView)
        LoomDocumentModalView.joinRunLoopCommit()
        syncContainer()
        if LoomDocumentModalViewPlan.shouldUpdateInitially(isPresented: containerBinding.isPresented, hasPendingUpdate: loomView.hasPendingUpdate) { loomView.updateNow() }
        containerHost.frame = containerFrame
    }

    public override var retainWhilePresented: Bool { true }
    public override var passive: Bool { isPassivePreview }
    public override var blocksScroll: Bool { LoomDocumentModalViewPolicy.blocksScroll(redirectsMouse: redirectsMouse) }

    public override func resize(from previous: CGSize) {
        let newSize = bounds.size
        LoomDocumentModalView.joinRunLoopCommit()
        for (name, value) in LoomDocumentModalViewPolicy.resizeStateValues(size: newSize) {
            loomView.runtime.set(name, value)
        }
        loomView.frame = bounds
        loomView.updateNow()
        onParentResize?(newSize)
    }

    public var containerElement: Element? { loomView.element(id: LoomDocumentModalViewPlan.containerElementID) }

    public var containerFrame: NSRect {
        LoomDocumentModalViewPlan.resolvedFrame(elementFrame: containerElement.map { loomView.layoutFrame(of: $0) })
    }

    public var pageFrame: NSRect {
        LoomDocumentModal.relativeFrame(loomView.element(id: LoomDocumentModalViewPlan.pageElementID).map { loomView.layoutFrame(of: $0) },
                                        container: containerFrame, missing: clipFrame)
    }

    public var clipFrame: NSRect {
        LoomDocumentModal.relativeFrame(loomView.element(id: LoomDocumentModalViewPlan.contentElementID).map { loomView.layoutFrame(of: $0) },
                                        container: containerFrame, missing: containerHost.bounds)
    }

    private func syncContainer() {
        switch containerBinding.update(containerElement, isMorphing: isMorphing) {
        case .unchanged:
            break
        case let .attach(element):
            if LoomDocumentModalViewPlan.shouldAttachContainer(isAttached: containerHost.superview != nil) { loomView.addSubview(containerHost) }
            loomView.setPresentationHosts([(element, containerHost)])
        case .detach:
            loomView.setPresentationHosts([])
            containerHost.removeFromSuperview()
        }
    }

    func reattachContainer(_ view: NSView) {
        guard view === containerHost else { return }
        loomView.addSubview(containerHost)
        containerHost.frame = containerFrame
    }

    public func set(_ values: [String: Value], animation: (duration: Double, curve: LoomCurve?)? = nil) {
        guard LoomDocumentModal.apply(values, to: loomView.runtime) else { return }
        LoomDocumentModalView.joinRunLoopCommit()
        if let animation { loomView.runtime.animateNextFlush(animation.duration, curve: animation.curve) }
        loomView.updateNow()
    }

    public func value(_ key: String) -> Value? {
        loomView.runtime.value(of: key)
    }

    public func refreshContent() {
        if let element = loomView.element(id: LoomDocumentModalViewPlan.contentElementID) { contentControl.applySlot(element) }
    }

    public func update(context: LoomUIContext) {
        LoomDocumentModalView.joinRunLoopCommit()
        let chromeContext = imageStore.context(context)
        self.context = chromeContext
        loomView.update(context: chromeContext)
        refreshContent()
    }

    #if DEBUG
    public func reload(_ document: Document) {
        LoomDocumentModalView.joinRunLoopCommit()
        loomView.reload(context: context, document: document)
        refreshContent()
    }
    #endif

    public static func joinRunLoopCommit() {
        CATransaction.setValue(true, forKey: LoomDocumentModalViewPlan.chromeTransactionKey)
    }

    func play(_ event: String, _ arguments: [Value], moving carriers: [Carrier] = [], content: NSView? = nil, flight: CALayer? = nil, holdsLastFrame: Bool = false, completion: (() -> Void)? = nil) {
        LoomDocumentModalView.joinRunLoopCommit()
        loomView.handle(event, arguments)
        LoomDocumentModalMotionPlan.run(carriers: carriers, movesValue: value("moves"), completion: completion) { carrier, id, end in
            switch carrier {
            case .chrome:
                return loomView.mirrorKeyframes(of: id, onto: view, holdsLastFrame: holdsLastFrame, completesWhenCut: true, completion: end)
            case .box:
                return loomView.mirrorKeyframes(of: id, onto: containerHost, holdsLastFrame: holdsLastFrame, completesWhenCut: true, completion: end)
            case .content:
                return content.map { loomView.mirrorKeyframes(of: id, onto: $0, holdsLastFrame: holdsLastFrame, completesWhenCut: true, completion: end) } ?? false
            case .flight:
                return flight.map { loomView.mirrorKeyframes(of: id, onto: $0, holdsLastFrame: holdsLastFrame, completesWhenCut: true, completion: end) } ?? false
            }
        }
        loomView.forgetKeyframeMirrors()
    }

    public func play(_ event: String, _ arguments: [Value], onto elements: [String: [String]]) {
        LoomDocumentModalView.joinRunLoopCommit()
        loomView.handle(event, arguments)
        for (carrier, ids) in elements {
            for id in ids {
                guard let layer = loomView.element(id: id)?.renderObject as? CALayer else { continue }
                loomView.mirrorKeyframes(of: LoomDocumentModalViewPlan.motionKey(for: carrier), onto: layer)
            }
        }
        loomView.forgetKeyframeMirrors()
    }

    private func makeMedia(_ element: Element) -> LoomNativeControl? {
        switch LoomDocumentModal.MediaSlot(element.style.image) {
        case .content: return contentControl
        case .footer: return footerView.map { HostedControl(view: $0) }
        case nil: return nil
        }
    }
}

private extension LoomDocumentModalImageStore where Image == CGImage {
    func context(_ context: LoomUIContext) -> LoomUIContext {
        var context = context
        base = context.theme.images
        context.theme.images = { [weak self] in self?.image(named: $0) }
        return context
    }
}
