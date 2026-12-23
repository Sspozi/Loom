import SpriteKit
import LoomCore

final class LoomSpriteView: SKView {
    private var observer: NSObjectProtocol?
    private var signature: Value = .null
    private var emitterNode: SKEmitterNode?
    private var fieldNode: SKFieldNode?
    private var origin = CGPoint(x: 0.5, y: 0.5)
    private var playback = LoomSpritePlayback()

    override init(frame: NSRect) {
        super.init(frame: frame)
        allowsTransparency = true
        ignoresSiblingOrder = true
        isPaused = true
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let o = observer { NotificationCenter.default.removeObserver(o) }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if let o = observer {
            NotificationCenter.default.removeObserver(o)
            observer = nil
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let w = window {
            observer = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: w, queue: .main) { [weak self] _ in
                self?.refreshPause()
            }
        }
        refreshPause()
    }

    func refreshPause() {
        let visible = window.map { $0.occlusionState.contains(.visible) } ?? false
        let paused = !visible || isHidden || bounds.isEmpty
        if isPaused != paused { isPaused = paused }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        scene?.size = newSize
        place()
        refreshPause()
    }

    func configure(_ e: Element, theme: LoomTheme, limits: LoomLimits, scale: CGFloat) {
        let v = e.style.particles
        let ramp = LoomSurfaceValues.field(v, "colors")?.asList ?? []
        let tint = LoomSurfaceValues.field(v, "color").flatMap { ColorRef($0) } ?? e.style.foreground
        let refs: [ColorRef?] = ramp.isEmpty ? [tint] : ramp.map { ColorRef($0) }
        let archived = e.style.image.hasSuffix(".sks")
        let colors = archived ? "" : String(describing: refs.map { theme.color($0, default: "white").components ?? [] })
        let signature: Value = .list([LoomSurfaceValues.unplaced(v), .string(e.style.image), .bool(theme.isDark), .string(colors)])
        if signature != self.signature {
            self.signature = signature
            build(e, theme: theme, limits: limits, scale: scale)
        }
        origin = CGPoint(x: LoomSurfaceValues.number(v, "x", default: 0.5), y: LoomSurfaceValues.number(v, "y", default: 0.5))
        place()
        guard let emitter = emitterNode,
              let change = playback.update(v, particleCount: emitter.numParticlesToEmit, archived: archived)
        else { return }
        if change.reset { emitter.resetSimulation() }
        emitter.particleBirthRate = change.birthRate
    }

    private func build(_ e: Element, theme: LoomTheme, limits: LoomLimits, scale: CGFloat) {
        emitterNode = nil
        fieldNode = nil
        playback = LoomSpritePlayback()
        let scene = SKScene(size: bounds.size)
        scene.backgroundColor = .clear
        scene.scaleMode = .resizeFill
        scene.anchorPoint = .zero
        guard let emitter = LoomSpriteView.emitter(e, theme: theme, limits: limits, scale: scale) else {
            presentScene(nil)
            return
        }
        emitterNode = emitter
        playback.birthRate = emitter.particleBirthRate
        emitter.targetNode = scene
        scene.addChild(emitter)
        if let field = LoomSpriteView.field(e.style.particles) {
            fieldNode = field
            field.categoryBitMask = 1
            emitter.fieldBitMask = 1
            scene.addChild(field)
        }
        presentScene(scene)
        refreshPause()
    }

    private func place() {
        let point = CGPoint(x: bounds.width * origin.x, y: bounds.height * (1 - origin.y))
        emitterNode?.position = point
        fieldNode?.position = point
    }

    static func emitter(_ e: Element, theme: LoomTheme, limits: LoomLimits, scale: CGFloat) -> SKEmitterNode? {
        let v = e.style.particles
        let name = e.style.image
        let node: SKEmitterNode
        if name.hasSuffix(".sks") {
            guard let n = SKEmitterNode(fileNamed: name) else { return nil }
            node = n
        } else {
            node = SKEmitterNode()
            func n(_ key: String, _ d: CGFloat) -> CGFloat { LoomSurfaceValues.number(v, key, default: d) }
            let size = n("size", 8)
            let imageName = LoomSurfaceValues.field(v, "image")?.text ?? name
            let image = imageName.isEmpty ? Renderer.dot(size: size, scale: scale) : (theme.images?(imageName) ?? ImageLayer.render(imageName, size: CGSize(width: size, height: size), color: LoomTheme.rgb(0xFFFFFF), scale: scale, weight: nil))
            if let image = image {
                let texture = SKTexture(cgImage: image)
                node.particleTexture = texture
                node.particleSize = CGSize(width: size, height: size)
            }
            node.particleBirthRate = n("birthRate", 10)
            node.particleLifetime = n("lifetime", 2)
            node.particleLifetimeRange = n("lifetimeRange", 0)
            node.particleSpeed = n("velocity", 40)
            node.particleSpeedRange = n("velocityRange", 0)
            node.emissionAngle = -n("direction", -90) * .pi / 180
            node.emissionAngleRange = n("emissionRange", 0) * .pi / 180
            node.particleRotationSpeed = n("spin", 0) * .pi / 180
            node.particleRotationRange = n("spinRange", 0) * .pi / 180
            node.particleScale = n("scale", 1)
            node.particleScaleRange = n("scaleRange", 0)
            node.particleScaleSpeed = n("scaleSpeed", 0)
            node.particleAlphaSpeed = n("alphaSpeed", 0)
            node.particleAlphaRange = n("alphaRange", 0)
            node.xAcceleration = n("xAcceleration", 0)
            node.yAcceleration = -n("yAcceleration", 0)
            node.particlePositionRange = CGVector(dx: n("rangeX", 0), dy: n("rangeY", 0))
            node.numParticlesToEmit = Int(max(0, min(n("count", 0), 1_000_000)))
            node.particleColorBlendFactor = 1
            node.particleBlendMode = LoomSurfaceValues.field(v, "renderMode")?.text == "additive" ? .add : .alpha
            let color = theme.color(LoomSurfaceValues.field(v, "color").flatMap { ColorRef($0) } ?? e.style.foreground, default: "white")
            node.particleColor = NSColor(cgColor: color) ?? .white
            let times = list(v, "times")
            if let colors = LoomSurfaceValues.field(v, "colors"), case let .list(items) = colors, !items.isEmpty {
                let values = items.map { NSColor(cgColor: theme.color(ColorRef($0), default: "white")) ?? .white }
                node.particleColorSequence = SKKeyframeSequence(keyframeValues: values, times: keyTimes(times, values.count))
            }
            let scales = list(v, "scales")
            if !scales.isEmpty { node.particleScaleSequence = SKKeyframeSequence(keyframeValues: scales.map { NSNumber(value: Double($0)) }, times: keyTimes(times, scales.count)) }
            let alphas = list(v, "alphas")
            if !alphas.isEmpty { node.particleAlphaSequence = SKKeyframeSequence(keyframeValues: alphas.map { NSNumber(value: Double($0)) }, times: keyTimes(times, alphas.count)) }
        }
        let live = node.particleBirthRate * max(node.particleLifetime, 0.01)
        if live > CGFloat(limits.particles) { node.particleBirthRate *= CGFloat(limits.particles) / live }
        if limits.particles < 1000 {
            let cap = Int(limits.particles) * 100
            if node.numParticlesToEmit == 0 || node.numParticlesToEmit > cap { node.numParticlesToEmit = cap }
        }
        return node
    }

    static func field(_ v: Value) -> SKFieldNode? {
        guard let plan = LoomSpriteFieldPlan(v) else { return nil }
        let node: SKFieldNode
        switch plan.kind {
        case .vortex: node = SKFieldNode.vortexField()
        case .noise: node = SKFieldNode.noiseField(withSmoothness: 0.5, animationSpeed: 1)
        case .turbulence: node = SKFieldNode.turbulenceField(withSmoothness: 0.5, animationSpeed: 1)
        case .radialGravity: node = SKFieldNode.radialGravityField()
        case .drag: node = SKFieldNode.dragField()
        case .gravity: node = SKFieldNode.linearGravityField(withVector: vector_float3(0, -9.8, 0))
        }
        node.strength = plan.strength
        return node
    }

    private static func list(_ v: Value, _ key: String) -> [CGFloat] {
        guard case let .list(items)? = LoomSurfaceValues.field(v, key) else { return [] }
        return items.map { CGFloat($0.asDouble ?? 0) }
    }

    private static func keyTimes(_ times: [CGFloat], _ count: Int) -> [NSNumber] {
        if times.count == count { return times.map { NSNumber(value: Double($0)) } }
        return (0..<count).map { NSNumber(value: count == 1 ? 0 : Double($0) / Double(count - 1)) }
    }
}

extension LoomView {
    func syncSprites() {
        guard !renderer.sprites.isEmpty || !spriteViews.isEmpty else { return }
        var live = Set<ObjectIdentifier>()
        var views: [ObjectIdentifier: LoomSpriteView] = [:]
        swap(&views, &spriteViews)
        defer { swap(&views, &spriteViews) }
        let sprites = renderer.sprites
        for (id, e) in sprites {
            guard let rect = renderer.layerFrameInRoot(e), !e.style.hidden else { continue }
            live.insert(id)
            let view: LoomSpriteView
            if let existing = views[id] {
                view = existing
            } else {
                view = LoomSpriteView(frame: rect)
                views[id] = view
                addSubview(view)
            }
            if view.frame != rect { view.frame = rect }
            view.configure(e, theme: renderer.theme, limits: renderer.limits, scale: renderer.scale)
        }
        for (id, view) in views where !live.contains(id) {
            view.presentScene(nil)
            view.removeFromSuperview()
            views[id] = nil
        }
    }
}
