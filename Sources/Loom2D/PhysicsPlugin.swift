import Foundation
import LoomCore
import LoomDeformables
import LoomSIMD
import LoomUI

public enum Loom2D {
    private static var installed = false

    public static func install() {
        guard !installed else { return }
        installed = true
        LoomPlugins.register { view, document in
            LoomPhysicsPlugin.applies(to: document) ? LoomPhysicsPlugin(view: view) : nil
        }
        for f in LoomStandardLibrary.p2d.functions {
            let name = f.name
            switch f.kind {
            case .action:
                LoomStandardLibrary.pluginActions[name] = { args, call in
                    guard let view = call.origin as? LoomView, let p = view.plugin(LoomPhysicsPlugin.self) else { return }
                    p.perform(name, args)
                }
            case .pure:
                LoomStandardLibrary.scopedPluginQueries[name] = { args, origin in
                    (origin as? LoomView)?.plugin(LoomPhysicsPlugin.self)?.query(name, args) ?? .null
                }
            case .source:
                LoomStandardLibrary.pluginSources[name] = { args, call, emit in
                    guard let view = call.origin as? LoomView, let p = view.plugin(LoomPhysicsPlugin.self) else { return {} }
                    return p.watch(name, args, emit)
                }
            case .async:
                break
            }
        }
    }

    public static let maxBodies: [LoomTrust: Int] = [.untrusted: 200, .user: 1000, .app: 4000]
    public static let maxParticles: [LoomTrust: Int] = [.untrusted: 300, .user: 2000, .app: 6000]
    public static let maxTicksPerSecond: [LoomTrust: Double] = [.untrusted: 15, .user: 30, .app: 60]
    public static let minReadBackMs: [LoomTrust: Double] = [.untrusted: 100, .user: 16, .app: 0]
    public static let maxJointsPerWorld: [LoomTrust: Int] = [.untrusted: 100, .user: 1000, .app: 4000]
    public static var forceLayerParticles = false
}

public struct LoomPhysicsStats {
    public var bodies = 0
    public var awake = 0
    public var frames = 0
    public var steps = 0
    public var lastFrameMs: Double = 0
    public var maxFrameMs: Double = 0
    public var totalFrameMs: Double = 0
    public var running = false
    public var paused = false
    public var particles = 0
    public var metalParticles = false
    public var joints = 0
    public var ticks = 0
    public var readBacks = 0
    public var drawableWaitMs: Double = 0
    public var runs = 0
    public var refusedRuns = 0
    public var runSeconds: Double = 0
    public var frozen = false
    public var continuous = false
    public var pause = ""
    public var cpuMillisecondsLastSecond: Double = 0
    public var movingBodies = 0
    public var refusedBodies = 0
    public var worlds = 1
}

public final class LoomPhysicsPlugin: LoomViewPlugin {
    struct Config: Equatable {
        var scale: Float = 50
        var gravity = V2(0, 1500)
        var bounds = true
        var paused = false
        var pauseAnimations = false
        var substeps = 4
        var hz: Float = 120
        var displayHz: Double = 0
        var seed: UInt64 = 1
        var maxBodies = 4000
        var inertia: Float = 0
        var continuous = false
    }

    enum ContinuousPause: String {
        case idle, cpu, focus
    }

    struct ContinuousRun {
        var active = false
        var seenActions: UInt64 = 0
        var idleSeconds: Double = 0
        var windowSeconds: Double = 0
        var windowMilliseconds: Double = 0
        var overSeconds = 0
        var paused: ContinuousPause?
        var pausedActions: UInt64 = 0
    }

    struct Steering {
        var target: V2
        var speed: Float
        var acceleration: Float
    }

    struct Body {
        var id: Int32
        unowned let element: Element
        var spec: Value
        var size: CGSize
        var layoutCenter: CGPoint
        var layoutStart = CGPoint.zero
        var dynamic: Bool
        var drag: Bool
        var shown: Bool
        var joint: Value = .null
        var jointsBuilt = true
        var plain = true
        var drive: Drive?
        var category: UInt32 = 1
        var mask: UInt32 = .max
        var gravityScale: Float = 1
        var breakImpulse: Float = 0
        var awakeLast = true
        var brokenJoints: Set<Int> = []
        var steering: Steering?
        var facing: Float = 1
        var walking = false
    }

    struct Drive {
        var destination: V2
        var steps: Int
    }

    struct BoundedRun {
        var active = false
        var seconds: Double = 0
        var frames = 0
        var steps = 0
        var milliseconds: Double = 0
        var slowFrames = 0
    }

    struct JointRecord {
        var owner: Int32
        var target: Int32
        var anchorId: String
        var follows: Bool
        var origin: V2
        var joints: [Int32]
        var links: [Int32] = []
        var linkHalf: Float = 0
        var rope: LoomRopeShape?
        var localA: V2 = .zero
        var base: V2 = .zero
        var breakImpulse: Float = 0
        var coupling: P2Coupling?
        var slot: Int = 0
        var count: Int { joints.count + (coupling == nil ? 0 : 1) }
    }

    struct LetterHost {
        unowned let element: Element
        var origin: CGPoint
    }

    struct LetterSet {
        unowned let element: Element
        let letters: LoomLetters
        var ids: [Int32]
        var joints: [Int32]
        var rest: [CGPoint]
        var origin: CGPoint
        var started: Double
        var spring: LetterSpring
        var snap: [(dx: CGFloat, dy: CGFloat, angle: CGFloat)]?
        var snapStart: Double = 0
    }

    static let letterCategory: UInt32 = 0x2000_0000
    static let letterSnapSeconds = 0.12
    static let letterTimeout = 6.0
    static let letterCatchBand: CGFloat = 1

    struct LetterSpring {
        var hertz: Float
        var damping: Float
        var catchAfter: Double
        var gravityScale: Float
    }

    struct Watcher {
        var name: String
        var id: String
        var everyMs: Double
        var last: Double
        var emit: (Value) -> Void
    }

    public static func applies(to document: Document) -> Bool {
        document.nodes.contains { n in n.props.contains { $0.key == .physics || $0.key == .game } }
    }


    weak var view: LoomView?
    public let world = P2World()
    var config = Config()
    var configValue: Value = .null
    public internal(set) weak var container: Element?
    var containerSize = CGSize.zero
    var boundsBody: Int32 = -1
    var bodies: [Body] = []
    var index: [ObjectIdentifier: Int] = [:]
    var byBody: [Int32: Int] = [:]
    var deformables: [P2Deformable] = []
    var deformableTime = 0.0
    var grabbedDeformable: (model: P2Deformable, offset: SIMD3<Float>)?
    var fields: [LoomPhysicsField] = []
    var eventPairs: [(UInt32, UInt32)] = []
    var brokenBodies: [ObjectIdentifier: Value] = [:]
    var pendingPhysicsNotes: [(String, [Value])] = []
    var stopFrames: (() -> Void)?
    var stopChunkFrames: (() -> Void)?
    var accumulator: Double = 0
    var mouseJoint: Int32 = -1
    var pressed: (element: Element, start: CGPoint, moved: Bool)?
    var rng: UInt64 = 1
    var handlers: Set<String> = []
    var wasAwake = false
    var slowFrames = 0
    var particles: P2Particles?
    var particleRenderer: P2ParticleRenderer?
    var records: [JointRecord] = []
    var pendingJoints = false
    var hasBreakableJoints = false
    var hasBreakableBodies = false
    var hasCouplings = false
    var usesJoints = false
    var anchors: [String: CGPoint] = [:]
    var watchers: [Int: Watcher] = [:]
    private var watcherOrder: [Int] = []
    var nextWatcher = 0
    var ticking = false
    var clock: Double = 0
    var lastTick: Double = 0
    var driveCount = 0
    var arrivals: [String] = []
    var movesHostedViews = false
    var scrollOffsets: [ObjectIdentifier: CGPoint] = [:]
    var dragSamples: (CGPoint, Double, CGPoint, Double)?
    var keysDown: Set<UInt16> = []
    var heldKeyNames: [UInt16: String] = [:]
    var letterHosts: [ObjectIdentifier: LetterHost] = [:]
    var letterSets: [LetterSet] = []
    let game = LoomGame2D()
    var run = BoundedRun()
    var live = ContinuousRun()
    var focusObservers: [NSObjectProtocol] = []
    @_spi(Benchmark) public var isFocused: (LoomView) -> Bool = LoomPhysicsPlugin.focused
    var movingCount = 0
    var steerCount = 0
    weak var owner: LoomPhysicsPlugin?
    var secondaries: [LoomPhysicsPlugin] = []
    var assigned: Element?
    var containerOrder: [ObjectIdentifier] = []
    weak var pressedWorld: LoomPhysicsPlugin?
    var runGate = LoomUserActionGate(runsPerAction: 1)
    var pointerActions: UInt64 = 0
    var appliedBudget: LoomEffectBudget?
    static let frameBudgetMs: [LoomTrust: Double] = [.untrusted: 4, .user: 8, .app: 12]
    static let slowFramesToPause = 30
    public private(set) var stats = LoomPhysicsStats()
    public var onFrame: ((LoomPhysicsStats) -> Void)?
    static let maxStepsPerFrame = 4
    static let maxEventsPerFrame = 16

    init(view: LoomView) {
        self.view = view
        handlers = Set(view.runtime.document.handlers.map { $0.name })
        ticking = handlers.contains("tick")
        usesJoints = view.runtime.document.nodes.contains { n in n.props.contains { $0.key == .joint } }
        usesBodies = view.runtime.document.nodes.contains { n in n.props.contains { $0.key == .body } }
        usesGame = view.runtime.document.nodes.contains { n in n.props.contains { $0.key == .game } }
        usesCamera = view.runtime.document.nodes.contains { n in
            n.props.contains { p in
                guard p.key == .physics else { return false }
                if case let .constant(.record(r)) = p.value { return r["camera"] != nil }
                return p.value != .constant(.null)
            }
        }
        world.def.enableSleep = true
    }

    convenience init(view: LoomView, owner: LoomPhysicsPlugin) {
        self.init(view: view)
        self.owner = owner
        isFocused = owner.isFocused
        uptimeNanoseconds = owner.uptimeNanoseconds
    }

    let usesBodies: Bool
    let usesGame: Bool
    let usesCamera: Bool
    public var needs: LoomPluginNeeds { usesBodies || usesCamera ? [.transforms, .hitMapping] : [] }
    public var transformOrder: Int { 100 }
    public var ownsPose: Bool { true }

    public func detach(_ view: LoomView) {
        for s in secondaries {
            s.detach(view)
            s.removeAll()
        }
        secondaries.removeAll()
        if config.pauseAnimations { view.loomPauseAnimationsWhenHidden(in: nil) }
        stopFrames?()
        stopFrames = nil
        endChunkFrames()
        dropFocusObservers()
        endAllLetters()
        releaseParticles()
        for r in records { r.rope?.remove() }
        while !deformables.isEmpty { removeDeformable(deformables.count - 1) }
    }

    deinit {
        stopFrames?()
        stopChunkFrames?()
        focusObservers.forEach { NotificationCenter.default.removeObserver($0) }
        for set in letterSets { set.letters.end() }
    }

    // MARK: sync with the element tree

    var worlds: [LoomPhysicsPlugin] {
        if let owner { return owner.worlds }
        return secondaries.isEmpty ? [self] : [self] + secondaries
    }

    var orderedWorlds: [LoomPhysicsPlugin] {
        let all = worlds
        guard all.count > 1 else { return all }
        let order = (owner ?? self).containerOrder
        func rank(_ w: LoomPhysicsPlugin) -> Int {
            guard let c = w.container else { return Int.max }
            return order.firstIndex(of: ObjectIdentifier(c)) ?? Int.max
        }
        return all.sorted { rank($0) < rank($1) }
    }

    func physicsContainers(_ root: Element, limit: Int) -> [Element] {
        if root.style.physics != .null { return [root] }
        var found: [Element] = []
        func visit(_ e: Element) {
            for child in e.children {
                guard found.count < limit else { return }
                if child.style.physics != .null { found.append(child) } else if child.kind != .scene3D { visit(child) }
            }
        }
        visit(root)
        return found
    }

    func assignContainers(_ found: [Element], _ view: LoomView) {
        var free = found
        for w in [self] + secondaries {
            if let c = w.container, c.style.physics != .null, let k = free.firstIndex(where: { $0 === c }) {
                w.assigned = c
                free.remove(at: k)
            } else {
                w.assigned = nil
            }
        }
        if assigned == nil, !free.isEmpty { assigned = free.removeFirst() }
        for w in secondaries where w.assigned == nil && !free.isEmpty { w.assigned = free.removeFirst() }
        for c in free {
            let w = LoomPhysicsPlugin(view: view, owner: self)
            w.assigned = c
            secondaries.append(w)
        }
        for w in secondaries where w.assigned == nil {
            w.detach(view)
            w.removeAll()
        }
        secondaries.removeAll { $0.assigned == nil }
        containerOrder = found.map(ObjectIdentifier.init)
        stats.worlds = 1 + secondaries.count
    }

    public func didRender(_ view: LoomView) {
        guard owner == nil, let root = view.runtime.root else { return }
        assignContainers(physicsContainers(root, limit: view.effectBudget?.containers ?? 16), view)
        let others = Set(secondaries.compactMap { $0.assigned.map(ObjectIdentifier.init) })
        render(view, root: root, found: assigned, sprites: usesGame ? (root, others) : nil)
        for w in secondaries {
            w.render(view, root: root, found: w.assigned, sprites: w.usesGame ? w.assigned.map { ($0, []) } : nil)
        }
    }

    func render(_ view: LoomView, root: Element, found: Element?, sprites: (Element, Set<ObjectIdentifier>)?) {
        if let (from, skipping) = sprites { syncSprites(from, skipping: skipping) }
        guard let c = found else {
            if config.pauseAnimations { view.loomPauseAnimationsWhenHidden(in: nil) }
            removeAll()
            if !game.sprites.isEmpty { startIfNeeded() }
            return
        }
        container = c
        if c.style.physics != configValue || appliedBudget != view.effectBudget {
            let pausedAnimations = config.pauseAnimations
            applyConfig(c.style.physics, trust: view.trust)
            if pausedAnimations && !config.pauseAnimations { view.loomPauseAnimationsWhenHidden(in: nil) }
        }
        if config.continuous, live.paused != nil, stopFrames == nil, !config.paused { startIfNeeded() }
        if config.pauseAnimations { view.loomPauseAnimationsWhenHidden(in: c.renderObject as? LoomPluginLayer) }
        movesHostedViews = view.pluginHasHostedViews(in: c)
        if c.frame.size != containerSize {
            containerSize = c.frame.size
            resizeCamera()
            wakeDeformables()
            rebuildBounds()
        }
        var seen = Set<ObjectIdentifier>(minimumCapacity: bodies.count)
        var tilemapSeen = Set<ObjectIdentifier>()
        var deformableSeen = Set<ObjectIdentifier>()
        var brokenSeen: [ObjectIdentifier: Value] = [:]
        var changed = false
        let collect = usesJoints
        if collect { anchors.removeAll(keepingCapacity: true) }
        if !letterHosts.isEmpty { letterHosts.removeAll(keepingCapacity: true) }
        func walk(_ e: Element, _ origin: CGPoint) {
            for child in e.children {
                let o = CGPoint(x: origin.x + child.frame.minX, y: origin.y + child.frame.minY)
                if usesGame, !child.style.hidden, child.style.body == .null, case let .record(g) = child.style.game, g["kind"]?.asString == "tilemap" {
                    if syncTilemap(child, origin: o) { tilemapSeen.insert(ObjectIdentifier(child)) }
                    continue
                }
                if child.style.body != .null {
                    guard !child.style.hidden, case let .record(spec) = child.style.body else { continue }
                    let key = ObjectIdentifier(child)
                    let existing = index[key]
                    if let i = existing, bodies[i].spec == child.style.body, bodies[i].size == child.frame.size {
                        updateBody(at: i, element: child, origin: origin)
                    } else {
                        if LoomPhysicsPlugin.isLetters(child.style.body) {
                            letterHosts[key] = LetterHost(element: child, origin: CGPoint(x: o.x + child.style.offsetX, y: o.y + child.style.offsetY))
                            continue
                        }
                        if let type = spec["type"]?.asString, let kind = ParticleKind(rawValue: type) {
                            if syncDeformable(child, origin: origin, kind: kind, spec: spec) { changed = true }
                            deformableSeen.insert(key)
                            continue
                        }
                        if brokenBodies[key] == child.style.body {
                            brokenSeen[key] = child.style.body
                            hideBrokenBody(child)
                            continue
                        }
                        if let i = existing { remove(at: i) }
                        guard addBody(child, origin: origin, spec: spec) else { continue }
                        changed = true
                    }
                    seen.insert(key)
                } else {
                    if collect, !child.style.id.isEmpty { anchors[child.style.id] = CGPoint(x: o.x + child.frame.width / 2 + child.style.offsetX, y: o.y + child.frame.height / 2 + child.style.offsetY) }
                    walk(child, o)
                }
            }
        }
        walk(c, .zero)
        if !game.tilemaps.isEmpty || !tilemapSeen.isEmpty { pruneTilemaps(tilemapSeen) }
        if !deformables.isEmpty {
            for i in deformables.indices.reversed() {
                guard let e = deformables[i].element, deformableSeen.contains(ObjectIdentifier(e)) else { removeDeformable(i); continue }
            }
            LoomLayerTransaction.begin(animated: false)
            renderDeformables(alpha: 1)
            LoomLayerTransaction.commit()
        }
        brokenBodies = brokenSeen
        if seen.count != bodies.count {
            var i = bodies.count - 1
            while i >= 0 {
                if !seen.contains(ObjectIdentifier(bodies[i].element)) { remove(at: i); changed = true }
                i -= 1
            }
        }
        if usesJoints && (changed || pendingJoints || !records.isEmpty) {
            if syncJoints() { changed = true }
        }
        if !letterSets.isEmpty { syncLetters() }
        if changed || ((ticking || game.wantsClock) && stopFrames == nil) { startIfNeeded() }
        if game.camera != nil && stopFrames == nil {
            LoomLayerTransaction.begin(animated: false)
            applyCamera(1)
            cullTilemaps()
            LoomLayerTransaction.commit()
        }
    }

    func syncSprites(_ root: Element, skipping: Set<ObjectIdentifier> = []) {
        var seen = Set<ObjectIdentifier>()
        func visit(_ e: Element) {
            guard skipping.isEmpty || !skipping.contains(ObjectIdentifier(e)) else { return }
            if !e.style.hidden, case let .record(g) = e.style.game, g["kind"]?.asString == "sprite", syncSprite(e) { seen.insert(ObjectIdentifier(e)) }
            for c in e.children { visit(c) }
        }
        visit(root)
        pruneSprites(seen)
    }

    func isAttached(_ e: Element, _ root: Element) -> Bool {
        var p: Element? = e
        while let x = p, x !== root { p = x.parent }
        return p != nil
    }

    func applyConfig(_ v: Value, trust: LoomTrust) {
        configValue = v
        if appliedBudget != view?.effectBudget {
            appliedBudget = view?.effectBudget
            stop()
            run = BoundedRun()
            live = ContinuousRun()
            if appliedBudget != nil { removeAll() }
        }
        var c = Config()
        fields = []
        eventPairs = []
        if case let .record(r) = v {
            fields = LoomPhysicsField.parse(r["fields"], dimensions: 2)
            eventPairs = LoomPhysicsMaterial.pairs(r["eventPairs"])
            if let s = r["scale"]?.asDouble, s.isFinite, s >= 1, s <= 1000 { c.scale = Float(s) }
            if let g = r["gravity"]?.asList, g.count == 2 {
                c.gravity = V2(clamp(g[0], c.gravity.x, -1e6...1e6), clamp(g[1], c.gravity.y, -1e6...1e6))
            }
            if let b = r["bounds"] { c.bounds = b.isTruthy }
            if let p = r["paused"] { c.paused = p.isTruthy }
            if let p = r["pauseAnimations"] { c.pauseAnimations = p.isTruthy }
            if let s = r["substeps"]?.asDouble, s.isFinite { c.substeps = Int(max(1, min(8, s))) }
            if let h = r["hz"]?.asDouble, h.isFinite {
                c.displayHz = max(30, min(240, h))
                c.hz = Float(c.displayHz)
            }
            if let s = r["seed"]?.asDouble, s.isFinite { c.seed = UInt64(max(1, min(abs(s), 9_007_199_254_740_991))) }
            if let m = r["maxBodies"]?.asDouble, m.isFinite { c.maxBodies = Int(max(0, min(4000, m))) }
            if let k = r["inertia"]?.asDouble, k.isFinite { c.inertia = Float(max(0, min(1, k))) }
            c.continuous = r["continuous"]?.isTruthy ?? false
        }
        c.maxBodies = min(c.maxBodies, Loom2D.maxBodies[trust] ?? 200)
        if let budget = view?.effectBudget {
            c.maxBodies = min(c.maxBodies, budget.bodies)
            if c.continuous, let game = budget.continuous {
                c.maxBodies = min(c.maxBodies, game.bodies)
                c.displayHz = c.displayHz > 0 ? min(c.displayHz, game.framesPerSecond) : game.framesPerSecond
                c.hz = min(c.hz, Float(game.stepHz))
            } else {
                c.continuous = false
                c.displayHz = c.displayHz > 0 ? min(c.displayHz, budget.framesPerSecond) : budget.framesPerSecond
                c.hz = min(c.hz, Float(budget.stepHz))
            }
            c.substeps = min(c.substeps, 4)
        } else {
            c.continuous = false
        }
        if c.continuous != config.continuous {
            stop()
            live = ContinuousRun()
            run = BoundedRun()
        }
        stats.continuous = c.continuous
        let rescale = c.scale != config.scale
        if c.displayHz != config.displayHz { stop() }
        let oldWorld = game.worldSize
        let oldBounds = config.bounds
        config = c
        if case let .record(r) = v { applyGameConfig(r) } else { applyGameConfig(nil) }
        if (oldWorld != game.worldSize || oldBounds != c.bounds) && containerSize != .zero { rebuildBounds() }
        rng = c.seed
        world.gravity = c.gravity / c.scale
        if rescale {
            for i in game.tilemaps.indices {
                game.tilemaps[i].spec = .null
                game.tilemaps[i].scale = 0
            }
            rebuildAll()
        }
        for b in bodies where b.dynamic { world.wake(b.id) }
        wakeDeformables()
        if !c.paused {
            startIfNeeded()
        } else {
            endAllLetters()
            stop()
        }
    }

    func rebuildBounds() {
        if boundsBody >= 0 { world.destroyBody(boundsBody); boundsBody = -1 }
        let size = boundsSize
        guard config.bounds, size.width > 0, size.height > 0 else { return }
        let s = config.scale
        let w = Float(size.width) / s, h = Float(size.height) / s
        let t: Float = 2
        let b = world.createBody(P2BodyDef(type: .static))
        world.addShape(b, .box(halfWidth: w / 2 + t, halfHeight: t / 2, center: V2(w / 2, h + t / 2), angle: 0, radius: 0))
        world.addShape(b, .box(halfWidth: w / 2 + t, halfHeight: t / 2, center: V2(w / 2, -t / 2), angle: 0, radius: 0))
        world.addShape(b, .box(halfWidth: t / 2, halfHeight: h / 2 + t, center: V2(-t / 2, h / 2), angle: 0, radius: 0))
        world.addShape(b, .box(halfWidth: t / 2, halfHeight: h / 2 + t, center: V2(w + t / 2, h / 2), angle: 0, radius: 0))
        boundsBody = b
        for b in bodies where b.dynamic { world.wake(b.id) }
        startIfNeeded()
    }

    func recordAdmissionFailure(_ name: String, _ reason: String) {
        #if DEBUG || LOOM_DIAGNOSTICS
        view?.runtime.diagnostics?.record("invalid input", name, value: .string(reason))
        #endif
    }

    func center(of e: Element, origin: CGPoint) -> (layout: CGPoint, start: CGPoint) {
        let layout = CGPoint(x: origin.x + e.frame.midX, y: origin.y + e.frame.midY)
        return (layout, CGPoint(x: layout.x + e.style.offsetX, y: layout.y + e.style.offsetY))
    }

    private func updateBody(at i: Int, element e: Element, origin: CGPoint) {
        let (layout, start) = center(of: e, origin: origin)
        if bodies[i].joint != e.style.joint {
            dropJoints(owner: bodies[i].id)
            bodies[i].joint = e.style.joint
            bodies[i].brokenJoints.removeAll()
            bodies[i].jointsBuilt = e.style.joint == .null
            if !bodies[i].jointsBuilt { pendingJoints = true }
        }
        if bodies[i].layoutCenter != layout, bodies[i].joint != .null { followLayout(bodies[i].id, start) }
        bodies[i].layoutCenter = layout
        let type = world.bodyType(bodies[i].id)
        let p = V2(Float(start.x), Float(start.y)) / config.scale
        let moved = type == .static ? world.position(bodies[i].id) != p : type == .kinematic && bodies[i].layoutStart != start && game.controllerIndex(bodies[i].id) == nil
        bodies[i].layoutStart = start
        guard moved else { return }
        world.setTransform(bodies[i].id, position: p, angle: world.angle(bodies[i].id))
        wakeDeformables()
        LoomLayerTransaction.begin(animated: false)
        view?.refreshTransform(e)
        LoomLayerTransaction.commit()
        startIfNeeded()
    }

    private func addBody(_ e: Element, origin: CGPoint, spec r: LoomRecord) -> Bool {
        guard bodies.count < config.maxBodies, e.frame.width > 0, e.frame.height > 0 else { return false }
        let key = ObjectIdentifier(e)
        let (layout, start) = center(of: e, origin: origin)
        let s = config.scale
        let typeName = r["type"]?.asString ?? "dynamic"
        let platformer = typeName == "platformer"
        let type: P2BodyType = ["static", "sensor"].contains(typeName) ? .static : (typeName == "kinematic" || platformer ? .kinematic : .dynamic)
        guard admitsBody(moving: type != .static) else {
            stats.refusedBodies += 1
            return false
        }
        var d = P2BodyDef(type: type, position: V2(Float(start.x), Float(start.y)) / s, angle: Float(e.style.rotation) * .pi / 180)
        d.bullet = r["bullet"]?.isTruthy ?? false
        d.fixedRotation = platformer || (r["fixedRotation"]?.isTruthy ?? false)
        d.linearDamping = clamp(r["linearDamping"], 0, 0...1000)
        d.angularDamping = clamp(r["angularDamping"], 0.05, 0...1000)
        d.gravityScale = clamp(r["gravityScale"], 1, -100...100)
        if let v = r["velocity"]?.asList, v.count == 2 { d.linearVelocity = V2(clamp(v[0], 0, -20_000...20_000), clamp(v[1], 0, -20_000...20_000)) / s }
        d.angularVelocity = clamp(r["spin"], 0, -7200...7200) * .pi / 180
        let id = world.createBody(d)
        guard id >= 0 else {
            recordAdmissionFailure("Physics body", world.lastAdmissionError ?? "Invalid body")
            return false
        }
        var sd = P2ShapeDef()
        let material = LoomPhysicsMaterial(r["material"]?.asString)
        sd.density = clamp(r["density"], material.density, 0.001...1000)
        sd.friction = clamp(r["friction"], material.friction, 0...10)
        sd.restitution = clamp(r["restitution"], material.restitution, 0...1.5)
        sd.sensor = typeName == "sensor" || r["sensor"]?.isTruthy == true
        sd.oneWay = type == .static && r["oneWay"]?.isTruthy == true
        sd.categoryBits = game.bits(r["layer"]) ?? LoomPhysicsMaterial.bits(r["category"], default: 1)
        sd.maskBits = game.bits(r["collidesWith"]) ?? LoomPhysicsMaterial.bits(r["mask"], default: .max)
        sd.events = r["events"]?.isTruthy ?? true
        sd.rollingResistance = clamp(r["rolling"], 0, 0...10)
        if let collide = r["collide"], !collide.isTruthy { sd.categoryBits = 0x4000_0000; sd.maskBits = 0 }
        let shape = world.addShape(id, platformer ? .box(halfWidth: Float(e.frame.width) / (2 * s), halfHeight: Float(e.frame.height) / (2 * s), center: .zero, angle: 0, radius: 0) : geometry(e, r), sd)
        guard shape >= 0 else {
            world.destroyBody(id)
            recordAdmissionFailure("Physics body", world.lastAdmissionError ?? "Invalid shape")
            return false
        }
        if platformer { addController(body: id, element: e, spec: r, size: e.frame.size) }
        let i = bodies.count
        bodies.append(Body(id: id, element: e, spec: e.style.body, size: e.frame.size, layoutCenter: layout, layoutStart: start, dynamic: type != .static, drag: r["drag"]?.isTruthy ?? false, shown: false, joint: e.style.joint, jointsBuilt: e.style.joint == .null, plain: !(view?.hasLocalTransform(e) ?? false),
                           category: sd.categoryBits, mask: sd.maskBits, gravityScale: d.gravityScale,
                           breakImpulse: clamp(r["breakImpulse"], typeName == "breakable" ? 1 : 0, 0...1_000_000),
                           awakeLast: world.isAwake(id)))
        hasBreakableBodies = hasBreakableBodies || bodies[i].breakImpulse > 0
        if type != .static { movingCount += 1 }
        stats.movingBodies = movingCount
        if e.style.joint != .null { pendingJoints = true }
        index[key] = i
        byBody[id] = i
        if let l = e.renderObject as? LoomPluginLayer, l.opacity == 0 { l.opacity = Float(e.style.opacity) }
        return true
    }

    func clamp(_ v: Value?, _ fallback: Float, _ range: ClosedRange<Float>) -> Float {
        guard let d = v?.asDouble, d.isFinite else { return fallback }
        return min(max(Float(d), range.lowerBound), range.upperBound)
    }

    func geometry(_ e: Element, _ r: LoomRecord) -> P2Geometry {
        let s = config.scale
        let w = Float(e.frame.width) / s, h = Float(e.frame.height) / s
        let shape = r["shape"]?.asString ?? (e.kind == .circle ? "circle" : (e.style.cornerRadius > 0 ? "rounded" : "box"))
        switch shape {
        case "circle":
            let radius = r["radius"]?.asDouble.map { Float($0) / s } ?? min(w, h) / 2
            return .circle(center: .zero, radius: max(radius, 0.001))
        case "capsule":
            if w >= h {
                let rr = h / 2
                return .capsule(V2(-(w / 2 - rr), 0), V2(w / 2 - rr, 0), radius: rr)
            }
            let rr = w / 2
            return .capsule(V2(0, -(h / 2 - rr)), V2(0, h / 2 - rr), radius: rr)
        case "rounded":
            let rr = min(Float(r["radius"]?.asDouble ?? Double(e.style.cornerRadius)) / s, min(w, h) / 2 - 0.001)
            if rr <= 0 { return .box(halfWidth: w / 2, halfHeight: h / 2, center: .zero, angle: 0, radius: 0) }
            return .box(halfWidth: max(w / 2 - rr, 0.001), halfHeight: max(h / 2 - rr, 0.001), center: .zero, angle: 0, radius: rr)
        default:
            return .box(halfWidth: w / 2, halfHeight: h / 2, center: .zero, angle: 0, radius: 0)
        }
    }

    func admitsBody(moving: Bool) -> Bool {
        guard let budget = view?.effectBudget else { return true }
        let all = worlds
        guard all.count > 1 || config.continuous else { return true }
        var total = 0, movingTotal = 0
        for w in all {
            total += w.bodies.count
            movingTotal += w.movingCount
        }
        guard config.continuous, let game = budget.continuous else { return total < budget.bodies }
        guard total < max(budget.bodies, game.bodies) else { return false }
        return moving ? movingTotal < game.movingBodies : total - movingTotal < game.staticBodies
    }

    func hideBrokenBody(_ element: Element) {
        (element.renderObject as? LoomPluginLayer)?.opacity = 0
    }

    func remove(at i: Int) {
        let b = bodies[i]
        if b.drive != nil { driveCount -= 1 }
        if b.steering != nil { steerCount -= 1 }
        if b.dynamic { movingCount -= 1 }
        stats.movingBodies = movingCount
        if !records.isEmpty { dropJoints(touching: b.id) }
        if !game.controllers.isEmpty { game.removeController(b.id) }
        if mouseJoint >= 0, pressed?.element === b.element {
            world.destroyJoint(mouseJoint)
            mouseJoint = -1
        }
        world.destroyBody(b.id)
        index[ObjectIdentifier(b.element)] = nil
        byBody[b.id] = nil
        if let l = b.element.renderObject as? LoomPluginLayer, b.shown {
            LoomLayerTransaction.begin(animated: false)
            l.transform = view?.localTransform(b.element) ?? LoomPluginLayerPose.identity
            LoomLayerTransaction.commit()
        }
        let last = bodies.count - 1
        if i != last {
            bodies[i] = bodies[last]
            index[ObjectIdentifier(bodies[i].element)] = i
            byBody[bodies[i].id] = i
        }
        bodies.removeLast()
    }

    func removeAll() {
        endAllLetters()
        while !bodies.isEmpty { remove(at: bodies.count - 1) }
        while !deformables.isEmpty { removeDeformable(deformables.count - 1) }
        brokenBodies.removeAll()
        stop()
        endChunkFrames()
    }

    func rebuildAll() {
        removeAll()
        containerSize = .zero
        if let v = view { didRender(v) }
    }

    // MARK: rendering

    public func transform(for element: Element) -> LoomPluginTransform? {
        if let t = transformHere(for: element) { return t }
        for w in secondaries { if let t = w.transformHere(for: element) { return t } }
        return nil
    }

    public func hitTransform(for element: Element) -> LoomPluginTransform? {
        if let t = hitTransformHere(for: element) { return t }
        for w in secondaries { if let t = w.hitTransformHere(for: element) { return t } }
        return nil
    }

    public func contentTransform(for element: Element) -> CGAffineTransform? {
        if let t = contentTransformHere(for: element) { return t }
        for w in secondaries { if let t = w.contentTransformHere(for: element) { return t } }
        return nil
    }

    func transformHere(for element: Element) -> LoomPluginTransform? {
        if !deformables.isEmpty, let model = deformables.first(where: { $0.element === element }) { return deformableTransform(model) }
        guard let i = index[ObjectIdentifier(element)] else { return nil }
        bodies[i].shown = true
        bodies[i].plain = !(view?.hasLocalTransform(element) ?? false)
        return transform(bodies[i], alpha: 1)
    }

    func hitTransformHere(for element: Element) -> LoomPluginTransform? {
        if !deformables.isEmpty, let model = deformables.first(where: { $0.element === element }) { return deformableTransform(model) }
        guard let i = index[ObjectIdentifier(element)], bodies[i].shown else { return nil }
        return transform(bodies[i], alpha: 1)
    }

    @inline(__always) func transform(_ b: Body, alpha: Float) -> LoomPluginTransform {
        let xf = world.interpolatedTransform(b.id, alpha: alpha)
        let s = CGFloat(config.scale)
        let dx = CGFloat(xf.p.x) * s - b.layoutCenter.x
        let dy = CGFloat(xf.p.y) * s - b.layoutCenter.y
        let c = CGFloat(xf.q.x), sn = CGFloat(xf.q.y)
        var t = LoomPluginLayerPose.identity
        t.m11 = c; t.m12 = sn
        t.m21 = -sn; t.m22 = c
        t.m41 = dx; t.m42 = dy
        return t
    }

    func startIfNeeded() {
        let live = (particles?.count ?? 0) > 0
        let lettering = !letterSets.isEmpty
        let gaming = game.wantsClock
        guard stopFrames == nil, !config.paused, let view, !bodies.isEmpty || mouseJoint >= 0 || live || ticking || lettering || deformablesAwake || gaming else { return }
        guard !world.isSleeping || mouseJoint >= 0 || live || ticking || lettering || driveCount > 0 || steerCount > 0 || deformablesAwake || !pendingPhysicsNotes.isEmpty || gaming else { return }
        guard admitRun(view) else { return }
        accumulator = 0
        deformableTime = 0
        stats.running = true
        endChunkFrames()
        stopFrames = view.loomFrames(maxFps: config.displayHz) { [weak self] dt in self?.tick(dt) }
    }

    func stop() {
        stopFrames?()
        stopFrames = nil
        stats.running = false
        startChunkFramesIfNeeded()
    }

    var userActions: UInt64 { (view?.userActions ?? 0) &+ pointerActions }

    func admitRun(_ view: LoomView) -> Bool {
        guard view.effectBudget != nil else { return true }
        if config.continuous { return admitContinuous(view, fromFrame: false) }
        if run.active && !runGate.isFresh(userActions) { return true }
        guard runGate.take(userActions) else {
            stats.refusedRuns = runGate.refused
            return false
        }
        run = BoundedRun(active: true)
        stats.runs = runGate.granted
        stats.runSeconds = 0
        stats.frozen = false
        return true
    }

    #if DEBUG
    static let unoptimizedSlowdown: Double = 16
    #else
    static let unoptimizedSlowdown: Double = 1
    #endif

    func accountRun(_ budget: LoomEffectBudget, dt: Double, steps: Int, ms: Double) -> Bool {
        let slowdown = LoomPhysicsPlugin.unoptimizedSlowdown
        run.seconds += min(max(dt, 0), 0.25)
        run.frames += 1
        run.steps += steps
        run.milliseconds += ms
        run.slowFrames = ms > budget.frameMilliseconds * slowdown ? run.slowFrames + 1 : 0
        stats.runSeconds = run.seconds
        guard run.seconds >= budget.runSeconds || run.frames >= budget.runFrames || run.steps >= budget.runSteps
                || run.milliseconds >= budget.runMilliseconds * slowdown || run.slowFrames >= budget.slowFramesToStop else { return false }
        freezeRun()
        return true
    }

    static func focused(_ view: LoomView) -> Bool {
        guard LoomApplicationFocus.isActive, let window = view.window else { return false }
        return window.isKeyWindow
    }

    func admitContinuous(_ view: LoomView, fromFrame: Bool) -> Bool {
        observeFocus(view)
        guard isFocused(view) || !fromFrame && view.window == nil else {
            pauseContinuous(.focus)
            return false
        }
        switch live.paused {
        case .idle?, .cpu?:
            guard userActions != live.pausedActions else { return false }
        case .focus?, nil:
            break
        }
        if live.paused != nil || !live.active {
            let resumedFromFocus = live.paused == .focus
            live = ContinuousRun(active: true, seenActions: userActions)
            if !resumedFromFocus { stats.runs += 1 }
            stats.pause = ""
            stats.frozen = false
        }
        return true
    }

    func pauseContinuous(_ reason: ContinuousPause) {
        guard live.paused == nil || reason != .focus else { return }
        live.paused = reason
        live.active = false
        live.pausedActions = userActions
        stats.pause = reason.rawValue
        stats.frozen = reason != .focus
        stop()
        if reason != .focus {
            endAllLetters()
            releaseParticles()
        }
    }

    func observeFocus(_ view: LoomView) {
        guard focusObservers.isEmpty else { return }
        let center = NotificationCenter.default
        let wake: (Notification) -> Void = { [weak self] _ in
            guard let self, self.live.paused == .focus, self.stopFrames == nil else { return }
            self.startIfNeeded()
        }
        let sleep: (Notification) -> Void = { [weak self] _ in
            guard let self, let view = self.view, view.window != nil, self.config.continuous, self.stopFrames != nil, !self.isFocused(view) else { return }
            self.pauseContinuous(.focus)
        }
        for name in LoomApplicationFocus.gained { focusObservers.append(center.addObserver(forName: name, object: nil, queue: .main, using: wake)) }
        for name in LoomApplicationFocus.lost { focusObservers.append(center.addObserver(forName: name, object: nil, queue: .main, using: sleep)) }
    }

    func dropFocusObservers() {
        focusObservers.forEach { NotificationCenter.default.removeObserver($0) }
        focusObservers.removeAll()
    }

    func accountContinuous(_ game: LoomContinuousBudget, dt: Double, ms: Double) -> Bool {
        let slowdown = LoomPhysicsPlugin.unoptimizedSlowdown
        let seconds = min(max(dt, 0), 0.25)
        if userActions != live.seenActions {
            live.seenActions = userActions
            live.idleSeconds = 0
        } else {
            live.idleSeconds += seconds
        }
        live.windowSeconds += seconds
        live.windowMilliseconds += ms
        if live.windowSeconds >= 1 {
            let perSecond = live.windowMilliseconds / live.windowSeconds
            stats.cpuMillisecondsLastSecond = perSecond
            live.overSeconds = perSecond > game.cpuMillisecondsPerSecond * slowdown ? live.overSeconds + 1 : 0
            live.windowSeconds = 0
            live.windowMilliseconds = 0
        }
        if live.overSeconds >= game.overBudgetSecondsToPause {
            pauseContinuous(.cpu)
            return true
        }
        if live.idleSeconds >= game.idleSeconds {
            pauseContinuous(.idle)
            return true
        }
        return false
    }

    func freezeRun() {
        run.active = false
        stats.frozen = true
        endAllLetters()
        stop()
        releaseParticles()
    }

    var uptimeNanoseconds: () -> UInt64 = { DispatchTime.now().uptimeNanoseconds }

    public func tick(_ dt: Double) {
        guard let view, !config.paused else { endAllLetters(); stop(); return }
        if config.continuous {
            if !(live.active && live.paused == nil && isFocused(view)), !admitContinuous(view, fromFrame: true) {
                stop()
                return
            }
        } else if view.effectBudget != nil, !run.active || runGate.isFresh(userActions), !admitRun(view) {
            stop()
            return
        }
        let t0 = uptimeNanoseconds()
        let h = 1 / Double(game.clock.hz)
        clock += min(max(dt, 0), 0.25)
        let due = game.clock.advance(dt)
        let scaled = min(max(dt, 0), 0.25) * game.clock.timeScale
        var steps = 0
        var begins: [(String, String, Float)] = []
        var enters: [(String, String)] = []
        var notes = pendingPhysicsNotes
        pendingPhysicsNotes.removeAll(keepingCapacity: true)
        arrivals.removeAll(keepingCapacity: true)
        while steps < due {
            if game.fixedTicking && (game.clock.steps - Int64(due - steps)) % Int64(game.tickEvery) == 0 { runFixedTick(view) }
            if !game.controllers.isEmpty { stepControllers(Float(h)) }
            if !fields.isEmpty { applyFields() }
            if hasCouplings { solveCouplings(Float(h)) }
            world.step(Float(h), substeps: config.substeps)
            if driveCount > 0 { stepDrives() }
            if steerCount > 0 { stepSteering(Float(h)) }
            if !game.sprites.isEmpty { stepSprites(h) }
            if game.camera != nil { stepCamera(Float(h)) }
            steps += 1
            if handlers.contains("sensor") {
                for e in world.sensorBeginEventsList where enters.count < LoomPhysicsPlugin.maxEventsPerFrame {
                    let sensorFirst = world.isSensor(e.shapeA)
                    let sensor = tileSensorID(sensorFirst ? e.shapeA : e.shapeB, sensorFirst ? e.bodyA : e.bodyB) ?? eventID(sensorFirst ? e.bodyA : e.bodyB)
                    let visitor = eventID(sensorFirst ? e.bodyB : e.bodyA)
                    if !sensor.isEmpty || !visitor.isEmpty { enters.append((sensor, visitor)) }
                }
            }
            if handlers.contains("collide") {
                for e in world.contactBeginEvents where begins.count < LoomPhysicsPlugin.maxEventsPerFrame && reportsContact(e.bodyA, e.bodyB) {
                    let a = eventID(e.bodyA), b = eventID(e.bodyB)
                    if !a.isEmpty || !b.isEmpty { begins.append((a, b, e.speed * config.scale)) }
                }
            }
            collectPhysicsNotes(&notes)
        }
        let deformation = stepDeformables(scaled)
        notes.append(contentsOf: deformation.events.prefix(max(0, Self.maxEventsPerFrame - notes.count)))
        let alpha = game.clock.alpha
        stats.drawableWaitMs = 0
        if let p = particles, p.count > 0 { stepParticles(p, Float(min(scaled, 0.05))) }
        let sleeping = world.isSleeping && mouseJoint < 0 && (particles?.count ?? 0) == 0 && letterSets.isEmpty && driveCount == 0 && steerCount == 0 && !deformablesAwake
        let settling = sleeping && (wasAwake || !ticking)
        LoomLayerTransaction.begin(animated: false)
        var awake = 0
        if steps > 0 || settling {
            let extras = view.composesExtras
            for i in 0..<bodies.count where bodies[i].dynamic {
                let b = bodies[i]
                let isAwake = world.isAwake(b.id)
                guard isAwake || !b.shown || settling else { continue }
                if isAwake { awake += 1 }
                guard let l = b.element.renderObject as? LoomPluginLayer else { continue }
                let t = transform(b, alpha: settling ? 1 : alpha)
                l.transform = b.plain && !extras ? t : view.composedTransform(b.element, from: self, t)
                bodies[i].shown = true
            }
            if !records.isEmpty { drawRopes(alpha: settling ? 1 : alpha) }
        }
        if !letterSets.isEmpty { awake += stepLetters(alpha: alpha) }
        if !deformables.isEmpty { renderDeformables(alpha: deformation.alpha) }
        if usesGame || game.camera != nil { renderGame(alpha) }
        LoomLayerTransaction.commit()
        if movesHostedViews && (awake > 0 || settling) { view.pluginMovedLayers() }
        stats.frames += 1
        stats.steps += steps
        stats.awake = awake + deformables.filter { !$0.body.sleeping }.count
        stats.bodies = bodies.count + deformables.count
        let ms = max(0, Double(uptimeNanoseconds() - t0) / 1e6 - stats.drawableWaitMs)
        stats.lastFrameMs = ms
        stats.maxFrameMs = max(stats.maxFrameMs, ms)
        stats.totalFrameMs += ms
        if config.continuous {
        } else if let budget = view.effectBudget {
            if accountRun(budget, dt: dt, steps: steps, ms: ms) { return }
        } else if overBudget(ms, trust: view.trust) { return }
        for (a, b, speed) in begins {
            _ = view.handle("collide", [.string(a), .string(b), .double(Double(speed))])
        }
        for (sensor, visitor) in enters { _ = view.handle("sensor", [.string(sensor), .string(visitor)]) }
        for (name, args) in notes { _ = view.handle(name, args) }
        dispatchGameNotes(view)
        let group = owner ?? self
        if !group.watchers.isEmpty { group.readBack(final: sleeping && wasAwake) }
        if ticking { runTick(dt, view) }
        if config.continuous, let game = view.effectBudget?.continuous {
            let total = max(0, Double(uptimeNanoseconds() - t0) / 1e6 - stats.drawableWaitMs)
            if accountContinuous(game, dt: dt, ms: total) { return }
        }
        onFrame?(stats)
        if sleeping {
            if !ticking && !game.wantsClock {
                stop()
                releaseParticles()
            } else if (particles?.count ?? 0) == 0, particleRenderer != nil {
                releaseParticles()
            }
            if wasAwake, handlers.contains("settle") { _ = view.handle("settle") }
            wasAwake = false
        } else {
            wasAwake = true
        }
        for id in arrivals { _ = view.handle("arrive", [.string(id)]) }
    }

    @discardableResult
    func endGlide(_ i: Int) -> Bool {
        guard bodies[i].drive != nil else { return false }
        bodies[i].drive = nil
        driveCount -= 1
        return true
    }

    @discardableResult
    func endSteering(_ i: Int) -> Bool {
        guard bodies[i].steering != nil else { return false }
        bodies[i].steering = nil
        bodies[i].walking = false
        steerCount -= 1
        return true
    }

    func stepDrives() {
        for i in bodies.indices {
            guard var drive = bodies[i].drive else { continue }
            drive.steps -= 1
            if drive.steps > 0 {
                bodies[i].drive = drive
            } else {
                let body = bodies[i].id
                world.setLinearVelocity(body, .zero)
                if world.position(body) != drive.destination {
                    world.setTransform(body, position: drive.destination, angle: world.angle(body))
                }
                endGlide(i)
                if handlers.contains("arrive") { arrivals.append(bodies[i].element.style.id) }
            }
        }
    }

    func stepSteering(_ h: Float) {
        let arrival = 1.5 / config.scale
        for i in bodies.indices {
            guard let steer = bodies[i].steering else { continue }
            let b = bodies[i].id
            let p = world.position(b)
            let v = world.linearVelocity(b)
            let horizontal = steer.target.y.isNaN
            let target = V2(steer.target.x, horizontal ? p.y : steer.target.y)
            let delta = target - p
            let distance = length(delta)
            if distance <= arrival {
                world.setLinearVelocity(b, V2(0, horizontal ? v.y : 0))
                endSteering(i)
                if handlers.contains("arrive") { arrivals.append(bodies[i].element.style.id) }
                continue
            }
            let braking = max(steer.speed * steer.speed / (2 * steer.acceleration), arrival)
            let wanted = delta / distance * min(steer.speed, steer.speed * distance / braking)
            var change = wanted - (horizontal ? V2(v.x, wanted.y) : v)
            let most = steer.acceleration * h
            let size = length(change)
            if size > most { change = change / size * most }
            let next = horizontal ? V2(v.x + change.x, v.y) : v + change
            world.setLinearVelocity(b, next)
            world.wake(b)
            if abs(next.x) * config.scale > 4 { bodies[i].facing = next.x < 0 ? -1 : 1 }
            bodies[i].walking = true
        }
    }

    func runTick(_ dt: Double, _ view: LoomView) {
        let interval = 1 / (Loom2D.maxTicksPerSecond[view.trust] ?? 15)
        guard clock - lastTick >= interval * 0.999 else { return }
        let elapsed = min(clock - lastTick, 0.25)
        lastTick = clock
        stats.ticks += 1
        _ = view.handle("tick", [.double((elapsed * 1000).rounded() / 1000)])
    }

    func overBudget(_ ms: Double, trust: LoomTrust) -> Bool {
        guard ms > LoomPhysicsPlugin.frameBudgetMs[trust] ?? 4 else {
            slowFrames = 0
            return false
        }
        slowFrames += 1
        guard slowFrames >= LoomPhysicsPlugin.slowFramesToPause else { return false }
        config.paused = true
        stats.paused = true
        endAllLetters()
        stop()
        releaseParticles()
        return true
    }

    // MARK: particles

    func emit(_ n: Int, colors: [UInt32] = [], _ make: (Int) -> (x: Float, y: Float, vx: Float, vy: Float)) {
        guard let view, let c = container, let host = c.renderObject as? LoomPluginLayer else { return }
        if view.effectBudget != nil, !admitRun(view) { return }
        let limit = min(Loom2D.maxParticles[view.trust] ?? 300, view.effectBudget?.particles ?? .max)
        var room = n
        if view.effectBudget != nil, owner != nil || !secondaries.isEmpty {
            let others = worlds.reduce(0) { $0 + ($1 === self ? 0 : ($1.particles?.count ?? 0)) }
            room = min(n, max(0, limit - others - (particles?.count ?? 0)))
            guard room > 0 else { return }
        }
        let p = particles ?? P2Particles(limit: limit)
        particles = p
        if particleRenderer == nil {
            let r: P2ParticleRenderer = (Loom2D.forceLayerParticles ? nil : P2MetalParticleRenderer()) ?? P2LayerParticleRenderer()
            particleRenderer = r
            stats.metalParticles = r is P2MetalParticleRenderer
        }
        if let r = particleRenderer, r.layer.superlayer !== host {
            LoomLayerTransaction.begin(animated: false)
            r.layer.frame = host.bounds
            host.addSublayer(r.layer)
            LoomLayerTransaction.commit()
        }
        p.spawn(room, colors: colors, random: { self.random() }, make)
        stats.particles = p.count
        startIfNeeded()
    }

    func pieceColors(_ value: Value) -> [UInt32] {
        guard let view, let list = value.asList else { return [] }
        let theme = view.theme
        return list.prefix(8).compactMap { item in
            guard let ref = ColorRef(item), let color = theme.colorOrNil(ref),
                  let rgb = LoomPhysicsColor.components(of: color) else { return nil }
            func byte(_ c: CGFloat) -> UInt32 { UInt32(max(0, min(255, (c * 255).rounded()))) }
            return byte(rgb[0]) << 16 | byte(rgb[1]) << 8 | byte(rgb[2])
        }
    }

    func stepParticles(_ p: P2Particles, _ dt: Float) {
        p.step(dt, gravity: config.gravity, floor: config.bounds ? Float(containerSize.height) : nil)
        stats.particles = p.count
        guard let r = particleRenderer, let host = r.layer.superlayer else { return }
        if r.layer.frame != host.bounds { r.layer.frame = host.bounds }
        r.draw(p, size: host.bounds.size, scale: host.contentsScale > 0 ? host.contentsScale : 2)
        stats.drawableWaitMs = r.drawableWaitMs
    }

    func releaseParticles() {
        particles?.clear()
        stats.particles = 0
        guard let r = particleRenderer else { return }
        LoomLayerTransaction.begin(animated: false)
        r.layer.removeFromSuperlayer()
        LoomLayerTransaction.commit()
        particleRenderer = nil
    }

    // MARK: input

    func local(_ p: CGPoint, _ view: LoomView) -> CGPoint? {
        guard let c = container, let l = c.renderObject as? LoomPluginLayer else { return nil }
        let q = l.convert(p, from: view.contentLayer)
        guard l.bounds.contains(q) else { return nil }
        return contentPoint(CGPoint(x: q.x - l.bounds.minX, y: q.y - l.bounds.minY))
    }

    public func mouseDown(_ view: LoomView, at p: CGPoint, event: LoomInputEvent) -> Bool {
        pressedWorld = nil
        guard !secondaries.isEmpty else { return mouseDownHere(view, at: p, event: event) }
        for w in orderedWorlds.reversed() where w.local(p, view) != nil {
            if w.mouseDownHere(view, at: p, event: event) {
                pressedWorld = w
                return true
            }
        }
        return false
    }

    public func mouseDragged(_ view: LoomView, at p: CGPoint) -> Bool {
        if let w = pressedWorld, w !== self { return w.mouseDraggedHere(view, at: p) }
        return mouseDraggedHere(view, at: p)
    }

    public func mouseUp(_ view: LoomView, at p: CGPoint) -> Bool {
        if let w = pressedWorld, w !== self {
            pressedWorld = nil
            return w.mouseUpHere(view, at: p)
        }
        pressedWorld = nil
        return mouseUpHere(view, at: p)
    }

    func mouseDownHere(_ view: LoomView, at p: CGPoint, event: LoomInputEvent) -> Bool {
        guard let q = local(p, view) else { return false }
        if handlers.contains("key") || handlers.contains("keyUp") || drivesKeys, view.window?.firstResponder !== view { view.window?.makeFirstResponder(view) }
        let wp = V2(Float(q.x), Float(q.y)) / config.scale
        pointerActions &+= 1
        dragSamples = (q, LoomTraceClock.uptime(), q, LoomTraceClock.uptime())
        let point = SIMD3(Float(q.x), Float(q.y), 0)
        if let model = hitDeformable(point), model.drag, let e = model.element {
            let wasSleeping = model.body.sleeping
            if let offset = model.body.beginGrab(at: point) {
                grabbedDeformable = (model, offset)
                if wasSleeping { queueDeformableWake(model) }
                pressed = (e, q, false)
                startIfNeeded()
                return true
            }
        }
        if let id = world.queryPoint(wp), let i = byBody[id] {
            let b = bodies[i]
            if b.drag && world.bodyType(id) == .dynamic {
                var jd = P2JointDef(type: .mouse, bodyA: -1, bodyB: id)
                jd.target = wp
                jd.localAnchorB = world.transform(id).invApply(wp)
                jd.hertz = 6
                jd.dampingRatio = 0.7
                jd.maxForce = 1000 * world.mass(id) * max(10, length(world.gravity))
                mouseJoint = world.createJoint(jd)
                pressed = (b.element, q, false)
                startIfNeeded()
                return true
            }
            if b.element.style.onTap == nil, handlers.contains("drag") || handlers.contains("drop") {
                pressed = (b.element, q, false)
                return true
            }
        }
        if let c = container, handlers.contains("drag") || handlers.contains("drop"), view.interactiveElement(at: p) == nil {
            pressed = (c, q, false)
            if handlers.contains("tap") { _ = view.handle("tap", [.double(Double(q.x)), .double(Double(q.y))]) }
            return true
        }
        if handlers.contains("tap"), view.interactiveElement(at: p) == nil {
            _ = view.handle("tap", [.double(Double(q.x)), .double(Double(q.y))])
            return true
        }
        return false
    }

    func mouseDraggedHere(_ view: LoomView, at p: CGPoint) -> Bool {
        guard let press = pressed else { return false }
        guard let c = container, let l = c.renderObject as? LoomPluginLayer else { return true }
        let q = contentPoint(l.convert(p, from: view.contentLayer))
        if hypot(q.x - press.start.x, q.y - press.start.y) > 4 { pressed?.moved = true }
        pointerActions &+= 1
        if let s = dragSamples { dragSamples = (s.2, s.3, q, LoomTraceClock.uptime()) }
        if let grab = grabbedDeformable { grab.model.body.updateGrab(SIMD3(Float(q.x), Float(q.y), 0) + grab.offset) }
        if mouseJoint >= 0 {
            world.setJointTarget(mouseJoint, V2(Float(q.x), Float(q.y)) / config.scale)
            startIfNeeded()
        }
        if handlers.contains("drag"), pressed?.moved == true {
            _ = view.handle("drag", [.string(press.element === c ? "" : press.element.style.id), .double(Double(q.x)), .double(Double(q.y))])
        }
        return true
    }

    func mouseUpHere(_ view: LoomView, at p: CGPoint) -> Bool {
        guard let press = pressed else { return false }
        pressed = nil
        pointerActions &+= 1
        grabbedDeformable?.model.body.updateGrab(nil)
        grabbedDeformable = nil
        if handlers.contains("drop"), press.moved, let c = container, let l = c.renderObject as? LoomPluginLayer {
            let q = contentPoint(l.convert(p, from: view.contentLayer))
            var v = CGPoint.zero
            if let i = index[ObjectIdentifier(press.element)] {
                let bv = world.linearVelocity(bodies[i].id) * config.scale
                v = CGPoint(x: CGFloat(bv.x), y: CGFloat(bv.y))
            } else if let s = dragSamples, s.3 - s.1 > 0.001 {
                v = CGPoint(x: (s.2.x - s.0.x) / CGFloat(s.3 - s.1), y: (s.2.y - s.0.y) / CGFloat(s.3 - s.1))
            }
            _ = view.handle("drop", [.string(press.element === c ? "" : press.element.style.id), .double(Double(q.x)), .double(Double(q.y)), .double(Double(v.x.rounded())), .double(Double(v.y.rounded()))])
        }
        dragSamples = nil
        if !press.moved, mouseJoint < 0, press.element !== container, press.element.style.onTap == nil, handlers.contains("tap"), index[ObjectIdentifier(press.element)].map({ !bodies[$0].drag }) ?? true {
            _ = view.handle("tap", [.double(Double(press.start.x)), .double(Double(press.start.y))])
        }
        if mouseJoint >= 0 {
            world.destroyJoint(mouseJoint)
            mouseJoint = -1
            startIfNeeded()
        }
        if !press.moved, press.element !== container, let action = press.element.style.onTap {
            view.runtime.perform(action: action, on: press.element)
            view.updateNow()
        }
        return true
    }

    // MARK: actions

    func body(named id: String) -> Int? {
        bodies.firstIndex { $0.element.style.id == id }
    }

    func random() -> Float {
        rng ^= rng << 13
        rng ^= rng >> 7
        rng ^= rng << 17
        return Float(rng % 10_000) / 10_000
    }

    static let everyWorld: Set<String> = ["p2d.gravity", "p2d.shake", "p2d.wake", "p2d.reset"]
    static let containerArgument: [String: Int] = ["p2d.burst": 5, "p2d.confetti": 1]

    func knows(_ id: String) -> Bool {
        body(named: id) != nil || letterSet(id) != nil || deformables.contains { $0.element?.style.id == id }
            || game.sprites.contains { $0.element.style.id == id }
    }

    func world(for name: String, _ args: [Value]) -> LoomPhysicsPlugin {
        let ordered = orderedWorlds
        if let k = LoomPhysicsPlugin.containerArgument[name], k < args.count, let id = args[k].asString,
           let named = ordered.first(where: { $0.container?.style.id == id }) {
            return named
        }
        if let id = args.first?.asString, let holder = ordered.first(where: { $0.knows(id) }) { return holder }
        return ordered.first(where: { $0.containerOnScreen }) ?? ordered.first ?? self
    }

    public func perform(_ name: String, _ args: [Value]) {
        guard owner == nil, !secondaries.isEmpty else { return performHere(name, args) }
        if LoomPhysicsPlugin.everyWorld.contains(name) {
            for w in worlds.reversed() { w.performHere(name, args) }
            return
        }
        world(for: name, args).performHere(name, args)
    }

    func performHere(_ name: String, _ args: [Value]) {
        if performDeformable(name, args) { startIfNeeded(); return }
        if performGame(name, args) { return }
        let s = config.scale
        func num(_ i: Int) -> Float? { args.clampedFloat(at: i, limit: 1e9) }
        func target() -> Int32? { args.first?.asString.flatMap { body(named: $0) }.map { bodies[$0].id } }
        func targets() -> [Int32] {
            guard let id = args.first?.asString else { return [] }
            if let k = letterSet(id) { return letterSets[k].snap == nil ? letterSets[k].ids : [] }
            return target().map { [$0] } ?? []
        }
        func takenOver() -> [Int32] {
            if let i = args.first?.asString.flatMap({ body(named: $0) }) { endGlide(i) }
            return targets()
        }
        switch name {
        case "p2d.force":
            guard let b = target(), let fx = num(1), let fy = num(2) else { return }
            let at = num(3).flatMap { x in num(4).map { V2(x, $0) / s } }
            world.applyForce(b, V2(fx, fy) / s, at: at)
            startIfNeeded()
        case "p2d.torque":
            guard let b = target(), let t = num(1) else { return }
            world.applyTorque(b, t / (s * s))
            startIfNeeded()
        case "p2d.push":
            guard let dx = num(1), let dy = num(2) else { return }
            for b in takenOver() { world.setLinearVelocity(b, world.linearVelocity(b) + V2(dx, dy) / s) }
        case "p2d.velocity":
            guard let vx = num(1), let vy = num(2) else { return }
            for b in takenOver() { world.setLinearVelocity(b, V2(vx, vy) / s) }
        case "p2d.glide":
            guard let id = args.first?.asString, let i = body(named: id),
                  case let .record(spec) = bodies[i].spec, spec["type"]?.asString == "kinematic",
                  let x = num(1), let y = num(2), let seconds = num(3),
                  abs(x) <= 100_000, abs(y) <= 100_000 else { return }
            let b = bodies[i].id
            let destination = V2(x, y) / s
            let delta = destination - world.position(b)
            let duration = max(min(seconds, 60), length(delta) * s / 20_000)
            guard let count = Int(exactly: (duration * config.hz).rounded(.up)) else { return }
            let steps = max(1, count)
            endSteering(i)
            if bodies[i].drive == nil { driveCount += 1 }
            bodies[i].drive = Drive(destination: destination, steps: steps)
            world.setLinearVelocity(b, delta * (config.hz / Float(steps)))
        case "p2d.steer":
            guard let id = args.first?.asString, let i = body(named: id), world.bodyType(bodies[i].id) != .static, let x = num(1), abs(x) <= 100_000 else { return }
            let y = num(2).map { min(max($0, -100_000), 100_000) }
            let speed = min(max(num(3) ?? 0, 0), 2000)
            if endGlide(i) { world.setLinearVelocity(bodies[i].id, .zero) }
            guard speed > 0 else {
                if endSteering(i) {
                    let v = world.linearVelocity(bodies[i].id)
                    world.setLinearVelocity(bodies[i].id, V2(0, y == nil ? v.y : 0))
                }
                return
            }
            let acceleration = min(max(num(4) ?? speed * 4, 1), 20_000)
            if bodies[i].steering == nil { steerCount += 1 }
            let here = world.position(bodies[i].id)
            bodies[i].steering = Steering(target: V2(x / s, y.map { $0 / s } ?? .nan), speed: speed / s, acceleration: acceleration / s)
            if world.linearVelocity(bodies[i].id) == .zero, length(V2(x / s, y.map { $0 / s } ?? here.y) - here) > 0 { world.wake(bodies[i].id) }
        case "p2d.spin":
            guard let w = num(1) else { return }
            for b in targets() { world.setAngularVelocity(b, world.angularVelocity(b) + w * .pi / 180) }
        case "p2d.jump":
            let power = max(0, min(num(1) ?? 520, 5000)), spin = max(0, min(num(2) ?? 540, 7200))
            for b in takenOver() {
                world.setLinearVelocity(b, world.linearVelocity(b) + V2((random() - 0.5) * 0.4 * power, -(0.55 + 0.45 * random()) * power) / s)
                world.setAngularVelocity(b, world.angularVelocity(b) + (random() - 0.5) * 2 * spin * .pi / 180)
            }
        case "p2d.place":
            guard let b = target(), let x = num(1), let y = num(2) else { return }
            let a = num(3).map { $0 * .pi / 180 } ?? world.angle(b)
            world.setTransform(b, position: V2(x, y) / s, angle: a)
        case "p2d.toss":
            for b in takenOver() {
                world.setLinearVelocity(b, V2((random() - 0.5) * 600, -700 - random() * 400) / s)
                world.setAngularVelocity(b, (random() - 0.5) * 12)
            }
        case "p2d.shake":
            let strength = num(0) ?? 600
            for b in bodies where b.dynamic {
                let a = random() * 2 * .pi
                world.setLinearVelocity(b.id, world.linearVelocity(b.id) + V2(cos(a), sin(a) - 0.5) * strength / s)
            }
        case "p2d.gravity":
            guard let x = num(0), let y = num(1) else { return }
            world.gravity = V2(x, y) / s
            wakeDeformables()
            for b in bodies where b.dynamic { world.wake(b.id) }
        case "p2d.motor":
            guard let b = target(), let speed = num(1) else { return }
            let v = max(-7200, min(7200, speed))
            for r in records where r.owner == b && r.links.isEmpty {
                for j in r.joints {
                    let prismatic = world.jointType(j) == .prismatic
                    world.setMotorSpeed(j, prismatic ? v / s : v * .pi / 180)
                }
            }
        case "p2d.wake":
            wakeDeformables()
            for b in bodies where b.dynamic { world.wake(b.id) }
        case "p2d.reset":
            rebuildAll()
        case "p2d.burst":
            guard let x = num(0), let y = num(1) else { return }
            let n = Int(max(1, min(num(2) ?? 80, 6000)))
            let power = max(0, min(num(3) ?? 900, 5000))
            emit(n, colors: pieceColors(args.count > 4 ? args[4] : .null)) { _ in
                let a = -Float.pi / 2 + (self.random() - 0.5) * 1.8
                let v = power * (0.45 + self.random() * 0.55)
                return (x, y, cos(a) * v, sin(a) * v)
            }
            return
        case "p2d.confetti":
            let n = Int(max(1, min(num(0) ?? 150, 6000)))
            let w = Float(containerSize.width)
            emit(n) { _ in
                (self.random() * w, -10 - self.random() * 120, (self.random() - 0.5) * 200, 100 + self.random() * 200)
            }
            return
        default:
            return
        }
        startIfNeeded()
    }
}

extension LoomPhysicsPlugin {
    // MARK: joints

    func vec(_ v: Value?) -> V2? { P2Spec.vec(v) }

    var jointLimit: Int {
        min(Loom2D.maxJointsPerWorld[view?.trust ?? .untrusted] ?? 100, view?.effectBudget?.joints ?? .max)
    }

    func syncJoints() -> Bool {
        if !records.isEmpty {
            for k in records.indices where !records[k].anchorId.isEmpty && records[k].target < 0 {
                guard let a = anchors[records[k].anchorId] else { continue }
                let p = records[k].base + (V2(Float(a.x), Float(a.y)) - records[k].origin) / config.scale
                guard p != records[k].localA else { continue }
                records[k].localA = p
                for j in anchorJoints(records[k]) { world.setJointAnchorA(j, p) }
            }
        }
        guard pendingJoints else { return false }
        pendingJoints = false
        var byId: [String: Int32] = [:]
        for b in bodies where !b.element.style.id.isEmpty { byId[b.element.style.id] = b.id }
        var existing: [Int32: Set<Int>] = [:]
        for r in records { existing[r.owner, default: []].insert(r.slot) }
        let limit = jointLimit
        var built = false
        for i in bodies.indices where !bodies[i].jointsBuilt {
            guard case let .list(items) = bodies[i].joint else { bodies[i].jointsBuilt = true; continue }
            var targets: [Int: (Int32, String)] = [:]
            var complete = true
            for (slot, item) in items.prefix(16).enumerated() where !bodies[i].brokenJoints.contains(slot) {
                guard case let .record(r) = item else { continue }
                let to = r["to"]?.asString ?? ""
                if to.isEmpty { targets[slot] = (-1, "") }
                else if let t = byId[to], t != bodies[i].id { targets[slot] = (t, "") }
                else if anchors[to] != nil { targets[slot] = (-1, to) }
                else { complete = false }
            }
            bodies[i].jointsBuilt = complete
            if !complete { pendingJoints = true }
            for (slot, item) in items.prefix(16).enumerated() {
                guard stats.joints < limit else { break }
                guard case let .record(r) = item, let (target, anchorId) = targets[slot],
                      existing[bodies[i].id]?.contains(slot) != true else { continue }
                if build(owner: bodies[i], r, target: target, anchorId: anchorId, slot: slot) {
                    built = true
                    existing[bodies[i].id, default: []].insert(slot)
                }
            }
        }
        return built
    }

    func dropJoints(owner: Int32) {
        var k = records.count - 1
        while k >= 0 {
            if records[k].owner == owner { destroy(at: k) }
            k -= 1
        }
    }

    func dropJoints(touching body: Int32) {
        var rebuild = Set<Int32>()
        var k = records.count - 1
        while k >= 0 {
            let r = records[k]
            if r.owner == body || r.target == body {
                if r.owner != body { rebuild.insert(r.owner) }
                destroy(at: k)
            }
            k -= 1
        }
        guard !rebuild.isEmpty else { return }
        for i in bodies.indices where rebuild.contains(bodies[i].id) {
            bodies[i].jointsBuilt = false
        }
        pendingJoints = true
    }

    func anchorJoints(_ r: JointRecord) -> ArraySlice<Int32> { r.joints.prefix(r.links.isEmpty ? 1 : 2) }

    func destroy(at k: Int) {
        let r = records[k]
        for j in r.joints { world.destroyJoint(j) }
        for l in r.links { world.destroyBody(l) }
        if let rope = r.rope {
            LoomLayerTransaction.begin(animated: false)
            rope.remove()
            LoomLayerTransaction.commit()
        }
        stats.joints -= r.count
        records.remove(at: k)
    }

    func followLayout(_ owner: Int32, _ start: CGPoint) {
        let p = V2(Float(start.x), Float(start.y))
        for k in records.indices where records[k].owner == owner && records[k].follows {
            let a = records[k].base + (p - records[k].origin) / config.scale
            guard a != records[k].localA else { continue }
            records[k].localA = a
            for j in anchorJoints(records[k]) { world.setJointAnchorA(j, a) }
        }
    }

    func isRound(_ body: Int32) -> Bool {
        guard let i = byBody[body], bodies.indices.contains(i) else { return false }
        if case let .record(r) = bodies[i].spec, let shape = r["shape"]?.asString { return shape == "circle" }
        return bodies[i].element.kind == .circle
    }

    func build(owner b: Body, _ r: LoomRecord, target: Int32, anchorId: String, slot: Int) -> Bool {
        let s = config.scale
        let kind = r["kind"]?.asString ?? "spring"
        let limit = jointLimit
        let B = b.id
        let xfB = world.transform(B)
        let at = (vec(r["at"]) ?? .zero) / s
        let pB = xfB.apply(at)
        let A = target >= 0 ? target : world.groundBody
        let xfA = world.transform(A)
        let offset = vec(r["anchor"]) ?? .zero
        var follows = false
        var origin = V2.zero
        let pA: V2
        if target >= 0 {
            pA = xfA.apply(offset / s)
        } else if !anchorId.isEmpty, let a = anchors[anchorId] {
            origin = V2(Float(a.x), Float(a.y))
            pA = (origin + offset) / s
        } else if r["anchor"] != nil {
            pA = offset / s
        } else {
            follows = true
            let start = CGPoint(x: b.layoutCenter.x + b.element.style.offsetX, y: b.layoutCenter.y + b.element.style.offsetY)
            origin = V2(Float(start.x), Float(start.y))
            pA = origin / s + at
        }
        let dist = length(pB - pA)
        let gravity = max(10, length(world.gravity))
        let massB = max(world.mass(B), 0.01)
        func num(_ key: String) -> Float? {
            let bound: Double
            switch key {
            case "hertz": bound = 120
            case "damping": bound = 100
            case "torque": bound = 1e6
            case "motor": bound = 7200
            default: bound = 20_000
            }
            return r[key]?.clampedFloat(limit: bound)
        }
        var d: P2JointDef
        let pivot = pB
        switch kind {
        case "revolute", "weld", "prismatic", "wheel":
            let type: P2JointType = kind == "revolute" ? .revolute : (kind == "weld" ? .weld : (kind == "prismatic" ? .prismatic : .wheel))
            let onChassis = type == .wheel && target >= 0 && isRound(A) && !isRound(B)
            let (frame, xfFrame, xfWheel, pin) = onChassis ? (B, xfB, xfA, pA) : (A, xfA, xfB, pivot)
            d = P2JointDef(type: type, bodyA: frame, bodyB: onChassis ? A : B)
            d.localAnchorA = xfFrame.invApply(pin)
            d.localAnchorB = xfWheel.invApply(pin)
            d.referenceAngle = xfWheel.angle - xfFrame.angle
            let linear = kind == "prismatic" || kind == "wheel"
            let unit: Float = linear ? 1 / s : .pi / 180
            if let lo = num("lower") { d.enableLimit = true; d.lower = lo * unit; d.upper = .greatestFiniteMagnitude }
            if let up = num("upper") { d.enableLimit = true; d.upper = up * unit; if num("lower") == nil { d.lower = -.greatestFiniteMagnitude } }
            if let m = num("motor") {
                d.enableMotor = true
                d.motorSpeed = kind == "prismatic" ? m / s : m * .pi / 180
                d.maxMotorTorque = max(0, num("torque") ?? 200 * massB * gravity)
            }
            if linear {
                let axis = vec(r["axis"]) ?? (kind == "wheel" ? V2(0, 1) : V2(1, 0))
                d.localAxisA = invRotate(xfFrame.q, length(axis) > 0 ? normalize(axis) : V2(0, 1))
            }
            if kind == "weld" {
                d.linearHertz = max(0, num("hertz") ?? 0)
                d.angularHertz = d.linearHertz
                d.dampingRatio = max(0, num("damping") ?? 1)
            } else if kind == "wheel" || num("hertz") != nil {
                d.enableSpring = kind == "wheel" || num("hertz") != nil
                d.hertz = max(0, num("hertz") ?? 4)
                d.dampingRatio = max(0, num("damping") ?? 0.7)
            }
        case "motor":
            d = P2JointDef(type: .motor, bodyA: A, bodyB: B)
            d.linearOffset = xfA.invApply(xfB.p)
            d.angularOffset = xfB.angle - xfA.angle
            d.linearHertz = max(0, num("hertz") ?? 6)
            d.angularHertz = d.linearHertz
            d.dampingRatio = max(0, num("damping") ?? 0.7)
            d.maxForce = max(0, num("force") ?? 100 * massB * gravity)
            d.maxTorque = max(0, num("torque") ?? 100 * massB * gravity)
            if let motor = num("motor") { d.angularOffset = motor * .pi / 180 }
        case "mouse":
            d = P2JointDef(type: .mouse, bodyA: -1, bodyB: B)
            d.localAnchorB = at
            d.target = pA
            d.hertz = max(0, num("hertz") ?? 6)
            d.dampingRatio = max(0, num("damping") ?? 0.7)
            d.maxForce = max(0, num("force") ?? 1000 * massB * gravity)
        case "gear", "pulley":
            guard target >= 0, world.bodyType(A) == .dynamic || world.bodyType(B) == .dynamic else { return false }
            let ratio = clamp(r["ratio"], 1, 0.05...20)
            let coupling: P2Coupling
            if kind == "gear" {
                coupling = .init(kind: .gear, ratio: ratio, reference: 0, angleA: xfA.angle, angleB: xfB.angle)
            } else {
                let guideA = (vec(r["anchor"]) ?? (xfA.p * s + V2(0, -100))) / s
                let guideB = (vec(r["pulleyAnchor"]) ?? (xfB.p * s + V2(0, -100))) / s
                let total = length(xfA.p - guideA) + ratio * length(xfB.p - guideB)
                coupling = .init(kind: .pulley(guideA, guideB), ratio: ratio, reference: total)
            }
            let threshold = clamp(r["breakImpulse"], 0, 0...1_000_000)
            records.append(JointRecord(owner: B, target: A, anchorId: "", follows: false, origin: .zero, joints: [],
                                       breakImpulse: threshold, coupling: coupling, slot: slot))
            stats.joints += 1
            hasCouplings = true
            hasBreakableJoints = hasBreakableJoints || threshold > 0
            return true
        default:
            d = P2JointDef(type: .distance, bodyA: A, bodyB: B)
            d.localAnchorA = xfA.invApply(pA)
            d.localAnchorB = at
            let len = num("length").map { max(0, $0) / s } ?? dist
            d.length = len
            switch kind {
            case "distance":
                if num("min") != nil || num("max") != nil {
                    d.enableSpring = true
                    d.hertz = 0
                }
            case "rope":
                d.enableSpring = true
                d.hertz = 0
                d.minLength = 0
                d.maxLength = num("max").map { max(0, $0) / s } ?? max(len, 0.01)
            default:
                d.enableSpring = true
                d.hertz = max(0, num("hertz") ?? 4)
                d.dampingRatio = max(0, num("damping") ?? 0.5)
            }
            if let mn = num("min") { d.minLength = max(0, mn) / s; d.enableLimit = true }
            if kind != "rope", let mx = num("max") { d.maxLength = max(d.minLength, mx / s) }
        }
        d.collideConnected = r["collide"]?.isTruthy ?? false
        var rec = JointRecord(owner: B, target: target, anchorId: target < 0 ? anchorId : "", follows: follows, origin: origin, joints: [])
        rec.slot = slot
        rec.breakImpulse = clamp(r["breakImpulse"], 0, 0...1_000_000)
        rec.localA = d.localAnchorA
        rec.base = d.localAnchorA
        let links = kind == "rope" ? Int(max(0, min(64, num("links") ?? 0))) : 0
        if links >= 2 {
            guard stats.joints + links + 2 <= limit, world.bodyCount + links <= config.maxBodies else { return false }
            buildChain(&rec, r, A: A, B: B, pA: pA, pB: pB, links: links, maxLength: d.maxLength)
        } else {
            let j = world.createJoint(d)
            guard j >= 0 else { return false }
            rec.joints = [j]
        }
        stats.joints += rec.count
        hasBreakableJoints = hasBreakableJoints || rec.breakImpulse > 0
        records.append(rec)
        return true
    }

    func buildChain(_ rec: inout JointRecord, _ r: LoomRecord, A: Int32, B: Int32, pA: V2, pB: V2, links: Int, maxLength: Float) {
        let s = config.scale
        let width = Float(max(1, min(40, r["width"]?.asDouble ?? 3))) / s
        let total = max(length(pB - pA), Float(links) * width)
        let u = length(pB - pA) > 0.001 ? normalize(pB - pA) : V2(0, 1)
        let half = total / Float(links) / 2
        let angle = atan2(u.y, u.x)
        var sd = P2ShapeDef(density: 0.5, friction: 0.4, restitution: 0)
        sd.categoryBits = 0x8000_0000
        sd.maskBits = ~UInt32(0x8000_0000)
        sd.events = false
        var prev = A
        var point = pA
        for k in 0..<links {
            let c = pA + u * (half * Float(2 * k + 1))
            var bd = P2BodyDef(type: .dynamic, position: c, angle: angle)
            bd.linearDamping = 0.1
            bd.angularDamping = 0.5
            let link = world.createBody(bd)
            world.addShape(link, .capsule(V2(-max(half - width / 2, 0.001), 0), V2(max(half - width / 2, 0.001), 0), radius: width / 2), sd)
            rec.links.append(link)
            var jd = P2JointDef(type: .revolute, bodyA: prev, bodyB: link)
            jd.localAnchorA = world.transform(prev).invApply(point)
            jd.localAnchorB = world.transform(link).invApply(point)
            jd.referenceAngle = world.angle(link) - world.angle(prev)
            let j = world.createJoint(jd)
            if j >= 0 { rec.joints.append(j) }
            prev = link
            point = c + u * half
        }
        var last = P2JointDef(type: .revolute, bodyA: prev, bodyB: B)
        last.localAnchorA = world.transform(prev).invApply(point)
        last.localAnchorB = world.transform(B).invApply(pB)
        last.referenceAngle = world.angle(B) - world.angle(prev)
        let j = world.createJoint(last)
        if j >= 0 { rec.joints.append(j) }
        var rope = P2JointDef(type: .distance, bodyA: A, bodyB: B)
        rope.localAnchorA = world.transform(A).invApply(pA)
        rope.localAnchorB = world.transform(B).invApply(pB)
        rope.enableSpring = true
        rope.hertz = 0
        rope.minLength = 0
        rope.maxLength = max(total, maxLength < .greatestFiniteMagnitude ? min(maxLength, total * 1.5) : total) * 1.01
        rope.length = rope.maxLength
        let rj = world.createJoint(rope)
        if rj >= 0 { rec.joints.insert(rj, at: 0) }
        rec.linkHalf = half
        guard let host = container?.renderObject as? LoomPluginLayer else { return }
        let color = r["color"].flatMap(ColorRef.init).flatMap { view?.theme.colorOrNil($0) }
        rec.rope = LoomRopeShape(width: CGFloat(width * s), color: color ?? view?.theme.colorOrNil(.token("secondaryText")), in: host)
    }

    func drawRopes(alpha: Float) {
        let s = CGFloat(config.scale)
        for r in records {
            guard let rope = r.rope, !r.links.isEmpty else { continue }
            guard r.links.contains(where: { world.isAwake($0) }) || !rope.isDrawn else { continue }
            let first = world.interpolatedTransform(r.target >= 0 ? r.target : world.groundBody, alpha: alpha).apply(r.localA)
            let ends = r.links.map { world.interpolatedTransform($0, alpha: alpha).apply(V2(r.linkHalf, 0)) }
            rope.draw(([first] + ends).map { CGPoint(x: CGFloat($0.x) * s, y: CGFloat($0.y) * s) })
        }
    }

    // MARK: scroll inertia

    public func didScroll(_ view: LoomView, _ scroll: Element) {
        for w in secondaries { w.didScroll(view, scroll) }
        guard config.inertia > 0, let c = container else { return }
        let key = ObjectIdentifier(scroll)
        let now = scroll.scrollOffset
        guard let old = scrollOffsets[key] else {
            var p: Element? = c.parent
            while let x = p, x !== scroll { p = x.parent }
            if p != nil { scrollOffsets[key] = now }
            return
        }
        scrollOffsets[key] = now
        let k = CGFloat(config.inertia)
        let dx = max(-40, min(40, (now.x - old.x) * k)), dy = max(-40, min(40, (now.y - old.y) * k))
        guard dx != 0 || dy != 0 else { return }
        let d = V2(Float(dx), Float(dy)) / config.scale
        for b in bodies where b.dynamic && b.joint != .null {
            world.setTransform(b.id, position: world.position(b.id) + d, angle: world.angle(b.id))
            world.wake(b.id)
        }
        startIfNeeded()
    }

    // MARK: keys

    static func keyName(_ event: LoomInputEvent) -> String {
        LoomPlugins.keyName(event)
    }

    static let bodyShape = LoomShape.builder(["x", "y", "angle", "vx", "vy", "spin", "mass"])
    static let castShape = LoomShape.builder(["id", "x", "y", "fraction", "nx", "ny", "vx", "vy", "oneWay"])

    var drivesKeys: Bool { game.controllers.contains { $0.keys } }

    var containerOnScreen: Bool {
        guard let view, let c = container, let root = view.runtime.root else { return false }
        return isAttached(c, root)
    }

    public func keyDown(_ view: LoomView, event: LoomInputEvent) -> Bool {
        let shown = worlds.filter { $0.containerOnScreen }
        guard !shown.isEmpty else { return false }
        if !event.isARepeat { heldKeyNames[event.keyCode] = LoomPhysicsPlugin.keyName(event) }
        let drivers = shown.filter { $0.drivesKeys }
        let driving = !drivers.isEmpty
        guard handlers.contains("key") || handlers.contains("keyUp") || driving else { return false }
        if event.isARepeat { return keysDown.contains(event.keyCode) }
        if driving {
            keysDown.insert(event.keyCode)
            for w in drivers {
                w.game.heldKeys.insert(LoomPhysicsPlugin.keyName(event))
                w.startIfNeeded()
            }
        }
        guard handlers.contains("key") else {
            if !driving, handlers.contains("keyUp") { keysDown.insert(event.keyCode) }
            return driving
        }
        let taken = view.handleTaking("key", [.string(LoomPhysicsPlugin.keyName(event)), .bool(true)], directInput: view.routesShortcutKeys)
        if taken { keysDown.insert(event.keyCode) }
        for w in shown { w.startIfNeeded() }
        return taken || driving
    }

    public func keyUp(_ view: LoomView, event: LoomInputEvent) -> Bool {
        heldKeyNames[event.keyCode] = nil
        guard keysDown.remove(event.keyCode) != nil else { return false }
        let name = LoomPhysicsPlugin.keyName(event)
        for w in worlds { w.game.heldKeys.remove(name) }
        if handlers.contains("keyUp") { _ = view.handle("keyUp", [.string(name)]) }
        if handlers.contains("key"), let h = view.runtime.document.handlers.first(where: { $0.name == "key" }), h.parameters >= 2 {
            _ = view.handle("key", [.string(name), .bool(false)])
        }
        for w in worlds { w.startIfNeeded() }
        return true
    }

    // MARK: queries and read-back

    static let coordinateQueries: Set<String> = ["p2d.pointQuery", "p2d.raycast", "p2d.shapeCast", "p2d.boxCast"]

    func query(_ name: String, _ args: [Value]) -> Value {
        guard owner == nil, !secondaries.isEmpty, name != "p2d.keys" else { return queryHere(name, args) }
        if LoomPhysicsPlugin.coordinateQueries.contains(name) {
            for w in orderedWorlds where w.containerOnScreen {
                let v = w.queryHere(name, args)
                if v != .null { return v }
            }
            return .null
        }
        return world(for: name, args).queryHere(name, args)
    }

    func queryHere(_ name: String, _ args: [Value]) -> Value {
        if let result = queryExtended(name, args) { return result }
        if let result = queryGame(name, args) { return result }
        let s = config.scale
        func num(_ i: Int) -> Float? { args.clampedFloat(at: i, limit: 1e9) }
        switch name {
        case "p2d.pointQuery":
            guard let x = num(0), let y = num(1), let id = world.queryPoint(V2(x, y) / s), let i = byBody[id] else { return .null }
            return .string(bodies[i].element.style.id)
        case "p2d.raycast":
            guard let x1 = num(0), let y1 = num(1), let x2 = num(2), let y2 = num(3) else { return .null }
            let a = V2(x1, y1) / s, b = V2(x2, y2) / s
            guard length(b - a) > 0 else { return .null }
            let mask = layerMask(args, 4)
            let rigid = world.rayCastClosest(from: a, to: b, mask: mask)
            var nearest = rigid?.fraction ?? 1
            var normal = rigid?.normal ?? .zero
            var id = rigid.map { eventID($0.body) } ?? ""
            for model in deformables where model.body.category & mask != 0 {
                if let hit = model.body.raycast(from: SIMD3(x1, y1, 0), to: SIMD3(x2, y2, 0)), hit.fraction < nearest {
                    (nearest, normal, id) = (hit.fraction, V2(hit.normal.x, hit.normal.y), model.element?.style.id ?? "")
                }
            }
            guard nearest < 1 else { return .null }
            let point = (a + nearest * (b - a)) * s
            func r1(_ v: Float) -> Value { .double((Double(v) * 10).rounded() / 10) }
            func r3(_ v: Float) -> Value { .double((Double(v) * 1000).rounded() / 1000) }
            return .record(["id": .string(id), "x": r1(point.x), "y": r1(point.y), "nx": r3(normal.x), "ny": r3(normal.y)])
        case "p2d.shapeCast":
            guard let r = num(0), let x1 = num(1), let y1 = num(2), let x2 = num(3), let y2 = num(4) else { return .null }
            let radius = min(max(r, 0.5), 2000) / s
            let a = V2(x1, y1) / s, b = V2(x2, y2) / s
            guard length(b - a) > 0, length(b - a) < 100_000 / s else { return .null }
            guard let hit = world.shapeCast(.circle(center: .zero, radius: radius), from: P2Transform(p: a, q: V2(1, 0)), translation: b - a, mask: layerMask(args, 5)) else { return .null }
            let point = (a + hit.fraction * (b - a)) * s
            func r1(_ v: Float) -> Value { .double((Double(v) * 10).rounded() / 10) }
            return .record(["id": .string(eventID(hit.body)), "x": r1(point.x), "y": r1(point.y), "fraction": .double((Double(hit.fraction) * 1000).rounded() / 1000)])
        case "p2d.boxCast":
            guard let w = num(0), let h = num(1), let x1 = num(2), let y1 = num(3), let x2 = num(4), let y2 = num(5) else { return .null }
            let a = V2(x1, y1) / s, b = V2(x2, y2) / s
            guard length(b - a) > 0, length(b - a) < 100_000 / s else { return .null }
            let half = V2(min(max(w, 0.5), 4000), min(max(h, 0.5), 4000)) / (2 * s)
            let ignore = (args.count > 7 ? args[7].asString : nil).flatMap { body(named: $0) }.map { bodies[$0].id } ?? -1
            guard let hit = world.castBox(halfSize: half, from: a, translation: b - a, ignore: ignore, category: .max, mask: layerMask(args, 6), oneWay: args.count > 8 && args[8].isTruthy) else { return .null }
            let point = (a + hit.fraction * (b - a)) * s
            func r1(_ v: Float) -> Value { .double((Double(v) * 10).rounded() / 10) }
            func r3(_ v: Float) -> Value { .double((Double(v) * 1000).rounded() / 1000) }
            return Self.castShape.make([.string(eventID(hit.body)), r1(point.x), r1(point.y), r3(hit.fraction), r3(hit.normal.x), r3(hit.normal.y), r1(hit.velocity.x * s), r1(hit.velocity.y * s), .bool(hit.oneWay)])
        case "p2d.keys":
            return .list(Set(heldKeyNames.values).sorted().map(Value.string))
        case "p2d.body":
            guard let id = args.first?.asString, let i = body(named: id) else { return .null }
            func r1(_ v: Float) -> Value { .double((Double(v) * 10).rounded() / 10) }
            let b = bodies[i].id, p = world.position(b) * s, v = world.linearVelocity(b) * s
            return Self.bodyShape.make([r1(p.x), r1(p.y), r1(world.angle(b) * 180 / .pi), r1(v.x), r1(v.y), r1(world.angularVelocity(b) * 180 / .pi), .double(Double(world.mass(b)))])
        default:
            return .null
        }
    }

    func watch(_ name: String, _ args: [Value], _ emit: @escaping (Value) -> Void) -> () -> Void {
        let id = name == "p2d.positions" ? "" : (args.first?.asString ?? "")
        let msIndex = name == "p2d.positions" ? 0 : 1
        let floor = Loom2D.minReadBackMs[view?.trust ?? .untrusted] ?? 100
        let requested = msIndex < args.count ? (args[msIndex].asDouble ?? -1) : -1
        let every = max(floor, requested.isFinite && requested >= 0 ? requested : (name == "p2d.positions" ? 250 : 100))
        let key = nextWatcher
        nextWatcher += 1
        watchers[key] = Watcher(name: name, id: id, everyMs: every, last: -.infinity, emit: emit)
        watcherOrder.append(key)
        if let v = value(for: watchers[key]!) { emit(v) }
        return { [weak self] in
            guard let self, self.watchers.removeValue(forKey: key) != nil else { return }
            if let index = self.watcherOrder.firstIndex(of: key) {
                self.watcherOrder.remove(at: index)
            }
        }
    }

    func value(for w: Watcher) -> Value? {
        func r1(_ v: Float) -> Value { .double((Double(v) * 10).rounded() / 10) }
        switch w.name {
        case "p2d.positions":
            var out = LoomRecord()
            for physics in worlds {
                let s = physics.config.scale
                for b in physics.bodies where !b.element.style.id.isEmpty {
                    let p = physics.world.position(b.id) * s
                    out[b.element.style.id] = .list([r1(p.x), r1(p.y), r1(physics.world.angle(b.id) * 180 / .pi)])
                }
            }
            return .record(out)
        default:
            for physics in worlds {
                guard let i = physics.bodies.firstIndex(where: { $0.element.style.id == w.id }) else { continue }
                if w.name == "p2d.angle" { return r1(physics.world.angle(physics.bodies[i].id) * 180 / .pi) }
                let p = physics.world.position(physics.bodies[i].id) * physics.config.scale
                return .list([r1(p.x), r1(p.y)])
            }
            return nil
        }
    }

    func readBack(final: Bool) {
        let now = (secondaries.isEmpty ? clock : worlds.map(\.clock).max() ?? clock) * 1000
        for key in watcherOrder {
            guard var w = watchers[key] else { continue }
            guard final || now - w.last >= w.everyMs else { continue }
            w.last = now
            watchers[key] = w
            if let v = value(for: w) {
                stats.readBacks += 1
                w.emit(v)
            }
        }
    }
}

extension LoomPhysicsPlugin {
    func renderDeformables(alpha: Float) {
        guard let host = container?.renderObject as? LoomPluginLayer else { return }
        for model in deformables where model.dirty {
            guard let element = model.element, let layer = element.renderObject as? LoomPluginLayer else { continue }
            let state = model.body
            let fraction: Float = state.sleeping ? 1 : alpha
            let positions = state.positions.indices.map { state.sample($0, alpha: fraction) }
            let center = positions.reduce(.zero, +) / Float(positions.count)
            model.displayedCenter = center
            func point(_ p: SIMD3<Float>) -> CGPoint { CGPoint(x: CGFloat(p.x), y: CGFloat(p.y)) }
            switch state.kind {
            case .soft:
                let inset = SIMD3(Float(layer.bounds.midX), Float(layer.bounds.midY), 0)
                let transform = deformableTransform(model)
                model.shape.drawBody(positions.map(point), clip: positions.map { point($0 - center + inset) },
                                     transform: view?.composedTransform(element, from: self, transform) ?? transform, of: layer)
            case .rope, .chain, .cloth:
                model.shape.drawEdges(state.edges.filter(\.intact).map { (point(positions[$0.a]), point(positions[$0.b])) },
                                      width: state.kind == .cloth ? 2 : CGFloat(state.radius * 2), of: layer)
            case .fluid, .particles:
                model.shape.drawParticles(positions.map(point), radius: CGFloat(state.radius * (state.kind == .fluid ? 1.45 : 1)), of: layer)
            }
            model.shape.show(in: host, opacity: Float(element.style.opacity))
            model.dirty = false
        }
    }

    func deformableTransform(_ model: P2Deformable) -> LoomPluginTransform {
        var t = LoomPluginLayerPose.identity
        t.m41 = CGFloat(model.displayedCenter.x) - model.layout.x
        t.m42 = CGFloat(model.displayedCenter.y) - model.layout.y
        return t
    }
}

protocol P2ParticleRenderer: AnyObject {
    var layer: CALayer { get }
    var drawableWaitMs: Double { get }
    func draw(_ particles: P2Particles, size: CGSize, scale: CGFloat)
}

final class P2MetalParticleRenderer: P2ParticleRenderer {
    static let textureMemoryCap = 24 << 20
    static let framesInFlight = 3

    struct Shared {
        let device: MTLDevice
        let queue: MTLCommandQueue
        let pipeline: MTLRenderPipelineState
    }

    static var sharedState: Shared?
    static var failed = false

    static func shared() -> Shared? {
        if let s = sharedState { return s }
        if failed { return nil }
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: shaderSource, options: nil),
              let vertex = library.makeFunction(name: "loom2dParticleVertex"), let fragment = library.makeFunction(name: "loom2dParticleFragment") else {
            failed = true
            return nil
        }
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = vertex
        d.fragmentFunction = fragment
        let a = d.colorAttachments[0]!
        a.pixelFormat = .bgra8Unorm
        a.isBlendingEnabled = true
        a.sourceRGBBlendFactor = .one
        a.sourceAlphaBlendFactor = .one
        a.destinationRGBBlendFactor = .oneMinusSourceAlpha
        a.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: d) else {
            failed = true
            return nil
        }
        let s = Shared(device: device, queue: queue, pipeline: pipeline)
        sharedState = s
        return s
    }

    static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;
    struct Instance { float2 pos; float2 ax; float2 ay; uint color; uint shape; };
    struct VOut { float4 position [[position]]; float2 uv; float4 color; uint shape [[flat]]; };
    vertex VOut loom2dParticleVertex(uint vid [[vertex_id]], uint iid [[instance_id]], const device Instance *instances [[buffer(0)]], constant float2 &viewport [[buffer(1)]]) {
        Instance i = instances[iid];
        float2 c = float2((vid & 1) ? 1.0 : -1.0, (vid & 2) ? 1.0 : -1.0);
        float2 p = i.pos + i.ax * c.x + i.ay * c.y;
        VOut o;
        o.position = float4(p.x / viewport.x * 2.0 - 1.0, 1.0 - p.y / viewport.y * 2.0, 0.0, 1.0);
        o.uv = c;
        o.color = unpack_unorm4x8_to_float(i.color);
        o.shape = i.shape;
        return o;
    }
    fragment float4 loom2dParticleFragment(VOut in [[stage_in]]) {
        float d = in.shape == 1 ? length(in.uv) : max(abs(in.uv.x), abs(in.uv.y));
        float w = max(fwidth(d), 0.001);
        float a = 1.0 - smoothstep(1.0 - w, 1.0, d);
        return in.color * a;
    }
    """

    let shared: Shared
    let metalLayer = CAMetalLayer()
    var layer: CALayer { metalLayer }
    var drawableWaitMs: Double = 0
    let inFlight = DispatchSemaphore(value: P2MetalParticleRenderer.framesInFlight)

    init?() {
        guard let s = P2MetalParticleRenderer.shared() else { return nil }
        shared = s
        metalLayer.device = s.device
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.isOpaque = false
        metalLayer.framebufferOnly = true
        if #available(macOS 10.13.2, *) { metalLayer.maximumDrawableCount = P2MetalParticleRenderer.framesInFlight }
        metalLayer.allowsNextDrawableTimeout = true
        metalLayer.zPosition = 1000
    }

    func draw(_ particles: P2Particles, size: CGSize, scale: CGFloat) {
        drawableWaitMs = 0
        guard (1...16_384).contains(size.width), (1...16_384).contains(size.height) else { return }
        var s = scale.isFinite ? min(max(1, scale), 8) : 1
        let perScale = Double(size.width * size.height) * 4 * Double(P2MetalParticleRenderer.framesInFlight)
        if perScale * Double(s * s) > Double(P2MetalParticleRenderer.textureMemoryCap) {
            s = max(0.5, CGFloat((Double(P2MetalParticleRenderer.textureMemoryCap) / perScale).squareRoot()))
        }
        let drawable = CGSize(width: min(16_384, max(1, floor(size.width * s))),
                              height: min(16_384, max(1, floor(size.height * s))))
        if metalLayer.contentsScale != s { metalLayer.contentsScale = s }
        if metalLayer.drawableSize != drawable { metalLayer.drawableSize = drawable }
        let n = particles.count
        guard inFlight.wait(timeout: .now()) == .success else { return }
        let waitStart = DispatchTime.now().uptimeNanoseconds
        let next = metalLayer.nextDrawable()
        drawableWaitMs = Double(DispatchTime.now().uptimeNanoseconds - waitStart) / 1e6
        guard let target = next, let commands = shared.queue.makeCommandBuffer() else {
            inFlight.signal()
            return
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        let instances = (0..<n).map(particles.instance)
        if n > 0, let buffer = shared.device.makeBuffer(bytes: instances, length: n * MemoryLayout<P2ParticleInstance>.stride, options: .storageModeShared),
           let encoder = commands.makeRenderCommandEncoder(descriptor: pass) {
            var viewport = SIMD2<Float>(Float(size.width), Float(size.height))
            encoder.setRenderPipelineState(shared.pipeline)
            encoder.setVertexBuffer(buffer, offset: 0, index: 0)
            encoder.setVertexBytes(&viewport, length: MemoryLayout<SIMD2<Float>>.stride, index: 1)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: n)
            encoder.endEncoding()
        } else if let encoder = commands.makeRenderCommandEncoder(descriptor: pass) {
            encoder.endEncoding()
        }
        let semaphore = inFlight
        commands.addCompletedHandler { _ in semaphore.signal() }
        commands.present(target)
        commands.commit()
    }
}

final class P2LayerParticleRenderer: P2ParticleRenderer {
    static let maxLayers = 300
    let layer = CALayer()
    let drawableWaitMs: Double = 0
    private struct LayerSlot {
        let layer: CALayer
        var shownColor: UInt32?
    }

    private var pool: [LayerSlot] = []

    init() {
        layer.zPosition = 1000
    }

    func draw(_ particles: P2Particles, size: CGSize, scale: CGFloat) {
        let n = min(particles.count, P2LayerParticleRenderer.maxLayers)
        while pool.count < n {
            let l = CALayer()
            l.actions = ["position": NSNull(), "bounds": NSNull(), "transform": NSNull(), "backgroundColor": NSNull(), "opacity": NSNull(), "hidden": NSNull()]
            layer.addSublayer(l)
            pool.append(LayerSlot(layer: l))
        }
        for i in 0..<pool.count {
            let l = pool[i].layer
            guard i < n else {
                l.isHidden = true
                continue
            }
            let p = particles.instance(i)
            let hw = CGFloat(hypot(p.axx, p.axy)), hh = CGFloat(hypot(p.ayx, p.ayy))
            l.isHidden = false
            l.bounds = CGRect(x: 0, y: 0, width: hw * 2, height: max(hh * 2, 0.5))
            l.position = CGPoint(x: CGFloat(p.px), y: CGFloat(p.py))
            l.transform = CATransform3DMakeRotation(CGFloat(atan2(p.axy, p.axx)), 0, 0, 1)
            l.cornerRadius = particles.shape[i] == 1 ? hw : 0
            if pool[i].shownColor != p.color {
                let a = CGFloat(p.color >> 24) / 255
                let scale: CGFloat = a > 0 ? 1 / (a * 255) : 0
                l.backgroundColor = CGColor.loomSRGB(red: CGFloat(p.color & 0xFF) * scale, green: CGFloat(p.color >> 8 & 0xFF) * scale, blue: CGFloat(p.color >> 16 & 0xFF) * scale, alpha: a)
                pool[i].shownColor = p.color
            }
        }
    }
}
