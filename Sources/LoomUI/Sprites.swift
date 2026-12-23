import SpriteKit
import LoomCore

final class LoomSpriteView: SKView {
    private var observer: NSObjectProtocol?
    private var look: SpriteLook?
    private var emitterNode: SKEmitterNode?
    private var fieldNode: SKFieldNode?
    private var origin = SpritePlace()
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
        let particles = SpriteParticles(e.style.particles, image: e.style.image, foreground: e.style.foreground)
        let look = SpriteLook(options: LoomSurfaceValues.unplaced(e.style.particles), image: e.style.image, isDark: theme.isDark,
                              colors: particles.shownColors.map { theme.color($0, default: "white").components ?? [] })
        if look != self.look {
            self.look = look
            build(particles, theme: theme, limits: limits, scale: scale)
        }
        origin = particles.place
        place()
        guard let emitter = emitterNode,
              let change = playback.update(particles.options, particleCount: emitter.numParticlesToEmit, archived: particles.isFile)
        else { return }
        if change.reset { emitter.resetSimulation() }
        emitter.particleBirthRate = change.birthRate
    }

    private func build(_ particles: SpriteParticles, theme: LoomTheme, limits: LoomLimits, scale: CGFloat) {
        emitterNode = nil
        fieldNode = nil
        playback = LoomSpritePlayback()
        let scene = SKScene(size: bounds.size)
        scene.backgroundColor = .clear
        scene.scaleMode = .resizeFill
        scene.anchorPoint = .zero
        guard let emitter = LoomSpriteView.emitter(particles, theme: theme, limits: limits, scale: scale) else {
            presentScene(nil)
            return
        }
        emitterNode = emitter
        playback.birthRate = emitter.particleBirthRate
        emitter.targetNode = scene
        scene.addChild(emitter)
        if let field = LoomSpriteView.field(particles.options) {
            fieldNode = field
            field.categoryBitMask = 1
            emitter.fieldBitMask = 1
            scene.addChild(field)
        }
        presentScene(scene)
        refreshPause()
    }

    private func place() {
        let point = origin.position(in: bounds.size)
        emitterNode?.position = point
        fieldNode?.position = point
    }

    static func emitter(_ particles: SpriteParticles, theme: LoomTheme, limits: LoomLimits, scale: CGFloat) -> SKEmitterNode? {
        guard let node = particles.isFile ? SKEmitterNode(fileNamed: particles.image) : drawn(particles, theme: theme, scale: scale) else { return nil }
        let limit = SpriteLimit(particles: limits.particles)
        node.particleBirthRate = limit.birthRate(node.particleBirthRate, lifetime: node.particleLifetime)
        node.numParticlesToEmit = limit.count(node.numParticlesToEmit)
        return node
    }

    private static func drawn(_ particles: SpriteParticles, theme: LoomTheme, scale: CGFloat) -> SKEmitterNode {
        let node = SKEmitterNode(), emission = particles.emission, side = particles.textureSize, name = particles.texture
        let size = CGSize(width: side, height: side)
        let image = name.isEmpty ? Renderer.dot(size: side, scale: scale) : (theme.images?(name) ?? ImageLayer.render(name, size: size, color: LoomTheme.rgb(0xFFFFFF), scale: scale, weight: nil))
        if let image {
            node.particleTexture = SKTexture(cgImage: image)
            node.particleSize = size
        }
        node.particleBirthRate = emission.birthRate
        node.particleLifetime = emission.lifetime
        node.particleLifetimeRange = emission.lifetimeRange
        node.particleSpeed = emission.speed
        node.particleSpeedRange = emission.speedRange
        node.emissionAngle = emission.angle
        node.emissionAngleRange = emission.angleRange
        node.particleRotationSpeed = emission.spin
        node.particleRotationRange = emission.spinRange
        node.particleScale = emission.scale
        node.particleScaleRange = emission.scaleRange
        node.particleScaleSpeed = emission.scaleSpeed
        node.particleAlphaSpeed = emission.alphaSpeed
        node.particleAlphaRange = emission.alphaRange
        node.xAcceleration = emission.acceleration.x
        node.yAcceleration = emission.acceleration.y
        node.particlePositionRange = CGVector(dx: emission.spread.width, dy: emission.spread.height)
        node.numParticlesToEmit = emission.count
        node.particleColorBlendFactor = 1
        node.particleBlendMode = particles.isAdditive ? .add : .alpha
        let color = { (ref: ColorRef?) in NSColor(cgColor: theme.color(ref, default: "white")) ?? .white }
        node.particleColor = color(particles.tint)
        let ramp = particles.ramp
        if !ramp.isEmpty { node.particleColorSequence = sequence(ramp.map(color), particles.times(ramp.count)) }
        node.particleScaleSequence = particles.scales.map { sequence($0.values.map { NSNumber(value: $0) }, $0.times) }
        node.particleAlphaSequence = particles.alphas.map { sequence($0.values.map { NSNumber(value: $0) }, $0.times) }
        return node
    }

    private static func sequence(_ values: [Any], _ times: [Double]) -> SKKeyframeSequence {
        SKKeyframeSequence(keyframeValues: values, times: times.map { NSNumber(value: $0) })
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
