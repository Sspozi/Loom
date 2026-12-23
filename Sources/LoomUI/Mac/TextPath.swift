import LoomCore
import LoomCoreAnimationCA
import LoomGeometry

final class TextPathLetters {
    struct Cluster {
        let layer: CALayer
        let distance: CGFloat
        var copy: Int = 0
    }

    let container: CALayer
    let clusters: [Cluster]
    private let boxSerial: UInt64
    private let color: CGColor
    private let size: CGSize
    private let scale: CGFloat
    private var state = LoomTextPathLayout.State()
    var placed: LoomTextPathSpec? { state.placed }
    var carried: CGFloat { state.carried }
    private let layout: (centered: Bool, copies: Int, tracking: CGFloat)

    func builtFor(_ spec: LoomTextPathSpec) -> Bool {
        layout.centered == spec.centered && layout.copies == spec.copies && layout.tracking == spec.tracking
    }

    static let maxClusters = LoomTextPathLayout.maxClusters
    static let animationKey = LoomTextPathLayout.animationKey

    init?(box: TextBox, spec: LoomTextPathSpec, color: CGColor, bounds: CGRect, scale rawScale: CGFloat, inset: Insets, align: Align, space: CGColorSpace) {
        guard let atlas = LoomGlyphAtlas.make(box: box, color: color, bounds: bounds, scale: rawScale, inset: inset, align: align, space: space, limit: TextPathLetters.maxClusters) else { return nil }
        let layerScale = max(1, rawScale)
        let pens = TextPathLetters.pens(box)
        let container = LetterLayer()
        container.frame = bounds
        container.contentsScale = layerScale
        let glyphInputs = atlas.glyphs.map { g in
            LoomTextPathLayout.GlyphInput(
                line: g.line,
                location: g.location,
                frame: g.frame,
                origin: box.origins.indices.contains(g.line) ? box.origins[g.line] : .zero
            )
        }
        let layouts = LoomTextPathLayout.clusterLayouts(
            lineCount: box.lines.count,
            boxHeight: box.size.height,
            atlasOrigin: atlas.at,
            pens: pens,
            glyphs: glyphInputs,
            centered: spec.centered,
            copies: spec.copies,
            tracking: spec.tracking
        )
        var clusters: [Cluster] = []
        clusters.reserveCapacity(layouts.count)
        for item in layouts {
            let g = atlas.glyphs[item.glyphIndex]
            let l = LetterLayer()
            l.contents = atlas.image
            l.contentsScale = layerScale
            l.contentsRect = g.cell
            l.bounds = CGRect(origin: .zero, size: g.frame.size)
            l.anchorPoint = item.anchorPoint
            l.position = item.center
            container.addSublayer(l)
            clusters.append(Cluster(layer: l, distance: item.distance, copy: item.copy))
        }
        layout = (spec.centered, spec.copies, spec.tracking)
        self.container = container
        self.clusters = clusters
        boxSerial = box.serial
        self.color = color
        size = bounds.size
        scale = rawScale
    }

    func matches(_ box: TextBox, _ color: CGColor, _ size: CGSize, _ scale: CGFloat) -> Bool {
        boxSerial == box.serial && size == self.size && scale == self.scale && CFEqual(color, self.color)
    }

    typealias PenKey = LoomTextPathLayout.PenKey
    typealias Pen = LoomTextPathLayout.Pen

    static func pens(_ box: TextBox) -> [PenKey: Pen] {
        var out: [PenKey: Pen] = [:]
        var lineStart: CGFloat = 0
        for (index, line) in box.lines.enumerated() {
            for cluster in line.clusters(in: box.string) {
                out[PenKey(line: index, location: cluster.location)] = Pen(x: cluster.extent.minX, advance: max(0, cluster.extent.maxX - cluster.extent.minX), lineStart: lineStart)
            }
            lineStart += line.metrics.width
        }
        return out
    }

    func travelled(_ spec: LoomTextPathSpec) -> CGFloat? {
        guard placed == spec, spec.speed > 0, state.animatedFrom != nil else { return nil }
        return state.travelled(spec: spec, now: container.convertTime(CACurrentMediaTime(), from: nil))
    }

    func place(_ spec: LoomTextPathSpec, bounds: CGRect, animate: Bool, carried: CGFloat = 0) {
        let clusterSpecs = clusters.map { LoomTextPathLayout.ClusterSpec(distance: $0.distance, copy: $0.copy) }
        guard let plan = state.place(
            spec: spec,
            bounds: bounds,
            animate: animate,
            carried: carried,
            now: container.convertTime(CACurrentMediaTime(), from: nil),
            clusters: clusterSpecs
        ) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (c, at) in zip(clusters, plan.placements) {
            c.layer.position = at.point
            c.layer.transform = CATransform3DMakeRotation(at.angle, 0, 0, 1)
            c.layer.removeAnimation(forKey: TextPathLetters.animationKey)
            c.layer.removeAnimation(forKey: LoomTextPathLayout.rotationAnimationKey)
        }
        if let animation = plan.animation, let begin = state.animatedFrom {
            let points = animation.points.map { NSValue(point: $0) }
            let angles = animation.angles.map { NSNumber(value: $0) }
            let times = animation.keyTimes.map { NSNumber(value: $0) }
            for (c, timeOffset) in zip(clusters, animation.timeOffsets) {
                let move = CAKeyframeAnimation(keyPath: "position")
                move.values = points
                move.keyTimes = times
                move.calculationMode = .linear
                let turn = CAKeyframeAnimation(keyPath: "transform.rotation.z")
                turn.values = angles
                turn.keyTimes = times
                turn.calculationMode = .linear
                for a in [move, turn] {
                    a.duration = animation.duration
                    a.repeatCount = .infinity
                    a.beginTime = begin
                    a.timeOffset = timeOffset
                    a.isRemovedOnCompletion = false
                }
                c.layer.add(move, forKey: TextPathLetters.animationKey)
                c.layer.add(turn, forKey: LoomTextPathLayout.rotationAnimationKey)
            }
        }
        CATransaction.commit()
    }

    func remove() {
        container.removeFromSuperlayer()
    }
}

final class TextStream {
    private static let opaque = CGColor(gray: 0, alpha: 1)
    private let cover = CALayer()
    private let solid = CALayer()
    private weak var host: CALayer?
    private var outgoing: CALayer?
    private var start: CGFloat = 0

    var visiblePrefix: CGFloat {
        solid.presentation().map { TextStreamPlan.visiblePrefix(shown: $0.bounds.width, outset: TextLayer.outset) } ?? start
    }

    static func supports(_ box: TextBox) -> Bool {
        box.lines.count <= 1 && box.key.host == nil && box.emojis.isEmpty
            && box.images.isEmpty && box.spoilers.isEmpty && box.quotes.isEmpty
    }

    static func sharedPrefix(_ old: TextBox, _ new: TextBox, aligned: Bool) -> Int {
        guard aligned, ![old, new].contains(where: { $0.lines.first?.containsRightToLeft == true }) else { return 0 }
        return LoomStreamedText.sharedPrefix(old.string as String, new.string as String)
    }

    static func advance(in box: TextBox, to prefix: Int, bounds: CGRect, inset: Insets, align: Align) -> CGFloat {
        guard prefix > 0, let line = box.lines.first, let origin = box.origins.first else { return -TextLayer.outset.width }
        let x = TextLayer.origin(box, bounds: bounds, inset: inset, align: align).x + origin.x
        return TextStreamPlan.advance(line: x, caret: line.caret(at: prefix).primary, width: bounds.width)
    }

    static func outgoing(_ image: CGImage, in frame: CGRect, prefix: CGFloat, scale: CGFloat) -> CALayer {
        let ghost = CALayer()
        ghost.frame = frame
        ghost.contents = image
        ghost.contentsScale = scale
        ghost.contentsGravity = .center
        ghost.opacity = 0
        ghost.name = "loom.stream.outgoing"
        let suffix = CALayer()
        suffix.backgroundColor = opaque
        suffix.frame = TextStreamPlan.suffix(of: frame.size, from: prefix, outset: TextLayer.outset)
        ghost.mask = suffix
        return ghost
    }

    func run(on host: CALayer, in parent: CALayer, outgoing: CALayer?, start: CGFloat, interrupted: Bool, completion: @escaping () -> Void) {
        self.host = host
        self.outgoing = outgoing
        self.start = start
        let plan = TextStreamPlan(size: host.bounds.size, outset: TextLayer.outset, start: start, interrupted: interrupted)
        let curve = CAMediaTimingFunction(controlPoints: 0.3, 0.1, 0.4, 1)
        let edge = CAGradientLayer()

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cover.name = "loom.stream.cover"
        cover.frame = plan.cover
        solid.anchorPoint = .zero
        solid.frame = plan.solid
        solid.backgroundColor = Self.opaque
        edge.anchorPoint = .zero
        edge.frame = plan.edge
        edge.colors = [Self.opaque, CGColor(gray: 0, alpha: 0)]
        edge.startPoint = CGPoint(x: 0, y: 0.5)
        edge.endPoint = CGPoint(x: 1, y: 0.5)
        cover.addSublayer(solid)
        cover.addSublayer(edge)
        host.mask = cover
        if let outgoing {
            parent.insertSublayer(outgoing, below: host)
            let leave = CABasicAnimation(keyPath: "opacity")
            leave.fromValue = 1
            leave.toValue = 0
            leave.duration = TextStreamPlan.fadeOut
            leave.timingFunction = CAMediaTimingFunction(name: .easeOut)
            outgoing.add(leave, forKey: "loom.stream.leave")
        }
        let begin = host.convertTime(CACurrentMediaTime() + plan.wait, from: nil)
        let grow = CABasicAnimation(keyPath: "bounds.size.width")
        grow.fromValue = plan.from
        grow.toValue = plan.to
        grow.duration = plan.duration
        grow.beginTime = begin
        grow.fillMode = .backwards
        grow.timingFunction = curve
        let slide = grow.copy() as! CABasicAnimation
        slide.keyPath = "position.x"
        if !interrupted {
            let show = CABasicAnimation(keyPath: "opacity")
            show.fromValue = 0
            show.toValue = 1
            show.duration = TextStreamPlan.fadeIn
            show.beginTime = begin
            show.fillMode = .backwards
            edge.add(show, forKey: "loom.stream.show")
        }
        CATransaction.setCompletionBlock { [weak self] in
            self?.finish()
            completion()
        }
        solid.add(grow, forKey: "loom.stream.grow")
        edge.add(slide, forKey: "loom.stream.slide")
        CATransaction.commit()
    }

    func finish() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if host?.mask === cover { host?.mask = nil }
        outgoing?.removeFromSuperlayer()
        outgoing = nil
        CATransaction.commit()
    }
}
