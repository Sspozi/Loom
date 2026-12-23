import Foundation
import LoomCore
import LoomCoreAnimation
import LoomGeometry

final class LoomActionlessDelegate: NSObject, CALayerDelegate {
    static let shared = LoomActionlessDelegate()

    func action(for layer: CALayer, forKey event: String) -> CAAction? {
        NSNull()
    }
}

@inline(__always)
func loomFloorPixels(_ value: CGFloat, scale: CGFloat) -> CGFloat {
    let s = max(1, scale)
    return (value * s).rounded(.down) / s
}

enum LoomGravity: UInt8 {
    case resize, aspect, fill, center, left, right, top, bottom, topLeft, topRight, bottomLeft, bottomRight

    init(_ gravity: CALayerContentsGravity) {
        switch gravity.rawValue {
        case "resize": self = .resize
        case "resizeAspect": self = .aspect
        case "resizeAspectFill": self = .fill
        case "left": self = .left
        case "right": self = .right
        case "top": self = .top
        case "bottom": self = .bottom
        case "topLeft": self = .topLeft
        case "topRight": self = .topRight
        case "bottomLeft": self = .bottomLeft
        case "bottomRight": self = .bottomRight
        default: self = .center
        }
    }
}

extension CALayer {
    @objc var shownContents: AnyObject? { contents as AnyObject? }
}

class LoomMotionLayer: CALayer {
    final private(set) var appliedGravity: CALayerContentsGravity?
    private var knownGravity: LoomGravity?
    final private(set) var modelHasBackgroundFilters = false
    final private(set) var modelAnchorPoint = CGPoint(x: 0.5, y: 0.5)
    final private(set) var modelShadowOpacity: Float = 0
    final private(set) var modelMasksToBounds = false
    final private(set) var modelZPosition: CGFloat = 0
    final private(set) var modelHasSublayerTransform = false

    override func add(_ anim: CAAnimation, forKey key: String?) {
        super.add(anim, forKey: key)
        added(anim, forKey: key)
    }

    func added(_ anim: CAAnimation, forKey key: String?) {}

    override var contentsGravity: CALayerContentsGravity {
        get { super.contentsGravity }
        set {
            super.contentsGravity = newValue
            appliedGravity = newValue
            knownGravity = nil
        }
    }

    override var anchorPoint: CGPoint {
        get { super.anchorPoint }
        set {
            super.anchorPoint = newValue
            modelAnchorPoint = newValue
        }
    }

    override var shadowOpacity: Float {
        get { super.shadowOpacity }
        set {
            super.shadowOpacity = newValue
            modelShadowOpacity = newValue
        }
    }

    override var masksToBounds: Bool {
        get { super.masksToBounds }
        set {
            super.masksToBounds = newValue
            modelMasksToBounds = newValue
        }
    }

    override var backgroundFilters: [Any]? {
        get { super.backgroundFilters }
        set {
            super.backgroundFilters = newValue
            modelHasBackgroundFilters = newValue?.isEmpty == false
        }
    }

    override var zPosition: CGFloat {
        get { super.zPosition }
        set {
            super.zPosition = newValue
            modelZPosition = newValue
        }
    }

    override var sublayerTransform: CATransform3D {
        get { super.sublayerTransform }
        set {
            super.sublayerTransform = newValue
            modelHasSublayerTransform = !CATransform3DIsIdentity(newValue)
        }
    }

    final var gravity: LoomGravity {
        if let known = knownGravity { return known }
        let gravity = appliedGravity.map(LoomGravity.init) ?? .resize
        knownGravity = gravity
        return gravity
    }
}

extension CALayer: LoomPausableLayer {
    var hasParentLayer: Bool { superlayer != nil }
    var holdsAnimations: Bool { speed == 0 }
    var animationNames: [String] { animationKeys() ?? [] }

    func pausableAnimation(named name: String) -> LoomPausableAnimation? {
        animation(forKey: name).map {
            LoomPausableAnimation(repeatCount: $0.repeatCount, repeatDuration: $0.repeatDuration, isRemovedOnCompletion: $0.isRemovedOnCompletion)
        }
    }

    func removeAnimation(named name: String) { removeAnimation(forKey: name) }

    func forEachPausableChild(_ body: (LoomPausableLayer) -> Void) {
        sublayers?.forEach(body)
        if let mask { body(mask) }
    }
}

extension LoomLayer: LoomPauseMarkedLayer {}

class LoomLayer: LoomMotionLayer {
    private final var ownerLink: ElementLink?
    final var owner: Element? {
        get { ownerLink?.element }
        set { ownerLink = newValue?.link }
    }
    #if (DEBUG || LOOM_BENCH) && os(macOS)
    var gpuiDrawing: GPUIDrawing? { nil }
    #endif
    final var themeSlot: Int32 = -1
    final var themeBits: ThemeBits = []
    final var animating = false
    final var geometryOnly = false
    final var shapedCorners = false
    final var castsShadow = false
    final var animatesShadowPath = false
    final var animatesFromModel = false
    final var declaresMove = false
    final var surface: LoomSurface?
    final var curve: LoomCurve?
    final var colorCurve: LoomCurve?
    final var pixelSteps = false
    final var zIndexed = false
    final var keyframes: LoomKeyframes?
    final var sampledTrack: LoomSampledTrack?
    final var inactivePauseMark: UInt32 = 0
    weak var revealFlash: CALayer?
    var rasterSpace = LoomRasterSpace.sRGB
    var groupBackground: CGColor?
    var drawnBox: LoomDrawnBox?
    final var followStamps: [String: LoomFollowStamp] = [:]
    final var followHub: LoomFollowHub?
    var hosted: LoomHostedLayer?
    final private(set) var modelHasCompositingFilter = false

    override var compositingFilter: Any? {
        get { super.compositingFilter }
        set {
            super.compositingFilter = newValue
            modelHasCompositingFilter = newValue != nil
        }
    }

    var hostedKey: String?
    var hostedPlaying = false
    var hostedShown = false
    var hostedSize: CGSize?
    var hostedVisibleSince: CFTimeInterval = 0
    weak var hostedPlaybackAncestor: Element?
    var hostedRect = CGRect.null
    var hostedGeneration = -1
    weak var hostedScrollContent: CALayer?
    var hostedScrollID: ObjectIdentifier?
    var playingHostIndex: Int?
    static var geometryGeneration = 0
    var hasEffectSublayers = false
    var mayMove = false
    var hasFilters = false
    var pressTransform: CATransform3D?
    private(set) var modelOpacity: Float = 1
    private(set) var modelCornerRadius: CGFloat = 0
    private(set) var modelHasMask = false
    private(set) var modelCornerContinuous = false
    private(set) var modelMaskedCorners: CACornerMask = LoomCornerRadii.all

    func setCornerCurve(continuous: Bool) {
        guard continuous != modelCornerContinuous else { return }
        modelCornerContinuous = continuous
        loomContinuousCorners = continuous
    }

    func setMaskedCorners(_ mask: CACornerMask) {
        guard mask != modelMaskedCorners else { return }
        modelMaskedCorners = mask
        maskedCorners = mask
    }

    override var mask: CALayer? {
        get { super.mask }
        set {
            if let old = animatedImageMask, old !== newValue { old.setOwnerFlip(false, on: self) }
            super.mask = newValue
            modelHasMask = newValue != nil
        }
    }

    final func renderWithoutMask(in context: CGContext) {
        let mask = super.mask
        super.mask = nil
        render(in: context)
        super.mask = mask
    }

    final var slicedImageMask: LoomSlicedImageMask? {
        modelHasMask ? super.mask as? LoomSlicedImageMask : nil
    }

    final var animatedImageMask: LoomSlicedImageMask? {
        guard let mask = slicedImageMask, mask.previousOwnerFlip != nil else { return nil }
        return mask
    }

    override func added(_ anim: CAAnimation, forKey key: String?) {
        guard let key else { return }
        animatedImageMask?.follow(anim, forKey: key)
        noteFollowable(LoomNativeFollow.role(of: anim, forKey: key), forKey: key)
    }

    override func removeAnimation(forKey key: String) {
        let followed = forgetFollowable(forKey: key)
        super.removeAnimation(forKey: key)
        animatedImageMask?.removeAnimation(forKey: key)
        if followed { followHub?.note(self, move: LoomNativeFollow.moveKeys.contains(key)) }
    }

    override func removeAllAnimations() {
        let followed = forgetAllFollowable()
        super.removeAllAnimations()
        animatedImageMask?.removeAllAnimations()
        if followed { followHub?.note(self) }
    }

    override var opacity: Float {
        get { super.opacity }
        set {
            if newValue != modelOpacity, let hub = followHub, hub.active, superlayer != nil { hub.note(self) }
            super.opacity = newValue
            modelOpacity = newValue
        }
    }

    override var cornerRadius: CGFloat {
        get { super.cornerRadius }
        set {
            super.cornerRadius = newValue
            modelCornerRadius = newValue
        }
    }

    private var modelSpeed: Float = 1
    final var customTiming: Bool { modelSpeed != 1 || modelAnchorPoint != CGPoint(x: 0.5, y: 0.5) }

    override var speed: Float {
        get { super.speed }
        set {
            super.speed = newValue
            modelSpeed = newValue
        }
    }

    override init() {
        super.init()
        commonInit()
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) { fatalError() }

    func commonInit() {
        if anchorPoint != CGPoint(x: 0.5, y: 0.5) { anchorPoint = CGPoint(x: 0.5, y: 0.5) }
    }

    var motionActionless: Bool { false }

    override func action(forKey event: String) -> CAAction? {
        guard animating else { return NSNull() }
        if let c = colorCurve, LoomLayer.colorKeys.contains(event) { return curvedAction(forKey: event, curve: c) }
        guard let curve = curve else { return NSNull() }
        if geometryOnly && event != "position" && event != "bounds" { return NSNull() }
        if pixelSteps, event == "transform" || event == "position", let action = pixelStepAction(forKey: event, curve: curve) { return action }
        return curvedAction(forKey: event, curve: curve)
    }

    var shader: LoomShaderState?
    var contentHost: CALayer { shader?.source ?? surface?.childHost ?? self }

    func configure(_ e: Element, theme: LoomTheme) {}
    func layoutContent() {}
    var hasState: Bool { false }
}

final class FieldLayer: LoomLayer {
    struct Key: Equatable {
        let text: String
        let placeholder: String
        let secure: Bool
        let foreground: CGColor?
        let size: CGSize
        let scale: CGFloat
    }

    private(set) var preview: LoomLayer?
    var previewKey: Key?

    func show(_ p: LoomNativePreview, key: Key) {
        previewKey = key
        let l: LoomLayer
        if let existing = preview {
            l = existing
        } else {
            l = LoomLayer()
            l.anchorPoint = .zero
            addSublayer(l)
            preview = l
        }
        l.contentsScale = key.scale
        l.frame = p.frame
        l.contents = p.image
        l.isHidden = p.image == nil
    }

    func clearPreview() {
        previewKey = nil
        preview?.removeFromSuperlayer()
        preview = nil
    }

    var previewFrame: CGRect? {
        guard let p = preview, previewKey != nil else { return nil }
        return p.frame
    }
}

final class StreamedText {
    struct Band {
        let top: Int
        let image: CGImage
    }

    private struct Canvas {
        let plan: TextRasterizer.Plan
        let width: Int
        let height: Int
        let left: CGFloat
        let origin: CGPoint

        init?(_ box: TextBox, _ plan: TextRasterizer.Plan) {
            let new = plan.key, outset = TextLayer.outset
            guard let (fullWidth, height) = TextRasterizer.bitmapSize(new.size, scale: new.scale) else { return nil }
            self.plan = plan
            self.height = height
            left = new.mode == 0 ? outset.width : 0
            width = fullWidth - Int((outset.width - left) * 2 * new.scale)
            origin = TextLayer.origin(box, bounds: CGRect(origin: .zero, size: new.size), inset: new.inset, align: new.align)
        }

        func textY(_ row: Int) -> CGFloat {
            CGFloat(row) / plan.key.scale - TextLayer.outset.height - origin.y
        }

        func drawText(_ box: TextBox, in ctx: CGContext, bottom: Int, lines: ClosedRange<CGFloat>?) {
            let key = plan.key
            ctx.translateBy(x: 0, y: CGFloat(bottom))
            ctx.scaleBy(x: key.scale, y: -key.scale)
            ctx.translateBy(x: left, y: TextLayer.outset.height)
            TextLayer.drawText(box, in: ctx, bounds: CGRect(origin: .zero, size: key.size), color: key.color, inset: key.inset, align: key.align,
                               backingScale: key.scale, onEmptyCanvas: true, within: lines)
        }
    }

    static let bandHeight = 512
    private let lock = NSLock()
    private weak var image: CGImage?
    private var bands: [Band] = []
    private var pixels = (width: 0, height: 0)
    private var key: TextRasterizer.Key?
    private weak var box: TextBox?

    static func fillsBands(_ box: TextBox, _ plan: TextRasterizer.Plan) -> Bool {
        plan.size.height * plan.key.scale > CGFloat(4 * bandHeight) && box.drawsInBands
    }

    func draw(_ next: TextBox, _ plan: TextRasterizer.Plan) -> CGImage? {
        guard let canvas = Canvas(next, plan), LoomBitmap.rowBytes(canvas.width) * canvas.height >= LoomBitmap.ownedLimit else { return nil }
        lock.lock()
        defer { lock.unlock() }
        let kept = image == nil ? nil : keptRows(next, canvas)
        let source = image
        let drawn = LoomBitmap.draw(width: canvas.width, height: canvas.height, space: plan.key.space) { ctx in
            if let kept, let source {
                Self.copy(source, rows: kept.rows, in: ctx, width: canvas.width, height: canvas.height)
            }
            canvas.drawText(next, in: ctx, bottom: canvas.height, lines: kept.map { $0.top ... .infinity })
        }
        remember(next, canvas)
        (bands, image) = ([], drawn)
        return drawn
    }

    func drawBands(_ next: TextBox, _ plan: TextRasterizer.Plan) -> [Band]? {
        guard let canvas = Canvas(next, plan) else { return nil }
        lock.lock()
        defer { lock.unlock() }
        let kept = bands.isEmpty ? nil : keptRows(next, canvas)
        let keptRows = kept?.rows ?? 0
        var drawn: [Band] = []
        for (index, top) in stride(from: 0, to: canvas.height, by: Self.bandHeight).enumerated() {
            let height = min(Self.bandHeight, canvas.height - top)
            let old = index < bands.count ? bands[index] : nil
            if let old, old.image.height == height, top + height <= keptRows {
                drawn.append(old)
                continue
            }
            let rows = max(0, min(keptRows - top, height))
            let first = max(kept?.top ?? -.infinity, canvas.textY(top) - 1)
            let image = LoomBitmap.draw(width: canvas.width, height: height, space: plan.key.space) { ctx in
                if rows > 0, let old {
                    Self.copy(old.image, rows: rows, in: ctx, width: canvas.width, height: height)
                }
                canvas.drawText(next, in: ctx, bottom: height + top, lines: first ... max(first, canvas.textY(top + height) + 1))
            }
            guard let image else {
                forgetDrawing()
                return nil
            }
            drawn.append(Band(top: top, image: image))
        }
        remember(next, canvas)
        (bands, image) = (drawn, nil)
        return drawn
    }

    static func join(_ images: [CGImage], space: CGColorSpace) -> CGImage? {
        guard let width = images.first?.width else { return nil }
        let height = images.reduce(0) { $0 + $1.height }
        return LoomBitmap.draw(width: width, height: height, space: space) { ctx in
            ctx.setBlendMode(.copy)
            ctx.interpolationQuality = .none
            var bottom = height
            for image in images {
                bottom -= image.height
                ctx.draw(image, in: CGRect(x: 0, y: bottom, width: width, height: image.height))
            }
        }
    }

    func forget() {
        lock.lock()
        defer { lock.unlock() }
        forgetDrawing()
    }

    private func forgetDrawing() {
        (bands, image, key, box) = ([], nil, nil, nil)
    }

    private func remember(_ next: TextBox, _ canvas: Canvas) {
        (key, box, pixels) = (canvas.plan.key, next, (canvas.width, canvas.height))
    }

    private static func copy(_ image: CGImage, rows: Int, in ctx: CGContext, width: Int, height: Int) {
        ctx.saveGState()
        ctx.clip(to: CGRect(x: 0, y: height - rows, width: width, height: rows))
        ctx.setBlendMode(.copy)
        ctx.interpolationQuality = .none
        ctx.draw(image, in: CGRect(x: 0, y: height - image.height, width: width, height: image.height))
        ctx.restoreGState()
        ctx.clip(to: CGRect(x: 0, y: 0, width: width, height: height - rows))
    }

    private func keptRows(_ next: TextBox, _ canvas: Canvas) -> (top: CGFloat, rows: Int)? {
        let new = canvas.plan.key
        guard let old = key, let box, pixels.width == canvas.width, old.ink == box.inkVersion, old.mode == new.mode,
              pixels.height == canvas.height || !box.backgrounds.contains(where: { $0.shape == .pill || $0.shape == .block }) && !next.backgrounds.contains(where: { $0.shape == .pill || $0.shape == .block }),
              old.scale == new.scale, old.color == new.color, old.space == new.space, old.inset == new.inset,
              canvas.origin == TextLayer.origin(box, bounds: CGRect(origin: .zero, size: old.size), inset: old.inset, align: old.align),
              let top = next.unchangedHeight(since: box) else { return nil }
        let rows = Int(((top + canvas.origin.y + TextLayer.outset.height) * new.scale).rounded(.up))
        return rows > 0 && rows <= min(canvas.height, pixels.height) ? (top, rows) : nil
    }
}

final class TextRasterizer {
    static let shared = TextRasterizer()
    private let queue = DispatchQueue(label: "loom.text", qos: .userInitiated, attributes: .concurrent)
    private let tileQueue = DispatchQueue(label: "loom.text.tiles", qos: .userInitiated)
    struct Key: Hashable {
        let box: UInt64
        let ink: Int
        let color: CGColor
        let size: CGSize
        let scale: CGFloat
        let inset: Insets
        let align: Align
        let space: CGColorSpace
        let mode: UInt8

        func hash(into h: inout Hasher) {
            h.combine(box)
            h.combine(size.width)
            h.combine(size.height)
            h.combine(mode)
        }

        static func == (l: Key, r: Key) -> Bool {
            l.box == r.box && l.ink == r.ink && l.size == r.size && l.scale == r.scale && l.inset == r.inset && l.align == r.align && l.mode == r.mode
                && (l.color === r.color || l.color == r.color) && (l.space === r.space || l.space == r.space)
        }
    }

    struct Plan {
        let key: Key
        let size: CGSize
        let inset: Insets
        let align: Align
        let mode: UInt8

        static func gravity(_ mode: UInt8) -> CALayerContentsGravity {
            mode == 1 ? .left : (mode == 2 ? .right : .center)
        }
    }

    private let cache = LoomImageCache<Key>(byteLimit: 32 << 20, countLimit: 4000)
    var cacheBytes: Int { cache.bytes }
    var asyncEnabled = false
    private(set) var rendered = 0

    static func key(_ box: TextBox, _ color: CGColor, _ size: CGSize, _ scale: CGFloat, _ inset: Insets, _ align: Align, _ space: CGColorSpace, mode: UInt8 = 0) -> Key {
        Key(box: box.serial, ink: box.inkVersion, color: color, size: size, scale: scale, inset: inset, align: align, space: space, mode: mode)
    }

    static func plan(_ box: TextBox, color: CGColor, size: CGSize, scale: CGFloat, inset: Insets, align: Align, space: CGColorSpace, ink: (() -> CGRect?)? = nil) -> Plan {
        let o = TextLayer.outset
        if box.key.host == nil, align == .start || align == .end {
            let sideInset = align == .start ? inset.leading : inset.trailing
            if size.width >= ceil(sideInset + box.size.width + o.width) + 1, size.width - inset.horizontal >= box.size.width - 0.5 {
                let resolved = ink.map { $0() } ?? box.ink()
                let edgePad = (box.key.smooth ? 1.5 : 0.5) / max(1, scale)
                if align == .start {
                    let leftSafe = resolved.map { inset.leading + $0.minX >= edgePad } ?? (inset.leading >= o.width)
                    if leftSafe {
                        let rightExtent = resolved.map { max(box.size.width, $0.maxX) } ?? box.size.width
                        let cw = ceil(inset.leading + rightExtent + o.width)
                        if cw + 1 <= size.width {
                            let compactSize = CGSize(width: cw, height: size.height)
                            let compactInset = Insets(top: inset.top, leading: inset.leading, bottom: inset.bottom, trailing: 0)
                            let k = key(box, color, compactSize, scale, compactInset, .start, space, mode: 1)
                            return Plan(key: k, size: compactSize, inset: compactInset, align: .start, mode: 1)
                        }
                    }
                } else {
                    let rightSafe = resolved.map { inset.trailing + (box.size.width - $0.maxX) >= edgePad } ?? (inset.trailing >= o.width)
                    if rightSafe {
                        let leftOverhang = resolved.map { max(0, -$0.minX) } ?? 0
                        let cw = ceil(inset.trailing + box.size.width + leftOverhang + o.width)
                        if cw + 1 <= size.width {
                            let compactSize = CGSize(width: cw, height: size.height)
                            let compactInset = Insets(top: inset.top, leading: 0, bottom: inset.bottom, trailing: inset.trailing)
                            let k = key(box, color, compactSize, scale, compactInset, .end, space, mode: 2)
                            return Plan(key: k, size: compactSize, inset: compactInset, align: .end, mode: 2)
                        }
                    }
                }
            }
        }
        let k = key(box, color, size, scale, inset, align, space, mode: 0)
        return Plan(key: k, size: size, inset: inset, align: align, mode: 0)
    }

    func store(_ key: Key, _ image: CGImage, box: TextBox) {
        box.rasterized = true
        if let host = box.key.host as? RegisteredHostTextIdentity {
            if image.bytesPerRow * image.height <= 256 * 1024 {
                host.raster = (key, image)
            }
            return
        }
        cache.set(key, image, owner: box.rasterOwner)
    }

    private func keep(_ drawing: Drawing?, _ key: Key, box: TextBox) {
        switch drawing {
        case .image(let image): store(key, image, box: box)
        case .bands(let bands): cache.reserve(key, bytes: bands.reduce(0) { $0 + $1.image.bytesPerRow * $1.image.height }, owner: box.rasterOwner)
        case nil: break
        }
    }

    func purge() { cache.removeAll() }

    func discard(_ key: Key) { cache.remove { $0 == key } }

    func removeOrphans() { cache.removeOrphans() }

    func waitForPending() { queue.sync(flags: .barrier) {} }

    func frame(_ box: TextBox, color: CGColor, size: CGSize, scale: CGFloat, inset: Insets, align: Align, space: CGColorSpace) -> CGImage? {
        let key = TextRasterizer.key(box, color, size, scale, inset, align, space, mode: 3)
        if let cached = cache.get(key, owner: box.rasterOwner) { return cached }
        let image = TextRasterizer.draw(box, color: color, size: size, scale: scale, inset: inset, align: align, space: space)
        cache.set(key, image, owner: box.rasterOwner)
        return image
    }

    static func bitmapSize(_ size: CGSize, scale: CGFloat) -> (Int, Int)? {
        let o = TextLayer.outset
        guard size.width > 0, size.height > 0, let (bw, bh) = LoomRuntimeLimits.bitmap(width: size.width, height: size.height, scale: scale) else { return nil }
        let pw = bw + Int(o.width * 2 * scale), ph = bh + Int(o.height * 2 * scale)
        guard pw <= LoomRuntimeLimits.bitmapSide, ph <= LoomRuntimeLimits.bitmapSide, pw * ph <= LoomRuntimeLimits.bitmapPixels else { return nil }
        return (pw, ph)
    }

    static func draw(_ box: TextBox, color: CGColor, size: CGSize, scale: CGFloat, inset: Insets, align: Align, space: CGColorSpace, selection: (range: NSRange, color: CGColor)? = nil, spoiler: TextBox.SpoilerMode = .hidden) -> CGImage? {
        guard let (pw, ph) = bitmapSize(size, scale: scale) else { return nil }
        let o = TextLayer.outset
        return LoomBitmap.draw(width: pw, height: ph, space: space) { ctx in
            ctx.translateBy(x: 0, y: CGFloat(ph))
            ctx.scaleBy(x: scale, y: -scale)
            ctx.translateBy(x: o.width, y: o.height)
            TextLayer.drawText(box, in: ctx, bounds: CGRect(origin: .zero, size: size), color: color, inset: inset, align: align, backingScale: scale, selection: selection, spoiler: spoiler, onEmptyCanvas: true)
        }
    }

    static func tallBitmap(size: CGSize, scale: CGFloat) -> (width: Int, height: Int)? {
        let outset = TextLayer.outset
        let height = (size.height * scale).rounded(.up) + (outset.height * 2 * scale).rounded(.down)
        guard height > CGFloat(LoomRuntimeLimits.bitmapSide) else { return nil }
        let width = (size.width * scale).rounded(.up) + (outset.width * 2 * scale).rounded(.down)
        guard (1...CGFloat(LoomRuntimeLimits.bitmapSide)).contains(width),
              height <= CGFloat(LoomRuntimeLimits.bitmapPixels / Int(width)) else { return nil }
        return (Int(width), Int(height))
    }

    static let tileHeight = LoomRuntimeLimits.bitmapSide / 2

    func drawTiles(_ box: TextBox, key: Key, pixels: (width: Int, height: Int),
                   selection: (range: NSRange, color: CGColor)?, spoiler: TextBox.SpoilerMode,
                   complete: @escaping ([(frame: CGRect, image: CGImage)]) -> Void) -> DispatchWorkItem {
        let work = DispatchWorkItem {
            let outset = TextLayer.outset
            var tiles: [(frame: CGRect, image: CGImage)] = []
            for top in stride(from: 0, to: pixels.height, by: Self.tileHeight) {
                let height = min(Self.tileHeight, pixels.height - top)
                guard let bitmap = LoomBitmap(width: pixels.width, height: height, space: key.space) else { break }
                let ctx = bitmap.context
                ctx.translateBy(x: 0, y: CGFloat(height + top))
                ctx.scaleBy(x: key.scale, y: -key.scale)
                ctx.translateBy(x: outset.width, y: outset.height)
                TextLayer.drawText(box, in: ctx, bounds: CGRect(origin: .zero, size: key.size), color: key.color,
                                   inset: key.inset, align: key.align, backingScale: key.scale, selection: selection, spoiler: spoiler, onEmptyCanvas: true)
                guard let image = bitmap.makeImage() else { break }
                tiles.append((CGRect(x: -outset.width, y: CGFloat(top) / key.scale - outset.height,
                                     width: CGFloat(pixels.width) / key.scale, height: CGFloat(height) / key.scale), image))
            }
            let result = tiles.reduce(0) { $0 + $1.image.height } == pixels.height ? tiles : []
            DispatchQueue.main.async {
                LoomFrameCommit.deliver(refreshingShaders: true) { complete(result) }
            }
        }
        tileQueue.async(execute: work)
        return work
    }

    static func crop(_ box: TextBox, size: CGSize, scale: CGFloat, inset: Insets, align: Align, pw: Int, ph: Int) -> (x: Int, y: Int)? {
        guard LoomBitmap.rowBytes(pw) * ph < LoomBitmap.ownedLimit, let ink = box.ink(), !ink.isEmpty else { return nil }
        let o = TextLayer.outset
        let at = TextLayer.origin(box, bounds: CGRect(origin: .zero, size: size), inset: inset, align: align)
        let pad = box.smoothFonts(at: scale) ? TextBox.inkPad + 1 : TextBox.inkPad
        let minX = Int(((ink.minX + at.x + o.width) * scale).rounded(.down)) - pad
        let maxX = Int(((ink.maxX + at.x + o.width) * scale).rounded(.up)) + pad
        let minY = Int(((ink.minY + at.y + o.height) * scale).rounded(.down)) - pad
        let maxY = Int(((ink.maxY + at.y + o.height) * scale).rounded(.up)) + pad
        let mx = max(0, min(minX, pw - maxX)), my = max(0, min(minY, ph - maxY))
        guard mx > 0 || my > 0, pw - 2 * mx > 0, ph - 2 * my > 0 else { return nil }
        return (mx, my)
    }

    static func raster(_ box: TextBox, color: CGColor, size: CGSize, scale: CGFloat, inset: Insets, align: Align, space: CGColorSpace) -> CGImage? {
        let o = TextLayer.outset
        guard size.width > 0, size.height > 0, let (bw, bh) = LoomRuntimeLimits.bitmap(width: size.width, height: size.height, scale: scale) else { return nil }
        let pw = bw + Int(o.width * 2 * scale), ph = bh + Int(o.height * 2 * scale)
        guard pw <= LoomRuntimeLimits.bitmapSide, ph <= LoomRuntimeLimits.bitmapSide, pw * ph <= LoomRuntimeLimits.bitmapPixels else { return nil }
        if size == PickerEmojiRaster.size, let image = PickerEmojiRaster.raster(box, color: color, scale: scale, inset: inset, width: pw, height: ph, space: space) {
            return image
        }
        guard let c = crop(box, size: size, scale: scale, inset: inset, align: align, pw: pw, ph: ph) else {
            return draw(box, color: color, size: size, scale: scale, inset: inset, align: align, space: space)
        }
        return LoomBitmap.draw(width: pw - 2 * c.x, height: ph - 2 * c.y, space: space) { ctx in
            ctx.translateBy(x: CGFloat(-c.x), y: CGFloat(ph - c.y))
            ctx.scaleBy(x: scale, y: -scale)
            ctx.translateBy(x: o.width, y: o.height)
            TextLayer.drawText(box, in: ctx, bounds: CGRect(origin: .zero, size: size), color: color, inset: inset, align: align, backingScale: scale, onEmptyCanvas: true)
        }
    }

    static func raster(_ plan: Plan, box: TextBox, color: CGColor, scale: CGFloat, streamed: StreamedText? = nil) -> CGImage? {
        if let streamed, let image = streamed.draw(box, plan) { return image }
        if plan.mode == 0 {
            return raster(box, color: color, size: plan.size, scale: scale, inset: plan.inset, align: plan.align, space: plan.key.space)
        }
        let o = TextLayer.outset
        guard plan.size.width > 0, plan.size.height > 0, let (pw, bh) = LoomRuntimeLimits.bitmap(width: plan.size.width, height: plan.size.height, scale: scale) else { return nil }
        let ph = bh + Int(o.height * 2 * scale)
        guard pw <= LoomRuntimeLimits.bitmapSide, ph <= LoomRuntimeLimits.bitmapSide, pw * ph <= LoomRuntimeLimits.bitmapPixels else { return nil }
        var my = 0
        if LoomBitmap.rowBytes(pw) * ph < LoomBitmap.ownedLimit, let ink = box.ink(), !ink.isEmpty {
            let at = TextLayer.origin(box, bounds: CGRect(origin: .zero, size: plan.size), inset: plan.inset, align: plan.align)
            let pad = box.smoothFonts(at: scale) ? TextBox.inkPad + 1 : TextBox.inkPad
            let minY = Int(((ink.minY + at.y + o.height) * scale).rounded(.down)) - pad
            let maxY = Int(((ink.maxY + at.y + o.height) * scale).rounded(.up)) + pad
            let candidate = max(0, min(minY, ph - maxY))
            if candidate > 0, ph - 2 * candidate > 0 { my = candidate }
        }
        return LoomBitmap.draw(width: pw, height: ph - 2 * my, space: plan.key.space) { ctx in
            ctx.translateBy(x: 0, y: CGFloat(ph - my))
            ctx.scaleBy(x: scale, y: -scale)
            ctx.translateBy(x: 0, y: o.height)
            TextLayer.drawText(box, in: ctx, bounds: CGRect(origin: .zero, size: plan.size), color: color, inset: plan.inset, align: plan.align, backingScale: scale, onEmptyCanvas: true)
        }
    }

    enum Drawing {
        case image(CGImage)
        case bands([StreamedText.Band])
    }

    private struct Job {
        let plan: Plan
        let box: TextBox
        let color: CGColor
        let scale: CGFloat
        let streamed: StreamedText?
        let banded: Bool
        let completion: (Drawing?) -> Void

        func draw() -> Drawing? {
            if banded, let bands = streamed?.drawBands(box, plan) { return .bands(bands) }
            return TextRasterizer.raster(plan, box: box, color: color, scale: scale, streamed: streamed).map(Drawing.image)
        }
    }

    private struct LiveJob {
        let layer: LiveTextLayer
        let version: Int
        let raster: LiveTextLayer.Raster
    }

    private final class HostRaster {
        let layer: LiveTextLayer
        let version: Int
        var image: CGImage?

        init(layer: LiveTextLayer, version: Int) {
            self.layer = layer
            self.version = version
        }
    }

    private var batch: [Job] = []
    private var syncDepth = 0
    private var syncJobs: [Job] = []
    private var liveJobs: [LiveJob] = []
    private var hostRasters: [HostRaster] = []
    private let hostRasterGroup = DispatchGroup()

    func beginSync() { syncDepth += 1 }

    func endSync() { drainSync() }

    func endThemeSync() { drainSync() }

    func deferLive(_ layer: LiveTextLayer, _ raster: LiveTextLayer.Raster) -> Bool {
        guard syncDepth > 0 else { return false }
        if raster.box.key.host != nil {
            let pending = HostRaster(layer: layer, version: layer.version)
            queue.async(group: hostRasterGroup) { pending.image = raster.draw() }
            hostRasters.append(pending)
            return true
        }
        var jobs: [LiveJob] = []
        swap(&jobs, &liveJobs)
        jobs.append(LiveJob(layer: layer, version: layer.version, raster: raster))
        swap(&jobs, &liveJobs)
        return true
    }

    @inline(__always) private func drainSync() {
        syncDepth -= 1
        guard syncDepth == 0 else { return }
        if !syncJobs.isEmpty || !liveJobs.isEmpty { drawSyncJobs() }
        guard !hostRasters.isEmpty else { return }
        var hosted: [HostRaster] = []
        swap(&hosted, &hostRasters)
        hostRasterGroup.wait()
        for h in hosted { h.layer.finishContents(h.image, version: h.version) }
    }

    private func drawSyncJobs() {
        var taken: [Job] = []
        swap(&taken, &syncJobs)
        var live: [LiveJob] = []
        swap(&live, &liveJobs)
        let jobs = taken
        var unique: [Key: Int] = [:]
        unique.reserveCapacity(jobs.count)
        var first: [Int] = []
        var slot: [Int] = []
        for (i, j) in jobs.enumerated() {
            if !j.banded, let k = unique[j.plan.key] {
                slot.append(k)
            } else {
                if !j.banded { unique[j.plan.key] = first.count }
                slot.append(first.count)
                first.append(i)
            }
        }
        let shared = first.count
        let count = shared + live.count
        let draw: (Int) -> Drawing? = { [first, live] k in
            k < shared ? jobs[first[k]].draw() : live[k - shared].raster.draw().map(Drawing.image)
        }
        let drawings = LoomParallel.mapOffMain(count, queue: queue, draw)
        for (k, i) in first.enumerated() {
            keep(drawings[k], jobs[i].plan.key, box: jobs[i].box)
        }
        for (i, j) in jobs.enumerated() { j.completion(drawings[slot[i]]) }
        for (k, l) in live.enumerated() {
            guard case .image(let image) = drawings[shared + k] else {
                l.layer.finishContents(nil, version: l.version)
                continue
            }
            l.layer.finishContents(image, version: l.version)
        }
    }

    func cached(_ box: TextBox, color: CGColor, size: CGSize, scale: CGFloat, inset: Insets, align: Align, space: CGColorSpace) -> CGImage? {
        guard box.rasterized else { return nil }
        return hit(TextRasterizer.key(box, color, size, scale, inset, align, space), box: box)
    }

    func hit(_ key: Key, box: TextBox) -> CGImage? {
        if let host = box.key.host as? RegisteredHostTextIdentity {
            guard let raster = host.raster, raster.key == key else { return nil }
            return raster.image
        }
        guard box.rasterized, let hit = cache.get(key, owner: box.rasterOwner) else { return nil }
        return hit
    }

    func render(_ box: TextBox, color: CGColor, size: CGSize, scale: CGFloat, inset: Insets, align: Align, space: CGColorSpace, async: Bool, completion: @escaping (CGImage?) -> Void) {
        let key = TextRasterizer.key(box, color, size, scale, inset, align, space)
        if let image = hit(key, box: box) {
            completion(image)
            return
        }
        miss(Plan(key: key, size: size, inset: inset, align: align, mode: 0), box: box, color: color, scale: scale, async: async, completion: completion)
    }

    func miss(_ plan: Plan, box: TextBox, color: CGColor, scale: CGFloat, async: Bool, completion: @escaping (CGImage?) -> Void) {
        draw(plan, box: box, color: color, scale: scale, async: async) { drawing in
            guard case .image(let image) = drawing else { return completion(nil) }
            completion(image)
        }
    }

    func draw(_ plan: Plan, box: TextBox, color: CGColor, scale: CGFloat, async: Bool, streamed: StreamedText? = nil, banded: Bool = false, completion: @escaping (Drawing?) -> Void) {
        rendered += 1
        let job = Job(plan: plan, box: box, color: color, scale: scale, streamed: streamed, banded: banded, completion: completion)
        let background = async && !box.rastersOnMain
        if !background && syncDepth > 0 && !box.rastersOnMain {
            var jobs: [Job] = []
            swap(&jobs, &syncJobs)
            jobs.append(job)
            swap(&jobs, &syncJobs)
            return
        }
        if !background {
            let drawing = job.draw()
            keep(drawing, plan.key, box: box)
            completion(drawing)
            return
        }
        var jobs: [Job] = []
        swap(&jobs, &batch)
        jobs.append(job)
        swap(&jobs, &batch)
    }

    func flushBatch() {
        guard !batch.isEmpty else { return }
        var taken: [Job] = []
        swap(&taken, &batch)
        let jobs = taken
        queue.async {
            let drawings = LoomParallel.map(jobs.count) { jobs[$0].draw() }
            DispatchQueue.main.async {
                for (j, drawing) in zip(jobs, drawings) {
                    self.keep(drawing, j.plan.key, box: j.box)
                }
                LoomFrameCommit.deliver(refreshingShaders: true) {
                    for (j, drawing) in zip(jobs, drawings) { j.completion(drawing) }
                }
            }
        }
    }
}

final class TextLayer: LoomLayer {
    var box: TextBox?
    private static let black = LoomTheme.rgb(0)
    var color: CGColor = TextLayer.black
    var stateColor: CGColor?
    override var hasState: Bool { stateColor != nil }
    var inset = Insets()
    var align: Align = .start
    var renderedKey: TextRasterizer.Key?
    var generation = 0
    var placedOffset = CGPoint.zero
    var placedAlone = false
    var selection: (range: NSRange, color: CGColor)? {
        didSet {
            if tileWork != nil, let box, box.key.host == nil, renderedKey?.box == box.serial { return }
            if box?.usesRectangularSelection == true || selectsOverTiles {
                updateRectangularSelection()
                return
            }
            if let selection, let oldValue, selection.range == oldValue.range, selection.color == oldValue.color, image != nil || hasTiles { return }
            renderedKey = nil
            refresh()
        }
    }

    private var rectangularSelectionLayer: CAShapeLayer?
    private var rasterSelection: (range: NSRange, color: CGColor)? {
        box?.usesRectangularSelection == true ? nil : selection
    }

    static let outset = CGSize(width: 2, height: 3)

    private(set) var revealed = false
    private var dust: [CAEmitterLayer] = []
    private final class RevealLayer: CALayer {
        var layoutKey: TextRasterizer.Key?
        var rasterOrigin = CGPoint.zero
    }
    private var revealing: RevealLayer?
    var dustFrozen = false {
        didSet {
            guard dustFrozen != oldValue, revealing == nil else { return }
            for d in dust { SpoilerDust.freeze(d, dustFrozen) }
        }
    }

    weak var renderer: Renderer?
    private struct EmojiKey: Equatable {
        var id: String
        var size: CGSize
        var scale: CGFloat?
        var tint: CGColor?
    }
    private struct EmojiSlot {
        var layer: CALayer
        var key: EmojiKey?
        var request: LoomImageRequest?
        var media: LoomInlineMedia?
        var playable = false
        var concealed = false
        var generation: UInt32 = 0
    }
    private var emoji: [EmojiSlot] = []
    private var emojiBounds = CGRect.null

    override func commonInit() {
        super.commonInit()
        contentsGravity = .center
    }

    private(set) var glyphs: CALayer?

    private(set) weak var displayedBox: TextBox?
    private var streamed: StreamedText?

    var image: Any? {
        get { (glyphs ?? self).contents }
        set {
            dropGPUIText()
            dropBands()
            if newValue != nil, rectangularSelectionLayer != nil, glyphs == nil { liftGlyphs(true) }
            if glyphs != nil || !sampledContents { (glyphs ?? self).contents = newValue }
            let next = newValue == nil ? nil : box
            if displayedBox !== next {
                displayedBox = next
                (renderer?.hostView as? LoomView)?.invalidateRenderedText()
            }
        }
    }

    private func liftGlyphs(_ requested: Bool) {
        let lift = requested || textTrack != nil || (rectangularSelectionLayer != nil && glyphs != nil)
        guard lift != (glyphs != nil) else { return }
        if lift { showGPUIPicture() }
        if lift {
            let g = LoomLayer()
            g.anchorPoint = .zero
            g.contentsGravity = contentsGravity
            g.contentsScale = contentsScale
            g.frame = bounds
            g.contents = contents
            contents = nil
            addSublayer(g)
            for tile in tiles + bands { g.insertSublayer(tile, at: 0) }
            glyphs = g
        } else if let g = glyphs {
            glyphs = nil
            contentsGravity = g.contentsGravity
            contents = g.contents
            for tile in tiles + bands { insertSublayer(tile, at: 0) }
            g.removeFromSuperlayer()
        }
    }

    private var selectsOverTiles: Bool {
        hasTiles && box?.key.host == nil && displayedBox === box
    }

    private func updateRectangularSelection() {
        guard let box, box.usesRectangularSelection || selectsOverTiles, let selection, selection.range.length > 0 else {
            if let layer = rectangularSelectionLayer {
                rectangularSelectionLayer = nil
                layer.removeFromSuperlayer()
                liftGlyphs(roll != nil || hasEffectSublayers && sublayers?.contains { $0 is LoomGradientLayer || $0 is LoomPathLayer } == true)
            }
            return
        }
        let origin = Self.origin(box, bounds: bounds, inset: inset, align: align)
        let path = CGMutablePath()
        if selectsOverTiles {
            for rect in box.selectionRects(selection.range, overTiles: true) {
                var line = rect.offsetBy(dx: origin.x, dy: origin.y)
                line.size.width = max(2, line.width)
                let clipped = line.intersection(bounds)
                if !clipped.isEmpty { path.addRect(clipped) }
            }
        } else {
            for rect in box.selectionRects(selection.range) {
                path.addRect(rect.standardized.offsetBy(dx: origin.x, dy: origin.y))
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if contents != nil || shownContents != nil || !bands.isEmpty { liftGlyphs(true) }
        let layer = rectangularSelectionLayer ?? CAShapeLayer()
        if selectsOverTiles {
            let frame = path.isEmpty ? CGRect.zero : path.boundingBoxOfPath
            layer.bounds = frame
            layer.position = CGPoint(x: frame.midX, y: frame.midY)
        } else {
            layer.frame = bounds
        }
        layer.path = path
        layer.fillColor = selection.color
        if rectangularSelectionLayer == nil {
            insertSublayer(layer, at: 0)
            rectangularSelectionLayer = layer
        }
        CATransaction.commit()
    }

    private var gravityMode: UInt8 = 0

    private func applyGravity(_ mode: UInt8) {
        guard !textTrackOnSelf, !sampledContents, mode != gravityMode else { return }
        gravityMode = mode
        (glyphs ?? self).contentsGravity = TextRasterizer.Plan.gravity(mode)
    }

    private var cachedInkBox: UInt64?
    private var cachedInk: CGRect?

    private func boxInk(_ box: TextBox) -> CGRect? {
        let id = box.serial
        if cachedInkBox == id { return cachedInk }
        let r = box.ink()
        cachedInkBox = id
        cachedInk = r
        return r
    }

    private var live: LiveTextLayer?
    private var spareLive: LiveTextLayer?
    private var tileWork: DispatchWorkItem?
    private var tiles: [CALayer] = []
    var hasTiles: Bool { !tiles.isEmpty }
    private(set) var bands: [CALayer] = []
    private(set) var roll: TextRoll?
    private var rollPlayed: Double = 0
    private(set) var letters: LoomLetters?
    private var lettersSaved: Any?
    private(set) var morph: TextMorph?
    private var stream: TextStream?
    private var shown: (size: CGSize, origin: CGPoint)?

    static var reducesMotion: () -> Bool = { LoomMotionPreferences.reduceMotion }

    func beginLetters() -> LoomLetters? {
        if let l = letters { return l }
        endMorph()
        guard let box, bounds.width > 0, bounds.height > 0, !hasTiles, selection == nil, emoji.isEmpty, dust.isEmpty, revealing == nil, roll == nil, shader == nil else { return nil }
        showsWhole()
        guard let l = LoomLetters(box: box, color: color, bounds: bounds, scale: contentsScale, inset: inset, align: align, space: rasterSpace) else { return nil }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        generation += 1
        lettersSaved = contents
        dropGPUIText()
        contents = nil
        live?.isHidden = true
        glyphs?.isHidden = true
        addSublayer(l.container)
        CATransaction.commit()
        l.host = self
        letters = l
        return l
    }

    func endLetters() {
        guard let l = letters else { return }
        letters = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        l.finish()
        live?.isHidden = false
        glyphs?.isHidden = false
        if let saved = lettersSaved {
            if contents == nil { contents = saved }
        } else if live == nil, image == nil {
            renderedKey = nil
            syncOnce = true
            refresh()
        }
        lettersSaved = nil
        CATransaction.commit()
    }

    static func drawsLive(_ box: TextBox, color: CGColor, space: CGColorSpace) -> Bool {
        guard space !== LoomRasterSpace.sRGB || !box.emojis.isEmpty, box.spoilers.isEmpty, box.images.isEmpty, box.backgrounds.isEmpty, box.quotes.isEmpty, LoomRasterSpace.isChromatic(color), let ink = box.singleInk else { return false }
        if let ink, !box.emojis.isEmpty ? !TextLayer.sameInk(ink, color) : true { return false }
        return true
    }

    static var drawsIntoStores = true

    static func storable(_ box: TextBox) -> Bool {
        drawsIntoStores && box.spoilers.isEmpty && box.images.isEmpty && box.backgrounds.isEmpty && box.quotes.isEmpty && box.emojis.isEmpty && box.singleInk != nil
    }

    private var textChanges: UInt8 = 0
    private var configuredInk = 0
    var changesText: Bool { textChanges >= 2 }

    private func storesLive(_ box: TextBox) -> Bool {
        guard !changesText, TextLayer.storable(box) else { return false }
        if let drawn = live?.box, drawn !== box, drawn.key.text != box.key.text || drawn.key.spans != box.key.spans {
            textChanges += 1
            if changesText { return false }
        }
        if let other = box.liveLayer, other !== self, other.box === box, let k = other.live?.key,
           k.ink == box.inkVersion, k.scale == contentsScale,
           (k.color === color || k.color == color), (k.space === rasterSpace || k.space == rasterSpace) {
            if (other.bounds.size == bounds.size && other.inset == inset && other.align == align) || k == liveSpec(box).key {
                return false
            }
        }
        box.liveLayer = self
        return true
    }

    var hasGlyphs: Bool { image != nil || shownContents != nil || live != nil || hasTiles || !bands.isEmpty }

    static func sameInk(_ a: CGColor, _ b: CGColor) -> Bool {
        let space = LoomRasterSpace.sRGB
        guard let x = a.converted(to: space, intent: .defaultIntent, options: nil)?.components, let y = b.converted(to: space, intent: .defaultIntent, options: nil)?.components, x.count == y.count else { return false }
        return zip(x, y).allSatisfy { abs($0 - $1) < 0.5 / 255 }
    }

    static func liveFrame(_ box: TextBox, bounds: CGRect, inset: Insets, align: Align, ink: CGRect?? = nil) -> (frame: CGRect, at: CGPoint) {
        let o = TextLayer.outset
        let full = bounds.insetBy(dx: -o.width, dy: -o.height)
        let at = TextLayer.origin(box, bounds: bounds, inset: inset, align: align)
        var r = CGRect(origin: at, size: box.size)
        if let ink = ink ?? box.ink(), !ink.isEmpty { r = box.piece != nil ? ink.offsetBy(dx: at.x, dy: at.y) : r.union(ink.offsetBy(dx: at.x, dy: at.y)) }
        r = r.insetBy(dx: -o.width, dy: -o.height)
        let minX = r.minX.rounded(.down), minY = r.minY.rounded(.down)
        let snapped = CGRect(x: minX, y: minY, width: r.maxX.rounded(.up) - minX, height: r.maxY.rounded(.up) - minY).intersection(full)
        return (snapped.isNull || snapped.isEmpty ? full : snapped, at)
    }

    private func liveSpec(_ box: TextBox) -> (frame: CGRect, offset: CGPoint, key: LiveTextLayer.Key) {
        let (frame, at) = TextLayer.liveFrame(box, bounds: bounds, inset: inset, align: align, ink: .some(boxInk(box)))
        let offset = CGPoint(x: at.x - frame.minX, y: at.y - frame.minY)
        let key = LiveTextLayer.Key(box: box.serial, ink: box.inkVersion, color: color, size: frame.size, scale: contentsScale, offset: offset, space: rasterSpace)
        return (frame, offset, key)
    }

    private func usesLiveBacking(_ box: TextBox) -> Bool {
        guard glyphs == nil, shader == nil, !textTrackOnSelf, !sampledContents else { return false }
        return box.piece != nil || TextLayer.drawsLive(box, color: color, space: rasterSpace) || (renderer?.prefersSharedTextRasters != true && storesLive(box))
    }

    private func showLive(_ box: TextBox, below overlay: CALayer? = nil) {
        let l: LiveTextLayer
        if let current = live {
            l = current
        } else {
            l = spareLive ?? LiveTextLayer()
            spareLive = nil
            if let overlay {
                insertSublayer(l, below: overlay)
            } else {
                addSublayer(l)
            }
            live = l
        }
        dropGPUIText()
        dropBands()
        if contents != nil { contents = nil }
        if l.contentsScale != contentsScale { l.contentsScale = contentsScale }
        l.updateSelection(rasterSelection, box: box, bounds: bounds, inset: inset, align: align)
        if l.box === box, l.boundsSize == bounds.size, l.inset == inset, l.align == align,
           let k = l.key, k.ink == box.inkVersion, k.scale == contentsScale,
           (k.color === color || k.color == color), (k.space === rasterSpace || k.space == rasterSpace) {
            return
        }
        let spec = liveSpec(box)
        l.boundsSize = bounds.size
        l.inset = inset
        l.align = align
        if l.frame != spec.frame { l.frame = spec.frame }
        guard spec.key != l.key || l.box !== box else { return }
        l.key = spec.key
        l.box = box
        l.color = color
        l.offset = spec.offset
        l.version &+= 1
        renderer?.counters.liveTextDrawn &+= 1
        l.prepareContents(space: rasterSpace)
        if displayedBox !== box {
            displayedBox = box
            (renderer?.hostView as? LoomView)?.invalidateRenderedText()
        }
    }

    func speculation() -> (size: CGSize, scale: CGFloat, space: CGColorSpace)? {
        guard let box, glyphs == nil, live == nil, contents != nil || shownContents == nil, shader == nil, selection == nil, box.spoilers.isEmpty, box.emojis.isEmpty, emoji.isEmpty, dust.isEmpty, bounds.width > 0, bounds.height > 0 else { return nil }
        return (bounds.size, contentsScale, rasterSpace)
    }

    override func render(in context: CGContext) {
        if !showingOneImage({ super.render(in: context) }) { super.render(in: context) }
    }

    func showingOneImage(_ body: () -> Void) -> Bool {
        guard contents == nil, let picture = wholePicture else { return false }
        let hidden = bands.filter { !$0.isHidden }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hidden.forEach { $0.isHidden = true }
        contents = picture
        body()
        contents = nil
        hidden.forEach { $0.isHidden = false }
        CATransaction.commit()
        return true
    }

    private var wholePicture: CGImage? {
        #if (DEBUG || LOOM_BENCH) && os(macOS)
        if let picture = gpuiText?.picture { return picture }
        #endif
        guard glyphs == nil, bands.contains(where: { !$0.isHidden }) else { return nil }
        return StreamedText.join(bands.compactMap { $0.contents.map { $0 as! CGImage } }, space: renderedKey?.space ?? rasterSpace)
    }

    #if (DEBUG || LOOM_BENCH) && os(macOS)
    private(set) var gpuiText: GPUIText? { didSet { if gpuiText !== oldValue { GPUIMirrorChanges.shared.touch(self, .contents) } } }

    override var gpuiDrawing: GPUIDrawing? { gpuiText }

    override var shownContents: AnyObject? { contents as AnyObject? ?? gpuiText }

    private func dropGPUIText() { gpuiText = nil }

    private func showGPUIPicture() {
        guard let text = gpuiText else { return }
        gpuiText = nil
        contents = text.picture
    }

    private func showGPUIText(_ box: TextBox, size: CGSize, scale: CGFloat) -> Bool {
        guard GPUIText.enabled, rasterSelection == nil, rectangularSelectionLayer == nil, glyphs == nil, shader == nil, !textTrackOnSelf, !sampledContents,
              (size.height + Self.outset.height * 2) * scale <= CGFloat(LoomRuntimeLimits.bitmapSide - 1) else { return false }
        let plan = TextRasterizer.plan(box, color: color, size: size, scale: scale, inset: inset, align: align, space: rasterSpace, ink: { self.boxInk(box) })
        if gpuiText != nil, plan.key == renderedKey { return true }
        guard let text = GPUIText.make(box, color: color, plan: plan, scale: scale, reusing: gpuiText) else {
            if gpuiText != nil { renderedKey = nil }
            dropGPUIText()
            return false
        }
        applyGravity(plan.mode)
        dropLive()
        dropTiles()
        dropBands()
        generation += 1
        renderedKey = plan.key
        if contents != nil { contents = nil }
        gpuiText = text
        if displayedBox !== box {
            displayedBox = box
            (renderer?.hostView as? LoomView)?.invalidateRenderedText()
        }
        return true
    }
    #else
    private func dropGPUIText() {}
    private func showGPUIPicture() {}
    private func showGPUIText(_ box: TextBox, size: CGSize, scale: CGFloat) -> Bool { false }
    #endif

    private func dropLive() {
        dropGPUIText()
        guard let l = live else { return }
        l.removeFromSuperlayer()
        live = nil
        if let b = l.box, b.liveLayer === self { b.liveLayer = nil }
        l.clear()
        spareLive = l
    }

    func reset() {
        endTextTrack()
        trackFrames = nil
        sampledContents = false
        textTrackPending = false
        endLetters()
        dropMorph()
        dropStream()
        dropLive()
        dropTiles()
        dropBands()
        roll?.remove()
        roll = nil
        rollPlayed = 0
        textChanges = 0
        configured = false
        syncOnce = false
        placedAlone = false
        rectangularSelectionLayer?.removeFromSuperlayer()
        rectangularSelectionLayer = nil
        glyphs?.removeFromSuperlayer()
        glyphs = nil
        if revealed { (renderer?.hostView as? LoomView)?.textVisibilityGeneration &+= 1 }
        revealed = false
        clearSpoilerLayers()
        removeEmoji()
        displayedBox = nil
        (renderer?.hostView as? LoomView)?.invalidateRenderedText()
        box = nil
        cachedInkBox = nil
        cachedInk = nil
        if appliedGravity != .center { contentsGravity = .center }
        gravityMode = 0
        if contents != nil { contents = nil }
        renderedKey = nil
        generation += 1
    }

    func keepsReveal(_ next: TextBox?) -> Bool {
        if box === next { return true }
        guard let box, let next, box.string == next.string, box.spoilers == next.spoilers else { return false }
        if !box.images.isEmpty || !next.images.isEmpty {
            let current = zip(box.images, box.imageNames).lazy.filter { box.isSpoiler($0.0.range) }
            let replacement = zip(next.images, next.imageNames).lazy.filter { next.isSpoiler($0.0.range) }
            guard current.elementsEqual(replacement, by: { $0.0.range == $1.0.range && $0.1 == $1.1 }) else { return false }
        }
        if box.emojis.isEmpty && next.emojis.isEmpty { return true }
        func covered(_ emoji: (range: NSRange, id: String)) -> Bool {
            box.isSpoiler(emoji.range)
        }
        return box.emojis.lazy.filter(covered).elementsEqual(next.emojis.lazy.filter(covered), by: ==)
    }

    override func configure(_ e: Element, theme: LoomTheme) {
        var newBox = e.textLayout as? TextBox
        if let whole = newBox, let range = TextPieceRange(e.style.glyphRange), whole.supportsPieces {
            if let current = box, current.isPiece(of: whole, range) {
                newBox = current
            } else {
                newBox = whole.piece(range)
            }
        }
        let keepsColor = configured && stateColor == nil && newBox === box && newBox?.ownsEveryColor == true && configuredInk == newBox?.inkVersion
        configuredInk = newBox?.inkVersion ?? 0
        let c = keepsColor ? color : stateColor ?? theme.color(e.effectiveForeground, default: "text")
        if selection != nil, newBox?.string != box?.string { selection = nil }
        if revealed, !keepsReveal(newBox) {
            revealed = false
            clearSpoilerLayers()
        }
        let style = e.style
        let transition = style.contentTransition
        if transition != "stream", stream != nil { dropStream() }
        if !transition.isEmpty, configured, newBox?.string != box?.string {
            if transition == "stream" {
                updateStream(from: box, to: newBox, inset: style.padding, align: style.textAlign)
            } else if transition == "pushNumeric" {
                if !TextLayer.reducesMotion(), let previous = TextLayer.numericValue(box?.string),
                   let next = TextLayer.numericValue(newBox?.string), next != previous {
                    let push = TextLayer.contentTransition(next > previous ? "push" : "pushUp")
                    push.duration = 0.2
                    add(push, forKey: kCATransition)
                }
            } else if transition != "textMorph" || !startMorph(from: box, to: newBox, color: c, inset: style.padding, align: style.textAlign) {
                add(TextLayer.contentTransition(transition), forKey: kCATransition)
            }
            syncOnce = true
        }
        box = newBox
        configured = true
        color = c
        inset = style.padding
        align = style.textAlign
        if style.roll != .null || roll != nil { updateRoll(TextRollSpec(style.roll)) }
        pathSpec = LoomTextPathSpec(style.alongPath)
        updatePathLetters()
        liftGlyphs(roll != nil || pathLetters != nil || hasEffectSublayers && sublayers?.contains { $0 is LoomGradientLayer || $0 is LoomPathLayer } == true)
        glyphs?.opacity = roll == nil && pathLetters == nil ? 1 : 0
        updateRectangularSelection()
        refresh()
    }

    func layoutAttachments() {
        if let g = glyphs, g.frame != bounds { g.frame = bounds }
        updateRectangularSelection()
        placeRoll()
        if pathSpec != nil || pathLetters != nil { updatePathLetters() }
    }

    private(set) var textTrack: CALayer?
    private var textTrackSignature: (color: CGColor, size: CGSize, scale: CGFloat, box: UInt64)?
    static let textTrackKey = "loom.kf.text"

    var textTrackPending = false

    var textTrackStale: Bool {
        if textTrackPending { return true }
        guard let signature = textTrackSignature else { return false }
        return !CFEqual(signature.color, color) || signature.size != bounds.size || signature.scale != contentsScale || signature.box != (box?.serial ?? 0)
    }

    private(set) var textTrackOnSelf = false

    var textTrackLayer: CALayer? { textTrackOnSelf || sampledContents ? self : textTrack }

    private(set) var sampledContents = false

    func beginSampledText() {
        dropLive()
        dropBands()
        sampledContents = true
        contentsGravity = .center
        textTrackPending = false
        textTrackSignature = (color, bounds.size, contentsScale, box?.serial ?? 0)
    }

    func endSampledText() {
        guard sampledContents else { return }
        sampledContents = false
        textTrackSignature = nil
        gravityMode = .max
        renderedKey = nil
        contents = nil
        refresh()
    }

    struct TrackFrames {
        struct Signature: Equatable {
            let style: TextKey
            let color: CGColor
            let size: CGSize
            let scale: CGFloat
            let inset: Insets
            let align: Align
            let space: CGColorSpace

            static func same(_ a: CGColorSpace, _ b: CGColorSpace) -> Bool {
                if a === b || CFEqual(a, b) { return true }
                guard let name = a.name else { return false }
                return name == b.name
            }

            static func == (a: Signature, b: Signature) -> Bool {
                a.style == b.style && CFEqual(a.color, b.color) && a.size == b.size && a.scale == b.scale && a.inset == b.inset && a.align == b.align && Signature.same(a.space, b.space)
            }
        }

        let texts: [Value]
        let signature: Signature
        let images: [Any]
    }

    var trackFrames: TrackFrames?

    func startTextTrack(_ contents: CAAnimation, hide: CAAnimation) {
        endTextTrack()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        textTrackPending = false
        dropLive()
        if (box?.string.length ?? 0) == 0, glyphs == nil, roll == nil, pathLetters == nil, !hasEffectSublayers {
            textTrackOnSelf = true
            contentsGravity = .center
            add(contents, forKey: TextLayer.textTrackKey)
        } else {
            let track = LoomLayer()
            track.anchorPoint = .zero
            track.frame = bounds
            track.contentsGravity = .center
            track.contentsScale = contentsScale
            textTrack = track
            liftGlyphs(true)
            addSublayer(track)
            track.add(contents, forKey: TextLayer.textTrackKey)
            glyphs?.add(hide, forKey: TextLayer.textTrackKey)
        }
        textTrackSignature = (color, bounds.size, contentsScale, box?.serial ?? 0)
        renderedKey = nil
        syncOnce = true
        CATransaction.commit()
        refresh()
    }

    func endTextTrack() {
        if textTrackOnSelf {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            textTrackOnSelf = false
            textTrackSignature = nil
            removeAnimation(forKey: TextLayer.textTrackKey)
            gravityMode = .max
            CATransaction.commit()
            return
        }
        guard let track = textTrack else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        textTrack = nil
        textTrackSignature = nil
        track.removeFromSuperlayer()
        glyphs?.removeAnimation(forKey: TextLayer.textTrackKey)
        liftGlyphs(roll != nil || pathLetters != nil || hasEffectSublayers && sublayers?.contains { $0 is LoomGradientLayer || $0 is LoomPathLayer } == true)
        CATransaction.commit()
    }

    private(set) var pathLetters: TextPathLetters?
    private var pathSpec: LoomTextPathSpec?

    private func updatePathLetters() {
        guard let spec = pathSpec, let box, bounds.width > 0, bounds.height > 0 else {
            if let current = pathLetters {
                pathLetters = nil
                current.remove()
            }
            return
        }
        var carried: CGFloat = 0
        if let current = pathLetters, !current.matches(box, color, bounds.size, contentsScale) || !current.builtFor(spec) {
            carried = current.travelled(spec) ?? 0
            pathLetters = nil
            current.remove()
        }
        if pathLetters == nil {
            guard let made = TextPathLetters(box: box, spec: spec, color: color, bounds: bounds, scale: contentsScale, inset: inset, align: align, space: rasterSpace) else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            addSublayer(made.container)
            CATransaction.commit()
            pathLetters = made
        }
        pathLetters?.place(spec, bounds: bounds, animate: !TextLayer.reducesMotion(), carried: carried)
    }

    override func layoutContent() {
        layoutAttachments()
        refresh()
    }

    private func placeRoll() {
        guard let roll, let box else { return }
        let o = TextLayer.origin(box, bounds: bounds, inset: inset, align: align)
        if roll.container.frame.origin != o { roll.container.frame = CGRect(origin: o, size: roll.size) }
    }

    private func updateRoll(_ spec: TextRollSpec?) {
        if let current = roll, current.string != box?.string || current.size != box?.size || !current.isDrawn(in: color, scale: contentsScale) {
            if current.string == box?.string, current.size == box?.size { rollPlayed = 0 }
            current.remove()
            roll = nil
        }
        guard let spec, let box else {
            endRoll()
            return
        }
        if spec.pending {
            if roll == nil { startRoll(box, spec) }
            return
        }
        guard spec.at > 0 else {
            endRoll()
            return
        }
        guard spec.at != rollPlayed else { return }
        rollPlayed = spec.at
        let start = spec.at + spec.delay
        guard start + spec.duration > CACurrentMediaTime() else {
            endRoll()
            return
        }
        if roll == nil { startRoll(box, spec) }
        guard let current = roll else { return }
        current.play(at: start, duration: spec.duration, timing: spec.timing) { [weak self, weak current] in
            guard let self, let current, self.roll === current else { return }
            self.endRoll()
        }
    }

    private func startRoll(_ box: TextBox, _ spec: TextRollSpec) {
        guard let made = TextRoll(box: box, color: color, turns: spec.turns, scale: contentsScale, space: rasterSpace) else { return }
        roll = made
        addSublayer(made.container)
        placeRoll()
    }

    private func endRoll() {
        guard let current = roll else { return }
        roll = nil
        current.remove()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glyphs?.opacity = 1
        liftGlyphs(hasEffectSublayers && sublayers?.contains { $0 is LoomGradientLayer || $0 is LoomPathLayer } == true)
        CATransaction.commit()
        refresh()
    }

    private func startMorph(from old: TextBox?, to new: TextBox?, color newColor: CGColor, inset newInset: Insets, align newAlign: Align) -> Bool {
        dropMorph()
        guard let old, let new, let shown, !hasTiles, !TextLayer.reducesMotion(), superlayer != nil, bounds.width > 0, bounds.height > 0,
              selection == nil, emoji.isEmpty, dust.isEmpty, revealing == nil, roll == nil, shader == nil, letters == nil, glyphs == nil, !revealed else { return false }
        let moving = animation(forKey: "position") != nil
        let shift = moving ? CGPoint.zero : CGPoint(x: shown.origin.x - frame.minX, y: shown.origin.y - frame.minY)
        let from = TextMorph.Side(box: old, color: color, bounds: CGRect(origin: .zero, size: shown.size), inset: inset, align: align)
        let to = TextMorph.Side(box: new, color: newColor, bounds: CGRect(origin: .zero, size: bounds.size), inset: newInset, align: newAlign)
        guard let m = TextMorph.make(from: from, to: to, shift: shift, scale: contentsScale, space: rasterSpace, curve: animating ? curve : nil) else { return false }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dropLive()
        dropBands()
        contents = nil
        renderedKey = nil
        generation += 1
        addSublayer(m.container)
        if clipBeforeMorph == nil {
            clipBeforeMorph = masksToBounds
        }
        masksToBounds = true
        if abs(shown.size.height - bounds.height) > 0.5 {
            let slack: CGFloat = 8
            let reveal = CALayer()
            reveal.backgroundColor = CGColor(gray: 0, alpha: 1)
            reveal.anchorPoint = .zero
            reveal.frame = CGRect(x: -bounds.width, y: -slack, width: bounds.width * 3, height: bounds.height + slack)
            let from = NSValue(rect: CGRect(x: 0, y: 0, width: bounds.width * 3, height: shown.size.height + slack))
            let to = NSValue(rect: reveal.bounds)
            let grow: CAAnimation
            if animating, let curve {
                grow = curve.animation(keyPath: "bounds", from: from, to: to)
            } else {
                let basic = CABasicAnimation(keyPath: "bounds")
                basic.fromValue = from
                basic.toValue = to
                basic.duration = 0.2
                basic.timingFunction = CAMediaTimingFunction(name: .easeOut)
                grow = basic
            }
            reveal.add(grow, forKey: "bounds")
            m.container.mask = reveal
        }
        CATransaction.commit()
        m.host = self
        morph = m
        self.shown = (bounds.size, frame.origin)
        m.run()
        return true
    }

    private var clipBeforeMorph: Bool?

    private func dropStream() {
        stream?.finish()
        stream = nil
        removeAnimation(forKey: kCATransition)
    }

    private func updateStream(from old: TextBox?, to new: TextBox?, inset newInset: Insets, align newAlign: Align) {
        let interrupted = stream?.visiblePrefix
        dropStream()
        guard !TextLayer.reducesMotion(), let old, let new, let shown, let parent = superlayer, mask == nil,
              !hasTiles, selection == nil, roll == nil, shader == nil, letters == nil, !revealed else { return }
        if interrupted == nil, LoomStreamedText.isNumericUpdate(old.string as String, new.string as String) {
            let fade = TextLayer.contentTransition("fade")
            fade.duration = 0.14
            add(fade, forKey: kCATransition)
            return
        }
        guard TextStream.supports(old), TextStream.supports(new) else { return }
        let oldBounds = CGRect(origin: .zero, size: shown.size)
        let prefix = TextStream.sharedPrefix(old, new, aligned: align == .start && newAlign == .start)
        let oldPrefix = TextStream.advance(in: old, to: prefix, bounds: oldBounds, inset: inset, align: align)
        let newPrefix = TextStream.advance(in: new, to: prefix, bounds: bounds, inset: newInset, align: newAlign)
        let start = min(newPrefix, interrupted ?? newPrefix)
        let outgoing: CALayer?
        if interrupted == nil, prefix < old.string.length,
           let image = TextRasterizer.draw(old, color: color, size: shown.size, scale: contentsScale, inset: inset, align: align, space: rasterSpace) {
            let origin = animation(forKey: "position") == nil ? shown.origin : frame.origin
            let oldFrame = CGRect(origin: origin, size: shown.size)
            outgoing = TextStream.outgoing(image, in: oldFrame, prefix: oldPrefix, scale: contentsScale)
        } else {
            outgoing = nil
        }
        let transition = TextStream()
        stream = transition
        transition.run(on: self, in: parent, outgoing: outgoing, start: start, interrupted: interrupted != nil) { [weak self, weak transition] in
            guard let self, self.stream === transition else { return }
            self.stream = nil
        }
    }

    private func dropMorph() {
        guard let m = morph else { return }
        morph = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        m.finish()
        if let clip = clipBeforeMorph {
            masksToBounds = clip
            clipBeforeMorph = nil
        }
        CATransaction.commit()
    }

    func endMorph() {
        guard morph != nil else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dropMorph()
        renderedKey = nil
        syncOnce = true
        refresh()
        CATransaction.commit()
    }

    private static func numericValue(_ string: NSString?) -> Double? {
        guard let string else { return nil }
        let text = (string as String).trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = text.unicodeScalars.compactMap { scalar in
            scalar.properties.numericType == .decimal ? scalar.properties.numericValue : nil
        }
        guard !digits.isEmpty else { return nil }
        let value = digits.reduce(0) { $0 * 10 + $1 }
        return text.hasPrefix("-") || text.hasPrefix("−") ? -value : value
    }

    static func contentTransition(_ name: String) -> CATransition {
        let t = CATransition()
        t.duration = 0.22
        t.timingFunction = CAMediaTimingFunction(name: .easeOut)
        switch name {
        case "pushUp":
            t.type = .push
            t.subtype = .fromBottom
        case "push", "pushDown":
            t.type = .push
            t.subtype = .fromTop
        default:
            t.type = .fade
        }
        return t
    }

    private var syncOnce = false
    private var configured = false

    private func dropTiles() {
        guard tileWork != nil || hasTiles else { return }
        tileWork?.cancel()
        tileWork = nil
        if hasTiles {
            displayedBox = nil
            (renderer?.hostView as? LoomView)?.invalidateRenderedText()
        }
        for tile in tiles { tile.removeFromSuperlayer() }
        tiles.removeAll(keepingCapacity: true)
        if rectangularSelectionLayer != nil, box?.usesRectangularSelection != true { updateRectangularSelection() }
    }

    private func dropBands() {
        guard !bands.isEmpty else { return }
        streamed?.forget()
        for band in bands { band.removeFromSuperlayer() }
        bands.removeAll()
        displayedBox = nil
        (renderer?.hostView as? LoomView)?.invalidateRenderedText()
    }

    private func showsWhole() {
        guard !bands.isEmpty else { return }
        dropBands()
        renderedKey = nil
        syncOnce = true
        refresh()
    }

    private func bandOrigin(_ plan: TextRasterizer.Plan) -> CGPoint? {
        guard glyphs == nil, shader == nil, !textTrackOnSelf, !sampledContents,
              let (_, height) = TextRasterizer.bitmapSize(plan.size, scale: plan.key.scale) else { return nil }
        let scale = plan.key.scale
        let width = ((plan.size.width + (plan.mode == 0 ? Self.outset.width * 2 : 0)) * scale).rounded(.up)
        let spareX = bounds.width * scale - width
        let x = plan.mode == 1 ? 0 : plan.mode == 2 ? spareX : spareX / 2
        let y = (bounds.height * scale - CGFloat(height)) / 2
        return x == x.rounded() && y == y.rounded() ? CGPoint(x: x / scale, y: y / scale) : nil
    }

    private func showBands(_ drawn: [StreamedText.Band], at origin: CGPoint, scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dropGPUIText()
        if contents != nil { contents = nil }
        while bands.count > drawn.count { bands.removeLast().removeFromSuperlayer() }
        for (index, band) in drawn.enumerated() {
            let layer: CALayer
            if index < bands.count {
                layer = bands[index]
            } else {
                layer = CALayer()
                layer.anchorPoint = .zero
                layer.edgeAntialiasingMask = []
                insertSublayer(layer, at: 0)
                bands.append(layer)
            }
            let frame = CGRect(x: origin.x, y: origin.y + CGFloat(band.top) / scale, width: CGFloat(band.image.width) / scale, height: CGFloat(band.image.height) / scale)
            if layer.contentsScale != scale { layer.contentsScale = scale }
            if layer.frame != frame { layer.frame = frame }
            if layer.contents as AnyObject? !== band.image { layer.contents = band.image }
        }
        CATransaction.commit()
        if displayedBox !== box {
            displayedBox = box
            (renderer?.hostView as? LoomView)?.invalidateRenderedText()
        }
    }

    private func canTileParagraph(_ box: TextBox, height: Int) -> Bool {
        renderer?.trust == .app && height <= 8 * TextRasterizer.tileHeight &&
            glyphs == nil && shader == nil && !textTrackOnSelf && !sampledContents &&
            !box.key.secret && box.key.spans.isNull && box.key.markdown.isEmpty && !box.themed &&
            box.piece == nil && !box.rastersOnMain && Self.storable(box)
    }

    @inline(__always)
    private func refreshTilesIfNeeded(_ box: TextBox, size: CGSize, scale: CGFloat) -> Bool {
        guard (size.height + Self.outset.height * 2) * scale > CGFloat(LoomRuntimeLimits.bitmapSide - 1),
              let pixels = TextRasterizer.tallBitmap(size: size, scale: scale),
              box.key.host != nil || canTileParagraph(box, height: pixels.height) else {
            if tileWork != nil || hasTiles {
                generation += 1
                renderedKey = nil
                dropTiles()
            }
            return false
        }
        let key = TextRasterizer.key(box, color, size, scale, inset, align, rasterSpace)
        if key != renderedKey || (tileWork == nil && !hasTiles) { refreshTiles(box, key: key, pixels: pixels) }
        return true
    }

    private func refreshTiles(_ box: TextBox, key: TextRasterizer.Key, pixels: (width: Int, height: Int)) {
        renderedKey = key
        generation += 1
        let currentGeneration = generation
        let spoiler: TextBox.SpoilerMode = revealed && revealing == nil ? .shown : .hidden
        tileWork?.cancel()
        let paintSelection = box.key.host != nil ? rasterSelection : nil
        tileWork = TextRasterizer.shared.drawTiles(box, key: key, pixels: pixels, selection: paintSelection, spoiler: spoiler) { [weak self, weak box] images in
            guard let self, let box, self.generation == currentGeneration, self.box === box else { return }
            if box.key.host == nil, images.isEmpty || self.renderer?.trust != .app {
                self.tileWork = nil
                self.renderedKey = nil
                return
            }
            self.dropTiles()
            self.dropLive()
            self.image = nil
            guard !images.isEmpty else {
                self.renderedKey = nil
                return
            }
            let host = self.glyphs ?? self
            for (frame, image) in images {
                let tile = CALayer()
                tile.anchorPoint = .zero
                tile.frame = frame
                tile.contentsScale = key.scale
                tile.contents = image
                host.insertSublayer(tile, at: 0)
                self.tiles.append(tile)
            }
            self.displayedBox = box
            if box.key.host == nil { self.updateRectangularSelection() }
            (self.renderer?.hostView as? LoomView)?.invalidateRenderedText()
        }
    }

    func refresh() {
        if let l = letters {
            if let box, l.matches(box, color, bounds.size, contentsScale, inset, align) { return }
            endLetters()
        }
        if let m = morph {
            if let box, box.serial == m.target, bounds.size == m.size { return }
            dropMorph()
            renderedKey = nil
            syncOnce = true
        }
        let sync = syncOnce
        syncOnce = false
        if displayedBox == nil || displayedBox !== box {
            streamed = displayedBox.map { box?.continues($0) == true } == true ? streamed ?? StreamedText() : nil
        }
        let size = bounds.size
        shown = box != nil && size.width > 0 && size.height > 0 ? (size, frame.origin) : nil
        guard let box = box, size.width > 0, size.height > 0 else {
            generation += 1
            dropLive()
            dropTiles()
            clearSpoilerLayers()
            removeEmoji()
            image = nil
            renderedKey = nil
            return
        }
        let scale = contentsScale
        if let g = glyphs, g.contentsScale != scale { g.contentsScale = scale }
        if !box.emojis.isEmpty || !emoji.isEmpty { updateEmoji(box) }
        let liveSelection = rasterSelection != nil && box.key.host == nil && box.spoilers.isEmpty
            && TextRasterizer.bitmapSize(size, scale: scale) == nil && usesLiveBacking(box)
        if (rasterSelection != nil && !liveSelection) || !box.spoilers.isEmpty || box.hostDecoration?.clipsGlyphsToSelection == true {
            applyGravity(0)
            if box.hostDecoration?.drawsLiveWithConcealedSpoilers == true, rasterSelection == nil, !revealed,
               revealing == nil, glyphs == nil, shader == nil, roll == nil, emoji.isEmpty {
                generation += 1
                renderedKey = nil
                dropTiles()
                showLive(box, below: dust.first)
            } else if !refreshTilesIfNeeded(box, size: size, scale: scale) {
                generation += 1
                renderedKey = nil
                dropLive()
                image = TextRasterizer.draw(box, color: color, size: size, scale: scale, inset: inset, align: align, space: rasterSpace, selection: rasterSelection, spoiler: revealed && revealing == nil ? .shown : .hidden)
            }
            updateDust(box)
            return
        }
        if !dust.isEmpty { removeDust() }
        if showGPUIText(box, size: size, scale: scale) { return }
        if liveSelection || usesLiveBacking(box) {
            if tileWork != nil || hasTiles { dropTiles() }
            generation += 1
            renderedKey = nil
            showLive(box)
            return
        }
        if refreshTilesIfNeeded(box, size: size, scale: scale) { return }
        let leavesLive = live != nil
        if leavesLive {
            dropLive()
            renderedKey = nil
        }
        let plan = TextRasterizer.plan(box, color: color, size: size, scale: scale, inset: inset, align: align, space: rasterSpace, ink: { self.boxInk(box) })
        applyGravity(plan.mode)
        guard plan.key != renderedKey || !bands.isEmpty && bandOrigin(plan) == nil else { return }
        let origin = streamed != nil && StreamedText.fillsBands(box, plan) ? bandOrigin(plan) : nil
        if streamed != nil, let renderedKey { TextRasterizer.shared.discard(renderedKey) }
        renderedKey = plan.key
        generation += 1
        if let hit = TextRasterizer.shared.hit(plan.key, box: box) {
            image = hit
            return
        }
        let g = generation
        TextRasterizer.shared.draw(plan, box: box, color: color, scale: scale, async: TextRasterizer.shared.asyncEnabled && !sync && !leavesLive,
                                   streamed: streamed, banded: origin != nil) { drawing in
            guard self.generation == g else { return }
            switch drawing {
            case .bands(let bands):
                guard let origin = self.bandOrigin(plan) ?? origin, self.glyphs == nil, self.shader == nil else {
                    self.renderedKey = nil
                    self.syncOnce = true
                    self.refresh()
                    return
                }
                self.showBands(bands, at: origin, scale: scale)
            case .image(let image): self.image = image
            case nil: self.image = nil
            }
        }
    }

    static func origin(_ box: TextBox, bounds: CGRect, inset: Insets, align: Align) -> CGPoint {
        let content = CGRect(x: inset.leading, y: inset.top, width: bounds.width - inset.horizontal, height: bounds.height - inset.vertical)
        let dx: CGFloat
        switch align {
        case .center: dx = box.key.smooth && box.key.host == nil ? (content.width - box.size.width) / 2 : ((content.width - box.size.width) / 2).rounded()
        case .end: dx = content.width - box.size.width
        default: dx = 0
        }
        let dy = max(0, ((content.height - box.size.height) / 2).rounded())
        return CGPoint(x: content.minX + max(0, dx), y: content.minY + dy)
    }

    static func drawText(_ box: TextBox, in ctx: CGContext, bounds: CGRect, color: CGColor, inset: Insets, align: Align, backingScale: CGFloat = 1, selection: (range: NSRange, color: CGColor)? = nil, spoiler: TextBox.SpoilerMode = .hidden, onEmptyCanvas: Bool = false, within lines: ClosedRange<CGFloat>? = nil) {
        let o = origin(box, bounds: bounds, inset: inset, align: align)
        ctx.translateBy(x: bounds.minX + o.x, y: bounds.minY + o.y)
        box.draw(in: ctx, color: color, height: box.size.height, backingScale: backingScale, selection: selection, spoiler: spoiler, isolated: true, onEmptyCanvas: onEmptyCanvas, within: lines)
    }

    private func updateReveal(_ overlay: RevealLayer, box: TextBox, key: TextRasterizer.Key) {
        let previous = overlay.layoutKey
        overlay.layoutKey = key
        let origin = TextLayer.origin(box, bounds: bounds, inset: key.inset, align: key.align)
        if let previous, previous.box == key.box, previous.ink == key.ink, previous.scale == key.scale,
           previous.color == key.color, previous.space == key.space,
           box.size.width <= min(previous.size.width - previous.inset.horizontal, key.size.width - key.inset.horizontal),
           box.size.height <= min(previous.size.height - previous.inset.vertical, key.size.height - key.inset.vertical) {
            overlay.position = CGPoint(x: origin.x - overlay.rasterOrigin.x, y: origin.y - overlay.rasterOrigin.y)
            return
        }
        overlay.rasterOrigin = origin
        if previous?.scale != key.scale { overlay.contentsScale = key.scale }
        overlay.frame = bounds
        overlay.contents = TextRasterizer.draw(box, color: key.color, size: key.size, scale: key.scale, inset: key.inset, align: key.align, space: key.space, spoiler: .only)
    }

    private func updateDust(_ box: TextBox) {
        let key = revealing.map { _ in TextRasterizer.key(box, color, bounds.size, contentsScale, inset, align, rasterSpace) }
        if let key, revealing?.layoutKey == key { return }
        guard revealing != nil || (!revealed && !box.spoilers.isEmpty) else {
            if !dust.isEmpty { removeDust() }
            return
        }
        let o = TextLayer.origin(box, bounds: bounds, inset: inset, align: align)
        let rects = box.spoilerRects().map { $0.offsetBy(dx: o.x, dy: o.y) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let moving = revealing?.layoutKey?.box == box.serial && revealing?.layoutKey?.color == color
        if let revealing, let key { updateReveal(revealing, box: box, key: key) }
        while dust.count > rects.count { dust.removeLast().removeFromSuperlayer() }
        if revealing == nil, dust.isEmpty, let r = renderer {
            r.spoilerLayers.add(self)
            dustFrozen = r.dustFrozen
        }
        while revealing == nil, dust.count < rects.count {
            let d = SpoilerDust.make()
            SpoilerDust.freeze(d, dustFrozen)
            addSublayer(d)
            dust.append(d)
        }
        let dustColor = box.hostSpoilerColor ?? color
        for (d, r) in zip(dust, rects) {
            if moving {
                d.position = r.origin
            } else {
                SpoilerDust.update(d, rect: r, color: dustColor)
            }
        }
        CATransaction.commit()
    }

    private func updateEmoji(_ box: TextBox) {
        guard !box.emojis.isEmpty else {
            removeEmoji()
            return
        }
        let o = TextLayer.origin(box, bounds: bounds, inset: inset, align: align)
        let items = box.emojiRects()
        let tint = box.hostInlineMediaTint ?? color
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if emoji.isEmpty { renderer?.emojiLayers.add(self) }
        while emoji.count > items.count { removeSlot(emoji.removeLast()) }
        var needsPlaybackCheck = false
        emojiBounds = .null
        for (i, item) in items.enumerated() {
            let frame = item.rect.offsetBy(dx: o.x, dy: o.y)
            emojiBounds = emojiBounds.union(frame)
            let isNew = i == emoji.count
            let firstMedia = isNew ? renderer?.images?.inlineMedia(item.id, size: frame.size, tint: tint) : nil
            if isNew {
                let l = firstMedia?.layer ?? CALayer()
                if firstMedia == nil { l.contentsGravity = .resize }
                addSublayer(l)
                emoji.append(EmojiSlot(layer: l))
            }
            defer {
                let concealed = item.spoiler && !revealed
                if emoji[i].concealed != concealed {
                    emoji[i].concealed = concealed
                    emoji[i].layer.opacity = concealed ? 0 : 1
                    if concealed, emoji[i].playable {
                        emoji[i].playable = false
                        emoji[i].media?.setPlayable(false)
                    } else if !concealed, emoji[i].media != nil {
                        needsPlaybackCheck = true
                    }
                }
            }
            let l = emoji[i].layer
            if l.frame != frame { l.frame = frame }
            if l.contentsScale != contentsScale { l.contentsScale = contentsScale }
            let hosted = emoji[i].media != nil
            var key = EmojiKey(id: item.id, size: frame.size, scale: hosted ? nil : contentsScale, tint: hosted ? tint : nil)
            guard emoji[i].key != key else { continue }
            emoji[i].generation &+= 1
            emoji[i].request?.cancel()
            emoji[i].request = nil
            if let old = emoji[i].media {
                if emoji[i].playable { old.setPlayable(false) }
                old.hosted(in: nil)
                emoji[i].playable = false
            }
            if let media = isNew ? firstMedia : renderer?.images?.inlineMedia(item.id, size: frame.size, tint: tint) {
                let m = media.layer
                if !isNew {
                    m.contentsScale = contentsScale
                    m.frame = frame
                    replaceSublayer(l, with: m)
                }
                media.hosted(in: renderer?.mediaOwnerView?.appKitView)
                key.scale = nil
                key.tint = tint
                emoji[i] = EmojiSlot(layer: m, key: key, media: media)
                needsPlaybackCheck = true
                continue
            }
            var target = l
            if emoji[i].media != nil {
                target = CALayer()
                target.contentsGravity = .resize
                target.frame = frame
                target.contentsScale = contentsScale
                replaceSublayer(l, with: target)
                emoji[i].media = nil
                emoji[i].layer = target
                emoji[i].concealed = false
                key.scale = contentsScale
                key.tint = nil
            }
            if item.id.contains(":"), let themed = renderer?.theme.images?(item.id) {
                target.contents = themed
                emoji[i].key = key
                continue
            }
            let name = "emoji:" + item.id
            var request: LoomImageRequest?
            if let source = renderer?.images, source.handles(name) {
                if emoji[i].key?.id != item.id { target.contents = nil }
                let generation = emoji[i].generation
                var loading = true
                request = source.loadImage(name, size: frame.size, scale: contentsScale) { [weak self, weak target] image, _ in
                    guard !loading, LoomFrameCommit.queuesHostWork || LoomFrameCommit.waitsForFrame() else {
                        self?.setEmojiImage(image, on: target, at: i, generation: generation)
                        return
                    }
                    LoomFrameCommit.perform { [weak self, weak target] in
                        self?.setEmojiImage(image, on: target, at: i, generation: generation)
                    }
                }
                loading = false
            } else {
                target.contents = nil
            }
            emoji[i].key = key
            emoji[i].request = request
        }
        CATransaction.commit()
        if needsPlaybackCheck {
            renderer?.inlineMediaLayers.add(self)
            renderer?.inlineMediaAdded()
        }
    }

    private func setEmojiImage(_ image: CGImage?, on target: CALayer?, at index: Int, generation: UInt32) {
        guard let target, emoji.indices.contains(index), emoji[index].layer === target, emoji[index].generation == generation else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        target.contents = image
        CATransaction.commit()
    }

    var hasInlineMedia: Bool { emoji.contains { $0.media != nil } }

    func updateInlinePlayback(visible: CGRect?, in root: CALayer) {
        let shared = sharedEmojiVisibility(visible, in: root)
        for i in emoji.indices {
            if let shared, shared == emoji[i].playable { continue }
            guard let media = emoji[i].media, !emoji[i].concealed else { continue }
            let playable = shared ?? visible.map { convert(emoji[i].layer.frame, to: root).intersects($0) } ?? false
            guard playable != emoji[i].playable else { continue }
            emoji[i].playable = playable
            media.setPlayable(playable)
        }
    }

    private func sharedEmojiVisibility(_ visible: CGRect?, in root: CALayer) -> Bool? {
        guard let visible else { return false }
        let rect = convert(emojiBounds, to: root).insetBy(dx: -0.01, dy: -0.01)
        if visible.contains(rect) { return true }
        return rect.intersects(visible) ? nil : false
    }

    func dropEmoji() { removeEmoji() }

    func rehostEmoji(in view: LoomHost?) {
        for slot in emoji { slot.media?.hosted(in: view?.appKitView) }
    }

    private func removeSlot(_ slot: EmojiSlot) {
        slot.request?.cancel()
        if let media = slot.media {
            if slot.playable { media.setPlayable(false) }
            media.hosted(in: nil)
        }
        slot.layer.removeFromSuperlayer()
    }

    private func removeEmoji() {
        for e in emoji { removeSlot(e) }
        emoji = []
    }

    private func removeDust() {
        for d in dust { d.removeFromSuperlayer() }
        dust = []
    }

    private static let emojiRevealKey = "loom.emojiReveal"

    private func clearSpoilerLayers() {
        if let revealing {
            revealing.removeFromSuperlayer()
            self.revealing = nil
            for slot in emoji { slot.layer.removeAnimation(forKey: TextLayer.emojiRevealKey) }
        }
        removeDust()
    }

    func revealForTextProjection() {
        guard let box, !box.spoilers.isEmpty else { return }
        revealed = true
        renderedKey = nil
        refresh()
    }

    func reveal() {
        guard let box = box, !box.spoilers.isEmpty, !revealed else { return }
        revealed = true
        (renderer?.hostView as? LoomView)?.textVisibilityGeneration &+= 1
        (renderer?.hostView as? LoomView)?.invalidateRenderedText()
        let overlay = RevealLayer()
        overlay.anchorPoint = .zero
        overlay.contentsGravity = .center
        updateReveal(overlay, box: box, key: TextRasterizer.key(box, color, bounds.size, contentsScale, inset, align, rasterSpace))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self, weak overlay] in
            guard let self = self, let overlay = overlay, self.revealing === overlay else { return }
            self.clearSpoilerLayers()
            self.renderedKey = nil
            self.refresh()
        }
        for d in dust {
            let from = d.presentation()?.opacity ?? d.opacity
            d.opacity = 0
            SpoilerDust.fade(d, from: from, to: 0, duration: SpoilerDust.hideDuration, curve: .easeOut)
        }
        if emoji.contains(where: { $0.concealed }) {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = Float(0)
            fade.toValue = Float(1)
            fade.duration = SpoilerDust.revealDuration
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            var needsPlaybackCheck = false
            for i in emoji.indices where emoji[i].concealed {
                emoji[i].concealed = false
                emoji[i].layer.opacity = 1
                emoji[i].layer.add(fade, forKey: TextLayer.emojiRevealKey)
                if emoji[i].media != nil { needsPlaybackCheck = true }
            }
            if needsPlaybackCheck { renderer?.inlineMediaAdded() }
        }
        addSublayer(overlay)
        revealing = overlay
        SpoilerDust.fade(overlay, from: 0, to: 1, duration: SpoilerDust.revealDuration, curve: .easeInEaseOut)
        CATransaction.commit()
        box.hostSpoilerReveal?()
    }
}

final class LiveTextLayer: LoomMotionLayer {
    struct Key: Equatable {
        let box: UInt64
        let ink: Int
        let color: CGColor
        let size: CGSize
        let scale: CGFloat
        let offset: CGPoint
        let space: CGColorSpace

        static func == (l: Key, r: Key) -> Bool {
            l.box == r.box && l.ink == r.ink && l.size == r.size && l.scale == r.scale && l.offset == r.offset
                && (l.color === r.color || l.color == r.color) && (l.space === r.space || l.space == r.space)
        }
    }

    var key: Key?
    private var selectionLayer: CAShapeLayer?
    var boundsSize: CGSize = .zero
    var inset = Insets()
    var align: Align = .start
    var version = 0
    weak var box: TextBox?
    var color: CGColor = LoomTheme.rgb(0)
    var offset: CGPoint = .zero

    override init() {
        super.init()
        anchorPoint = .zero
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func action(forKey event: String) -> CAAction? { NSNull() }

    func updateSelection(_ selection: (range: NSRange, color: CGColor)?, box: TextBox, bounds: CGRect, inset: Insets, align: Align) {
        guard let selection, selection.range.length > 0 else {
            clearSelection()
            return
        }
        let origin = TextLayer.origin(box, bounds: bounds, inset: inset, align: align)
        let path = CGMutablePath()
        for rect in box.selectionRects(selection.range, maxY: bounds.maxY - origin.y) {
            var line = rect.standardized.offsetBy(dx: origin.x, dy: origin.y)
            line.size.width = max(2, line.width)
            let clipped = line.intersection(bounds)
            if !clipped.isEmpty { path.addRect(clipped) }
        }
        let frame = path.boundingBoxOfPath
        guard !frame.isEmpty, LoomRuntimeLimits.isSane(frame) else {
            clearSelection()
            return
        }
        let layer = selectionLayer ?? CAShapeLayer()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.bounds = frame
        layer.position = CGPoint(x: frame.midX, y: frame.midY)
        layer.path = path
        layer.fillColor = selection.color
        if selectionLayer == nil {
            superlayer?.insertSublayer(layer, below: self)
            selectionLayer = layer
        }
        CATransaction.commit()
    }

    private func clearSelection() {
        guard let selectionLayer else { return }
        selectionLayer.removeFromSuperlayer()
        self.selectionLayer = nil
    }

    func clear() {
        clearSelection()
        key = nil
        box = nil
        version &+= 1
        contents = nil
        if isHidden { isHidden = false }
    }

    struct Raster {
        let box: TextBox
        let color: CGColor
        let offset: CGPoint
        let scale: CGFloat
        let width: Int
        let height: Int
        let space: CGColorSpace

        func draw() -> CGImage? {
            func paint(_ ctx: CGContext) {
                ctx.translateBy(x: 0, y: CGFloat(height))
                ctx.scaleBy(x: scale, y: -scale)
                ctx.translateBy(x: offset.x, y: offset.y)
                box.draw(in: ctx, color: color, height: box.size.height, backingScale: scale, isolated: true, onEmptyCanvas: true)
            }
            if LoomBitmap.rowBytes(width) * height < LoomBitmap.ownedLimit {
                return LoomBitmap.draw(width: width, height: height, space: space, shareStride: true, paint)
            }
            guard let ctx = LoomRasterSpace.context(width: width, height: height, space: space) else { return nil }
            paint(ctx)
            return ctx.makeImage()
        }
    }

    func prepareContents(space: CGColorSpace) {
        let scale = contentsScale
        if let box, box.emojis.isEmpty, !box.rastersOnMain,
           let size = LoomRuntimeLimits.bitmap(width: bounds.width, height: bounds.height, scale: scale),
           CGFloat(size.width) == bounds.width * scale, CGFloat(size.height) == bounds.height * scale {
            let raster = Raster(box: box, color: color, offset: offset, scale: scale, width: size.width, height: size.height, space: space)
            if TextRasterizer.shared.deferLive(self, raster) { return }
            if box.key.host == nil, let image = raster.draw() {
                contents = image
                return
            }
        }
        setNeedsDisplay()
        displayIfNeeded()
    }

    func finishContents(_ image: CGImage?, version expected: Int) {
        guard version == expected else { return }
        if let image {
            contents = image
            return
        }
        setNeedsDisplay()
        displayIfNeeded()
    }

    override func draw(in ctx: CGContext) {
        guard let box = box else { return }
        if !contentsAreFlipped() {
            ctx.translateBy(x: 0, y: bounds.height)
            ctx.scaleBy(x: 1, y: -1)
        }
        drawBox(box, in: ctx)
    }

    private func drawBox(_ box: TextBox, in ctx: CGContext) {
        ctx.translateBy(x: offset.x, y: offset.y)
        box.draw(in: ctx, color: color, height: box.size.height, backingScale: contentsScale, isolated: true)
    }
}

final class ImageLayer: LoomLayer {
    static let placeholderName = "loom.imagePlaceholder"
    private static let fullCenter = CGRect(x: 0, y: 0, width: 1, height: 1)
    private static let iconFadeKey = "loomIconFadeIn"

    weak var imageRenderer: Renderer?
    var postponed: (key: SourceKey, resized: Bool)?

    func updateViewportPriority(_ visible: Bool) -> Bool {
        request?.setViewportPriority(visible) == true
    }

    struct RenderKey: Hashable {
        let name: String
        let width: CGFloat
        let height: CGFloat
        let color: UInt64
        let scale: CGFloat
        let weight: String?
        var imageScale: CGFloat = 0
        var symbolsOnly = false
        var space: CGColorSpace?
        var mode: String?
        var tint: UInt64?
        var symbolSize: CGFloat = 0
        var symbolRaster = false
        var symbolFallback = false
        var hidesMissingSymbol = false
        var gray = false
        var original = false
        var greyTint = false
        var icons = 0
    }

    static let cache = LoomImageCache<RenderKey>(byteLimit: 16 << 20, countLimit: 512)

    static func colorKey(_ c: CGColor) -> UInt64 {
        var v: UInt64 = 0
        for comp in c.components ?? [] { v = v &* 1_000_003 &+ UInt64(max(0, min(1, comp)) * 65535) }
        return v
    }
    struct SourceKey: Hashable {
        let name: String
        var width: CGFloat
        var height: CGFloat
        let scale: CGFloat
        let options: LoomImageOptions?
        var space: CGColorSpace? = nil
        var tint: UInt64? = nil
        var gray = false
        var greyTint = false

        var hasBakedBlur: Bool { (options?.blur ?? 0) > 0 }

        func resized(to size: CGSize) -> SourceKey {
            var key = self
            key.width = size.width
            key.height = size.height
            return key
        }

        func differsOnlyInSize(from other: SourceKey) -> Bool {
            self != other && self == other.resized(to: CGSize(width: width, height: height))
        }
    }
    private var plainKey: RenderKey?
    private(set) var sourceKey: SourceKey?
    private var sourceTint: CGColor?

    struct Fixed {
        let mode: String
        let color: UInt64
        let scale: CGFloat
        let imageScale: CGFloat
        let space: CGColorSpace?
        let tint: UInt64?
        let gray: Bool
        let greyTint: Bool
        let icons: Int
    }
    private var fixed: Fixed?
    static var themedNames: [String: Bool] = [:]

    static func noteThemed(_ name: String, _ themed: Bool) {
        if themedNames.count >= 1024 { themedNames.removeAll(keepingCapacity: true) }
        themedNames[name] = themed
    }
    weak var source: LoomImageSource?
    private var request: LoomImageRequest?
    private var generation = 0
    private var deliveredNow = false
    private(set) var offersShown = true
    private var firstName: String?
    private var kept: (image: CGImage?, animated: Bool)?
    private(set) var released = false
    private var releasedThumbnail: CGImage?
    private var fadesFromThumbnail = false
    private(set) var swapFade: Double = 0

    var isSourceBacked: Bool { sourceKey != nil }

    var stateImage: String?
    var stateTint: CGColor?
    private var shownTint: UInt64?
    override var hasState: Bool { stateImage != nil || stateTint != nil }

    override func commonInit() {
        super.commonInit()
        edgeAntialiasingMask = []
    }

    func reset(keepContents: Bool = false) {
        endRequest()
        postponed = nil
        firstName = nil
        kept = nil
        if plainKey != nil, contentsCenter != ImageLayer.fullCenter { contentsCenter = ImageLayer.fullCenter }
        fixed = nil
        plainKey = nil
        sourceKey = nil
        if !keepContents, contents != nil { contents = nil }
        bakesTransforms = false
        stateImage = nil
        stateTint = nil
        shownTint = nil
        released = false
        releasedThumbnail = nil
        fadesFromThumbnail = false
        swapFade = 0
    }

    var releasableImage: CGImage? {
        guard isSourceBacked, !released, swapFade == 0, source != nil, let shown = contents else { return nil }
        let object = shown as AnyObject
        guard CFGetTypeID(object) == CGImage.typeID else { return nil }
        return (object as! CGImage)
    }

    func releaseContents(showing image: CGImage, thumbnail: CGImage?) -> Bool {
        guard isSourceBacked, !released, let shown = contents, (shown as AnyObject) === image else { return false }
        endRequest()
        removeAnimation(forKey: "contents")
        contents = nil
        released = true
        releasedThumbnail = thumbnail
        return true
    }

    func restoreContents() {
        guard released else { return }
        let fallback = releasedThumbnail
        released = false
        releasedThumbnail = nil
        guard let e = owner, let source, source.handles(e.style.image) else {
            contents = fallback
            return
        }
        plainKey = nil
        sourceKey = nil
        load(e, from: source, tint: sourceTint)
        guard contents == nil, let thumbnail = source.thumbnailImage(e.style.image, size: bounds.size, scale: contentsScale).map({ image in sourceTint.flatMap { ImageLayer.tinted(image, $0, grey: e.style.greyTint) } ?? (e.style.linearGray ? LoomLinearGray.image(image) : image) }) ?? fallback else { return }
        contents = thumbnail
        fadesFromThumbnail = true
    }

    func reloadThemed(_ e: Element, theme: LoomTheme) {
        if let source, source.handles(stateImage ?? e.style.image) { return }
        fixed = nil
        plainKey = nil
        sourceKey = nil
        configure(e, theme: theme)
    }

    func endRequest() {
        generation += 1
        if request?.tracksViewportPriority == true { imageRenderer?.untrackImagePriority(self) }
        request?.cancel()
        request = nil
    }

    static func endRequests(under layer: CALayer) {
        if let image = layer as? ImageLayer { image.endRequest() }
        layer.sublayers?.forEach { endRequests(under: $0) }
    }

    var bakesTransforms = false

    static func gravity(_ mode: String) -> CALayerContentsGravity {
        if mode.hasPrefix("slice") || mode.hasPrefix("nine") || mode.hasPrefix("viewport") { return .resize }
        return ordinaryGravity(mode)
    }

    private static func ordinaryGravity(_ mode: String) -> CALayerContentsGravity {
        switch mode {
        case "center": return .center
        case "fill", "aspectFill": return .resizeAspectFill
        case "stretch", "resize": return .resize
        default: return .resizeAspect
        }
    }

    static func clips(_ mode: String) -> Bool { LoomImageTransform.clips(mode) }

    static func options(_ e: Element) -> LoomImageOptions {
        let s = e.style
        let r = LoomCornerRadii(s.corners, fallback: s.cornerRadius) ?? LoomCornerRadii(.record([:]), fallback: s.cornerRadius)!
        return LoomImageOptions(contentMode: s.contentMode.isEmpty ? "fill" : s.contentMode, topLeft: r.topLeading, topRight: r.topTrailing, bottomLeft: r.bottomLeading, bottomRight: r.bottomTrailing, blur: s.blur)
    }

    static func renderKey(_ name: String, size: CGSize, color: UInt64, scale: CGFloat, element: Element) -> RenderKey {
        let symbol = LoomSymbolStyle.of(element, name: name)
        let weight = isSymbolName(name) ? (symbol?.weight ?? element.effectiveFont.weight) : nil
        var k = RenderKey(name: name, width: size.width, height: size.height, color: color, scale: scale, weight: weight == "regular" ? nil : weight)
        if let symbol {
            k.symbolSize = symbol.size
            k.hidesMissingSymbol = symbol.fallback == nil
        }
        return k
    }

    private func load(_ e: Element, from source: LoomImageSource, tint: CGColor?) {
        let name = e.style.image
        let size = bounds.size
        let scale = contentsScale
        let transforms = source.appliesTransforms(name)
        let mode = e.style.contentMode
        let gravity: CALayerContentsGravity = transforms ? .resize : ImageLayer.ordinaryGravity(mode)
        if appliedGravity != gravity { contentsGravity = gravity }
        if !transforms, ImageLayer.clips(mode), !masksToBounds { masksToBounds = true }
        let options = transforms ? ImageLayer.options(e) : LoomImageOptions()
        bakesTransforms = transforms
        if transforms {
            if cornerRadius != 0 { cornerRadius = 0 }
            let morphology = surface?.morphology?.filters
            if hasFilters || (filters != nil && morphology == nil) { filters = morphology }
            hasFilters = false
        }
        let space = sourceRasterSpace(e, source)
        let k = SourceKey(name: name, width: size.width, height: size.height, scale: scale, options: transforms ? options : nil, space: space, tint: tint.map(ImageLayer.colorKey), gray: e.style.linearGray, greyTint: e.style.greyTint)
        guard k != sourceKey else {
            postponed = nil
            return
        }
        guard !postpones(k, from: source, tint: tint) else { return }
        let recoloured = sourceKey.map { $0.gray != k.gray || $0.tint != k.tint || $0.greyTint != k.greyTint } ?? false
        offersShown = sourceKey.map { $0.gray == k.gray && $0.greyTint == k.greyTint } ?? true
        defer { offersShown = true }
        let sameContent = contents != nil && sourceKey.map { source.contentIdentity($0.name) == source.contentIdentity(name) } == true
        let hideClearImage = k.hasBakedBlur && sourceKey?.hasBakedBlur != true
        var resampling = sameContent && !hideClearImage && sourceKey?.scale != scale
        let fade = resampling ? 0 : hostedSwapFade(e, to: name, sameContent: sameContent)
        if isSourceBacked || plainKey != nil, !sameContent || hideClearImage { removeAnimation(forKey: "contents") }
        if plainKey != nil, animation(forKey: "opacity")?.value(forKey: Self.iconFadeKey) as? Bool == true {
            removeAnimation(forKey: "opacity")
        }
        let first = sourceKey?.name == name && !hideClearImage && !recoloured ? firstName : nil
        reset(keepContents: !hideClearImage)
        firstName = first
        sourceKey = k
        swapFade = fade
        sourceTint = tint
        guard size.width > 0, size.height > 0 else {
            contents = nil
            return
        }
        let handedOff = imageRenderer?.handedOffImage(for: k, source: source)
        if let previous = handedOff {
            if fade > 0 {
                crossfade(fade)
                swapFade = 0
            }
            contents = previous
            firstName = name
        }
        let g = generation
        deliveredNow = false
        let deliver: (CGImage?, Bool) -> Void = { [weak self] image, animated in
            guard let self = self, self.generation == g else { return }
            guard image != nil || !resampling else { return }
            let animated = animated && !resampling
            resampling = false
            let loading = LoomImageLoad.loading === self
            if loading {
                self.deliveredNow = true
                if let image, image === LoomImageLoad.offered { return }
            }
            let shade = k.gray && tint == nil ? image.map(LoomLinearGray.image) : image
            let drawn = space.flatMap { space in shade.map { LoomRasterSpace.drawn($0, space: space) } } ?? shade
            let image = tint.flatMap { tint in drawn.flatMap { ImageLayer.tinted($0, tint, grey: k.greyTint) } } ?? drawn
            guard !loading, LoomFrameCommit.queuesHostWork || LoomFrameCommit.waitsForFrame() else {
                self.applyLoaded(image, animated: animated)
                return
            }
            LoomFrameCommit.perform { [weak self] in
                guard let self = self, self.generation == g else { return }
                self.applyLoaded(image, animated: animated)
            }
        }
        let outer = (LoomImageLoad.loading, LoomImageLoad.offered)
        LoomImageLoad.loading = self
        LoomImageLoad.offered = nil
        request = transforms ? source.loadImage(name, size: size, scale: scale, options: options, update: deliver) : source.loadImage(name, size: size, scale: scale, update: deliver)
        (LoomImageLoad.loading, LoomImageLoad.offered) = outer
        if request?.tracksViewportPriority == true { imageRenderer?.trackImagePriority(self) }
        if !deliveredNow, handedOff == nil, !sameContent, fade == 0, generation == g, contents != nil { contents = nil }
    }

    private func postpones(_ k: SourceKey, from source: LoomImageSource, tint: CGColor?) -> Bool {
        guard let renderer = imageRenderer, renderer.postponesImages, k.space == nil, k.width > 0, k.height > 0 else { return false }
        if k == postponed?.key { return true }
        if let shown = sourceKey {
            guard !released, k.differsOnlyInSize(from: shown) else { return false }
        } else if contents != nil {
            return false
        } else if let previous = renderer.handedOffResize(for: k, source: source) {
            contents = previous.contents
            firstName = k.name
            sourceKey = previous.key.resized(to: .zero)
            sourceTint = tint
        } else {
            guard renderer.distantImagesResize, renderer.handedOffImage(for: k, source: source) == nil else { return false }
        }
        if postponed == nil { renderer.postpone(self) }
        postponed = (k, resized: sourceKey != nil)
        return true
    }

    private func hostedSwapFade(_ e: Element, to name: String, sameContent: Bool) -> Double {
        guard e.style.crossfadesHosted, contents != nil, let shown = sourceKey?.name else { return 0 }
        if shown == name { return swapFade }
        return sameContent && swapFade == 0 ? 0 : e.style.crossfade
    }

    override func layoutSublayers() {
        super.layoutSublayers()
        if let mask = mask as? LoomCaptureMask { mask.frame = bounds }
    }

    func applyLoaded(_ image: CGImage?, animated: Bool) {
        if owner?.style.holdsFirst == true, paintedContents != nil, let firstName, firstName == sourceKey?.name {
            kept = (image, animated)
            return
        }
        if image != nil { firstName = sourceKey?.name }
        let fromThumbnail = fadesFromThumbnail
        fadesFromThumbnail = false
        let swapDuration = image == nil ? 0 : swapFade
        if image != nil { swapFade = 0 }
        if image != nil, let renderer = imageRenderer, renderer.imagesReleased { (renderer.hostView as? LoomView)?.rearmImageRelease() }
        if image == nil {
            removeAnimation(forKey: "contents")
        } else if animated || fromThumbnail || swapDuration > 0 {
            let fade = CABasicAnimation(keyPath: "contents")
            fade.duration = swapDuration > 0 ? swapDuration : 0.2
            add(fade, forKey: "contents")
        }
        if animating {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            contents = image
            CATransaction.commit()
        } else {
            contents = image
        }
        if LoomShaders.live > 0 { LoomShaders.contentsChanged() }
        LoomNativeSnapshotState.contentsChanged()
        LoomPanelContents.contentsChanged()
        LoomMetalGlass.contentsChanged()
    }

    static func image(for e: Element, size frame: CGSize, theme: LoomTheme, scale: CGFloat) -> CGImage? {
        let color = theme.color(e.effectiveForeground, default: "accent")
        let fallback = LoomSymbolStyle.fallback(e, name: e.style.image)
        let name = fallback ?? e.style.image
        let raster = fallback == nil ? LoomSymbolStyle.rasterSize(e, mode: e.style.contentMode, scale: scale) : nil
        let size = raster ?? frame
        var k = renderKey(name, size: size, color: colorKey(color), scale: scale, element: e)
        k.symbolRaster = raster != nil
        k.gray = e.style.linearGray
        k.original = e.style.originalColors
        k.greyTint = e.style.greyTint
        k.imageScale = theme.resolvedImageScale(fallback: scale)
        k.symbolsOnly = theme.symbolsOnly
        k.symbolFallback = fallback != nil
        k.icons = theme.icons?.identity ?? 0
        guard let tint = ownTint(e, theme: theme) else { return untinted(name, key: k, color: color, size: size, theme: theme, scale: scale) }
        var tintedKey = k
        tintedKey.tint = colorKey(tint)
        if let c = cache.get(tintedKey) { return c }
        if let direct = directlyTinted(name, key: k, tint: tint, size: size, scale: scale, theme: theme) {
            cache.set(tintedKey, direct)
            return direct
        }
        let image = untinted(name, key: k, color: color, size: size, theme: theme, scale: scale).flatMap { tinted($0, tint, grey: k.greyTint) }
        if image != nil { cache.set(tintedKey, image) }
        return image
    }

    private static func untinted(_ name: String, key k: RenderKey, color: CGColor, size: CGSize, theme: LoomTheme, scale: CGFloat) -> CGImage? {
        if let c = cache.get(k) { return c }
        if let themed = theme.images?(name) {
            let shaped = k.symbolFallback ? tinted(themed, color) ?? themed : themed
            let image = k.gray ? LoomLinearGray.image(shaped) : shaped
            cache.set(k, image)
            return image
        }
        if !theme.symbolsOnly && LoomImageNames.isWatched(name) {
            cache.set(k, nil)
            return nil
        }
        let resolved = resolve(name, size: size, color: color, scale: scale, weight: k.weight, symbolSize: k.symbolSize, symbolRaster: k.symbolRaster, symbolsOnly: theme.symbolsOnly, hidesMissingSymbol: k.hidesMissingSymbol, original: k.original, icons: theme.icons)
        let image = k.gray ? resolved.image.map(LoomLinearGray.image) : resolved.image
        if resolved.found { cache.set(k, image) }
        return image
    }

    static func directlyTinted(_ name: String, key k: RenderKey, tint: CGColor, size: CGSize, scale: CGFloat, theme: LoomTheme) -> CGImage? {
        guard k.symbolSize > 0, !k.symbolFallback, LoomSymbolStyle.isAvailable(name), !LoomImageNames.isWatched(name), theme.icons?.contains(name) != true, theme.images?(name) == nil else { return nil }
        return resolve(name, size: size, color: tint, scale: scale, weight: k.weight, symbolSize: k.symbolSize, symbolRaster: k.symbolRaster, symbolsOnly: theme.symbolsOnly, hidesMissingSymbol: k.hidesMissingSymbol, icons: theme.icons).image
    }

    static func ownTint(_ e: Element, theme: LoomTheme) -> CGColor? {
        guard let ref = e.style.tint else { return nil }
        return theme.colorOrNil(ref)
    }

    override func configure(_ e: Element, theme: LoomTheme) {
        if e.style.image.hasPrefix(LoomFlights.ghostPrefix) {
            plainKey = nil
            fixed = nil
            contentsGravity = ImageLayer.gravity(e.style.contentMode)
            if ImageLayer.clips(e.style.contentMode), !masksToBounds { masksToBounds = true }
            contents = LoomFlights.ghost(named: e.style.image)
            return
        }
        if let source = source, source.handles(e.style.image) {
            load(e, from: source, tint: stateTint ?? ImageLayer.ownTint(e, theme: theme))
            if !e.style.holdsFirst, let kept {
                self.kept = nil
                applyLoaded(kept.image, animated: false)
            }
            return
        }
        bakesTransforms = false
        if isSourceBacked || request != nil {
            removeAnimation(forKey: "contents")
            reset()
        }
        let mode = e.style.contentMode
        let gravity = ImageLayer.gravity(mode)
        if appliedGravity != gravity { contentsGravity = gravity }
        if ImageLayer.clips(mode), !masksToBounds { masksToBounds = true }
        let requested = stateImage ?? e.style.image
        let symbolFallback = LoomSymbolStyle.fallback(e, name: requested)
        let name = symbolFallback ?? requested
        if !theme.symbolsOnly, !LoomImageNames.watched.isEmpty, LoomImageNames.watched[name] != nil { LoomImageNames.note(self, name: name, theme: theme) }
        guard !name.isEmpty else {
            if plainKey != nil, contents != nil, e.style.crossfade > 0 { crossfade(e.style.crossfade) }
            plainKey = RenderKey(name: "", width: 0, height: 0, color: 0, scale: 0, weight: nil)
            fixed = nil
            contents = nil
            return
        }
        let color = theme.color(e.effectiveForeground, default: "accent")
        let scale = contentsScale
        let space: CGColorSpace? = rasterSpace !== LoomRasterSpace.sRGB && LoomRasterSpace.inRowGroup(e) ? rasterSpace : nil
        let colorKey = ImageLayer.colorKey(color)
        let tint = stateTint ?? ImageLayer.ownTint(e, theme: theme)
        let tintKey = tint.map { ImageLayer.colorKey($0) }
        let imageScale = theme.resolvedImageScale(fallback: scale)
        let icons = theme.icons?.identity ?? 0
        if symbolFallback == nil, let f = fixed, contents != nil, plainKey?.name == name, f.mode == mode, f.color == colorKey, f.scale == scale, f.imageScale == imageScale, f.space === space, f.tint == tintKey, f.gray == e.style.linearGray, f.greyTint == e.style.greyTint, f.icons == icons { return }
        fixed = nil
        let raster = symbolFallback == nil ? LoomSymbolStyle.rasterSize(e, mode: mode, scale: scale) : nil
        let size = raster ?? (bounds.size == .zero ? CGSize(width: 20, height: 20) : bounds.size)
        var base = ImageLayer.renderKey(name, size: size, color: colorKey, scale: scale, element: e)
        base.symbolRaster = raster != nil
        base.imageScale = imageScale
        base.symbolsOnly = theme.symbolsOnly
        base.space = space
        base.symbolFallback = symbolFallback != nil
        base.gray = e.style.linearGray
        base.original = e.style.originalColors
        base.greyTint = e.style.greyTint
        base.icons = icons
        if mode.hasPrefix("slice") || mode.hasPrefix("nine") { base.mode = mode }
        var k = base
        k.tint = tintKey
        guard k != plainKey else { return }
        let changed = plainKey != nil && (plainKey?.name != name || shownTint != tintKey)
        shownTint = tintKey
        let hadImage = contents != nil
        plainKey = k
        let image: CGImage?
        if let cached = ImageLayer.cache.get(k) {
            image = cached
        } else if let tint, let direct = ImageLayer.directlyTinted(name, key: k, tint: tint, size: size, scale: scale, theme: theme) {
            image = space.map { LoomRasterSpace.drawn(direct, space: $0) } ?? direct
            ImageLayer.cache.set(k, image)
        } else {
            let plain: CGImage?
            var found = true
            if tintKey != nil, let c = ImageLayer.cache.get(base) {
                plain = c
            } else {
                let themed = theme.images?(name).map { image in symbolFallback == nil ? image : ImageLayer.tinted(image, color) ?? image }
                ImageLayer.noteThemed(name, themed != nil)
                let resolved: (image: CGImage?, found: Bool) = themed.map { ($0, true) } ?? (!theme.symbolsOnly && LoomImageNames.isWatched(name) ? (nil, true) : ImageLayer.resolve(name, size: size, color: color, scale: scale, weight: k.weight, symbolSize: k.symbolSize, symbolRaster: k.symbolRaster, symbolsOnly: theme.symbolsOnly, hidesMissingSymbol: k.hidesMissingSymbol, original: k.original, icons: theme.icons))
                plain = resolved.image.map { image in k.gray ? LoomLinearGray.image(image) : image }.map { image in space.map { LoomRasterSpace.drawn(image, space: $0) } ?? image }.map { image in LoomImageTransform.nine(mode).flatMap { ImageLayer.nine(image, insets: $0, size: size, scale: scale) } ?? image }
                found = resolved.found
                if found { ImageLayer.cache.set(base, plain) }
            }
            image = tint.flatMap { tint in plain.flatMap { ImageLayer.tinted($0, tint, grey: k.greyTint) } } ?? plain
            if tint != nil, found { ImageLayer.cache.set(k, image) }
        }
        if changed, e.style.crossfade > 0, image != nil, imageRenderer?.rescaling != true {
            if hadImage { crossfade(e.style.crossfade) } else { fadeIn(e.style.crossfade) }
        }
        contents = image
        if image != nil, symbolFallback == nil, LoomImageTransform.nine(mode) == nil, ImageLayer.themedNames[name] == true {
            fixed = Fixed(mode: mode, color: colorKey, scale: scale, imageScale: imageScale, space: space, tint: tintKey, gray: e.style.linearGray, greyTint: e.style.greyTint, icons: icons)
        }
        let center = LoomImageTransform.slice(mode).flatMap { insets in image.map { LoomImageTransform.contentsCenter(insets, imageSize: CGSize(width: CGFloat($0.width) / imageScale, height: CGFloat($0.height) / imageScale)) } } ?? ImageLayer.fullCenter
        if contentsCenter != center { contentsCenter = center }
    }

    private static func inRGB(_ image: CGImage) -> CGImage? {
        guard let space = image.colorSpace, space.model != .rgb else { return image }
        guard let ctx = LoomRasterSpace.context(width: image.width, height: image.height) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return ctx.makeImage()
    }

    static func tinted(_ original: CGImage, _ color: CGColor, grey: Bool = false, space: CGColorSpace? = nil) -> CGImage? {
        guard let image = grey ? inRGB(original) : original else { return nil }
        guard let ctx = LoomRasterSpace.context(width: image.width, height: image.height, space: space ?? image.colorSpace ?? LoomRasterSpace.sRGB) else { return nil }
        let r = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        ctx.clip(to: r, mask: image)
        ctx.setFillColor(color)
        ctx.fill(r)
        return ctx.makeImage()
    }

    private func crossfade(_ duration: Double) {
        let a = CABasicAnimation(keyPath: "contents")
        a.duration = duration
        add(a, forKey: "contents")
    }

    private func fadeIn(_ duration: Double) {
        let a = CABasicAnimation(keyPath: "opacity")
        a.setValue(true, forKey: Self.iconFadeKey)
        a.fromValue = NSNumber(value: Float(0))
        a.toValue = NSNumber(value: opacity)
        a.duration = duration
        a.timingFunction = CAMediaTimingFunction(name: .easeOut)
        add(a, forKey: "opacity")
    }

    static func nine(_ image: CGImage, insets: NSEdgeInsets, size: CGSize, scale: CGFloat) -> CGImage? {
        guard let (pw, ph) = LoomRuntimeLimits.bitmap(width: size.width, height: size.height, scale: scale, rounding: .towardZero), let bitmap = LoomBitmap(width: pw, height: ph, space: LoomRasterSpace.sRGB) else { return nil }
        let ctx = bitmap.context
        ctx.scaleBy(x: scale, y: scale)
        ctx.interpolationQuality = .high
        LoomImageTransform.drawSlice(image, in: ctx, bounds: CGRect(origin: .zero, size: size), insets: insets, scale: scale)
        return bitmap.makeImage()
    }

    static func isSymbolName(_ name: String) -> Bool {
        !name.isEmpty && name.utf8.allSatisfy { ($0 >= 97 && $0 <= 122) || ($0 >= 48 && $0 <= 57) || $0 == 46 }
    }

    static func render(_ name: String, size: CGSize, color: CGColor, scale: CGFloat, weight: String?, symbolSize: CGFloat = 0, symbolsOnly: Bool = false, hidesMissingSymbol: Bool = false) -> CGImage? {
        resolve(name, size: size, color: color, scale: scale, weight: weight, symbolSize: symbolSize, symbolsOnly: symbolsOnly, hidesMissingSymbol: hidesMissingSymbol).image
    }

    static func resolve(_ name: String, size: CGSize, color: CGColor, scale: CGFloat, weight: String?, symbolSize: CGFloat = 0, symbolRaster: Bool = false, symbolsOnly: Bool = false, hidesMissingSymbol: Bool = false, original: Bool = false, icons: LoomIconSet? = nil) -> (image: CGImage?, found: Bool) {
        guard let (pw, ph) = LoomRuntimeLimits.bitmap(width: size.width, height: size.height, scale: scale, rounding: .towardZero),
              !symbolsOnly || pw * ph <= 512 * 512 else { return (nil, true) }
        let scheme = name.utf8.contains(58)
        var image: LoomImage? = symbolsOnly || scheme ? nil : icons?.image(named: name)
        if image == nil, #available(macOS 11.0, *), !scheme, isSymbolName(name) {
            image = LoomImage(symbol: name, size: symbolSize > 0 ? symbolSize : min(size.width, size.height) * 0.8, weight: LoomTheme.weight(weight ?? "regular"))
        }
        if symbolsOnly && image == nil { return (nil, true) }
        let symbol = image != nil
        if image == nil, !scheme, LoomRuntimeLimits.isPlainImageName(name) { image = LoomImageNames.named(name) }
        if image == nil, hidesMissingSymbol { return (nil, false) }
        guard let bitmap = LoomBitmap(width: pw, height: ph, space: LoomRasterSpace.sRGB) else { return (nil, true) }
        let ctx = bitmap.context
        let pixels = symbolRaster && image != nil
        if !pixels { ctx.scaleBy(x: scale, y: scale) }
        let canvas = pixels ? CGRect(x: 0, y: 0, width: pw, height: ph) : CGRect(origin: .zero, size: size)
        if let img = image {
            let r = pixels ? canvas : LoomSymbolStyle.drawRect(natural: img.size, in: size, shrinkOnly: symbolSize > 0)
            img.draw(in: r, of: ctx)
            if !original || symbol {
                ctx.setBlendMode(.sourceIn)
                ctx.setFillColor(color)
                ctx.fill(canvas)
            }
        } else {
            ctx.setFillColor(color)
            ctx.fillEllipse(in: CGRect(origin: .zero, size: size).insetBy(dx: size.width * 0.2, dy: size.height * 0.2))
        }
        return (bitmap.makeImage(), image != nil)
    }
}

enum LoomSwitchMotion {
    static let response = 0.47
    static let dampingFraction = 0.7
    static let settlingDuration = 0.9879858824571184
    static let interactionDuration = 0.2

    static func spring(_ keyPath: String, from: Any, to: Any) -> CASpringAnimation {
        let a = CASpringAnimation(keyPath: keyPath)
        let frequency = 2 * Double.pi / response
        a.mass = 1
        a.stiffness = frequency * frequency
        a.damping = 2 * dampingFraction * frequency
        a.duration = settlingDuration
        a.timingFunction = CAMediaTimingFunction(name: .linear)
        a.fromValue = from
        a.toValue = to
        return a
    }

    static func interaction(_ keyPath: String, from: Any, to: Any) -> CABasicAnimation {
        let a = CABasicAnimation(keyPath: keyPath)
        a.duration = interactionDuration
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        a.fromValue = from
        a.toValue = to
        return a
    }

    static func sample(_ a: CASpringAnimation, elapsed: TimeInterval) -> (position: CGPoint, velocity: CGPoint)? {
        guard let from = (a.fromValue as? NSValue)?.pointValue, let to = (a.toValue as? NSValue)?.pointValue else { return nil }
        let rate = a.damping / (2 * a.mass)
        let frequency = sqrt(a.stiffness / a.mass - rate * rate)
        let time = max(0, elapsed)
        let decay = exp(-rate * time)
        func component(_ from: CGFloat, _ to: CGFloat) -> (CGFloat, CGFloat) {
            let displacement = Double(from - to)
            let initialVelocity = Double(to - from) * a.initialVelocity
            let coefficient = (initialVelocity + rate * displacement) / frequency
            let value = displacement * cos(frequency * time) + coefficient * sin(frequency * time)
            let velocity = frequency * (-displacement * sin(frequency * time) + coefficient * cos(frequency * time)) - rate * value
            return (to + decay * value, decay * velocity)
        }
        let x = component(from.x, to.x), y = component(from.y, to.y)
        return (CGPoint(x: x.0, y: y.0), CGPoint(x: x.1, y: y.1))
    }

    static func onColor(_ color: CGColor) -> CGColor {
        guard let c = color.converted(to: LoomRasterSpace.sRGB, intent: .defaultIntent, options: nil), let p = c.components, p.count >= 3 else { return color }
        let lightness = 0.2126 * p[0] + 0.7152 * p[1] + 0.0722 * p[2]
        let maxC = max(p[0], p[1], p[2]), minC = min(p[0], p[1], p[2])
        let saturation = maxC == 0 ? 0 : (maxC - minC) / maxC
        guard lightness > 0.8, saturation < 0.1 else { return color }
        return LoomTheme.rgb(0x8a8a8a, c.alpha)
    }

    static var reduceMotion: Bool { LoomMotionPreferences.reduceMotion }
}

final class ToggleLayer: LoomLayer {
    let track = CALayer()
    let slider = CALayer()
    let knob = CALayer()
    let lensHost = LoomLensLayers.plain()
    private(set) var lens: LoomLensLayers?
    private(set) var isOn = false
    private(set) var lifted = false
    private(set) var dragOffset: CGFloat = 0
    private var configured = false
    private var onColor: CGColor?
    private var offColor: CGColor?
    private var onSource: CGColor?
    private var onDerived: CGColor?
    private var knobDisabled: Bool?

    override func commonInit() {
        super.commonInit()
        knob.backgroundColor = LoomTheme.rgb(0xffffff)
        knob.shadowColor = LoomTheme.rgb(0)
        knob.shadowOpacity = 0.12
        knob.shadowRadius = 0.5
        knob.shadowOffset = CGSize(width: 0, height: -0.5)
        knob.zPosition = 1
        addSublayer(track)
        addSublayer(slider)
        slider.addSublayer(lensHost)
        slider.addSublayer(knob)
    }

    var unit: CGFloat { max(0, min(bounds.width / 44, bounds.height / 24)) }
    var travel: CGFloat { 14 * unit }

    private var trackFrame: CGRect {
        let s = unit
        return CGRect(x: bounds.midX - 22 * s, y: bounds.midY - 10 * s, width: 44 * s, height: 20 * s)
    }

    func thumbFrame(lifted: Bool) -> CGRect {
        let s = unit, t = trackFrame
        let size = CGSize(width: (lifted ? 40 : 26) * s, height: (lifted ? 24 : 16) * s)
        let center = CGPoint(x: t.minX + 15 * s, y: t.midY)
        return CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
    }

    private var sliderPosition: CGPoint {
        CGPoint(x: bounds.midX + 14 * unit * (isOn ? 1 : 0), y: bounds.midY)
    }

    override func configure(_ e: Element, theme: LoomTheme) {
        let on = e.style.value != 0
        let disabled = e.style.disabled
        if disabled {
            let c = theme.color(e.style.disabledTint, default: "disabledTrack")
            onColor = c
            offColor = c
        } else {
            let accent = theme.color(e.style.tint, default: "accent")
            if accent !== onSource {
                onSource = accent
                onDerived = LoomSwitchMotion.onColor(accent)
            }
            onColor = onDerived
            offColor = theme.color(e.style.offTint, default: "track")
        }
        let animated = configured && on != isOn
        configured = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if knobDisabled != disabled {
            knobDisabled = disabled
            knob.backgroundColor = LoomTheme.rgb(0xffffff, disabled ? 0.6 : 1)
        }
        if disabled, lifted { setLifted(false, animated: false) }
        apply(on, animated: animated)
        CATransaction.commit()
    }

    func move(to on: Bool, animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        apply(on, animated: animated)
        CATransaction.commit()
    }

    private func apply(_ on: Bool, animated: Bool) {
        guard let color = on ? onColor : offColor else { return }
        if on != isOn {
            let previousPosition = slider.presentation()?.position ?? slider.position
            let previousSpring = slider.animation(forKey: "switchPosition") as? CASpringAnimation
            let previousColor = track.presentation()?.backgroundColor ?? track.backgroundColor
            isOn = on
            slider.position = sliderPosition
            track.backgroundColor = color
            if animated && !LoomSwitchMotion.reduceMotion {
                var position = previousPosition
                var velocity = CGPoint.zero
                if let previousSpring, let s = LoomSwitchMotion.sample(previousSpring, elapsed: (slider.convertTime(CACurrentMediaTime(), from: nil) - previousSpring.beginTime) * Double(previousSpring.speed)) {
                    position = s.position
                    velocity = s.velocity
                }
                let move = LoomSwitchMotion.spring("position", from: NSValue(point: position), to: NSValue(point: slider.position))
                let distance = slider.position.x - position.x
                if abs(distance) > 0.0001 { move.initialVelocity = velocity.x / distance }
                move.beginTime = slider.convertTime(CACurrentMediaTime(), from: nil)
                slider.add(move, forKey: "switchPosition")
                if let previousColor {
                    let tint = LoomSwitchMotion.spring("backgroundColor", from: previousColor, to: color)
                    tint.beginTime = track.convertTime(CACurrentMediaTime(), from: nil)
                    track.add(tint, forKey: "switchTrack")
                }
            } else {
                slider.removeAnimation(forKey: "switchPosition")
                track.removeAnimation(forKey: "switchTrack")
            }
        } else if track.backgroundColor != color {
            track.removeAnimation(forKey: "switchTrack")
            track.backgroundColor = color
        }
    }

    func setDragOffset(_ offset: CGFloat, animated: Bool = false) {
        guard offset != dragOffset else { return }
        let previous = knob.presentation()?.transform.m41 ?? dragOffset
        dragOffset = offset
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in [knob, lensHost] {
            l.transform = CATransform3DMakeTranslation(offset, 0, 0)
            if animated && !LoomSwitchMotion.reduceMotion {
                l.add(LoomSwitchMotion.interaction("transform.translation.x", from: NSNumber(value: Double(previous)), to: NSNumber(value: Double(offset))), forKey: "switchOffset")
            } else {
                l.removeAnimation(forKey: "switchOffset")
            }
        }
        CATransaction.commit()
    }

    func setLifted(_ on: Bool, animated: Bool = true) {
        let target = on && !LoomSwitchMotion.reduceMotion
        guard target != lifted else { return }
        lifted = target
        let previousFrame = knob.presentation()?.frame ?? knob.frame
        let previousRadius = knob.presentation()?.cornerRadius ?? knob.cornerRadius
        let previousOpacity = knob.presentation()?.opacity ?? knob.opacity
        let frame = thumbFrame(lifted: lifted)
        let motion = animated && !LoomSwitchMotion.reduceMotion
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        knob.frame = frame
        knob.cornerRadius = frame.height / 2
        updateLens(animated: motion)
        if motion {
            let group = CAAnimationGroup()
            group.duration = LoomSwitchMotion.interactionDuration
            group.animations = [
                LoomSwitchMotion.interaction("position", from: NSValue(point: CGPoint(x: previousFrame.midX, y: previousFrame.midY)), to: NSValue(point: CGPoint(x: frame.midX, y: frame.midY))),
                LoomSwitchMotion.interaction("bounds", from: NSValue(rect: CGRect(origin: .zero, size: previousFrame.size)), to: NSValue(rect: CGRect(origin: .zero, size: frame.size))),
                LoomSwitchMotion.interaction("cornerRadius", from: NSNumber(value: Double(previousRadius)), to: NSNumber(value: Double(knob.cornerRadius))),
                LoomSwitchMotion.interaction("opacity", from: NSNumber(value: previousOpacity), to: NSNumber(value: knob.opacity))
            ]
            knob.add(group, forKey: "switchThumb")
        } else {
            knob.removeAnimation(forKey: "switchThumb")
        }
        CATransaction.commit()
    }

    private func updateLens(animated: Bool) {
        let enabled = LoomControlLens.enabled() && (lifted || animated)
        if !enabled, let lens {
            self.lens = nil
            lens.reset()
            lens.root.removeFromSuperlayer()
        } else if enabled, lens == nil, let created = LoomLensLayers.make() {
            lens = created
            lensHost.addSublayer(created.root)
            created.layoutHost(lensHost.bounds)
            created.update(lensFrame: thumbFrame(lifted: false), progress: 0, backingScale: contentsScale, animation: .immediate, restingBlurRadius: 0, restingTint: nil, sources: [])
        }
        if let lens {
            lens.layoutHost(lensHost.bounds)
            lens.update(lensFrame: thumbFrame(lifted: lifted), progress: lifted ? 1 : 0, backingScale: contentsScale, animation: animated ? .animated(duration: LoomSwitchMotion.interactionDuration, timingFunction: .easeInEaseOut) : .immediate, restingBlurRadius: 0, restingTint: nil, sources: [])
        }
        let opacity: Float = lens?.hasSurface == true && lifted ? 0 : 1
        if knob.opacity != opacity { knob.opacity = opacity }
    }

    func reset() {
        configured = false
        isOn = false
        lifted = false
        dragOffset = 0
        knob.transform = CATransform3DIdentity
        onColor = nil
        offColor = nil
        onSource = nil
        onDerived = nil
        knobDisabled = nil
        lens?.reset()
        lens?.root.removeFromSuperlayer()
        lens = nil
        knob.opacity = 1
        lensHost.transform = CATransform3DIdentity
        for l in [track, slider, knob, lensHost] { l.removeAllAnimations() }
    }

    override func layoutContent() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let t = trackFrame
        track.frame = t
        track.cornerRadius = t.height / 2
        slider.bounds = CGRect(origin: .zero, size: bounds.size)
        slider.position = sliderPosition
        let frame = thumbFrame(lifted: lifted)
        knob.frame = frame
        knob.cornerRadius = frame.height / 2
        if lensHost.bounds != slider.bounds {
            lensHost.bounds = slider.bounds
            lensHost.position = .zero
            if lens != nil { updateLens(animated: false) }
        }
        CATransaction.commit()
    }
}

final class BarLayer: LoomLayer {
    let track = CALayer()
    let fill = CALayer()
    let knob = CALayer()
    var fraction: CGFloat = 0
    var hasKnob = false
    var lineWidth: CGFloat?
    var knobColors: (ring: CGColor, disc: CGColor)?
    private(set) var linear: LoomLinearBar?
    var verticalPadding: Insets?
    private var verticalShape: CGSize?
    var knobSize: CGFloat?
    private var originFraction: CGFloat?
    private var knobShape: CGSize?
    private var tick: CALayer?

    override var motionActionless: Bool { linear != nil }
    private var knobDrawn: (d: CGFloat, scale: CGFloat, ring: CGColor, disc: CGColor)?
    private var linearShape: CGFloat?
    private var plainShape: (size: CGSize, knob: Bool, fill: CGFloat)?
    private var fillPainted: CGColor?
    private var trackPainted: CGColor?
    static let knobs = LoomImageCache<String>(byteLimit: 1 << 20, countLimit: 32)

    override func commonInit() {
        super.commonInit()
        fill.anchorPoint = .zero
        addSublayer(track)
        addSublayer(fill)
        knob.backgroundColor = LoomTheme.rgb(0xffffff)
        knob.shadowOpacity = 0.25
        knob.shadowRadius = 2
        knob.shadowOffset = CGSize(width: 0, height: 1)
    }

    override func configure(_ e: Element, theme: LoomTheme) {
        configure(e, style: e.style, theme: theme)
    }

    func configureMotion(_ e: Element, style s: ElementStyle, theme: () -> LoomTheme) {
        guard let bar = linear, e.kind == .slider, let lw = s.lineWidth, bar.acceptsMotion(linear: s.linear) else {
            configure(e, style: s, theme: theme())
            return
        }
        fraction = LoomSliderLayout.fraction(of: s.value, from: s.minValue, to: s.maxValue)
        let width = max(0, lw)
        lineWidth = width
        bar.motion(playback: s.playback, fraction: fraction, lineWidth: width, bounds: bounds, scale: contentsScale, curve: curve)
    }

    func configure(_ e: Element, style s: ElementStyle, theme: LoomTheme) {
        fraction = LoomSliderLayout.fraction(of: s.value, from: s.minValue, to: s.maxValue)
        hasKnob = e.kind == .slider
        lineWidth = e.kind == .slider ? s.lineWidth.map { max(0, $0) } : nil
        verticalPadding = e.kind == .slider && s.vertical ? s.padding : nil
        knobSize = e.kind == .slider && lineWidth == nil && verticalPadding == nil ? s.knob : nil
        originFraction = knobSize == nil ? nil : s.origin.map { LoomSliderLayout.fraction(of: $0, from: s.minValue, to: s.maxValue) }
        if let lw = lineWidth, s.linear != .null {
            let bar = linear ?? LoomLinearBar()
            if linear == nil {
                linear = bar
                for l in [track, fill, knob] { l.removeFromSuperlayer() }
                bar.attach(to: self)
            }
            bar.configure(s.snapshot, theme: theme, fraction: fraction, lineWidth: lw, bounds: bounds, scale: contentsScale, curve: curve, images: theme.images)
            return
        }
        let fillColor: CGColor
        if verticalPadding != nil {
            fillColor = theme.color(s.tint, default: "accent")
            knobColors = (theme.color(fraction == 0 ? s.offTint ?? s.borderColor : s.borderColor, default: "accent"), theme.color(s.foreground, default: "card"))
        } else if lineWidth != nil {
            fillColor = theme.color(s.tint, default: "accent")
            knobColors = (theme.color(s.borderColor, default: "separator"), theme.color(s.foreground, default: "card"))
        } else {
            fillColor = theme.color(s.tint ?? s.foreground, default: "accent")
            knobColors = nil
        }
        if fillPainted != fillColor {
            fill.backgroundColor = fillColor
            tick?.backgroundColor = fillColor
            fillPainted = fillColor
        }
        let trackColor = theme.color(s.background, default: "track")
        if trackPainted != trackColor {
            track.backgroundColor = trackColor
            trackPainted = trackColor
        }
        if linear != nil { resetLinear() }
        if !hasKnob {
            knob.removeFromSuperlayer()
        } else if knob.superlayer == nil {
            addSublayer(knob)
        }
        layoutContent()
    }

    func resetLinear() {
        guard let bar = linear else { return }
        bar.detach()
        linear = nil
        if track.superlayer == nil { insertSublayer(track, at: 0) }
        if fill.superlayer == nil { insertSublayer(fill, above: track) }
        linearShape = nil
        plainShape = nil
    }

    override func layoutContent() {
        if let bar = linear {
            bar.layout(bounds: bounds, scale: contentsScale)
            return
        }
        if verticalPadding != nil {
            if knobShape != nil { resetKnob() }
            layoutVertical()
            return
        }
        if verticalShape != nil { resetVertical() }
        if let d = knobSize {
            layoutKnob(d)
            return
        }
        if knobShape != nil { resetKnob() }
        if let lineWidth = lineWidth {
            layoutLinear(lineWidth)
            return
        }
        linearShape = nil
        let layout = LoomSliderLayout(hasKnob ? .plain : .bar, in: bounds.size, fraction: fraction)
        if let p = plainShape, p.size == bounds.size, p.knob == hasKnob, fill.superlayer === self {
            if p.fill == layout.fill.width { return }
        } else {
            if hasKnob {
                knob.contents = nil
                knobDrawn = nil
                knob.backgroundColor = LoomTheme.rgb(0xffffff)
                knob.shadowOpacity = 0.25
            }
            if fill.superlayer !== self { insertSublayer(fill, above: track) }
            track.masksToBounds = false
            if #available(macOS 10.15, *) {
                fill.cornerCurve = .circular
                track.cornerCurve = .circular
            }
            fill.cornerRadius = layout.track.height / 2
            fill.position = layout.fill.origin
            track.frame = layout.track
            track.cornerRadius = layout.track.height / 2
            if hasKnob { knob.cornerRadius = bounds.height / 2 }
        }
        plainShape = (bounds.size, hasKnob, layout.fill.width)
        fill.bounds = CGRect(origin: .zero, size: layout.fill.size)
        if let place = layout.knob { knob.frame = place }
    }

    func verticalGeometry() -> (knob: CGFloat, top: CGFloat, length: CGFloat, content: CGRect)? {
        guard let p = verticalPadding else { return nil }
        let content = CGRect(x: p.leading, y: p.top, width: max(0, bounds.width - p.horizontal), height: max(0, bounds.height - p.vertical))
        let d = content.width
        return (d, content.minY + d / 2, max(0, content.height - d), content)
    }

    private func pixelRound(_ v: CGFloat) -> CGFloat {
        let s = max(1, contentsScale)
        return (v * s).rounded() / s
    }

    func knobFraction(atX x: CGFloat) -> CGFloat { LoomSliderLayout.fraction(atX: x, width: bounds.width, knob: knobSize) }

    private func resetKnob() {
        knobShape = nil
        plainShape = nil
        tick?.removeFromSuperlayer()
        tick = nil
        knob.contents = nil
        knob.shadowRadius = 2
        knob.shadowOffset = CGSize(width: 0, height: 1)
        knob.shadowColor = LoomTheme.rgb(0x000000)
    }

    private func layoutKnob(_ d: CGFloat) {
        plainShape = nil
        linearShape = nil
        let shape = CGSize(width: d, height: bounds.height)
        if knobShape != shape {
            knobShape = shape
            if fill.superlayer !== self { insertSublayer(fill, above: track) }
            if knob.superlayer !== self { addSublayer(knob) }
            track.masksToBounds = false
            track.cornerRadius = 0
            fill.cornerRadius = 0
            knob.contents = nil
            knobDrawn = nil
            knob.borderWidth = 0
            knob.backgroundColor = nil
            knob.cornerRadius = 0
            knob.shadowOpacity = 0
        }
        let layout = LoomSliderLayout(.knob(d), in: bounds.size, fraction: fraction, origin: originFraction)
        if track.frame != layout.track { track.frame = layout.track }
        if fill.frame != layout.fill { fill.frame = layout.fill }
        if let place = layout.tick {
            let t = tick ?? CALayer()
            if tick == nil {
                tick = t
                t.backgroundColor = fillPainted
                insertSublayer(t, below: knob)
            }
            if t.frame != place { t.frame = place }
        } else if let t = tick {
            t.removeFromSuperlayer()
            tick = nil
        }
        guard let place = layout.knob else { return }
        let scale = max(1, contentsScale)
        let snapped = (place.minX * scale).rounded(.down) / scale
        let shift = ((place.minX - snapped) * scale * 16).rounded() / 16
        let pad = BarLayer.knobPad
        let knobFrame = CGRect(x: snapped - pad, y: place.minY - pad, width: d + pad * 2 + 1 / scale, height: d + pad * 2)
        if knob.frame != knobFrame { knob.frame = knobFrame }
        if knob.contentsScale != contentsScale { knob.contentsScale = contentsScale }
        let clipLeft = max(0, -knobFrame.minX), clipRight = max(0, knobFrame.maxX - bounds.width)
        knob.contents = BarLayer.shadowedKnobImage(d, shift: shift, scale: scale, clipLeft: clipLeft, clipRight: clipRight)
    }

    static let knobPad: CGFloat = 3

    static func shadowedKnobImage(_ d: CGFloat, shift: CGFloat, scale: CGFloat, clipLeft: CGFloat = 0, clipRight: CGFloat = 0) -> CGImage? {
        let key = "s|\(d)|\(shift)|\(scale)|\(clipLeft)|\(clipRight)"
        if let hit = knobs.get(key), let image = hit { return image }
        let side = d + knobPad * 2
        let w = Int(((side + 1 / scale) * scale).rounded(.up)), h = Int((side * scale).rounded(.up))
        guard w > 0, w < 1024, h < 1024, let bitmap = LoomBitmap(width: w, height: h, space: LoomRasterSpace.sRGB) else { return nil }
        let ctx = bitmap.context
        ctx.scaleBy(x: scale, y: scale)
        if clipLeft > 0 || clipRight > 0 {
            ctx.clip(to: CGRect(x: clipLeft, y: 0, width: max(0, side + 1 / scale - clipLeft - clipRight), height: side))
        }
        ctx.setShadow(offset: CGSize(width: 0, height: -0.5 * scale), blur: 1.5 * scale, color: LoomTheme.rgb(0x000000, 0.5))
        ctx.setFillColor(LoomTheme.rgb(0xffffff))
        ctx.fillEllipse(in: CGRect(x: knobPad + shift / scale, y: knobPad, width: d, height: d))
        let image = bitmap.makeImage()
        knobs.set(key, image)
        return image
    }

    private func resetVertical() {
        verticalShape = nil
        plainShape = nil
        linearShape = nil
        knob.borderWidth = 0
        knob.shadowRadius = 2
        knob.shadowOffset = CGSize(width: 0, height: 1)
        knob.shadowColor = LoomTheme.rgb(0x000000)
    }

    private func layoutVertical() {
        guard let g = verticalGeometry(), let colors = knobColors else { return }
        plainShape = nil
        linearShape = nil
        let trackW = lineWidth ?? 4
        let shape = CGSize(width: g.knob, height: trackW)
        if verticalShape != shape {
            verticalShape = shape
            if fill.superlayer !== self { insertSublayer(fill, above: track) }
            track.masksToBounds = false
            fill.masksToBounds = false
            if #available(macOS 10.15, *) {
                fill.cornerCurve = .continuous
                track.cornerCurve = .continuous
            }
            track.cornerRadius = trackW / 2
            fill.cornerRadius = trackW / 2
            knob.contents = nil
            knobDrawn = nil
            knob.cornerRadius = g.knob / 2
            knob.borderWidth = 2
            knob.shadowColor = LoomTheme.rgb(0x000000, 0.3)
            knob.shadowOpacity = 1
            knob.shadowRadius = 5
            knob.shadowOffset = CGSize(width: 0, height: 2)
        }
        if knob.backgroundColor != colors.disc { knob.backgroundColor = colors.disc }
        if knob.borderColor != colors.ring { knob.borderColor = colors.ring }
        if knob.contentsScale != contentsScale { knob.contentsScale = contentsScale }
        let x = pixelFloor(g.content.midX - trackW / 2)
        let trackFrame = CGRect(x: x, y: g.top, width: trackW, height: g.length)
        if track.frame != trackFrame { track.frame = trackFrame }
        let knobY = pixelRound(g.top - g.knob / 2 + (1 - fraction) * g.length)
        let knobFrame = CGRect(x: pixelFloor(g.content.midX - g.knob / 2), y: knobY, width: g.knob, height: g.knob)
        if knob.frame != knobFrame { knob.frame = knobFrame }
        let fillTop = knobY + g.knob / 2
        let fillFrame = CGRect(x: x, y: fillTop, width: trackW, height: max(0, g.top + g.length - fillTop))
        if fill.frame != fillFrame { fill.frame = fillFrame }
    }

    private func pixelFloor(_ v: CGFloat) -> CGFloat {
        let s = max(1, contentsScale)
        return floor(v * s) / s
    }

    private func layoutLinear(_ lineWidth: CGFloat) {
        plainShape = nil
        if linearShape != lineWidth {
            linearShape = lineWidth
            track.cornerRadius = lineWidth / 2
            track.masksToBounds = true
            if fill.superlayer !== track { track.addSublayer(fill) }
            fill.cornerRadius = lineWidth / 2
            fill.masksToBounds = true
            if #available(macOS 10.15, *) {
                fill.cornerCurve = .continuous
                track.cornerCurve = .continuous
            }
            knob.cornerRadius = 0
            knob.backgroundColor = nil
            knob.shadowOpacity = 0
        }
        let layout = LoomSliderLayout(.line(lineWidth), in: bounds.size, fraction: fraction, scale: contentsScale)
        if track.frame != layout.track { track.frame = layout.track }
        let fillFrame = CGRect(origin: .zero, size: layout.fill.size)
        if fill.frame != fillFrame { fill.frame = fillFrame }
        let d = bounds.height
        if let place = layout.knob, knob.frame != place { knob.frame = place }
        if knob.contentsScale != contentsScale { knob.contentsScale = contentsScale }
        guard let colors = knobColors else { return }
        if let drawn = knobDrawn, knob.contents != nil, drawn.d == d, drawn.scale == contentsScale, drawn.ring == colors.ring, drawn.disc == colors.disc { return }
        knob.contents = BarLayer.knobImage(d, scale: contentsScale, ring: colors.ring, disc: colors.disc)
        knobDrawn = (d, contentsScale, colors.ring, colors.disc)
    }

    static func knobImage(_ d: CGFloat, scale: CGFloat, ring: CGColor, disc: CGColor) -> CGImage? {
        let key = "\(d)|\(scale)|\(ImageLayer.colorKey(ring))|\(ImageLayer.colorKey(disc))"
        if let hit = knobs.get(key), let image = hit { return image }
        let px = Int((d * scale).rounded(.up))
        guard px > 0, px < 1024, let bitmap = LoomBitmap(width: px, height: px, space: LoomRasterSpace.sRGB) else { return nil }
        let ctx = bitmap.context
        ctx.scaleBy(x: scale, y: scale)
        let rect = CGRect(x: 0, y: 0, width: d, height: d)
        ctx.setFillColor(ring)
        ctx.fillEllipse(in: rect)
        ctx.setFillColor(disc)
        ctx.fillEllipse(in: rect.insetBy(dx: 1, dy: 1))
        let image = bitmap.makeImage()
        knobs.set(key, image)
        return image
    }
}

final class SpinnerLayer: LoomLayer {
    static let step = SpinnerDrawing.stepInterval
    private static var frameCache: [SpinnerKey: [CGImage]] = [:]
    private static var phases: [ObjectIdentifier: CFTimeInterval] = [:]
    private var color: CGColor?
    private var phaseStart: CFTimeInterval = 0
    private var key: SpinnerKey?

    struct SpinnerKey: Hashable {
        let color: UInt64
        let width: CGFloat
        let height: CGFloat
        let scale: CGFloat
    }

    override func configure(_ e: Element, theme: LoomTheme) {
        color = theme.color(e.style.foreground ?? e.style.tint, default: "text")
        let id = ObjectIdentifier(e)
        if let start = SpinnerLayer.phases[id] {
            phaseStart = start
        } else {
            if SpinnerLayer.phases.count > 64 { SpinnerLayer.phases.removeAll() }
            phaseStart = convertTime(CACurrentMediaTime(), from: nil)
            SpinnerLayer.phases[id] = phaseStart
        }
        updateFins()
    }

    override func layoutContent() { updateFins() }

    func reset() {
        removeAnimation(forKey: "spin")
        contents = nil
        color = nil
        key = nil
    }

    private func updateFins() {
        guard let color = color else { return }
        let k = SpinnerKey(color: ImageLayer.colorKey(color), width: bounds.width, height: bounds.height, scale: contentsScale)
        if k == key, let a = animation(forKey: "spin"), a.beginTime == phaseStart { return }
        key = k
        guard let frames = SpinnerLayer.frames(k, color: color) else {
            removeAnimation(forKey: "spin")
            contents = nil
            return
        }
        contents = frames[0]
        let a = CAKeyframeAnimation(keyPath: "contents")
        a.values = frames
        a.calculationMode = .discrete
        a.keyTimes = (0...frames.count).map { NSNumber(value: Double($0) / Double(frames.count)) }
        a.duration = SpinnerLayer.step * Double(frames.count)
        a.repeatCount = .infinity
        a.beginTime = phaseStart
        a.isRemovedOnCompletion = false
        if #available(macOS 12.0, *) {
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 25, maximum: 25, preferred: 25)
        }
        add(a, forKey: "spin")
    }

    static func purgeFrames() {
        frameCache.removeAll()
    }

    static func frames(_ k: SpinnerKey, color: CGColor) -> [CGImage]? {
        if let cached = frameCache[k] { return cached }
        var result: [CGImage] = []
        for phase in 0..<SpinnerDrawing.finCount {
            guard let image = drawFins(width: k.width, height: k.height, scale: k.scale, color: color, phase: phase) else { return nil }
            result.append(image)
        }
        if frameCache.count >= 16 { frameCache.removeAll() }
        frameCache[k] = result
        return result
    }

    static func drawFins(width: CGFloat, height: CGFloat, scale: CGFloat, color: CGColor, phase: Int) -> CGImage? {
        guard let (pw, ph) = LoomRuntimeLimits.bitmap(width: width, height: height, scale: scale), let bitmap = LoomBitmap(width: pw, height: ph, space: LoomRasterSpace.sRGB) else { return nil }
        let ctx = bitmap.context
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: 0, y: height)
        ctx.scaleBy(x: 1, y: -1)
        SpinnerDrawing.draw(in: ctx, size: CGSize(width: width, height: height)) { index in
            let alpha = max(SpinnerDrawing.alpha(at: SpinnerDrawing.finCount - index, phase: phase), SpinnerDrawing.stoppedAlpha)
            return color.copy(alpha: alpha) ?? color
        }
        return bitmap.makeImage()
    }
}

final class ScrollLayer: LoomLayer {
    let content = CALayer()
    var lastOffset = CGPoint(x: -1, y: -1)
    var lastContentSize = CGSize.zero
    let indicator = CALayer()
    var horizontal = false
    var showsIndicator = true {
        didSet {
            guard !showsIndicator, oldValue else { return }
            hideIndicator()
        }
    }
    private var bend: LoomScrollBend?
    var bendsBottom = false {
        didSet {
            guard bendsBottom != oldValue else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            if bendsBottom, let bend = LoomScrollBend(portal: LoomLensRuntime.portalType) {
                self.bend = bend
                insertSublayer(bend.clip, below: indicator)
                insertSublayer(bend.edge, below: indicator)
                bend.viewport.addSublayer(content)
            } else if let bend {
                insertSublayer(content, below: indicator)
                bend.remove()
                self.bend = nil
            }
        }
    }

    static func holding(_ content: CALayer) -> ScrollLayer? {
        let parent = content.superlayer
        let scroll = parent as? ScrollLayer ?? parent?.superlayer?.superlayer as? ScrollLayer
        return scroll?.content === content ? scroll : nil
    }

    var revealFrom: CGPoint?
    var revealTarget: CGFloat = 0
    var glideTrack: LoomGlideTrack?
    var glideChanged: (() -> Void)?
    var trackingBlend: LoomTrackingBlend?
    var glidePins: [CALayer] = []
    var glideLead: CGFloat = 0
    var glideBehind: CGFloat = 0
    var glideReach: CGFloat = 0
    private var appliedOffset = CGPoint.zero
    private var appliedContentSize = CGSize.zero
    var contentStamp = LoomFollowStamp.none
    var minimalRevealActive = false
    weak var pendingRevealFlash: LoomHostLayer?

    override func commonInit() {
        super.commonInit()
        masksToBounds = true
        content.anchorPoint = .zero
        content.actions = ["position": NSNull(), "bounds": NSNull(), "sublayers": NSNull()]
        indicator.actions = ["position": NSNull(), "bounds": NSNull(), "opacity": NSNull()]
        indicator.cornerRadius = 1.5
        indicator.opacity = 0
        addSublayer(content)
        addSublayer(indicator)
    }

    override var contentHost: CALayer { content }

    override func configure(_ e: Element, theme: LoomTheme) {
        let style = LoomScrollIndicator.style
        indicator.backgroundColor = (theme.isDark ? style?.night : style?.day) ?? theme.color(nil, default: "secondary").copy(alpha: 0.6)
        if !indicatorExpanded, indicator.cornerRadius != restingRadius { indicator.cornerRadius = restingRadius }
    }

    func apply(offset: CGPoint, contentSize: CGSize) {
        appliedOffset = offset
        appliedContentSize = contentSize
        bend?.layout(bounds.size)
        let s = max(1, contentsScale)
        let position = CGPoint(x: (-offset.x * s).rounded() / s, y: (-(offset.y - glideLead) * s).rounded() / s)
        if content.position != position { content.position = position }
        let size = CGRect(x: 0, y: 0, width: (contentSize.width * s).rounded() / s, height: (contentSize.height * s).rounded() / s)
        if content.bounds != size { content.bounds = size }
        mirrorDocument?.follow(content)
        let h = bounds.height
        guard !horizontal, showsIndicator, contentSize.height > h + 1 else {
            dropIndicatorFlash()
            if !showsIndicator { hideIndicator() }
            return
        }
        let knob = knobRect(offset: offset.y, contentSize: contentSize)
        if indicator.frame != knob { indicator.frame = knob }
    }

    static let scrollerHitWidth: CGFloat = 12
    static let knobWidth: CGFloat = 3
    static let expandedKnobWidth: CGFloat = 7
    static let knobInset: CGFloat = 2
    static let minimumKnob: CGFloat = 24
    static let squeezedKnob: CGFloat = 8

    private(set) var indicatorExpanded = false

    private var restingRadius: CGFloat {
        LoomScrollIndicator.style.map { min($0.radius, $0.width / 2) } ?? ScrollLayer.knobWidth / 2
    }

    func setIndicatorExpanded(_ expanded: Bool) {
        guard indicatorExpanded != expanded else { return }
        indicatorExpanded = expanded
        let target = knobRect(offset: lastOffset.y, contentSize: lastContentSize)
        let from = indicator.presentation()?.frame ?? indicator.frame
        indicator.frame = target
        indicator.cornerRadius = expanded ? target.width / 2 : restingRadius
        if target != .zero, from != .zero, from != target {
            let bounds = CABasicAnimation(keyPath: "bounds")
            bounds.fromValue = NSValue(rect: CGRect(origin: .zero, size: from.size))
            let position = CABasicAnimation(keyPath: "position")
            position.fromValue = NSValue(point: CGPoint(x: from.midX, y: from.midY))
            let radius = CABasicAnimation(keyPath: "cornerRadius")
            radius.fromValue = from.width / 2
            for a in [bounds, position, radius] {
                a.duration = 0.15
                a.timingFunction = CAMediaTimingFunction(name: .easeOut)
                indicator.add(a, forKey: "expand." + (a.keyPath ?? ""))
            }
        }
        if expanded { showIndicator() } else { flashIndicator() }
    }

    var scrollerInsets = NSEdgeInsets()
    var chromeInsets = NSEdgeInsets()

    var trackInsets: (top: CGFloat, bottom: CGFloat) {
        let style = LoomScrollIndicator.style
        return (style?.top.map { max(scrollerInsets.top, chromeInsets.top) + $0 } ?? scrollerInsets.top,
                style?.bottom.map { max(scrollerInsets.bottom, chromeInsets.bottom) + $0 } ?? scrollerInsets.bottom)
    }

    func knobRect(offset: CGFloat, contentSize: CGSize) -> CGRect {
        let s = max(1, contentsScale)
        let h = bounds.height
        guard contentSize.height > h else { return .zero }
        let maxY = contentSize.height - h
        let insets = trackInsets
        let track = max(ScrollLayer.minimumKnob, h - insets.top - insets.bottom)
        let over = offset < 0 ? -offset : max(0, offset - maxY)
        let full = max(ScrollLayer.minimumKnob, track * h / contentSize.height)
        let ih = (max(ScrollLayer.squeezedKnob, full - over) * s).rounded() / s
        let y = ((insets.top + (track - ih) * min(1, max(0, offset / maxY))) * s).rounded() / s
        let style = LoomScrollIndicator.style
        let w = indicatorExpanded ? style?.hoverWidth ?? max(ScrollLayer.expandedKnobWidth, style?.width ?? 0) : style?.width ?? ScrollLayer.knobWidth
        return CGRect(x: bounds.width - (style?.inset ?? ScrollLayer.knobInset) - w, y: y, width: w, height: ih)
    }

    func showIndicator() {
        guard indicatorScrollable else { return }
        indicatorHideAt = .infinity
        stopIndicatorFade()
        if indicator.opacity != 1 { indicator.opacity = 1 }
    }

    var trail: ClosedRange<CGFloat>?
    var trailEnd: CFTimeInterval = 0
    static let residualPrefix = "loom.scroll."
    private var residualSerial = 0

    var localTime: CFTimeInterval { content.convertTime(CACurrentMediaTime(), from: nil) }

    var activeTrail: ClosedRange<CGFloat>? {
        guard let t = trail else { return nil }
        if localTime > trailEnd {
            trail = nil
            return nil
        }
        return t
    }

    func extendTrail(_ a: CGFloat, _ b: CGFloat, until end: CFTimeInterval) {
        let lo = min(a, b), hi = max(a, b)
        if let t = activeTrail {
            trail = min(t.lowerBound, lo)...max(t.upperBound, hi)
        } else {
            trail = lo...hi
        }
        trailEnd = max(trailEnd, end)
    }

    func shiftTrail(_ dy: CGFloat) {
        guard dy != 0, let t = activeTrail else { return }
        trail = (t.lowerBound + dy)...(t.upperBound + dy)
    }

    func addResidual(y: CGFloat, curve: LoomCurve, offset: CGFloat, counter: Bool = true) {
        guard y != 0 else { return }
        let a = curve.animation(keyPath: "position", from: NSValue(point: CGPoint(x: 0, y: y)), to: NSValue(point: .zero), additive: true)
        addResidual(a, from: offset - y, to: offset, counter: counter)
    }

    static let pinPrefix = "loom.pin."

    func addResidual(_ a: CAAnimation, from: CGFloat, to: CGFloat, counter: Bool = true) {
        residualSerial &+= 1
        addContentAnimation(a, forKey: ScrollLayer.residualPrefix + String(residualSerial), counter: counter)
        let speed = a.speed == 0 ? 1 : Double(a.speed)
        extendTrail(from, to, until: localTime + a.duration / speed + 0.05)
    }

    var counterKeys: Set<String> = []

    struct Navigation {
        let bottom: Bool
        let target: CGFloat
        let end: CFTimeInterval
        let key: String
    }

    private(set) var navigation: Navigation?

    func installNavigation(_ animation: CABasicAnimation, bottom: Bool, target: CGFloat, key: String? = nil) {
        residualSerial &+= 1
        let key = key ?? ScrollLayer.residualPrefix + String(residualSerial)
        if animation.beginTime == 0 { animation.beginTime = localTime }
        let end = animation.beginTime + animation.duration / Double(animation.speed)
        navigation = Navigation(bottom: bottom, target: target, end: end, key: key)
        addContentAnimation(animation, forKey: key)
    }

    var activeNavigation: Navigation? {
        guard let n = navigation else { return nil }
        if localTime >= n.end {
            navigation = nil
            return nil
        }
        return n
    }

    private struct Record {
        let key: String
        let from: CGFloat
        let begin: CFTimeInterval
        let animation: CAAnimation
    }

    private var records: [Record] = []

    private func residual(_ r: Record, at time: CFTimeInterval) -> CGFloat {
        r.from * CGFloat(1 - LoomResidualCurve.progress(r.animation, elapsed: time - r.begin))
    }

    private func pruneRecords() {
        guard !records.isEmpty else { return }
        var list: [Record] = []
        swap(&list, &records)
        let current = activeNavigation?.key
        list.removeAll { $0.key != current && content.animation(forKey: $0.key) == nil }
        swap(&list, &records)
    }

    func residualPositionY() -> CGFloat {
        pruneRecords()
        let glide = glideTrack.map { $0.residualPositionY(at: localTime, lead: glideLead) } ?? 0
        guard !records.isEmpty else { return glide }
        let now = localTime
        return records.reduce(glide) { $0 + residual($1, at: now) }
    }

    func foldResiduals(committed: CGFloat) -> CGFloat {
        pruneRecords()
        let own = records.filter { $0.key.hasPrefix(ScrollLayer.residualPrefix) && !counterKeys.contains($0.key) }
        guard own.count >= Renderer.residualFoldLimit, own.count == records.count else { return 0 }
        let now = localTime
        let remaining = own.reduce(CGFloat(0)) { $0 + residual($1, at: now) }
        for r in own {
            content.removeAnimation(forKey: r.key)
            mirror?.removeAnimation(forKey: r.key)
        }
        records.removeAll()
        return remaining
    }

    weak var mirrorDocument: LoomMediaScrollContainer.Document?
    var mirror: CALayer? { mirrorDocument?.layer }

    func addContentAnimation(_ a: CAAnimation, forKey key: String, counter: Bool = true) {
        content.add(a, forKey: key)
        mirror?.add(a, forKey: key)
        if mirror == nil { noteContentMotion() }
        if let b = a as? CABasicAnimation, let from = (b.fromValue as? NSValue)?.pointValue {
            let record = Record(key: key, from: from.y, begin: b.beginTime == 0 ? localTime : b.beginTime, animation: b)
            var list: [Record] = []
            swap(&list, &records)
            list.append(record)
            swap(&list, &records)
        }
        guard counter else { return }
        if counterKeys.count > 32 { counterKeys = counterKeys.filter { content.animation(forKey: $0) != nil } }
        counterKeys.insert(key)
        for sub in content.sublayers ?? [] where sub.zPosition == 1 { ScrollLayer.counter(a, key: key, on: sub) }
    }

    static func counter(_ a: CAAnimation, key: String, on layer: CALayer) {
        func negated(_ value: Any?) -> NSValue? {
            guard let p = (value as? NSValue)?.pointValue else { return nil }
            return NSValue(point: CGPoint(x: -p.x, y: -p.y))
        }
        if let k = a as? CAKeyframeAnimation, k.isAdditive, let values = k.values, let c = k.copy() as? CAKeyframeAnimation {
            c.values = values.map { negated($0) ?? NSValue(point: .zero) }
            c.delegate = nil
            layer.add(c, forKey: ScrollLayer.pinPrefix + key)
            return
        }
        guard let b = a as? CABasicAnimation, let from = negated(b.fromValue), let c = b.copy() as? CABasicAnimation else { return }
        c.fromValue = from
        if let to = negated(b.toValue), (b.toValue as? NSValue)?.pointValue != .zero { c.toValue = to }
        c.delegate = nil
        layer.add(c, forKey: ScrollLayer.pinPrefix + key)
    }

    func syncPinned(_ layers: [CALayer], unpinned: [CALayer]) {
        if glideTrack != nil {
            glidePins.removeAll { pin in unpinned.contains { $0 === pin } }
            for l in layers where !glidePins.contains(where: { $0 === l }) { glidePins.append(l) }
        }
        for l in unpinned {
            for key in l.animationKeys() ?? [] where key.hasPrefix(ScrollLayer.pinPrefix) { l.removeAnimation(forKey: key) }
        }
        guard !counterKeys.isEmpty || !unpinned.isEmpty || layers.contains(where: { ($0.animationKeys() ?? []).contains { $0.hasPrefix(ScrollLayer.pinPrefix) } }) else { return }
        let keys = counterKeys.filter { content.animation(forKey: $0) != nil }
        counterKeys = keys
        for l in layers {
            let have = Set(l.animationKeys() ?? [])
            for key in have where key.hasPrefix(ScrollLayer.pinPrefix) && !keys.contains(String(key.dropFirst(ScrollLayer.pinPrefix.count))) { l.removeAnimation(forKey: key) }
            for key in keys where !have.contains(ScrollLayer.pinPrefix + key) {
                if let a = content.animation(forKey: key) { ScrollLayer.counter(a, key: key, on: l) }
            }
        }
    }

    func presentedRect(offset: CGPoint, size: CGSize) -> CGRect {
        var rect = CGRect(origin: offset, size: size)
        if let from = revealFrom { rect = rect.union(CGRect(origin: from, size: size)) }
        if let trail = activeTrail { rect = rect.union(CGRect(x: offset.x, y: trail.lowerBound, width: size.width, height: trail.upperBound - trail.lowerBound + size.height)) }
        if hasResiduals { rect = rect.union(CGRect(x: offset.x, y: offset.y + residualOffsetY(), width: size.width, height: size.height)) }
        return rect
    }

    func glideAhead(at y: CGFloat) -> ClosedRange<CGFloat>? {
        guard glideReach != 0 || glideBehind != 0 else { return nil }
        return (y + min(0, glideReach, glideBehind))...(y + max(0, glideReach, glideBehind))
    }

    func clearGlideLead() {
        guard glideLead != 0 else { return }
        glideLead = 0
        apply(offset: appliedOffset, contentSize: appliedContentSize)
    }

    var hasResiduals: Bool {
        guard !records.isEmpty else { return false }
        pruneRecords()
        return !records.isEmpty
    }

    func residualOffsetY() -> CGFloat {
        -residualPositionY()
    }

    func dropResiduals() {
        navigation = nil
        records.removeAll()
        let glided = glideTrack != nil || trackingBlend != nil
        dropTrackingBlend()
        glideTrack = nil
        glidePins = []
        glideReach = 0
        glideBehind = 0
        clearGlideLead()
        for key in content.animationKeys() ?? [] where key.hasPrefix(ScrollLayer.residualPrefix) || key.hasPrefix(LoomRevealMotion.key) {
            content.removeAnimation(forKey: key)
            mirror?.removeAnimation(forKey: key)
            followHub?.note(self)
        }
        for sub in content.sublayers ?? [] where sub.zPosition == 1 {
            for key in sub.animationKeys() ?? [] where key.hasPrefix(ScrollLayer.pinPrefix) { sub.removeAnimation(forKey: key) }
        }
        trail = nil
        if glided { glideChanged?() }
    }

    var indicatorScrollable: Bool { !horizontal && showsIndicator && lastContentSize.height > bounds.height + 1 }

    static var indicatorClock: () -> CFTimeInterval = CACurrentMediaTime
    static var scheduleIndicatorWork: (CFTimeInterval, @escaping () -> Void) -> Void = { delay, work in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private var indicatorHideAt: CFTimeInterval = 0
    private var indicatorFadeScheduled = false
    private var indicatorFading = false

    func flashIndicator() {
        guard indicatorScrollable else { return }
        let hold = LoomScrollIndicator.style?.hold ?? ScrollLayer.indicatorHold
        indicatorHideAt = ScrollLayer.indicatorClock() + hold
        stopIndicatorFade()
        if indicator.opacity != 1 { indicator.opacity = 1 }
        if !indicatorFadeScheduled { scheduleIndicatorFade(after: hold) }
    }

    private func hideIndicator() {
        indicatorHideAt = 0
        stopIndicatorFade()
        if indicator.opacity != 0 { indicator.opacity = 0 }
    }

    private func dropIndicatorFlash() {
        guard indicatorHideAt.isFinite else { return }
        indicatorHideAt = 0
        stopIndicatorFade()
        if indicator.opacity != 0 { indicator.opacity = 0 }
    }

    private func stopIndicatorFade() {
        guard indicatorFading else { return }
        indicatorFading = false
        indicator.removeAnimation(forKey: "flash")
    }

    private func scheduleIndicatorFade(after delay: CFTimeInterval) {
        indicatorFadeScheduled = true
        ScrollLayer.scheduleIndicatorWork(delay) { [weak self] in
            guard let self else { return }
            self.indicatorFadeScheduled = false
            self.fadeIndicatorIfDue()
        }
    }

    private func fadeIndicatorIfDue() {
        guard indicatorHideAt.isFinite, indicatorHideAt > 0 else { return }
        let left = indicatorHideAt - ScrollLayer.indicatorClock()
        if left > 0.002 {
            scheduleIndicatorFade(after: left)
            return
        }
        indicatorHideAt = 0
        guard indicator.opacity != 0 else { return }
        indicator.opacity = 0
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = LoomScrollIndicator.style?.fade ?? ScrollLayer.indicatorFade
        fade.isRemovedOnCompletion = true
        indicator.add(fade, forKey: "flash")
        indicatorFading = true
    }

    static let indicatorHold: CFTimeInterval = 1.0
    static let indicatorFade: CFTimeInterval = 0.3
}

public enum LoomScrollIndicator {
    public struct Style: Equatable {
        public var width: CGFloat
        public var radius: CGFloat
        public var inset: CGFloat
        public var day: CGColor?
        public var night: CGColor?
        public var top: CGFloat?
        public var bottom: CGFloat?
        public var hoverWidth: CGFloat?
        public var hold: CFTimeInterval?
        public var fade: CFTimeInterval?

        public init(width: CGFloat, radius: CGFloat, inset: CGFloat, day: CGColor?, night: CGColor?,
                    top: CGFloat? = nil, bottom: CGFloat? = nil, hoverWidth: CGFloat? = nil, hold: CFTimeInterval? = nil, fade: CFTimeInterval? = nil) {
            self.width = width
            self.radius = radius
            self.inset = inset
            self.day = day
            self.night = night
            self.top = top
            self.bottom = bottom
            self.hoverWidth = hoverWidth
            self.hold = hold
            self.fade = fade
        }
    }

    public static var style: Style?
}

final class WaveformPlayedLayer: CALayer {
    private(set) var draws = 0
    var drawing = WaveformLayer.Drawing()
    var inside: CGPath?
    var coverage: CGImage?

    override init() {
        super.init()
        needsDisplayOnBoundsChange = true
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    override func action(forKey event: String) -> CAAction? {
        NSNull()
    }

    override func draw(in ctx: CGContext) {
        draws += 1
        guard let inside, bounds.width > 0, bounds.height > 0 else { return }
        orientWaveform(ctx)
        WaveformLayer.fill(ctx, inside, drawing.played, coverage: coverage, in: bounds)
    }
}

extension CALayer {
    func orientWaveform(_ ctx: CGContext) {
        if !contentsAreFlipped() {
            ctx.translateBy(x: 0, y: bounds.height)
            ctx.scaleBy(x: 1, y: -1)
        }
    }
}

final class LetterLayer: CALayer {
    override func action(forKey event: String) -> CAAction? { NSNull() }
}

final class LoomBakedGlassLayer: CALayer {
    override func action(forKey event: String) -> CAAction? { NSNull() }
}

open class SimpleLayer: CALayer {
    public var didEnterHierarchy: (() -> Void)?
    public var didExitHierarchy: (() -> Void)?
    public var isInHierarchy: Bool = false {
        didSet {
            if isInHierarchy {
                didEnterHierarchy?()
            } else {
                didExitHierarchy?()
            }
        }
    }

    public var onDraw: ((CALayer, CGContext) -> Void)?

    override open func action(forKey event: String) -> CAAction? {
        if event == kCAOnOrderIn {
            isInHierarchy = true
        } else if event == kCAOnOrderOut {
            isInHierarchy = false
        }
        return NSNull()
    }

    override public init() {
        super.init()
        contentsScale = System.backingScale
    }

    public init(frame frameRect: NSRect) {
        super.init()
        contentsScale = System.backingScale
        frame = frameRect
    }

    override public init(layer: Any) {
        super.init(layer: layer)
    }

    required public convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    open override func draw(in ctx: CGContext) {
        super.draw(in: ctx)
        onDraw?(self, ctx)
    }
}

public final class LoomLayerHostRootLayer: CALayer {
    weak var host: LoomLayerHost?
    fileprivate var foreground: CALayer?

    public override func layoutSublayers() {
        super.layoutSublayers()
        host?.rootLayerDidLayout()
    }
}

extension LoomLayerHost {
    public var foreground: CALayer {
        if let plane = layer.foreground { return plane }
        let plane = LoomPlaneLayer.make()
        plane.anchorPoint = .zero
        layer.foreground = plane
        renderer.raisedClipsToRoot = false
        renderer.raisedHost = { [weak plane] in plane }
        rebuild()
        return plane
    }
}

open class LoomDocumentLayer: CALayer {
    public var host: LoomLayerHost? {
        didSet {
            if host === oldValue { return }
            oldValue?.layer.removeFromSuperlayer()
            if let host {
                host.scale = contentsScale
                addSublayer(host.layer)
            }
        }
    }

    open override var contentsScale: CGFloat {
        didSet { host?.scale = contentsScale }
    }

    public override func display() {}

    public override func draw(in context: CGContext) {
        guard let host else { return }
        LoomLayerSnapshot.render(host, in: context)
    }

    public override class func defaultAction(forKey event: String) -> CAAction? { NSNull() }
}
