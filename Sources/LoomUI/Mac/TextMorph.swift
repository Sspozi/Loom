import Foundation
import LoomCore

final class TextMorph {
    static let maxGlyphs = 600
    static let timing = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
    static let easeOut = CAMediaTimingFunction(name: .easeOut)

    let container: CALayer
    let target: UInt64
    let size: CGSize
    let total: Double
    let counts: TextMorphCounts
    weak var host: TextLayer?
    private(set) var ended = false

    #if DEBUG
    static var live = 0
    #endif

    struct Side {
        let box: TextBox
        let color: CGColor
        let bounds: CGRect
        let inset: Insets
        let align: Align

        var at: CGPoint { TextLayer.origin(box, bounds: bounds, inset: inset, align: align) }
        var text: TextMorphText<LoomShapedLine> { TextMorphText(lines: box.lines, origins: box.origins, string: box.string, at: at) }

        func matchesLines(of other: Side) -> Bool {
            !box.truncated && !other.box.truncated && CFEqual(color, other.color) && box.key.font == other.box.key.font
        }

        func atlas(scale: CGFloat, space: CGColorSpace, limit: Int, range: NSRange? = nil) -> LoomGlyphAtlas.BuildResult {
            LoomGlyphAtlas.makeResult(box: box, color: color, bounds: bounds, scale: scale, inset: inset, align: align, space: space, limit: limit, range: range)
        }

        func image(scale: CGFloat, space: CGColorSpace) -> CGImage? {
            TextRasterizer.draw(box, color: color, size: bounds.size, scale: scale, inset: inset, align: align, space: space)
        }
    }

    private init(container: CALayer, target: UInt64, size: CGSize, total: Double, counts: TextMorphCounts) {
        self.container = container
        self.target = target
        self.size = size
        self.total = total
        self.counts = counts
        #if DEBUG
        TextMorph.live += 1
        #endif
    }

    deinit {
        #if DEBUG
        TextMorph.live -= 1
        #endif
    }

    static func make(from old: Side, to new: Side, shift: CGPoint, scale: CGFloat, space: CGColorSpace, curve: LoomCurve?) -> TextMorph? {
        if LoomGlyphAtlas.supports(old.box), LoomGlyphAtlas.supports(new.box),
           glyphCount(old.box) + glyphCount(new.box) <= maxGlyphs + maxGlyphs / 2,
           let m = glyphs(from: old, to: new, shift: shift, scale: scale, space: space, curve: curve) {
            return m
        }
        let window = TextMorphDiff.window(old.box.string, new.box.string, expandToSpace: true)
        if let m = windowed(from: old, to: new, window: window, shift: shift, scale: scale, space: space, curve: curve) {
            return m
        }
        return lines(from: old, to: new, window: window, shift: shift, scale: scale, space: space, curve: curve)
    }

    private static func glyphCount(_ box: TextBox) -> Int {
        box.lines.reduce(0) { $0 + $1.glyphCount }
    }

    private static func moveLayer(_ l: CALayer, from: CGPoint, duration: Double, curve: LoomCurve?) {
        guard from != l.position else { return }
        let anim: CAAnimation
        if let curve {
            anim = curve.animation(keyPath: "position", from: NSValue(point: from), to: NSValue(point: l.position))
        } else {
            let basic = CABasicAnimation(keyPath: "position")
            basic.fromValue = NSValue(point: from)
            basic.toValue = NSValue(point: l.position)
            basic.duration = duration
            basic.timingFunction = TextMorph.timing
            anim = basic
        }
        l.add(anim, forKey: "morph.position")
    }

    private static func layers(_ bounds: CGRect, scale: CGFloat) -> (container: CALayer, outgoing: CALayer, moving: CALayer, incoming: CALayer) {
        let container = LetterLayer()
        container.frame = bounds
        container.contentsScale = scale
        let outgoing = LetterLayer(), moving = LetterLayer(), incoming = LetterLayer()
        for l in [outgoing, moving, incoming] {
            l.frame = container.bounds
            container.addSublayer(l)
        }
        return (container, outgoing, moving, incoming)
    }

    private static func delayed(_ a: CABasicAnimation, _ delay: Double) -> CAAnimation {
        guard delay > 0 else { return a }
        a.beginTime = delay
        a.fillMode = .backwards
        let group = CAAnimationGroup()
        group.animations = [a]
        group.duration = delay + a.duration
        return group
    }

    private static func fade(_ l: CALayer, from: Float, to: Float, duration d: Double, delay: Double = 0) {
        l.opacity = to
        let o = CABasicAnimation(keyPath: "opacity")
        o.fromValue = from
        o.toValue = to
        o.duration = d
        o.timingFunction = easeOut
        l.add(delayed(o, delay), forKey: "morph.opacity")
    }

    private static func transform(_ l: CALayer, from: CATransform3D, to: CATransform3D, duration d: Double, delay: Double = 0) {
        l.transform = to
        let t = CABasicAnimation(keyPath: "transform")
        t.fromValue = NSValue(caTransform3D: from)
        t.toValue = NSValue(caTransform3D: to)
        t.duration = d
        t.timingFunction = timing
        l.add(delayed(t, delay), forKey: "morph.transform")
    }

    private static func blur(_ l: CALayer, from: CGFloat, to: CGFloat, duration: Double) {
        l.filters = [LoomBlur.filter(to)]
        l.add(LoomBlur.basic(from: from, to: to, duration: duration, timing: easeOut), forKey: LoomBlur.animationKey)
    }

    private struct Stage {
        let container: CALayer
        let outgoing: CALayer
        let moving: CALayer
        let incoming: CALayer
        let scale: CGFloat
        let timing: TextMorphTiming
        let curve: LoomCurve?

        init(_ bounds: CGRect, scale: CGFloat, curve: LoomCurve?) {
            (container, outgoing, moving, incoming) = TextMorph.layers(bounds, scale: scale)
            self.scale = scale
            self.curve = curve
            timing = TextMorphTiming(curve: curve)
        }

        func layer(_ image: CGImage, _ contents: CGRect, _ frame: CGRect, in parent: CALayer) -> CALayer {
            let l = LetterLayer()
            l.contents = image
            l.contentsScale = scale
            l.contentsRect = contents
            l.frame = frame
            parent.addSublayer(l)
            return l
        }

        func move(_ l: CALayer, from: CGPoint) {
            TextMorph.moveLayer(l, from: from, duration: timing.duration, curve: curve)
        }

        func keep(_ slices: [TextMorphSlice], of image: CGImage, _ raster: TextMorphRaster) -> Int {
            for slice in slices {
                let l = layer(image, raster.contents(slice), raster.frame(slice), in: moving)
                if slice.moves { move(l, from: CGPoint(x: l.position.x - slice.offset.x, y: l.position.y - slice.offset.y)) }
            }
            return slices.count(where: \.moves)
        }

        func fill(_ rect: CGRect, _ color: CGColor, leaving: Bool) {
            let l = LetterLayer()
            l.frame = rect
            l.backgroundColor = color
            (leaving ? outgoing : incoming).addSublayer(l)
            if leaving {
                TextMorph.fade(l, from: 1, to: 0, duration: timing.fadeOut)
            } else {
                TextMorph.fade(l, from: 0, to: 1, duration: timing.fadeIn, delay: timing.lead)
            }
        }

        func show(_ plan: TextMorphGlyphPlan, _ a: LoomGlyphAtlas?, _ b: LoomGlyphAtlas?, shift: CGPoint, fills: (_ leaving: Bool, _ background: Bool) -> Void) {
            func glyph(_ atlas: LoomGlyphAtlas, _ index: Int, _ parent: CALayer) -> CALayer {
                layer(atlas.image, atlas.glyphs[index].cell, atlas.glyphs[index].frame, in: parent)
            }
            fills(true, true)
            if let a, let b {
                for step in plan.moves {
                    let l = glyph(b, step.new, moving)
                    move(l, from: step.from)
                    guard let path = step.ghost else { continue }
                    let ghost = glyph(a, step.old, moving)
                    ghost.position = path.to
                    move(ghost, from: path.from)
                    TextMorph.fade(ghost, from: 1, to: 0, duration: timing.duration)
                    TextMorph.fade(l, from: 0, to: 1, duration: timing.duration)
                }
            }
            if let a {
                let shrink = CATransform3DScale(CATransform3DMakeTranslation(0, -2, 0), 0.82, 0.82, 1)
                for step in plan.removed {
                    let l = glyph(a, step.glyph, outgoing)
                    l.position = CGPoint(x: l.position.x + shift.x, y: l.position.y + shift.y)
                    TextMorph.fade(l, from: 1, to: 0, duration: timing.fadeOut, delay: step.delay)
                    TextMorph.transform(l, from: CATransform3DIdentity, to: shrink, duration: timing.fadeOut, delay: step.delay)
                }
            }
            fills(true, false)
            fills(false, true)
            if let b {
                let lift = CATransform3DScale(CATransform3DMakeTranslation(0, 3, 0), 0.88, 0.88, 1)
                for step in plan.inserted {
                    let l = glyph(b, step.glyph, incoming)
                    TextMorph.fade(l, from: 0, to: 1, duration: timing.fadeIn, delay: step.delay)
                    TextMorph.transform(l, from: lift, to: CATransform3DIdentity, duration: timing.fadeIn, delay: step.delay)
                }
            }
            fills(false, false)
            if outgoing.sublayers?.isEmpty == false { TextMorph.blur(outgoing, from: 0, to: 2.5, duration: plan.removalEnd) }
            if !plan.inserted.isEmpty { TextMorph.blur(incoming, from: 3, to: 0, duration: plan.insertionEnd) }
        }
    }

    static func glyphs(from old: Side, to new: Side, shift: CGPoint, scale rawScale: CGFloat, space: CGColorSpace, curve: LoomCurve?) -> TextMorph? {
        guard case .atlas(let a) = old.atlas(scale: rawScale, space: space, limit: maxGlyphs),
              case .atlas(let b) = new.atlas(scale: rawScale, space: space, limit: maxGlyphs - a.glyphs.count) else { return nil }
        let stage = Stage(new.bounds, scale: max(1, rawScale), curve: curve)
        let lines = max(old.box.lines.count, new.box.lines.count)
        let plan = TextMorphGlyphPlan(from: a.glyphs, to: b.glyphs, pairs: TextMorphDiff.pairs(old.box.string, new.box.string),
                                      sameInk: CFEqual(old.color, new.color), shift: shift, timing: stage.timing, lines: lines)
        stage.show(plan, a, b, shift: shift) { leaving, background in
            let side = leaving ? old : new
            guard side.box.key.host != nil else { return }
            let at = leaving ? CGPoint(x: a.at.x + shift.x, y: a.at.y + shift.y) : b.at
            for fill in background ? side.box.backgroundFills : side.box.fills {
                stage.fill(fill.rect.offsetBy(dx: at.x, dy: at.y), fill.color, leaving: leaving)
            }
        }
        let counts = TextMorphCounts(moved: plan.moves.count, removed: plan.removed.count, inserted: plan.inserted.count, lines: lines)
        return TextMorph(container: stage.container, target: new.box.serial, size: new.bounds.size,
                         total: max(stage.timing.settle, plan.insertionEnd, plan.removalEnd), counts: counts)
    }

    static func windowed(from old: Side, to new: Side, window: TextMorphDiff.Window, shift: CGPoint, scale rawScale: CGFloat, space: CGColorSpace, curve: LoomCurve?) -> TextMorph? {
        guard LoomGlyphAtlas.supports(old.box), LoomGlyphAtlas.supports(new.box), old.matchesLines(of: new),
              old.box.origins.count >= old.box.lines.count, new.box.origins.count >= new.box.lines.count,
              window.a.length + window.b.length <= maxGlyphs * 3 else { return nil }
        let lines = TextMorphWindowPlan(from: old.text, to: new.text, window: window)
        let wholeLines = lines.redrawsWholeLines
        let ranges = lines.redrawnRanges(wholeLines: wholeLines)
        guard ranges.old.length + ranges.new.length <= maxGlyphs * 3 else { return nil }

        func atlas(_ side: Side, _ range: NSRange, limit: Int) -> LoomGlyphAtlas.BuildResult {
            range.length == 0 ? .empty : side.atlas(scale: rawScale, space: space, limit: limit, range: range)
        }
        let a: LoomGlyphAtlas?, b: LoomGlyphAtlas?
        switch atlas(old, ranges.old, limit: maxGlyphs) {
        case .atlas(let built): a = built
        case .empty: a = nil
        case .failed: return nil
        }
        let glyphsA = a?.glyphs ?? []
        switch atlas(new, ranges.new, limit: maxGlyphs - glyphsA.count) {
        case .atlas(let built): b = built
        case .empty: b = nil
        case .failed: return nil
        }
        let glyphsB = b?.glyphs ?? []
        guard let image = new.image(scale: rawScale, space: space) else { return nil }
        let stage = Stage(new.bounds, scale: max(1, rawScale), curve: curve)
        let raster = TextMorphRaster(width: image.width, height: image.height, scale: stage.scale, outset: TextLayer.outset)
        guard let rest = lines.slices(in: raster, shift: shift, wholeLines: wholeLines, limit: maxGlyphs) else { return nil }
        let moved = stage.keep(rest.kept, of: image, raster)

        var pairs: [Int: Int] = [:]
        if a != nil, b != nil {
            TextMorphDiff.pairs(in: old.box.string, new.box.string, rangeA: ranges.old, rangeB: ranges.new, into: &pairs)
        }
        let edited = TextMorphGlyphPlan.editedLines(glyphsA, glyphsB)
        let plan = TextMorphGlyphPlan(from: glyphsA, to: glyphsB, pairs: pairs, sameInk: true, shift: shift, timing: stage.timing,
                                      lines: edited.count, firstLine: edited.first)
        let leavingClips = TextMorphFills.leaving(glyphsA, shift: shift)
        stage.show(plan, a, b, shift: shift) { leaving, background in
            let side = leaving ? old : new
            guard side.box.key.host != nil else { return }
            let at = side.at
            for fill in background ? side.box.backgroundFills : side.box.fills {
                let rect = fill.rect.offsetBy(dx: at.x + (leaving ? shift.x : 0), dy: at.y + (leaving ? shift.y : 0))
                for piece in TextMorphFills.clipped(rect, to: leaving ? leavingClips : rest.uncovered) {
                    stage.fill(piece, fill.color, leaving: leaving)
                }
            }
        }
        let counts = TextMorphCounts(moved: moved + plan.moves.count, removed: plan.removed.count, inserted: plan.inserted.count,
                                     lines: max(old.box.lines.count, new.box.lines.count))
        return TextMorph(container: stage.container, target: new.box.serial, size: new.bounds.size,
                         total: max(stage.timing.settle, plan.insertionEnd, plan.removed.isEmpty ? 0 : plan.removalEnd), counts: counts)
    }

    static func lines(from old: Side, to new: Side, window: TextMorphDiff.Window? = nil, shift: CGPoint, scale rawScale: CGFloat, space: CGColorSpace, curve: LoomCurve? = nil) -> TextMorph? {
        let usable: (TextBox) -> Bool = { $0.emojis.isEmpty && $0.spoilers.isEmpty && !$0.lines.isEmpty && $0.origins.count >= $0.lines.count }
        guard usable(old.box), usable(new.box) else { return nil }
        let plan = TextMorphWindowPlan(from: old.text, to: new.text, window: old.matchesLines(of: new) ? window : nil)
        guard let b = new.image(scale: rawScale, space: space) else { return nil }
        let a = plan.oldLines.isEmpty ? nil : old.image(scale: rawScale, space: space)
        guard plan.oldLines.isEmpty || a != nil else { return nil }

        let stage = Stage(new.bounds, scale: max(1, rawScale), curve: curve)
        func raster(_ image: CGImage) -> TextMorphRaster {
            TextMorphRaster(width: image.width, height: image.height, scale: stage.scale, outset: TextLayer.outset)
        }
        let newRaster = raster(b), oldRaster = a.map(raster)
        let bands = plan.bands(oldRaster: oldRaster, newRaster: newRaster, shift: shift)
        let moved = stage.keep(bands.kept, of: b, newRaster)
        let timing = TextMorphBandTiming(count: max(bands.old.count, bands.new.count))
        if let a, let oldRaster {
            let sink = CATransform3DMakeTranslation(0, -3, 0)
            for (i, band) in bands.old.enumerated() {
                let l = stage.layer(a, oldRaster.contents(band), oldRaster.frame(band).offsetBy(dx: shift.x, dy: shift.y), in: stage.outgoing)
                fade(l, from: 1, to: 0, duration: TextMorphBandTiming.fadeOut, delay: Double(i) * timing.step)
                transform(l, from: CATransform3DIdentity, to: sink, duration: TextMorphBandTiming.fadeOut, delay: Double(i) * timing.step)
            }
        }
        let rise = CATransform3DMakeTranslation(0, 3, 0)
        for (i, band) in bands.new.enumerated() {
            let l = stage.layer(b, newRaster.contents(band), newRaster.frame(band), in: stage.incoming)
            let delay = TextMorphBandTiming.lead + Double(i) * timing.step
            fade(l, from: 0, to: 1, duration: TextMorphBandTiming.fadeIn, delay: delay)
            transform(l, from: rise, to: CATransform3DIdentity, duration: TextMorphBandTiming.fadeIn, delay: delay)
        }
        let counts = TextMorphCounts(moved: moved, removed: bands.old.count, inserted: bands.new.count,
                                     lines: plan.keepsLines ? max(old.box.lines.count, new.box.lines.count) : timing.count)
        return TextMorph(container: stage.container, target: new.box.serial, size: new.bounds.size,
                         total: plan.keepsLines ? max(stage.timing.settle, timing.end) : timing.end, counts: counts)
    }

    func run() {
        guard SnapshotReplay.time == nil else { return SnapshotReplay.queue.schedule(after: total) { [weak self] in self?.end() } }
        let clock = CABasicAnimation(keyPath: "opacity")
        clock.fromValue = 1
        clock.toValue = 1
        clock.duration = total
        clock.delegate = LoomAnimationCompletion { [weak self] _ in self?.endInFrame() }
        container.add(clock, forKey: "morph.clock")
        DispatchQueue.main.asyncAfter(deadline: .now() + total + 0.25) { [weak self] in
            self?.endInFrame()
        }
    }

    private func endInFrame() {
        guard !ended else { return }
        if !LoomFrameCommit.inNextFrame({ [weak self] in self?.end() }) { end() }
    }

    func end() {
        if let h = host, h.morph === self {
            h.endMorph()
        } else {
            finish()
        }
    }

    func finish() {
        guard !ended else { return }
        ended = true
        host = nil
        container.removeFromSuperlayer()
    }
}

extension LoomView {
    public func textMorph(_ element: Element) -> (moved: Int, removed: Int, inserted: Int, lines: Int, duration: Double)? {
        guard let m = (element.renderObject as? TextLayer)?.morph, !m.ended else { return nil }
        return (m.counts.moved, m.counts.removed, m.counts.inserted, m.counts.lines, m.total)
    }
}
