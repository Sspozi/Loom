import LoomCore
import LoomCoreAnimationCA

final class LoomLinearBar {
    static let widthKey = "trackWidth" as NSString as String
    static let positionKey = "position" as NSString as String

    let container = LoomLinearBar.plain()
    private let fetchingLayer = LoomLinearBar.track()
    private let previewLayer = LoomLinearBar.track()
    private let progressLayer = LoomLinearBar.track()
    private var rangeLayers: [LoomLinearLayer] = []
    private let scrubber = LoomLinearBar.plain()
    private var picture = LoomLinearPicture()
    private var geometry = LoomLinearGeometry()
    private var optionsSource: Value = .null
    private var progress: CGFloat = 0
    private var containerWidth: CGFloat = -1
    var scrubbing: CGFloat?
    var now: () -> Double = { LoomLinearLayer.time() }

    private var run = LoomLinearPlayback()

    static func plain() -> LoomLinearLayer { .plain(delegate: LoomActionlessDelegate.shared) }
    static func track() -> LoomLinearLayer { .track(delegate: LoomActionlessDelegate.shared) }

    init() {
        container.masksToBounds = true
        container.loomContinuousCorners = true
        container.addSublayer(fetchingLayer)
        previewLayer.isHidden = true
        container.addSublayer(previewLayer)
        container.addSublayer(progressLayer)
    }

    var current: CGFloat { scrubbing ?? progress }

    func attach(to host: LoomLayer) {
        guard container.superlayer !== host else { return }
        host.addSublayer(container)
        host.addSublayer(scrubber)
    }

    func detach() {
        container.removeFromSuperlayer()
        scrubber.removeFromSuperlayer()
        reset()
    }

    func reset() {
        for l in [progressLayer, fetchingLayer, scrubber] + rangeLayers { l.removeAllAnimations() }
        run = LoomLinearPlayback()
        scrubbing = nil
        containerWidth = -1
        optionsSource = .null
        state = LoomLinearLayout()
        paint = nil
        fetchingColor = nil
        tracks = LoomLinearTracks()
        picture.forget()
    }

    func fraction(atX x: CGFloat, bounds: CGRect, scale: CGFloat) -> CGFloat {
        geometry.fraction(atX: x, bounds: bounds, scale: scale)
    }

    func scrubFraction(atX x: CGFloat, bounds: CGRect, scale: CGFloat) -> Double {
        geometry.scrubFraction(atX: x, bounds: bounds, scale: scale)
    }

    private var paint: LoomLinearPaint?
    private var fetchingColor: CGColor?
    private var tracks = LoomLinearTracks()
    private var state = LoomLinearLayout()
    private var laidContainer = CGRect.zero

    func acceptsMotion(linear: Value) -> Bool { paint != nil && linear == optionsSource }

    func motion(playback v: Value, fraction: CGFloat, lineWidth: CGFloat, bounds: CGRect, scale: CGFloat, curve: LoomCurve?) {
        state.play(LoomLinearOptions.playback(v))
        geometry.height = lineWidth
        let previous = progress
        progress = fraction.isNaN ? 1 : fraction
        layout(bounds: bounds, scale: scale, animateFrom: curve != nil && state.playback == nil && scrubbing == nil ? previous : nil, curve: curve)
    }

    func configure(_ s: Style, theme: LoomTheme, fraction: CGFloat, lineWidth: CGFloat, bounds: CGRect, scale: CGFloat, curve: LoomCurve?, images: ((String) -> CGImage?)?) {
        if s.linear != optionsSource {
            geometry.options = LoomLinearOptions(s.linear)
            optionsSource = s.linear
            state.invalidate()
        }
        state.play(LoomLinearOptions.playback(s.playback))
        geometry.height = lineWidth
        if geometry.insets != s.padding { geometry.insets = s.padding }
        let previous = progress
        progress = fraction.isNaN ? 1 : fraction
        let next = LoomLinearPaint(tint: s.tint, background: s.background, fetching: geometry.options.fetchingColor, preview: geometry.options.previewColor)
        if paint != next {
            paint = next
            let fetching = theme.color(ColorRef(next.fetching), default: "disabledTrack")
            fetchingColor = fetching
            progressLayer.backgroundColor = theme.color(next.tint, default: "accent")
            container.backgroundColor = theme.colorOrNil(next.background)
            for l in [fetchingLayer] + rangeLayers { l.backgroundColor = fetching }
            previewLayer.backgroundColor = theme.colorOrNil(ColorRef(next.preview))
        }
        if picture.needsUpdate(to: geometry.options.scrubber, scale: scale, shownScale: scrubber.contentsScale) {
            state.invalidate()
            let image = picture.load(images)
            scrubber.isHidden = image == nil
            if let image { scrubber.show(image, scale: scale) } else { scrubber.contents = nil }
        }
        layout(bounds: bounds, scale: scale, animateFrom: curve != nil && state.playback == nil && scrubbing == nil ? previous : nil, curve: curve)
    }

    func layout(bounds: CGRect, scale: CGFloat, animateFrom: CGFloat? = nil, curve: LoomCurve? = nil) {
        let value = current
        switch state.step(to: value, geometry: geometry, bounds: bounds, scale: scale, scrubbing: scrubbing != nil, animated: animateFrom != nil) {
        case .keep: return
        case .follow:
            if let playback = state.playback { applyPlayback(playback, container: laidContainer) }
            return
        case .place: break
        }
        let c = geometry.container(in: bounds, scale: scale)
        if c.width != containerWidth {
            run.reposition()
            for l in [progressLayer, fetchingLayer] + rangeLayers { l.removeAnimation(forKey: LoomLinearBar.widthKey) }
            scrubber.removeAnimation(forKey: LoomLinearBar.positionKey)
            containerWidth = c.width
        }
        container.place(c)
        container.round(geometry.radius)
        fetchingLayer.place(geometry.fetching(in: c, scale: scale))
        fetchingLayer.round(geometry.radius)
        if !geometry.options.ranges.isEmpty || !rangeLayers.isEmpty {
            let visible = geometry.visibleRanges(at: value)
            while rangeLayers.count > visible.count { rangeLayers.removeLast().removeFromSuperlayer() }
            while rangeLayers.count < visible.count {
                let l = LoomLinearBar.track()
                l.backgroundColor = fetchingColor
                container.insertSublayer(l, below: previewLayer)
                rangeLayers.append(l)
            }
            for (l, r) in zip(rangeLayers, visible) {
                l.place(geometry.frame(of: r, in: c, scale: scale))
                l.round(geometry.radius)
            }
        }
        if let preview = geometry.preview(at: value, in: c, scale: scale) {
            previewLayer.place(preview.frame)
            if previewLayer.isHidden != preview.hidden { previewLayer.isHidden = preview.hidden }
        } else if !previewLayer.isHidden {
            previewLayer.isHidden = true
        }
        progressLayer.round(geometry.progressRadius)
        let progressFrame = geometry.progress(at: value, in: c, scale: scale)
        let width = progressFrame.width
        let scrubberFrame = geometry.scrubber(size: scrubber.bounds.size, progressWidth: width, in: c, bounds: bounds, scale: scale)
        if let playback = state.playback, scrubbing == nil {
            laidContainer = c
            progressLayer.place(CGRect(x: 0, y: 0, width: c.width, height: geometry.height))
            if picture.isShown { scrubber.place(CGRect(origin: CGPoint(x: c.maxX - scrubber.bounds.width / 2, y: scrubberFrame.minY), size: scrubber.bounds.size)) }
            applyPlayback(playback, container: c)
            return
        }
        if run.source != nil {
            run = LoomLinearPlayback()
            progressLayer.removeAllAnimations()
            scrubber.removeAllAnimations()
        }
        let animated = animateFrom != nil
        let growing = tracks.width.resume(attached: progressLayer.animation(forKey: LoomLinearBar.widthKey) != nil)
        let fromWidth = growing ? (progressLayer.presentation()?.bounds.width ?? progressLayer.bounds.width) : progressLayer.bounds.width
        progressLayer.place(progressFrame)
        switch tracks.width.move(from: fromWidth, to: width, animated: animated, differs: LoomLinearTracks.differs) {
        case .keep: break
        case .drop: progressLayer.removeAnimation(forKey: LoomLinearBar.widthKey)
        case let .run(start):
            guard let curve else { break }
            progressLayer.add(curve.animation(keyPath: "bounds.size.width", from: NSNumber(value: Double(start)), to: NSNumber(value: Double(width))), forKey: LoomLinearBar.widthKey)
        }
        guard picture.isShown else { return }
        let moving = tracks.position.resume(attached: scrubber.animation(forKey: LoomLinearBar.positionKey) != nil)
        let fromOrigin = moving ? (scrubber.presentation()?.position ?? scrubber.position) : scrubber.position
        scrubber.place(scrubberFrame)
        switch tracks.position.move(from: fromOrigin, to: scrubber.position, animated: animated) {
        case .keep: break
        case .drop: scrubber.removeAnimation(forKey: LoomLinearBar.positionKey)
        case let .run(start):
            guard let curve else { break }
            scrubber.slide(from: start, curve: curve, key: LoomLinearBar.positionKey)
        }
    }

    private func runAttached(at t: Double) -> Bool {
        tracks.carry(run, at: t, hasScrubber: picture.isShown,
                     widthAttached: progressLayer.animation(forKey: LoomLinearBar.widthKey) != nil,
                     positionAttached: scrubber.animation(forKey: LoomLinearBar.positionKey) != nil)
    }

    private func applyPlayback(_ p: LoomLinearOptions.Playback, container c: CGRect) {
        let t = now()
        switch run.apply(p, at: t, width: c.width, scrubber: scrubber.appliedFrame, attached: runAttached(at: t)) {
        case .keep:
            return
        case .finish:
            if tracks.width.stop() { progressLayer.removeAnimation(forKey: LoomLinearBar.widthKey) }
            if tracks.position.stop() { scrubber.removeAnimation(forKey: LoomLinearBar.positionKey) }
        case let .start(p):
            play(p, on: progressLayer, "bounds.size.width", from: NSNumber(value: 0), to: NSNumber(value: Double(c.width)), key: LoomLinearBar.widthKey)
            tracks.width.start()
            if picture.isShown {
                let y = scrubber.frame.minY
                tracks.position.start()
                play(p, on: scrubber, "position", from: NSValue(point: CGPoint(x: c.minX - scrubber.bounds.width / 2, y: y)), to: NSValue(point: CGPoint(x: c.maxX - scrubber.bounds.width / 2, y: y)), key: LoomLinearBar.positionKey)
            }
        }
    }

    func revive() {
        guard run.isPlaying, let source = run.source else { return }
        applyPlayback(source, container: laidContainer)
    }

    private func play(_ p: LoomLinearOptions.Playback, on layer: LoomLinearLayer, _ keyPath: String, from: Any, to: Any, key: String) {
        layer.play(keyPath, from: from, to: to, duration: p.duration, begin: p.begin, offset: p.offset, speed: p.speed, key: key)
    }

    var isPlaying: Bool { run.isPlaying }
    var live: Bool { geometry.options.live }

    func scrub(_ f: CGFloat?, bounds: CGRect, scale: CGFloat) {
        scrubbing = f
        state.invalidate()
        progressLayer.removeAllAnimations()
        scrubber.removeAllAnimations()
        run = LoomLinearPlayback()
        layout(bounds: bounds, scale: scale)
    }
}
