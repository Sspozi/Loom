import Foundation
import LoomCore
import LoomCoreAnimationCA
import LoomGeometry

enum DrawOp {
    case fill(CGRect, CGColor, CGFloat, ellipse: Bool)
    case drawnFill(CGRect, CGColor, LoomCornerRadii)
    case stroke(CGRect, CGColor, CGFloat, CGFloat)
    case text(CGRect, TextBox, CGColor, Insets, Align)
    case image(CGRect, CGImage, String, scale: CGFloat, opacity: CGFloat, radius: CGFloat)
    case vector(CGRect, LoomVector, VectorPrepared, CGColor, CGColor?)
    case translucent(CGRect, CGFloat, [DrawOp])

    var rect: CGRect {
        switch self {
        case let .fill(r, _, _, _), let .drawnFill(r, _, _), let .stroke(r, _, _, _), let .text(r, _, _, _, _), let .image(r, _, _, _, _, _), let .vector(r, _, _, _, _): return r
        case let .translucent(r, _, _): return r
        }
    }

    func offsetBy(dx: CGFloat, dy: CGFloat) -> DrawOp {
        switch self {
        case let .fill(r, c, radius, ellipse): return .fill(r.offsetBy(dx: dx, dy: dy), c, radius, ellipse: ellipse)
        case let .drawnFill(r, c, radii): return .drawnFill(r.offsetBy(dx: dx, dy: dy), c, radii)
        case let .stroke(r, c, w, radius): return .stroke(r.offsetBy(dx: dx, dy: dy), c, w, radius)
        case let .text(r, box, c, inset, align): return .text(r.offsetBy(dx: dx, dy: dy), box, c, inset, align)
        case let .image(r, img, mode, imgScale, alpha, radius): return .image(r.offsetBy(dx: dx, dy: dy), img, mode, scale: imgScale, opacity: alpha, radius: radius)
        case let .vector(r, v, prepared, current, tint): return .vector(r.offsetBy(dx: dx, dy: dy), v, prepared, current, tint)
        case let .translucent(r, alpha, ops):
            return .translucent(r.offsetBy(dx: dx, dy: dy), alpha, ops.map { $0.offsetBy(dx: dx, dy: dy) })
        }
    }
}

struct FlatPlan {
    var ops: [DrawOp] = []
    var overlays: [[DrawOp]] = []
    private var levels = FlatLevels()

    mutating func lift(_ r: CGRect) {
        levels.lift(r)
    }

    mutating func append(_ op: DrawOp) {
        let level = levels.level(of: op.rect)
        if level == 0 {
            ops.append(op)
            return
        }
        while overlays.count < level { overlays.append([]) }
        overlays[level - 1].append(op)
    }
}

final class FlatLayer: LoomLayer {
    var generation = 0
    private(set) var displayedGeneration: Int?
    weak var renderer: Renderer?

    override var contents: Any? {
        get { super.contents }
        set {
            dropScene()
            super.contents = newValue
            displayedGeneration = newValue == nil ? nil : generation
            (renderer?.hostView as? LoomView)?.invalidateRenderedText()
        }
    }
    func keepDisplayedContents() {
        displayedGeneration = isPainted ? generation : nil
    }

    #if (DEBUG || LOOM_BENCH) && os(macOS)
    private var scene: GPUIFlatScene? { didSet { if scene !== oldValue { GPUIMirrorChanges.shared.touch(self, .contents) } } }
    override var gpuiDrawing: GPUIDrawing? { scene }
    override var shownContents: AnyObject? { contents as AnyObject? ?? scene }
    var isPainted: Bool { scene != nil || paintedContents != nil }

    private func dropScene() { scene = nil }

    func show(_ ops: [DrawOp], size: CGSize, scale: CGFloat) -> Bool {
        guard GPUIFlatScene.enabled, shader == nil else { return false }
        generation += 1
        if super.contents != nil { super.contents = nil }
        scene = GPUIFlatScene(ops, size: size, scale: scale, space: rasterSpace)
        displayedGeneration = generation
        (renderer?.hostView as? LoomView)?.invalidateRenderedText()
        return true
    }

    override func render(in context: CGContext) {
        guard let scene, let picture = scene.picture else { return super.render(in: context) }
        LoomLayerTransaction.begin(animated: false)
        super.contents = picture
        super.render(in: context)
        super.contents = nil
        LoomLayerTransaction.commit()
    }
    #else
    var isPainted: Bool { paintedContents != nil }
    private func dropScene() {}
    func show(_ ops: [DrawOp], size: CGSize, scale: CGFloat) -> Bool { false }
    #endif

    private(set) var overlays: [FlatLayer?] = []

    override func commonInit() {
        super.commonInit()
        contentsGravity = .bottomLeft
    }

    func paint(_ plan: FlatPlan, size: CGSize, scale: CGFloat, async: Bool, repaint: Bool = false) {
        if !show(plan.ops, size: size, scale: scale) {
            FlatRasterizer.shared.render(self, ops: plan.ops, size: size, scale: scale, async: async, repaint: repaint)
        }
        if plan.overlays.isEmpty && overlays.isEmpty { return }
        var overlays: [FlatLayer?] = []
        swap(&overlays, &self.overlays)
        defer { swap(&overlays, &self.overlays) }
        for (i, ops) in plan.overlays.enumerated() {
            guard !ops.isEmpty else {
                if i < overlays.count, let o = overlays[i] { o.removeFromSuperlayer(); overlays[i] = nil }
                continue
            }
            while overlays.count <= i { overlays.append(nil) }
            let o: FlatLayer
            if let existing = overlays[i] { o = existing } else {
                o = FlatLayer()
                overlays[i] = o
            }
            if o.superlayer !== self { addSublayer(o) }
            o.contentsScale = contentsScale
            o.rasterSpace = rasterSpace
            var u = ops[0].rect
            for op in ops.dropFirst() { u = u.union(op.rect) }
            let minX = floor(u.minX * scale) / scale, minY = floor(u.minY * scale) / scale
            let box = CGRect(x: minX, y: minY, width: ceil(u.maxX * scale) / scale - minX, height: ceil(u.maxY * scale) / scale - minY)
            if o.frame != box { o.frame = box }
            let local = ops.map { $0.offsetBy(dx: -box.minX, dy: -box.minY) }
            if o.show(local, size: box.size, scale: scale) { continue }
            if let key = FlatImageKey(local, size: box.size, scale: scale, space: rasterSpace) {
                o.generation += 1
                let image = key.image(local, size: box.size, scale: scale)
                if o.contents as CFTypeRef? !== image as CFTypeRef? { o.contents = image }
            } else {
                FlatRasterizer.shared.render(o, ops: local, size: box.size, scale: scale, async: async, repaint: repaint)
            }
        }
        while overlays.count > plan.overlays.count {
            overlays.removeLast()?.removeFromSuperlayer()
        }
    }

    func clearOverlays() {
        guard !overlays.isEmpty else { return }
        var removed: [FlatLayer?] = []
        swap(&removed, &overlays)
        for o in removed { o?.removeFromSuperlayer() }
    }

    func orderOverlays(above lifted: [LoomHostLayer?]) {
        guard !overlays.isEmpty else { return }
        let chain = lifted.enumerated().flatMap { index, layer in
            let mounted = layer?.appKitLayer.flatMap { $0.superlayer === self ? $0 : nil }
            let overlay = index < overlays.count ? overlays[index] : nil
            return [mounted, overlay].compactMap { $0 }
        }
        guard chain.count > 1, let subs = sublayers else { return }
        var last = subs.firstIndex(of: chain[0]) ?? 0
        for i in 1..<chain.count {
            let at = subs.firstIndex(of: chain[i]) ?? -1
            if at > last && at >= 0 {
                last = at
                continue
            }
            insertSublayer(chain[i], above: chain[i - 1])
            return orderOverlays(above: lifted)
        }
    }
}

extension Flattener {
    static func isFlattenable(_ e: Element) -> Bool {
        hasFlatStyles(e, scope: .row, drawsItself: drawsItself)
    }

    static func isDrawnTextBox(_ e: Element) -> Bool {
        let s = e.style
        guard isTextBox(e), s.pressColor == nil, !e.defaultHoverFeedback, let radii = LoomCornerRadii(s.corners, fallback: s.cornerRadius), radii.drawn, radii.uniform != nil else { return false }
        return hasFlatStyles(e, scope: .drawnRoot, drawsItself: drawsItself)
    }

    private static func drawsItself(_ e: Element) -> Bool {
        let s = e.style
        guard e.kind == .text else {
            return LoomImageNames.isWatched(LoomSymbolStyle.fallback(e, name: s.image) ?? s.image) || Renderer.viewportRect(s.contentMode) != nil
        }
        if TextSystem.hasSpoilers(s) || TextSystem.hasEmoji(s) { return true }
        guard let box = e.textLayout as? TextBox else { return false }
        return box.rastersOnMain || !box.spoilers.isEmpty || !box.emojis.isEmpty
    }

    static func ops(_ e: Element, theme: LoomTheme, scale: CGFloat, text: TextSystem? = nil) -> [DrawOp] {
        plan(e, theme: theme, scale: scale, text: text).ops
    }

    static func plan(_ e: Element, theme: LoomTheme, scale: CGFloat, interfaceScale: CGFloat = 1, text: TextSystem? = nil, lift: (Element) -> Bool = { _ in false }) -> FlatPlan {
        var out = FlatPlan()
        let grid = LoomInterfaceScale(factor: interfaceScale, density: scale)
        collect(e, origin: CGPoint(x: -e.frame.minX, y: -e.frame.minY), theme: theme, grid: grid, text: text, skip: lift, root: true, into: &out)
        return out
    }

    private static func collect(_ e: Element, origin: CGPoint, theme: LoomTheme, grid: LoomInterfaceScale, text: TextSystem?, skip: (Element) -> Bool, root: Bool = false, into out: inout FlatPlan) {
        let scale = grid.density
        let s = e.style
        if s.hidden { return }
        if skip(e) {
            out.lift(e.frame.offsetBy(dx: origin.x, dy: origin.y))
            return
        }
        if e.kind.isTransparent {
            for c in e.children { collect(c, origin: origin, theme: theme, grid: grid, text: text, skip: skip, into: &out) }
            return
        }
        let frame = e.frame.offsetBy(dx: origin.x, dy: origin.y)
        let r = e.kind == .image ? frame.inset(by: s.padding) : frame
        let alpha = root ? 1 : s.opacity
        if alpha < 1, e.children.isEmpty, e.kind == .svg || e.kind == .text || s.borderWidth > 0 {
            var content = FlatPlan()
            collect(e, origin: origin, theme: theme, grid: grid, text: text, skip: { _ in false }, root: true, into: &content)
            if !content.ops.isEmpty { out.append(.translucent(r, alpha, content.ops)) }
            return
        }
        func color(_ c: CGColor) -> CGColor { alpha < 1 ? c.copy(alpha: c.alpha * alpha) ?? c : c }
        switch e.kind {
        case .circle:
            if let c = theme.colorOrNil(s.background ?? s.foreground) { out.append(.fill(r, color(c), min(r.width, r.height) / 2, ellipse: r.width == r.height)) }
        case .rect:
            if let c = theme.colorOrNil(s.background ?? s.foreground) { out.append(.fill(r, color(c), s.cornerRadius, ellipse: false)) }
        case .divider:
            let slot = r.inset(by: s.padding)
            let ink = grid.divider(slot, slot: slot.size, vertical: e.isInRow)
            out.append(.fill(ink, color(theme.color(s.foreground ?? s.background, default: "separator")), 0, ellipse: false))
        default:
            if let c = theme.colorOrNil(s.background) {
                if case .record = s.corners, let radii = LoomCornerRadii(s.corners, fallback: s.cornerRadius), radii.drawn {
                    out.append(.drawnFill(r, color(c), radii))
                } else {
                    out.append(.fill(r, color(c), s.cornerRadius, ellipse: false))
                }
            }
        }
        if s.borderWidth > 0 {
            let radius = e.kind == .circle ? min(r.width, r.height) / 2 : s.cornerRadius
            out.append(.stroke(r, color(theme.color(s.borderColor, default: "separator")), grid.stroke(s.borderWidth), radius))
        }
        switch e.kind {
        case .text:
            if e.textStamp != e.styleStamp { text?.refreshPaintOnly(e) }
            if let box = e.textLayout as? TextBox { out.append(.text(r, box, color(theme.color(e.effectiveForeground, default: "text")), s.padding, s.textAlign)) }
        case .image:
            if !r.isEmpty, !s.image.isEmpty, let img = ImageLayer.image(for: e, size: r.size, theme: theme, scale: scale) {
                let radius = s.clip && (!root || r != frame) ? min(s.cornerRadius, min(r.width, r.height) / 2) : 0
                out.append(.image(r, img, s.contentMode, scale: theme.resolvedImageScale(fallback: scale), opacity: alpha, radius: radius))
            }
        case .svg:
            if let v = s.vector { out.append(.vector(r.inset(by: s.padding), v, LoomVectorRender.prepared(v), theme.color(e.effectiveForeground, default: "text"), theme.colorOrNil(s.tint))) }
        default:
            break
        }
        let childOrigin = CGPoint(x: r.minX, y: r.minY)
        for c in e.children { collect(c, origin: childOrigin, theme: theme, grid: grid, text: text, skip: skip, into: &out) }
    }

    static func usedWidth(_ ops: [DrawOp], size: CGSize) -> CGFloat {
        var maxX: CGFloat = 0
        for op in ops {
            switch op {
            case let .fill(r, _, _, _), let .drawnFill(r, _, _), let .stroke(r, _, _, _), let .image(r, _, _, _, _, _), let .vector(r, _, _, _, _): maxX = max(maxX, r.maxX)
            case let .text(r, box, _, inset, align):
                maxX = max(maxX, align == .start ? r.minX + inset.leading + box.size.width + 2 : r.maxX)
            case let .translucent(_, _, content):
                maxX = max(maxX, usedWidth(content, size: size))
            }
        }
        return min(size.width, ceil(maxX))
    }

    static func draw(_ ops: [DrawOp], size full: CGSize, scale: CGFloat, space: CGColorSpace) -> CGImage? {
        let size = CGSize(width: usedWidth(ops, size: full), height: full.height)
        guard let (pw, ph) = LoomRuntimeLimits.bitmap(width: size.width, height: size.height, scale: scale), let ctx = LoomRasterSpace.context(width: pw, height: ph, space: space) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)
        draw(ops, in: ctx, scale: scale)
        return ctx.makeImage()
    }

    private static func draw(_ ops: [DrawOp], in ctx: CGContext, scale: CGFloat) {
        for op in ops {
            switch op {
            case let .translucent(_, alpha, content):
                if alpha <= 0 { continue }
                ctx.saveGState()
                ctx.setAlpha(alpha)
                ctx.beginTransparencyLayer(auxiliaryInfo: nil)
                draw(content, in: ctx, scale: scale)
                ctx.endTransparencyLayer()
                ctx.restoreGState()
            case let .fill(r, c, radius, ellipse):
                ctx.setFillColor(c)
                if ellipse { ctx.fillEllipse(in: r) } else if radius > 0 {
                    let corner = min(radius, min(r.width, r.height) / 2)
                    ctx.addPath(CGPath(roundedRect: r, cornerWidth: corner, cornerHeight: corner, transform: nil))
                    ctx.fillPath()
                } else { ctx.fill(r) }
            case let .drawnFill(r, c, radii):
                ctx.saveGState()
                ctx.addPath(radii.path(r))
                ctx.clip()
                ctx.setFillColor(c)
                ctx.fill(r)
                ctx.restoreGState()
            case let .stroke(r, c, w, radius):
                ctx.setStrokeColor(c)
                ctx.setLineWidth(w)
                let rr = r.insetBy(dx: w / 2, dy: w / 2)
                let corner = min(radius, min(rr.width, rr.height) / 2)
                ctx.addPath(CGPath(roundedRect: rr, cornerWidth: corner, cornerHeight: corner, transform: nil))
                ctx.strokePath()
            case let .text(r, box, c, inset, align):
                ctx.saveGState()
                TextLayer.drawText(box, in: ctx, bounds: r, color: c, inset: inset, align: align, backingScale: scale)
                ctx.restoreGState()
            case let .vector(r, v, prepared, current, tint):
                LoomVectorRender.draw(v, prepared, in: ctx, rect: r, current: current, tint: tint)
            case let .image(r, img, mode, imgScale, alpha, radius):
                ctx.saveGState()
                if alpha != 1 { ctx.setAlpha(alpha) }
                ctx.translateBy(x: r.minX, y: r.maxY)
                ctx.scaleBy(x: 1, y: -1)
                let bounds = CGRect(origin: .zero, size: r.size)
                if radius > 0 {
                    ctx.addPath(CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil))
                    ctx.clip()
                } else if ImageLayer.clips(mode) {
                    ctx.clip(to: bounds)
                }
                if let insets = LoomImageTransform.slice(mode) ?? LoomImageTransform.nine(mode) {
                    LoomImageTransform.drawSlice(img, in: ctx, bounds: bounds, insets: insets, scale: imgScale)
                } else {
                    ctx.draw(img, in: LoomImageTransform.drawRect(CGSize(width: CGFloat(img.width) / imgScale, height: CGFloat(img.height) / imgScale), in: bounds, mode: mode.isEmpty ? "fit" : mode))
                }
                ctx.restoreGState()
            }
        }
    }
}

struct FlatImageKey: Hashable {
    static let cache = LoomImageCache<FlatImageKey>(byteLimit: 2 << 20, countLimit: 256)

    private var numbers: [CGFloat] = []
    private var colors: [CGColor] = []
    private var texts: [TextKey] = []
    private var radii: [LoomCornerRadii] = []
    private var images: [CGImage] = []
    private var modes: [String] = []
    private var palettes: [Int] = []
    private var space: CGColorSpace

    init?(_ ops: [DrawOp], size: CGSize, scale: CGFloat, space: CGColorSpace) {
        self.space = space
        numbers = [size.width, size.height, scale]
        for op in ops {
            switch op {
            case let .drawnFill(r, c, rr):
                numbers += [0, r.minX, r.minY, r.width, r.height]
                colors.append(c)
                radii.append(rr)
            case let .text(r, box, c, inset, align):
                if box.key.secret { return nil }
                numbers += [1, r.minX, r.minY, r.width, r.height, box.width, inset.top, inset.leading, inset.bottom, inset.trailing, CGFloat(align.rawValue)]
                colors.append(c)
                texts.append(box.key)
                if box.themed { palettes.append(box.paletteIdentity) }
            case let .image(r, img, mode, imgScale, alpha, radius):
                numbers += [2, r.minX, r.minY, r.width, r.height, imgScale, alpha, radius]
                images.append(img)
                modes.append(mode)
            case let .fill(r, c, radius, ellipse):
                numbers += [ellipse ? 4 : 3, r.minX, r.minY, r.width, r.height, radius]
                colors.append(c)
            default:
                return nil
            }
        }
    }

    func image(_ ops: [DrawOp], size: CGSize, scale: CGFloat) -> CGImage? {
        if let hit = FlatImageKey.cache.get(self) { return hit }
        let image = Flattener.draw(ops, size: size, scale: scale, space: space)
        FlatImageKey.cache.set(self, image)
        return image
    }
}

final class FlatRasterizer {
    static let shared = FlatRasterizer()
    private let queue = DispatchQueue(label: "loom.flat", qos: .userInitiated, attributes: .concurrent)
    typealias Job = (FlatLayer, Int, [DrawOp], CGSize, CGFloat, CGColorSpace)
    private var pictures = FlatPictureQueue<Job>()

    func beginSync() { pictures.beginFrame() }

    func waitForPending() { queue.sync(flags: .barrier) {} }

    func endSync() { endSync(useRasterWorkers: false) }

    func endThemeSync() { endSync(useRasterWorkers: true) }

    @inline(__always) private func endSync(useRasterWorkers: Bool) {
        let taken = pictures.endFrame { job in
            job.2.contains {
                if case .text = $0 { return true }
                return false
            }
        }
        guard let (first, jobs) = taken else { return }
        if let job = first {
            let image = Flattener.draw(job.2, size: job.3, scale: job.4, space: job.5)
            if job.0.generation == job.1 { job.0.contents = image }
            if jobs.isEmpty { return }
        }
        let images: [CGImage?]
        if useRasterWorkers, jobs.count >= 8 {
            images = LoomParallel.mapOnWorkers(jobs.count, queue: queue) { i in
                let job = jobs[i]
                return Flattener.draw(job.2, size: job.3, scale: job.4, space: job.5)
            }
        } else {
            images = LoomParallel.map(jobs.count) { i in
                let job = jobs[i]
                return Flattener.draw(job.2, size: job.3, scale: job.4, space: job.5)
            }
        }
        for (job, image) in zip(jobs, images) where job.0.generation == job.1 { job.0.contents = image }
    }

    func render(_ layer: FlatLayer, ops: [DrawOp], size: CGSize, scale: CGFloat, async: Bool, repaint: Bool = false) {
        layer.generation += 1
        let job: Job = (layer, layer.generation, ops, size, scale, layer.rasterSpace)
        if pictures.add(job, async: async, repaint: repaint) { return }
        layer.contents = Flattener.draw(ops, size: size, scale: scale, space: layer.rasterSpace)
    }

    func flush() {
        let repaints = pictures.takeRepaints()
        if !repaints.isEmpty {
            let images = LoomParallel.map(repaints.count) { i in Flattener.draw(repaints[i].2, size: repaints[i].3, scale: repaints[i].4, space: repaints[i].5) }
            for (job, image) in zip(repaints, images) where job.0.generation == job.1 { job.0.contents = image }
        }
        let jobs = pictures.takeBatch()
        guard !jobs.isEmpty else { return }
        queue.async {
            let images = LoomParallel.map(jobs.count) { i in
                return Flattener.draw(jobs[i].2, size: jobs[i].3, scale: jobs[i].4, space: jobs[i].5)
            }
            DispatchQueue.main.async {
                LoomFrameCommit.deliver(refreshingShaders: true) {
                    for (job, image) in zip(jobs, images) where job.0.generation == job.1 {
                        LoomRetiredContents.retire(job.0.contents)
                        job.0.contents = image
                    }
                }
            }
        }
    }
}
