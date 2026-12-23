import Foundation
import LoomSIMD
import LoomCore
import LoomUI
import Loom3DPhysics
import LoomModelPayload
import LoomGame

public enum Loom3D {
    private static var installed = false

    public static var modelLoader: ((_ name: String, _ completion: @escaping (Data?) -> Void) -> Void)?

    public static func registerModelPayload(name: String, data: Data) {
        ModelLibrary.registerPayload(name: name, data: data)
    }

    public static func registerModel(name: String, payload: ModelPreviewPayload) {
        ModelLibrary.register(name: name, payload: payload)
    }

    public static func unregisterModel(name: String) {
        ModelLibrary.unregister(name: name)
    }

    public static func clearModelCache() {
        ModelLibrary.clearCache()
    }

    public static func install() {
        guard !installed else { return }
        installed = true
        LoomPlugins.register { view, document in
            LoomScenePlugin.applies(to: document) ? LoomScenePlugin(view: view) : nil
        }
        for f in LoomStandardLibrary.g3d.functions {
            let name = f.name
            switch f.kind {
            case .action:
                LoomStandardLibrary.pluginActions[name] = { args, call in
                    guard let view = call.origin as? LoomView, let p = view.plugin(LoomScenePlugin.self) else { return }
                    p.perform(name, args)
                }
            default:
                LoomStandardLibrary.scopedPluginQueries[name] = { args, origin in
                    (origin as? LoomView)?.plugin(LoomScenePlugin.self)?.query(name, args) ?? .null
                }
            }
        }
    }

    public static var headless = false

    public static var forceNoMetal: Bool {
        get { Metal3D.disabled }
        set { Metal3D.disabled = newValue }
    }
}

public struct LoomSceneStats {
    public var nodes = 0
    public var frames = 0
    public var draws = 0
    public var ticks = 0
    public var lastFrameMs: Double = 0
    public var maxFrameMs: Double = 0
    public var totalFrameMs: Double = 0
    public var gpuMs: Double = 0
    public var drawCalls = 0
    public var instances = 0
    public var triangles = 0
    public var culled = 0
    public var skipped = 0
    public var drawableBytes = 0
    public var drawableWaitMs: Double = 0
    public var panelTextureBytes = 0
    public var running = false
    public var paused = false
    public var metal = false
    public init() {}
}

public final class LoomScenePlugin: LoomViewPlugin {
    struct Camera: Equatable {
        var kind = "perspective"
        var fov: Float = 50
        var size: Float = 10
        var position = F3(0, 6, 10)
        var target = F3(0, 0, 0)
        var follow = ""
        var offset = F3(0, 7, 7)
        var smoothing: Float = 0.15
        var ortho = false
    }

    struct Config {
        var camera = Camera()
        var background: UInt32 = 0
        var fog: (Float, Float)? = nil
        var fogColor: UInt32? = nil
        var shadows = true
        var paused = false
        var idleFps: Double = 0
        var gravity = F3(0, -9.81, 0)
        var fields: [LoomPhysicsField] = []
        var fieldSpec = Value.null
        var seed: UInt64 = 1
        var ascii: Ascii3DConfig? = nil
        var vignette: Float = 0
        var tiltShift: TiltShift3D? = nil
        var shadowStrength: Float = 0.65
        var shadowAmbient: Float = 1
        var contactShadows = true
        var hoverPaused = false
        var frost: Float = 0
        var gust: Float = 1
        var wetness: Float = 0
        var mist: Float = 0
        var clouds = F4.zero
        var cloudSpeed: F3?
    }

    public static func applies(to document: Document) -> Bool {
        document.nodes.contains { n in n.props.contains { $0.key == .scene3d } }
    }

    weak var view: LoomView?
    public let scene = Scene3DModel()
    public internal(set) weak var container: Element?
    var config = Config()
    var configValue: Value = .null
    var renderer: SceneRenderer?
    let hostStorage = ScenePluginHostStorage()
    var triedMetal = false
    var stopFrames: (() -> Void)?
    var handlers: Set<String> = []
    var keyParameters = 1
    var animationEventParameters = 1
    var ticking = false
    var asciiAnimating = false
    var hoverPoint: CGPoint?
    var pendingTap: (point: CGPoint, travel: CGFloat)?
    var pressing = false
    static let tapSlop: CGFloat = 4
    var hoveredId = ""
    var lastTick: Double = 0
    var slowFrames = 0
    var needsDraw = true
    var skippedFrames: UInt32 = 0
    static let sustainedSkips = 8
    var followTarget: F3?
    var followSettled = true
    var cameraOverride: (eye: F3, target: F3, up: F3, fov: Float?)?
    var keysDown: Set<UInt16> = []
    var heldKeyNames: [UInt16: String] = [:]
    var focused = false
    var uniforms = Uniforms3D()
    var planes: [F4] = Array(repeating: F4(0, 0, 0, 0), count: 6)
    var viewProj = M4(diagonal: F4(1, 1, 1, 1))
    var eye = F3(0, 0, 0)
    var lookTarget = F3(0, 0, -1)
    var size = CGSize.zero
    var physics: ScenePhysics?
    var physicsAwake = false
    let game = Scene3DGame()
    var eventIds: [(String, String, String, Value)] = []
    private var requestedModels: Set<String> = []
    private var loadedModels: [String: Model3DAsset] = [:]
    private var loadedModelBytes = 0
    public var physicsStats: ScenePhysicsStats? { physics?.stats }
    public internal(set) var stats = LoomSceneStats()
    public var onFrame: ((LoomSceneStats) -> Void)?
    static let slowFramesToPause = 30
    static let shadowMapSize = 1024

    let usesPanels: Bool
    let index: Int
    let hostsSeveralScenes: Bool
    private(set) var extras: [LoomScenePlugin] = []
    private weak var group: LoomScenePlugin?
    private weak var pressedScene: LoomScenePlugin?
    public static let maxScenes = 4
    var placements: [ObjectIdentifier: PanelPlacement] = [:]
    var panelTextures: [ObjectIdentifier: PanelTexture] = [:]
    var panelRastersDeferred = false
    var panelsBehind = false
    public var needs: LoomPluginNeeds { usesPanels ? [.transforms, .hitMapping] : [] }
    public var transformOrder: Int { 200 }

    init(view: LoomView, index: Int = 0) {
        self.view = view
        self.index = index
        let doc = view.runtime.document
        usesPanels = index == 0 && doc.nodes.contains { n in n.props.contains { $0.key == .panel3d } }
        hostsSeveralScenes = index == 0 && LoomScenePlugin.hostsSeveralScenes(doc)
        handlers = Set(doc.handlers.map { $0.name })
        keyParameters = doc.handlers.first(where: { $0.name == "key" })?.parameters ?? 1
        animationEventParameters = doc.handlers.first(where: { $0.name == "animationEvent" })?.parameters ?? 1
        ticking = index == 0 && handlers.contains("tick")
        game.fixedTicking = index == 0 && handlers.contains("fixedTick")
        scene.trust = view.trust
        scene.limits = SceneLimits.forTrust(view.trust)
        scene.allowsPhysics = view.trust == .app || view.models == nil
        scene.modelResolver = { [weak self] name, trust in
            self?.resolveModel(named: name, trust: trust)
        }
        if usesPanels {
            LoomPanelContents.watch()
            hostStorage.panelContentsObserver = NotificationCenter.default.addObserver(forName: LoomPanelContents.changed, object: nil, queue: .main) { [weak self] _ in
                self?.panelContentsChanged()
            }
        }
    }

    private func resolveModel(named name: String, trust: LoomTrust) -> Model3DAsset? {
        if let lead = group { return lead.resolveModel(named: name, trust: trust) }
        guard (1...200).contains(name.utf8.count) else { return nil }
        if let source = view?.models {
            guard let data = source.modelPayloadData(named: name) else { return nil }
            return ModelLibrary.asset(named: name, sourceScope: source.modelAssetScope, data: data, trust: trust)
        }
        guard trust == .app else { return nil }
        if let asset = loadedModels[name] ?? ModelLibrary.asset(named: name, trust: trust) {
            return asset
        }
        guard let loader = Loom3D.modelLoader, requestedModels.count < 64,
              requestedModels.insert(name).inserted else { return nil }
        loader(name) { [weak self] data in
            DispatchQueue.main.async {
                guard let self, let data, self.loadedModels[name] == nil else { return }
                var limits = ModelLibrary.limits(for: trust)
                let remaining = limits.maxPayloadBytes - self.loadedModelBytes
                limits.maxPayloadBytes = remaining
                guard let asset = try? Model3DAsset(id: name, data: data, limits: limits),
                      asset.byteCost <= remaining else { return }
                self.loadedModels[name] = asset
                self.loadedModelBytes += asset.byteCost
                for scene in [self] + self.extras where scene.scene.refreshPendingModels() {
                    scene.needsDraw = true
                    scene.schedule()
                }
            }
        }
        return nil
    }

    public static func hostsSeveralScenes(_ document: Document) -> Bool {
        var parents = [Int](repeating: -1, count: document.nodes.count)
        var scenes: [Int] = []
        for (i, n) in document.nodes.enumerated() {
            for c in n.children where c >= 0 && Int(c) < parents.count { parents[Int(c)] = i }
            if n.kind == .scene3D, n.props.contains(where: { $0.key == .scene3d }) { scenes.append(i) }
        }
        guard scenes.count == 1 else { return scenes.count > 1 }
        var p = parents[scenes[0]]
        var steps = 0
        while p >= 0, steps < parents.count {
            if [.forEach, .list, .hlist].contains(document.nodes[p].kind) { return true }
            p = parents[p]
            steps += 1
        }
        return false
    }

    public static let pluginEngine190 = "1.9.0"
    public static let legacyParticleSystems = 16

    public static func pluginEngine190Feature(_ document: Document) -> String? {
        var particleSystems = 0
        func unicode(_ v: Value?) -> Bool {
            guard let s = v?.asString else { return false }
            return !LoomGlyphScalars.extended(in: s).isEmpty
        }
        func glyphRecord(_ record: LoomRecord) -> String? {
            if record["materialColors"] != nil { return "Model .materialColors" }
            if record["kind"]?.asString == "particles" { particleSystems += 1 }
            if case let .record(p)? = record["particles"] {
                if unicode(p["glyphs"]) || unicode(p["splash"]) { return "Unicode glyphs in Particles3D" }
                if case let .record(splash)? = p["splash"], unicode(splash["glyphs"]) { return "Unicode glyphs in Particles3D" }
            }
            if case let .record(g)? = record["grass"], unicode(g["glyphs"]) { return "Unicode glyphs in GlyphGrass" }
            if case let .record(m)? = record["material"] {
                if unicode(m["alphabet"]) { return "Unicode glyphs in .material(.glyphs) or .material(.water)" }
                if case let .record(map)? = m["alphabets"] {
                    for key in map.keys {
                        if unicode(map[key]) { return "Unicode glyphs in .glyphs(alphabets:)" }
                        if case let .record(variant)? = map[key], unicode(variant["alphabet"]) { return "Unicode glyphs in .glyphs(alphabets:)" }
                    }
                }
            }
            return nil
        }
        for node in document.nodes {
            for prop in node.props where prop.key == .node3d {
                switch prop.value {
                case let .constant(.record(record)):
                    if let feature = glyphRecord(record) { return feature }
                case .constant, .binding, .action:
                    continue
                case let .expr(index):
                    guard document.exprs.indices.contains(Int(index)) else { continue }
                    var particles = false
                    for instruction in document.exprs[Int(index)].code {
                        switch instruction {
                        case let .makeRecord(literal):
                            if literal.keys.contains("materialColors") { return "Model .materialColors" }
                        case let .push(value):
                            if value.asString == "particles" { particles = true }
                            if unicode(value) { return "Unicode glyphs in a 3D node" }
                            if case let .record(record) = value, let feature = glyphRecord(record) { return feature }
                        default:
                            continue
                        }
                    }
                    if particles { particleSystems += 1 }
                }
            }
        }
        if particleSystems > legacyParticleSystems { return "more than \(legacyParticleSystems) Particles3D systems in one document" }
        return nil
    }

    static let releaseHiddenAfter: Double = 3
    static var trimModelsAfter: Double = 10
    private(set) static var liveScenes = 0
    private static var trimModels: DispatchWorkItem?
    private var countsAsLive = false

    func enterLive() {
        guard !countsAsLive else { return }
        countsAsLive = true
        Self.liveScenes += 1
        Self.trimModels?.cancel()
        Self.trimModels = nil
    }

    private func leaveLive() {
        guard countsAsLive else { return }
        countsAsLive = false
        Self.liveScenes -= 1
        guard Self.liveScenes == 0 else { return }
        let work = DispatchWorkItem { if LoomScenePlugin.liveScenes == 0 { ModelLibrary.clearCache() } }
        Self.trimModels = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.trimModelsAfter, execute: work)
    }
    public func detach(_ view: LoomView) {
        for extra in extras { extra.detach(view) }
        extras = []
        leaveLive()
        stopObservingWindow()
        stop()
        physics?.removeAll()
        physics = nil
        removeLayers()
    }

    deinit {
        leaveLive()
        stopFrames?()
    }

    func findContainer(_ root: Element) -> Element? {
        if let c = container, c.style.scene3d != .null, isAttached(c, root) { return c }
        if root.kind == .scene3D, root.style.scene3d != .null { return root }
        var found: Element?
        root.forEachDescendant { e in if found == nil, e.kind == .scene3D, e.style.scene3d != .null { found = e } }
        return found
    }

    func isAttached(_ e: Element, _ root: Element) -> Bool {
        var p: Element? = e
        while let x = p, x !== root { p = x.parent }
        return p != nil
    }

    public func didRender(_ view: LoomView) {
        guard let root = view.runtime.root, let c = findContainer(root) else {
            container = nil
            stop()
            if !extras.isEmpty { syncExtras(view, root: view.runtime.root, primary: nil) }
            return
        }
        bind(c, view)
        if hostsSeveralScenes { syncExtras(view, root: root, primary: c) }
    }

    func syncExtras(_ view: LoomView, root: Element?, primary: Element?) {
        var found: [Element] = []
        root?.forEachDescendant { e in
            if found.count < Self.maxScenes - 1, e !== primary, e.kind == .scene3D, e.style.scene3d != .null { found.append(e) }
        }
        var spare = extras
        var next: [LoomScenePlugin] = []
        for c in found {
            if let i = spare.firstIndex(where: { $0.container === c }) {
                next.append(spare.remove(at: i))
            } else {
                let extra = LoomScenePlugin(view: view, index: 1)
                extra.group = self
                extra.windowChanged(view)
                next.append(extra)
            }
        }
        for gone in spare { gone.detach(view) }
        extras = next
        for (extra, c) in zip(next, found) { extra.bind(c, view) }
    }

    func bind(_ c: Element, _ view: LoomView) {
        scene.trust = view.trust
        scene.limits = SceneLimits.forTrust(view.trust)
        if container !== c {
            container = c
            scene.structureDirty = true
            needsDraw = true
        }
        if c.style.scene3d != configValue {
            let camera = config.camera
            applyConfig(c.style.scene3d)
            if config.camera != camera { noteInteraction() }
        }
        attachLayer(c)
        if scene.sync(c) { needsDraw = true }
        if scene.usesMaterialShaders { syncMaterialTextures(view) }
        asciiAnimating = config.ascii.map { $0.animate && ($0.animatesWithoutNodes || scene.hasAnimatedAsciiNodes) } ?? false
        if scene.hasTerrainWork {
            renderer?.metal.prepareTerrainPipeline()
        }
        if scene.hasPendingModels && scene.refreshPendingModels() { needsDraw = true }
        if usesPanels {
            markTouchedPanels(view)
            if panelTextures.values.contains(where: { $0.dirty }) { needsDraw = true }
        }
        if scene.bodiesChanged || (game.fixedTicking && physics == nil) { syncPhysics() }
        if c.frame.size != size {
            size = c.frame.size
            needsDraw = true
        }
        focusIfNeeded(view)
        if !scene.modelEvents.isEmpty { dispatchModelEvents(view) }
        schedule()
    }

    func syncMaterialTextures(_ view: LoomView) {
        scene.shaderLibrary = view.shaderLibraryKey
        scene.scale = Float(windowScale(view))
        var wanted = Set<Value>()
        for n in scene.nodes {
            if let t = n.materialShader?.textures, t != .null { wanted.insert(t) }
        }
        if scene.materialTextures.keys.contains(where: { !wanted.contains($0) }) {
            scene.materialTextures = scene.materialTextures.filter { wanted.contains($0.key) }
        }
        for t in wanted where scene.materialTextures[t] == nil {
            if let inputs = LoomMaterialTextures(t, view: view, element: container, changed: { [weak self] in
                self?.needsDraw = true
                self?.schedule()
            }) {
                scene.materialTextures[t] = inputs
            }
        }
        for inputs in scene.materialTextures.values { inputs.refresh() }
    }

    func applyConfig(_ v: Value) {
        configValue = v
        var c = Config()
        if case let .record(r) = v {
            var cam = Camera()
            if let camera = r["camera"] {
                if case let .record(cr) = camera {
                    cam.kind = cr["case"]?.asString ?? "perspective"
                    switch cam.kind {
                    case "ortho":
                        cam.ortho = true
                        cam.size = max(0.01, Scene3DModel.float(cr["size"] ?? cr["_0"], 10))
                        cam.position = Scene3DModel.vec(cr["position"], F3(10, 10, 10))
                    case "follow":
                        cam.follow = cr["_0"]?.asString ?? cr["id"]?.asString ?? ""
                        cam.offset = Scene3DModel.vec(cr["offset"], F3(0, 7, 7))
                        cam.smoothing = max(0, min(5, Scene3DModel.float(cr["smoothing"], 0.15)))
                        if let s = cr["size"] {
                            cam.ortho = true
                            cam.size = max(0.01, Scene3DModel.float(s, 10))
                        }
                        cam.fov = Scene3DModel.float(cr["fov"], 45)
                    default:
                        cam.fov = Scene3DModel.float(cr["fov"] ?? cr["_0"], 50)
                        cam.position = Scene3DModel.vec(cr["position"], F3(0, 6, 10))
                    }
                    cam.target = Scene3DModel.vec(cr["target"], F3(0, 0, 0))
                } else if camera.asString == "ortho" {
                    cam.kind = "ortho"
                    cam.ortho = true
                    cam.position = F3(10, 10, 10)
                }
            }
            cam.fov = max(1, min(170, cam.fov))
            c.camera = cam
            c.background = Scene3DModel.color(r["background"], 0)
            if let f = r["fog"]?.asList, f.count == 2 {
                c.fog = (Scene3DModel.float(f[0], 10), Scene3DModel.float(f[1], 40))
            }
            if let fc = r["fogColor"] { c.fogColor = Scene3DModel.color(fc, 0xFFFF_FFFF) }
            c.gravity = Scene3DModel.vec(r["gravity"], F3(0, -9.81, 0))
            c.fieldSpec = r["fields"] ?? .null
            c.fields = LoomPhysicsField.parse(r["fields"], dimensions: 3)
            if let seed = r["seed"]?.asDouble, seed.isFinite { c.seed = UInt64(max(1, min(abs(seed), 9_007_199_254_740_991))) }
            c.shadows = r["shadows"]?.isTruthy ?? true
            c.paused = r["paused"]?.isTruthy ?? false
            if let fps = r["idleFps"]?.asDouble, fps.isFinite, fps > 0 { c.idleFps = min(fps, LoomScenePlugin.ambientFps).rounded() } else { c.idleFps = 0 }
            c.ascii = Ascii3DConfig(r["ascii"])
            c.vignette = Scene3DModel.float(r["vignette"], 0).clamped(0...1)
            c.tiltShift = TiltShift3D(r["tiltShift"])
            c.shadowStrength = Scene3DModel.float(r["shadowStrength"], 0.65).clamped(0...1)
            c.shadowAmbient = Scene3DModel.float(r["shadowAmbient"], 1).clamped(0...1)
            c.contactShadows = r["contactShadows"]?.isTruthy ?? true
            c.hoverPaused = r["hoverPaused"]?.isTruthy ?? false
            c.frost = Scene3DModel.float(r["frost"], 0).clamped(0...1)
            c.gust = Scene3DModel.float(r["gust"], 1).clamped(0...6)
            c.wetness = Scene3DModel.float(r["wetness"], 0).clamped(0...1)
            c.mist = Scene3DModel.float(r["mist"], 0).clamped(0...1)
            if case let .record(cr)? = r["cloudShadows"] {
                c.clouds = F4(Scene3DModel.float(cr["coverage"], 0.5).clamped(0...1), Scene3DModel.float(cr["scale"], 12).clamped(0.5...500),
                              Scene3DModel.float(cr["softness"], 0.5).clamped(0...1), Scene3DModel.float(cr["darkness"], 0.6).clamped(0...1))
                if let l = cr["speed"]?.asList, l.count >= 2 {
                    c.cloudSpeed = F3(Scene3DModel.float(l[0], 0).clamped(-100...100), 0, Scene3DModel.float(l[1], 0).clamped(-100...100))
                }
            } else if r["cloudShadows"]?.isTruthy == true {
                c.clouds = F4(0.5, 12, 0.5, 0.6)
            }
        }
        if c.camera.follow != config.camera.follow {
            followTarget = nil
            game.rig = LoomCameraRig()
            game.lastTarget = nil
        }
        let fieldsChanged = c.fieldSpec != config.fieldSpec
        config = c
        scene.wind = LoomScenePlugin.wind(c.fieldSpec)
        physics?.fields = c.fields
        physics?.seed = c.seed
        if fieldsChanged { physics?.wakeAll(); physicsAwake = true }
        physics?.setGravity(c.gravity)
        physics?.resume()
        applyGameConfig(v.asRecord)
        stats.paused = c.paused
        slowFrames = 0
        needsDraw = true
    }

    func asciiDetailRects() -> ([SIMD4<Float>], Int) {
        var rects: [SIMD4<Float>] = []
        var level = 2
        for n in scene.nodes where n.hasBounds && n.shown && (n.asciiStyle == AsciiNodeStyle.heroDetail.rawValue || n.asciiStyle == AsciiNodeStyle.standardDetail.rawValue) {
            var lo = SIMD2<Float>(repeating: .greatestFiniteMagnitude), hi = SIMD2<Float>(repeating: -.greatestFiniteMagnitude)
            var visible = true
            for corner in 0 ..< 8 {
                let p = F3(corner & 1 == 0 ? n.lo.x : n.hi.x, corner & 2 == 0 ? n.lo.y : n.hi.y, corner & 4 == 0 ? n.lo.z : n.hi.z)
                let c = viewProj * F4(p, 1)
                guard c.w > 1e-3 else { visible = false; break }
                let uv = SIMD2<Float>((c.x / c.w + 1) / 2, (1 - c.y / c.w) / 2)
                lo = simd_min(lo, uv)
                hi = simd_max(hi, uv)
            }
            guard visible, hi.x > 0, hi.y > 0, lo.x < 1, lo.y < 1 else { continue }
            rects.append(SIMD4(lo.x, lo.y, hi.x, hi.y))
            level = max(level, Int(n.asciiDetail))
            if rects.count >= 32 { break }
        }
        return (rects, level)
    }

    static func wind(_ fields: Value) -> F3 {
        var total = F3.zero
        for item in (fields.asList ?? []).prefix(16) {
            guard case let .record(r) = item, r["case"]?.asString == "wind" else { continue }
            let v = Scene3DModel.vec(r["vector"], .zero)
            let strength = Scene3DModel.float(r["strength"], 1)
            guard v.x.isFinite, v.y.isFinite, v.z.isFinite, strength.isFinite else { continue }
            total += v * max(-100, min(100, strength))
        }
        return total.clamped(lowerBound: F3(repeating: -100), upperBound: F3(repeating: 100))
    }

    var wantsClock: Bool {
        guard slowFrames < Self.slowFramesToPause else { return false }
        return scene.hasTerrainWork || !config.paused && (scene.moving || scene.tweening || scene.animatingModels || ticking || game.fixedTicking || !followSettled || panelAnimating || physicsAwake || asciiAnimating || scene.swayingGrass || scene.hasWater || scene.swaying || scene.shimmering || scene.particlesActive || scene.dust.alive(at: scene.time) || renderer?.resourcesPending == true)
    }

    static let ambientFps: Double = 60
    static let ambientAfter: Double = 1.5
    var lastInteraction: Double = 0
    private(set) var clockFps: Double = 0
    private var lastTickAt: Double = 0

    var wantsFullRate: Bool {
        let input = ScenePluginPolicy.isInputActive(now: mediaTime(), lastInteraction: lastInteraction, ambientAfter: Self.ambientAfter, pressing: pressing, hasKeysDown: !keysDown.isEmpty, gesture: view?.pointerGestureActive ?? false)
        return ScenePluginPolicy.wantsFullRate(input: input, pending: scene.hasTerrainWork || renderer?.resourcesPending == true, idleFps: config.idleFps,
                                               motion: !followSettled || physicsAwake || game.fixedTicking || ticking || panelAnimating || !(physics?.navAgents.isEmpty ?? true))
    }

    var targetFps: Double {
        ScenePluginPolicy.targetFps(fullRate: wantsFullRate, idleFps: config.idleFps, ambientFps: Self.ambientFps)
    }

    func noteInteraction() {
        lastInteraction = mediaTime()
        if clockFps != 0 { resubscribe() }
    }

    func resubscribe() {
        guard let view, let previous = stopFrames else { return }
        clockFps = targetFps
        stopFrames = view.loomFrames(maxFps: clockFps) { [weak self] dt in self?.tick(dt) }
        previous()
    }

    func syncPhysics() {
        scene.bodiesChanged = false
        if physics == nil {
            guard scene.hasBodies || game.fixedTicking, let view else { return }
            let ph = ScenePhysics(trust: view.trust, gravity: config.gravity, handlers: handlers)
            physics = ph
            applyTiming(ph, configValue.asRecord)
        }
        guard let ph = physics else { return }
        ph.fields = config.fields
        ph.seed = config.seed
        scene.update()
        ph.sync(scene)
        physicsAwake = !ph.sleeping
    }

    func schedule() {
        guard let view else { return }
        if wantsClock {
            if stopFrames == nil {
                stats.running = true
                clockFps = targetFps
                stopFrames = view.loomFrames(maxFps: clockFps) { [weak self] dt in self?.tick(dt) }
            }
        } else {
            stop()
            if needsDraw && slowFrames < Self.slowFramesToPause {
                render(dt: 0)
            } else if needsDraw && usesPanels {
                placePausedPanels()
            }
        }
    }

    func stop() {
        stopFrames?()
        stopFrames = nil
        stats.running = false
    }

    public func tick(_ dt: Double) {
        guard let view, slowFrames < Self.slowFramesToPause else { stop(); return }
        stats.drawableWaitMs = 0
        let t0 = DispatchTime.now().uptimeNanoseconds
        let now = mediaTime()
        let gap = dt <= 0 && lastTickAt > 0 ? now - lastTickAt : dt
        lastTickAt = now
        let step = min(max(gap, 0), 0.1)
        if scene.hasTerrainWork {
            let ready = scene.prepareTerrainHeights()
            if scene.bodiesChanged || (game.fixedTicking && physics == nil) { syncPhysics() }
            guard ready else { return }
            scene.buildTerrainChunks()
            needsDraw = true
        }
        if config.paused {
            if needsDraw { render(dt: 0) }
            if !scene.hasTerrainWork { stop() }
            return
        }
        scene.time += step
        if let ph = physics, physicsAwake || ph.followers > 0 || game.fixedTicking || !ph.navAgents.isEmpty { _ = ph.advance(step) }
        scene.update(dt: Float(step))
        if let ph = physics, ph.staticTweens > 0 { ph.placeStaticTweens() }
        if ticking { runTick(step, view) }
        if !scene.modelEvents.isEmpty { dispatchModelEvents(view) }
        render(dt: step, updated: true)
        if physics != nil { physicsEvents(view) }
        let ms = max(0, Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6 - (renderer?.stats.drawableWaitMs ?? 0))
        stats.frames += 1
        stats.lastFrameMs = ms
        stats.maxFrameMs = max(stats.maxFrameMs, ms)
        stats.totalFrameMs += ms
        if ms > scene.limits.frameBudgetMs * LoomScenePlugin.unoptimizedSlowdown {
            slowFrames += 1
            if slowFrames >= LoomScenePlugin.slowFramesToPause {
                config.paused = true
                stats.paused = true
                stop()
                return
            }
        } else {
            slowFrames = 0
        }
        onFrame?(stats)
        if !wantsClock {
            stop()
        } else if targetFps != clockFps {
            resubscribe()
        }
    }

    private func dispatchModelEvents(_ view: LoomView) {
        guard handlers.contains("animationEvent") else {
            scene.modelEvents.removeAll(keepingCapacity: true)
            return
        }
        let queued = scene.modelEvents
        scene.modelEvents.removeAll(keepingCapacity: true)
        for ev in queued {
            let args: [Value]
            if animationEventParameters >= 3 {
                args = [.string(ev.name), .string(ev.id), .string(ev.clip)]
            } else if animationEventParameters == 2 {
                args = [.string(ev.name), .string(ev.id)]
            } else {
                args = [.string(ev.name)]
            }
            _ = view.handle("animationEvent", args)
        }
    }

    func physicsEvents(_ view: LoomView) {
        guard let ph = physics else { return }
        guard !ph.contacts.isEmpty || !ph.sensors.isEmpty || !ph.notes.isEmpty else { return settle(view, ph) }
        let notes = ph.notes
        ph.notes.removeAll(keepingCapacity: true)
        eventIds.removeAll(keepingCapacity: true)
        for c in ph.contacts {
            let a = c.a.map { scene.idOf($0) } ?? "", b = c.b.map { scene.idOf($0) } ?? ""
            if a.isEmpty && b.isEmpty { continue }
            eventIds.append(("collide3d", a, b, r3(c.speed)))
        }
        for (sensor, other) in ph.sensors {
            eventIds.append(("sensor3d", sensor.map { scene.idOf($0) } ?? "", other.map { scene.idOf($0) } ?? "", .null))
        }
        ph.contacts.removeAll(keepingCapacity: true)
        ph.sensors.removeAll(keepingCapacity: true)
        for (name, a, b, speed) in eventIds {
            _ = view.handle(name, name == "collide3d" ? [.string(a), .string(b), speed] : [.string(a), .string(b)])
        }
        eventIds.removeAll(keepingCapacity: true)
        for (name, args) in notes { _ = view.handle(name, args) }
        settle(view, ph)
    }

    func settle(_ view: LoomView, _ ph: ScenePhysics) {
        guard let live = physics, live === ph else { return }
        let awake = !live.sleeping
        if physicsAwake && !awake, handlers.contains("settle3d") {
            physicsAwake = false
            _ = view.handle("settle3d")
            physicsAwake = !live.sleeping
            return
        }
        physicsAwake = awake
    }

    func runTick(_ dt: Double, _ view: LoomView) {
        let rate = scene.limits.ticksPerSecond
        if rate > 0 {
            guard scene.time - lastTick >= 1 / rate * 0.999 else { return }
        }
        let elapsed = min(scene.time - lastTick, 0.25)
        lastTick = scene.time
        stats.ticks += 1
        needsDraw = false
        _ = view.handle("tick", [.double((elapsed * 10000).rounded() / 10000)])
        if needsDraw { scene.update() }
    }

    func updateCamera(dt: Double) {
        let cam = config.camera
        var target = cam.target
        var position = cam.position
        if !cam.follow.isEmpty {
            if let n = scene.node(cam.follow) {
                let want = n.worldPosition
                if game.rigged {
                    followTarget = followRig(want, node: n, dt: dt)
                } else if let cur = followTarget, cam.smoothing > 0, dt > 0 {
                    let k = Float(1 - exp(-dt / Double(cam.smoothing)))
                    let next = cur + (want - cur) * k
                    followTarget = next
                    followSettled = simd_length(want - next) < 0.002
                    if followSettled { followTarget = want }
                } else if followTarget == nil || cam.smoothing == 0 {
                    followTarget = want
                    followSettled = true
                } else {
                    followSettled = simd_length(want - followTarget!) < 0.002
                }
                target = followTarget ?? want
            } else {
                followSettled = true
            }
            position = target + cam.offset
            target += cam.target
        } else {
            followSettled = true
        }
        if !(game.rigged && !cam.follow.isEmpty) {
            let shake = shakeOnly(dt: dt)
            position += shake
            target += shake
        }
        var up = F3(0, 1, 0)
        var fov = cam.fov
        if let o = cameraOverride {
            position = o.eye
            target = o.target
            up = o.up
            fov = o.fov ?? fov
        }
        let w = Float(max(1, size.width)), h = Float(max(1, size.height))
        let aspect = w / h
        let view = M3D.lookAt(eye: position, target: target, up: up)
        let dist = max(0.1, simd_length(position - target))
        let proj: M4
        if cam.ortho {
            let hh = cam.size / 2
            proj = M3D.ortho(halfWidth: hh * aspect, halfHeight: hh, near: 0.1, far: dist * 4 + 100)
        } else {
            proj = M3D.perspective(fovY: fov * .pi / 180, aspect: aspect, near: max(0.05, dist * 0.02), far: dist * 6 + 120)
        }
        viewProj = proj * view
        eye = position
        lookTarget = target
        let p = M3D.frustumPlanes(viewProj)
        for i in 0..<6 { planes[i] = p[i] }
        uniforms.viewProj = viewProj
        uniforms.camPos = F4(position, 1)
        var ripples = 0
        for id in scene.rippleIds {
            guard let n = scene.node(id), n.shown else { continue }
            let p = F4(n.worldPosition, 1)
            switch ripples {
            case 0: uniforms.ripples.0 = p
            case 1: uniforms.ripples.1 = p
            case 2: uniforms.ripples.2 = p
            default: uniforms.ripples.3 = p
            }
            ripples += 1
        }
        let occluders = config.contactShadows ? contactOccluders(around: target) : 0
        scene.viewPlanes = Array(planes.prefix(6))
        var pushers = SIMD16<Float>()
        for (k, p) in scene.grassPushers.enumerated() {
            guard let n = scene.node(p.id), n.shown else { continue }
            let w = n.worldPosition
            pushers[k * 4] = w.x; pushers[k * 4 + 1] = w.y; pushers[k * 4 + 2] = w.z; pushers[k * 4 + 3] = p.radius
        }
        uniforms.pushers = pushers
        let flatWind = F3(scene.wind.x, 0, scene.wind.z)
        let windStrength = simd_length(flatWind)
        let windDir = windStrength > 1e-3 ? simd_normalize(flatWind) : F3(0.94, 0, 0.34)
        advancePhases(windFactor: windStrength > 1e-3 ? min(2, 0.4 + windStrength * 0.3) : 1)
        scene.gust = Float(phases.gust)
        var rings: Float = 0
        for n in scene.particleNodes where n.shown { rings = max(rings, n.particles?.rings ?? 0) }
        uniforms.wind = F4(windDir.x, windDir.z, Float(phases.wind), rings)
        uniforms.weather = F4(config.mist, config.frost, Float(phases.gust), config.wetness)
        uniforms.clouds = config.clouds
        uniforms.cloudDrift = F4(Float(phases.clouds.x), Float(phases.clouds.y), 0, 0)
        let gustWraps = (phases.gustTurns / Self.clockWrap).rounded(.down)
        uniforms.phases = F4(Float((scene.time / Self.clockWrap).rounded(.down)), Float(gustWraps), Float(phases.gustTurns - gustWraps * Self.clockWrap), Float(phases.sway))
        scene.particleCentre = target
        scene.sceneWindVelocity = scene.wind
        uniforms.camRight = F4(view.columns.0.x, view.columns.1.x, view.columns.2.x, 0)
        uniforms.camUp = F4(view.columns.0.y, view.columns.1.y, view.columns.2.y, 0)
        uniforms.clock = F4(Float(scene.time.truncatingRemainder(dividingBy: Self.clockWrap)), config.vignette, Float(ripples), Float(occluders))
        var dirLight: Node3D?
        var ambient = F3(0, 0, 0)
        var hasAmbient = false
        var points = 0
        for n in scene.authoredNodes where n.kind == .light && n.shown {
            switch n.lightKind {
            case .directional: if dirLight == nil { dirLight = n }
            case .ambient:
                ambient += n.lightColor * n.intensity
                hasAmbient = true
            case .point:
                guard points < 4 else { continue }
                let wp = n.worldPosition
                let pc = n.lightColor * n.intensity
                switch points {
                case 0: uniforms.pointPos.0 = F4(wp, n.range); uniforms.pointColor.0 = F4(pc, 0)
                case 1: uniforms.pointPos.1 = F4(wp, n.range); uniforms.pointColor.1 = F4(pc, 0)
                case 2: uniforms.pointPos.2 = F4(wp, n.range); uniforms.pointColor.2 = F4(pc, 0)
                default: uniforms.pointPos.3 = F4(wp, n.range); uniforms.pointColor.3 = F4(pc, 0)
                }
                points += 1
            }
        }
        let anyLight = dirLight != nil || hasAmbient || points > 0
        if !anyLight { ambient = F3(repeating: 0.45) }
        let dir = dirLight?.direction ?? simd_normalize(F3(-0.4, -1, -0.3))
        let lightColor = dirLight.map { $0.lightColor * $0.intensity } ?? (anyLight ? F3(0, 0, 0) : F3(repeating: 0.75))
        let shadowsOn = config.shadows && (dirLight?.shadow ?? !anyLight) && renderer != nil
        uniforms.lightDir = F4(dir, shadowsOn ? 1 : 0)
        uniforms.lightColor = F4(lightColor, 0)
        uniforms.ambient = F4(ambient, Float(points))
        let bg = Scene3DModel.rgb(config.background)
        let fogColor = config.fogColor.map { Scene3DModel.rgb($0) } ?? bg
        uniforms.fogColor = F4(fogColor, 1)
        if let (near, far) = config.fog {
            uniforms.fog = F4(near, far, 1, Float(LoomScenePlugin.shadowMapSize))
        } else {
            uniforms.fog = F4(0, 0, 0, Float(LoomScenePlugin.shadowMapSize))
        }
        if shadowsOn {
            let reach = config.fog.map { $0.1 } ?? (cam.ortho ? dist * 4 + 100 : dist * 3 + 20)
            let fit = LoomScenePlugin.shadowFit(dir: dir, inverseViewProj: viewProj.inverse, reach: min(reach, dist * 3 + 40), size: Float(LoomScenePlugin.shadowMapSize))
            uniforms.lightViewProj = fit.matrix
            uniforms.shadow = F4(fit.texel, fit.bias, config.shadowStrength, config.shadowAmbient)
        } else {
            uniforms.shadow = F4(0, 0, config.shadowStrength, 1)
        }
    }

    static let clockWrap: Double = 4096
    static let gustEase: Double = 0.6

    struct Phases {
        var time: Double?
        var gust: Double = 1
        var wind: Double = 1
        var gustTurns: Double = 0
        var sway: Double = 0
        var clouds = SIMD2<Double>(0, 0)
    }

    var phases = Phases()

    func cloudVelocity(gust: Double) -> SIMD2<Double> {
        if let speed = config.cloudSpeed { return SIMD2(Double(speed.x), Double(speed.z)) }
        guard simd_length(scene.wind) > 1e-3 else { return SIMD2(1.2, 0.4) }
        return SIMD2(Double(scene.wind.x), Double(scene.wind.z)) * gust
    }

    func advancePhases(windFactor: Float) {
        let now = scene.time
        let wind = Double(windFactor), gust = Double(config.gust)
        if let last = phases.time, now >= last, now - last < 5 {
            let dt = now - last
            let ease = 1 - exp(-dt / Self.gustEase)
            phases.wind += (wind - phases.wind) * ease
            phases.gust += (gust - phases.gust) * ease
            phases.gustTurns += 0.55 * phases.wind * phases.gust * dt
            phases.sway = (phases.sway + 1.05 * phases.gust * dt).truncatingRemainder(dividingBy: 2 * .pi)
            phases.clouds -= cloudVelocity(gust: phases.gust) * dt
        } else {
            phases.wind = wind
            phases.gust = gust
            phases.gustTurns = 0.55 * wind * gust * now
            phases.sway = (1.05 * gust * now).truncatingRemainder(dividingBy: 2 * .pi)
            phases.clouds = -cloudVelocity(gust: gust) * now
        }
        phases.time = now
    }

    static func shadowFit(dir: F3, inverseViewProj inv: M4, reach: Float, size: Float) -> (matrix: M4, texel: Float, bias: Float) {
        let rotation = M3D.lookAt(eye: -dir, target: .zero)
        var lo = F3(repeating: .greatestFiniteMagnitude), hi = F3(repeating: -.greatestFiniteMagnitude)
        for (x, y) in [(Float(-1), Float(-1)), (1, -1), (-1, 1), (1, 1), (0, 0), (0, -1), (0, 1)] {
            let a = inv * F4(x, y, 0, 1), b = inv * F4(x, y, 1, 1)
            guard abs(a.w) > 1e-9, abs(b.w) > 1e-9 else { continue }
            let o = F3(a.x, a.y, a.z) / a.w, f = F3(b.x, b.y, b.z) / b.w
            let span = simd_length(f - o)
            guard span > 1e-6, span.isFinite else { continue }
            let d = (f - o) / span
            var t = min(reach, span)
            if d.y < -1e-4, o.y > 0 { t = min(t, -o.y / d.y) }
            for lift in [Float(-0.5), 4] {
                let p = rotation * F4(o + d * max(0, t) + F3(0, lift, 0), 1)
                lo = simd_min(lo, F3(p.x, p.y, p.z))
                hi = simd_max(hi, F3(p.x, p.y, p.z))
            }
        }
        guard lo.x <= hi.x, lo.y <= hi.y else { return (M3D.identity, 0, 0.0015) }
        let raw = max(hi.x - lo.x, hi.y - lo.y) * 0.5 + 1
        let extent = min(4096, pow(1.15, (log(max(raw, 1)) / log(1.15)).rounded(.up)))
        let texel = extent * 2 / size
        let cx = ((lo.x + hi.x) / 2 / texel).rounded() * texel, cy = ((lo.y + hi.y) / 2 / texel).rounded() * texel
        var view = rotation
        view.columns.3.x -= cx
        view.columns.3.y -= cy
        let near = -(hi.z + 80), far = -(lo.z - 2)
        return (M3D.ortho(halfWidth: extent, halfHeight: extent, near: near, far: far) * view, texel, texel * 0.6 / max(far - near, 1))
    }

    func contactOccluders(around target: F3) -> Int {
        var found: [(Float, F3, F3, Float)] = []
        for n in scene.authoredNodes where n.kind == .model && n.shown && n.hasBounds && n.castShadow {
            guard let skeleton = n.modelAsset?.skeleton, !skeleton.joints.isEmpty else { continue }
            let w = min(n.hi.x - n.lo.x, n.hi.z - n.lo.z), h = n.hi.y - n.lo.y
            guard w > 0.01, h > 0.01 else { continue }
            let r = min(w * 0.35, h * 0.45)
            let cx = (n.lo.x + n.hi.x) / 2, cz = (n.lo.z + n.hi.z) / 2
            let a = F3(cx, n.lo.y + r, cz), b = F3(cx, max(n.lo.y + r, n.hi.y - r), cz)
            found.append((simd_length(F3(cx, target.y, cz) - target), a, b, r))
        }
        found.sort { $0.0 < $1.0 }
        var values = SIMD64<Float>()
        for (k, o) in found.prefix(Self.maxContactOccluders).enumerated() {
            values[k * 8 + 0] = o.1.x; values[k * 8 + 1] = o.1.y; values[k * 8 + 2] = o.1.z; values[k * 8 + 3] = o.3
            values[k * 8 + 4] = o.2.x; values[k * 8 + 5] = o.2.y; values[k * 8 + 6] = o.2.z
        }
        uniforms.occluders = values
        return min(found.count, Self.maxContactOccluders)
    }

    static let maxContactOccluders = 4

    func placePausedPanels() {
        guard container != nil, size.width >= 1, size.height >= 1 else { return }
        needsDraw = false
        scene.update()
        updateCamera(dt: 0)
        placePanels()
    }

    #if DEBUG
    static let unoptimizedSlowdown: Double = 16
    #else
    static let unoptimizedSlowdown: Double = 1
    #endif

    @_spi(Benchmark) public func benchToggle(_ what: String, off: Bool) {
        if what == "shadows" { config.shadows = !off; return }
        let kinds: [String: Node3D.Kind] = ["grass": .grass, "particles": .particles, "models": .model, "terrain": .terrain, "meshes": .mesh]
        guard let kind = kinds[what] else { return }
        for n in scene.nodes where n.kind == kind { n.visible = !off }
        scene.visibilityDirty = true
        scene.batchesDirty = true
    }

    @_spi(Benchmark) public var cadenceReport: String {
        let flags: [(String, Bool)] = [("input", ScenePluginPolicy.recentInput(now: mediaTime(), lastInteraction: lastInteraction, ambientAfter: Self.ambientAfter)), ("pressing", pressing), ("keys", !keysDown.isEmpty), ("follow", !followSettled), ("physics", physicsAwake), ("fixedTicking", game.fixedTicking), ("ticking", ticking), ("panels", panelAnimating), ("terrain", scene.hasTerrainWork), ("glyphs", renderer?.glyphsPending == true), ("nav", !(physics?.navAgents.isEmpty ?? true)), ("gesture", view?.pointerGestureActive ?? false)]
        return "clockFps \(clockFps) full: " + flags.filter { $0.1 }.map { $0.0 }.joined(separator: ",")
    }

    public func waitForGPU() { renderer?.waitIdle(); stats.gpuMs = renderer?.lastGPUMs ?? 0 }

    func ray(_ q: CGPoint) -> (F3, F3)? {
        guard size.width > 0, size.height > 0 else { return nil }
        let x = Float(q.x / size.width) * 2 - 1, y = 1 - Float(q.y / size.height) * 2
        let inv = viewProj.inverse
        let a = inv * F4(x, y, 0, 1), b = inv * F4(x, y, 1, 1)
        guard a.w != 0, b.w != 0 else { return nil }
        let o = F3(a.x, a.y, a.z) / a.w, f = F3(b.x, b.y, b.z) / b.w
        let d = f - o
        let l = simd_length(d)
        guard l > 0, l.isFinite else { return nil }
        return (o, d / l)
    }

    func coveredByInteractiveElement(_ view: LoomView, at p: CGPoint) -> Bool {
        guard let c = container, let top = view.interactiveElement(at: p), top !== c else { return false }
        var inside: Element? = top
        while let e = inside, e !== c {
            if e.style.panel3d != .null, case let .record(node) = e.style.node3d, node["hoverable"]?.isTruthy == false { return false }
            inside = e.parent
        }
        var ancestor: Element? = c.parent
        while let a = ancestor {
            if a === top { return false }
            ancestor = a.parent
        }
        return true
    }

    func sceneOwning(_ p: CGPoint, _ view: LoomView) -> LoomScenePlugin? {
        if let top = extras.last(where: { $0.local(p, view) != nil }) { return top }
        return local(p, view) != nil ? self : nil
    }

    func owns(_ p: CGPoint, _ view: LoomView) -> Bool {
        let lead = group ?? self
        guard !lead.extras.isEmpty else { return true }
        return lead.sceneOwning(p, view) === self
    }

    func sceneHolding(_ args: [Value]) -> LoomScenePlugin {
        guard !extras.isEmpty, let id = args.first?.asString, !id.isEmpty, scene.node(id) == nil else { return self }
        return extras.first { $0.scene.node(id) != nil } ?? self
    }

    public func mouseDown(_ view: LoomView, at p: CGPoint, event: LoomInputEvent) -> Bool {
        guard !extras.isEmpty else { return press(view, at: p, event: event) }
        let target = sceneOwning(p, view) ?? self
        pressedScene = target
        return target.press(view, at: p, event: event)
    }

    func press(_ view: LoomView, at p: CGPoint, event: LoomInputEvent) -> Bool {
        noteInteraction()
        pendingTap = nil
        if usesPanels, panelTarget(view, at: p) != nil { return false }
        guard let q = local(p, view) else { return false }
        if coveredByInteractiveElement(view, at: p) { return false }
        pressing = true
        if handlers.contains("key") { focusOnPress(view) }
        guard let (o, d) = ray(q) else { return false }
        if !config.paused, let ph = physics, ph.beginGrab(origin: o, direction: d) {
            physicsAwake = true
            schedule()
            return true
        }
        guard handlers.contains("tap3d"), event.eventKind == .primaryDown, !event.eventModifiers.contains(.control) else { return false }
        pendingTap = (p, 0)
        view.beginDragGesture(at: p)
        return true
    }

    func tap(_ view: LoomView, at p: CGPoint) {
        guard let q = local(p, view), let (o, d) = ray(q) else { return }
        if let hit = scene.pick(origin: o, direction: d) {
            _ = view.handle("tap3d", [.string(hit.id), r3(hit.point.x), r3(hit.point.y), r3(hit.point.z)])
        } else if abs(d.y) > 1e-5 {
            let t = -o.y / d.y
            guard t > 0 else { return }
            let g = o + d * t
            _ = view.handle("tap3d", [.string(""), r3(g.x), r3(0), r3(g.z)])
        }
        schedule()
    }

    public func mouseMoved(_ view: LoomView, at point: CGPoint?) {
        guard !extras.isEmpty else { return move(view, at: point, owner: true) }
        let owner = point.flatMap { sceneOwning($0, view) }
        for scene in [self] + extras where scene !== owner { scene.move(view, at: point, owner: false) }
        owner?.move(view, at: point, owner: true)
    }

    func move(_ view: LoomView, at point: CGPoint?, owner: Bool) {
        if owner { noteInteraction() }
        guard handlers.contains("hover3d") else { return }
        hoverPoint = point
        updateHover(view)
    }

    func hoverTarget(_ view: LoomView) -> (id: String, point: F3) {
        guard let p = hoverPoint, let q = local(p, view), owns(p, view) else { return ("", .zero) }
        if usesPanels, panelTarget(view, at: p) != nil { return ("", .zero) }
        if coveredByInteractiveElement(view, at: p) { return ("", .zero) }
        guard let (o, d) = ray(q), let hit = scene.pick(origin: o, direction: d, hovering: true), !hit.id.isEmpty else { return ("", .zero) }
        return hit
    }

    func updateHover(_ view: LoomView, deferred: Bool = false) {
        if config.hoverPaused || pressing || view.pointerGestureActive { return }
        let target = hoverTarget(view)
        guard target.id != hoveredId else { return }
        hoveredId = target.id
        let args: [Value] = [.string(target.id), r3(target.point.x), r3(target.point.y), r3(target.point.z)]
        if deferred {
            DispatchQueue.main.async { [weak view] in _ = view?.handle("hover3d", args) }
        } else {
            _ = view.handle("hover3d", args)
        }
    }

    public func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool {
        (pressedScene ?? self).drag(view, at: point)
    }

    func drag(_ view: LoomView, at point: CGPoint) -> Bool {
        noteInteraction()
        if let press = pendingTap {
            let travel = max(press.travel, hypot(point.x - press.point.x, point.y - press.point.y))
            pendingTap = travel > Self.tapSlop ? nil : (press.point, travel)
        }
        guard let ph = physics, ph.grabbed != nil else { return false }
        if let q = local(point, view), let (origin, direction) = ray(q) { ph.moveGrab(origin: origin, direction: direction) }
        return true
    }

    public func mouseUp(_ view: LoomView, at point: CGPoint) -> Bool {
        let target = pressedScene ?? self
        pressedScene = nil
        return target.release(view, at: point)
    }

    func release(_ view: LoomView, at point: CGPoint) -> Bool {
        noteInteraction()
        if pressing {
            pressing = false
            if hoverPoint != nil, handlers.contains("hover3d") {
                DispatchQueue.main.async { [weak self, weak view] in
                    guard let self, let view else { return }
                    self.updateHover(view)
                }
            }
        }
        if let press = pendingTap {
            pendingTap = nil
            if hypot(point.x - press.point.x, point.y - press.point.y) <= Self.tapSlop { tap(view, at: press.point) }
        }
        guard let ph = physics, ph.grabbed != nil else { return false }
        ph.endGrab()
        schedule()
        return true
    }

    func r3(_ v: Float) -> Value { Scene3DModel.rounded(v) }

    static func keyName(_ event: LoomInputEvent) -> String {
        LoomPlugins.keyName(event)
    }

    public func keyDown(_ view: LoomView, event: LoomInputEvent) -> Bool {
        noteInteraction()
        guard let c = container, let root = view.runtime.root, LoomScenePlugin.contains(root, c) else { return false }
        if !event.isARepeat { heldKeyNames[event.keyCode] = LoomScenePlugin.keyName(event) }
        guard handlers.contains("key") else { return false }
        if event.isARepeat { return keysDown.contains(event.keyCode) }
        guard view.handleTaking("key", [.string(LoomScenePlugin.keyName(event)), .bool(true)], directInput: view.routesShortcutKeys) else { return false }
        keysDown.insert(event.keyCode)
        schedule()
        return true
    }

    static func contains(_ root: Element, _ e: Element) -> Bool {
        var p: Element? = e
        while let x = p, x !== root { p = x.parent }
        return p != nil
    }

    public func keyUp(_ view: LoomView, event: LoomInputEvent) -> Bool {
        heldKeyNames[event.keyCode] = nil
        guard keysDown.remove(event.keyCode) != nil else { return false }
        if keyParameters >= 2 { _ = view.handle("key", [.string(LoomScenePlugin.keyName(event)), .bool(false)]) }
        schedule()
        return true
    }

    func query(_ name: String, _ args: [Value]) -> Value {
        sceneHolding(args).answer(name, args)
    }

    func answer(_ name: String, _ args: [Value]) -> Value {
        if let result = queryGame(name, args) { return result }
        if let result = queryCustom(name, args) { return result }
        func num(_ i: Int) -> Float? { args.finiteFloat(at: i) }
        switch name {
        case "g3d.height", "g3d.normal":
            guard let x = num(0), let z = num(1), let node = scene.terrainNode(args.count > 2 ? args[2].asString : nil),
                  let hit = scene.terrainSurface(node, x: x, z: z) else { return .null }
            if name == "g3d.height" { return .double(Double(hit.point.y)) }
            return .list([.double(Double(hit.normal.x)), .double(Double(hit.normal.y)), .double(Double(hit.normal.z))])
        case "g3d.time":
            return .double((scene.time * 10000).rounded() / 10000)
        case "g3d.keys":
            return .list(Set(heldKeyNames.values).sorted().map(Value.string))
        case "g3d.position":
            guard let id = args.first?.asString, let n = scene.node(id) else { return .null }
            let p = n.worldPosition
            return .list([r3(p.x), r3(p.y), r3(p.z)])
        case "g3d.jointPosition":
            guard args.count >= 2, let id = args[0].asString, let joint = args[1].asString,
                  let n = scene.node(id), let p = n.jointWorldPosition(named: joint) else { return .null }
            return .list([r3(p.x), r3(p.y), r3(p.z)])
        case "g3d.clips":
            guard let id = args.first?.asString, let n = scene.node(id), let asset = n.modelAsset else { return .list([]) }
            return .list(asset.clips.map { .string($0.name) })
        case "g3d.joints":
            guard let id = args.first?.asString, let n = scene.node(id), let skel = n.modelAsset?.skeleton else { return .list([]) }
            return .list(skel.joints.map { .string($0.name) })
        case "g3d.hit":
            guard args.count >= 2, let id = args[0].asString, let tag = args[1].asString else { return .null }
            return scene.hit(id, tag: tag, margin: num(2) ?? 0).map { .string($0) } ?? .null
        case "g3d.pick":
            guard let x = num(0), let y = num(1), let (o, d) = ray(CGPoint(x: CGFloat(x), y: CGFloat(y))), let hit = scene.pick(origin: o, direction: d) else { return .null }
            if args.count > 2 && args[2].isTruthy {
                return .record(LoomRecord(["id": .string(hit.id), "x": .double(Double(hit.point.x)),
                                           "y": .double(Double(hit.point.y)), "z": .double(Double(hit.point.z))]))
            }
            return .string(hit.id)
        case "g3d.velocity":
            guard let ph = physics, let id = args.first?.asString, let n = scene.node(id), n.body >= 0 else { return .null }
            let v = ph.world.linearVelocity(n.body)
            return .list([r3(v.x), r3(v.y), r3(v.z)])
        case "g3d.raycast":
            guard let ph = physics, let x1 = num(0), let y1 = num(1), let z1 = num(2), let x2 = num(3), let y2 = num(4), let z2 = num(5) else { return .null }
            let start = F3(x1, y1, z1), end = F3(x2, y2, z2)
            let mask = layerMask(ph, args, 6)
            let rigid = ph.world.rayCastClosest(from: start, to: end, mask: mask)
            var nearest = rigid?.fraction ?? 1
            var id = rigid.flatMap { ph.owner($0.body) }.map { scene.idOf($0) } ?? ""
            var normal = rigid?.normal ?? .zero
            for model in ph.deformables where model.body.category & mask != 0 {
                if let hit = model.body.raycast(from: start, to: end), hit.fraction < nearest {
                    (nearest, id, normal) = (hit.fraction, model.node.id, hit.normal)
                }
            }
            guard nearest < 1 else { return .null }
            let point = start + nearest * (end - start)
            return .record(["id": .string(id), "x": r3(point.x), "y": r3(point.y), "z": r3(point.z),
                            "nx": r3(normal.x), "ny": r3(normal.y), "nz": r3(normal.z)])
        case "g3d.vehicle":
            guard let ph = physics, let id = args.first?.asString, let n = scene.node(id), n.body >= 0, let car = ph.vehicles[n.body] else { return .null }
            let forward = simd_act(ph.world.rotation(n.body), ScenePhysics.vehicleForward)
            return .record(["speed": r3(simd_dot(ph.world.linearVelocity(n.body), forward)), "wheels": .int(car.wheels.count),
                            "contacts": .int(car.wheels.filter(\.contact).count), "steer": r3(car.steerAngle * 180 / .pi)])
        case "g3d.grounded":
            guard let ph = physics, let id = args.first?.asString, let n = scene.node(id), n.body >= 0, let c = ph.characters[n.body] else { return .null }
            return .bool(c.grounded)
        case "g3d.shapeCast":
            guard let ph = physics, let r = num(0), let x1 = num(1), let y1 = num(2), let z1 = num(3), let x2 = num(4), let y2 = num(5), let z2 = num(6) else { return .null }
            let start = F3(x1, y1, z1), end = F3(x2, y2, z2)
            guard simd_length(end - start) > 0, simd_length(end - start) < 10_000 else { return .null }
            guard let hit = ph.world.shapeCast(.sphere(radius: min(max(r, 0.001), 100)), from: P3Transform(p: start), translation: end - start, mask: layerMask(ph, args, 7)) else { return .null }
            let center = start + hit.fraction * (end - start)
            return .record(["id": .string(ph.owner(hit.body).map { scene.idOf($0) } ?? ""), "x": r3(center.x), "y": r3(center.y), "z": r3(center.z),
                            "nx": r3(hit.normal.x), "ny": r3(hit.normal.y), "nz": r3(hit.normal.z), "fraction": r3(hit.fraction)])
        case "g3d.pointQuery", "g3d.regionQuery":
            guard let ph = physics, let x = num(0), let y = num(1), let z = num(2) else { return .null }
            let a = F3(x, y, z)
            let b = F3(num(3) ?? x, num(4) ?? y, num(5) ?? z)
            let lo = simd_min(a, b), hi = simd_max(a, b)
            var shapes: [Int32] = []
            let pose = P3Transform(p: (lo + hi) * 0.5)
            ph.world.overlap(.box(halfExtents: simd_max((hi - lo) * 0.5, F3(repeating: 0.0001))), at: pose, &shapes)
            var ids = Set<String>()
            for shape in shapes.prefix(256) {
                if let n = ph.owner(ph.world.bodyOwningShape(shape)), !n.id.isEmpty { ids.insert(n.id) }
            }
            for model in ph.deformables {
                let r = F3(repeating: model.body.radius)
                if !model.node.id.isEmpty && !any(model.mesh.hi + r .< lo) && !any(model.mesh.lo - r .> hi) { ids.insert(model.node.id) }
            }
            let sorted = ids.sorted()
            if name == "g3d.pointQuery" { return sorted.first.map(Value.string) ?? .null }
            return .list(sorted.prefix(64).map(Value.string))
        default:
            return .null
        }
    }

    public func perform(_ name: String, _ args: [Value]) {
        sceneHolding(args).act(name, args)
    }

    func act(_ name: String, _ args: [Value]) {
        if performGame(name, args) { return }
        if performCustom(name, args) { return }
        func num(_ i: Int) -> Float? { args.clampedFloat(at: i, limit: 1e6) }
        switch name {
        case "g3d.sculpt":
            guard let id = args.first?.asString, let n = scene.terrainNode(id),
                  let x = num(1), let z = num(2), let radius = num(3), radius > 0, let amount = num(4), amount != 0 else { return }
            let supports = physics?.terrainSupports(n, x: x, z: z, radius: radius, scene: scene) ?? [:]
            let changed = scene.sculpt(n, x: x, z: z, radius: radius, amount: amount)
            guard !changed.isEmpty else { return }
            if n.bodySpec != .null {
                if let terrain = n.terrain, n.body >= 0 {
                    for i in changed.sorted() where i < terrain.colliderShapes.count { physics?.world.refitHeightfield(terrain.colliderShapes[i]) }
                }
                physics?.wakeTerrainSupports(supports, on: n, scene: scene)
                physicsAwake = true
            }
            needsDraw = true
            schedule()
            return
        case "g3d.play":
            guard args.count >= 2, let id = args[0].asString, let clip = args[1].asString,
                  let n = scene.node(id), let player = n.animPlayer else { return }
            let loop = args.count > 2 ? args[2].isTruthy : true
            let blend = num(3) ?? 0
            let speed = num(4)
            player.play(clip: clip, loop: loop, blend: blend, speed: speed)
            scene.animatingModels = scene.animatingModels || player.isActive
            needsDraw = true
            schedule()
            return
        case "g3d.stop":
            guard let id = args.first?.asString, let n = scene.node(id), let player = n.animPlayer else { return }
            player.stop()
            needsDraw = true
            schedule()
            return
        case "g3d.setSpeed":
            guard let id = args.first?.asString, let s = num(1), let n = scene.node(id), let player = n.animPlayer else { return }
            player.setSpeed(s)
            needsDraw = true
            schedule()
            return
        case "g3d.setTime":
            guard let id = args.first?.asString, let t = num(1), let n = scene.node(id), let player = n.animPlayer else { return }
            player.setTime(t)
            needsDraw = true
            schedule()
            return
        default:
            break
        }
        guard let ph = physics else { return }
        func vec(_ from: Int) -> F3? {
            guard let x = num(from), let y = num(from + 1), let z = num(from + 2) else { return nil }
            return F3(x, y, z)
        }
        func target() -> Node3D? {
            guard let id = args.first?.asString, let n = scene.node(id), n.body >= 0 else { return nil }
            return n
        }
        if let id = args.first?.asString, let model = ph.deformables.first(where: { $0.node.id == id }),
           ["g3d.push", "g3d.setVelocity", "g3d.place"].contains(name), let value = vec(1) {
            ph.wakeDeformable(model)
            if name == "g3d.place" {
                model.body.move(by: value - model.body.center)
                model.body.kick(.zero, replacing: true)
            } else {
                model.body.kick(value, replacing: name == "g3d.setVelocity")
            }
            model.draw(alpha: 1)
            physicsAwake = true
            needsDraw = true
            schedule()
            return
        }
        let w = ph.world
        ph.kicked = true
        switch name {
        case "g3d.push":
            guard let n = target(), let v = vec(1) else { return }
            w.setLinearVelocity(n.body, w.linearVelocity(n.body) + v)
        case "g3d.impulse":
            guard let n = target(), let v = vec(1) else { return }
            w.applyLinearImpulse(n.body, v)
        case "g3d.setVelocity":
            guard let n = target(), let v = vec(1) else { return }
            w.setLinearVelocity(n.body, v)
        case "g3d.spin":
            guard let n = target(), let v = vec(1) else { return }
            w.setAngularVelocity(n.body, w.angularVelocity(n.body) + v * (.pi / 180))
        case "g3d.place":
            guard let n = target(), let p = vec(1) else { return }
            w.setTransform(n.body, position: p, rotation: w.rotation(n.body))
            w.setLinearVelocity(n.body, .zero)
            w.setAngularVelocity(n.body, .zero)
            ph.characters[n.body]?.vy = 0
            n.bodyPos = p
            n.bodyAwake = true
        case "g3d.gravity":
            guard let g = vec(0) else { return }
            config.gravity = g
            ph.setGravity(g)
        case "g3d.walk":
            guard let n = target(), let x = num(1), let z = num(2) else { return }
            ph.navAgents[n.body] = nil
            ph.walkCharacter(n.body, F3(x, 0, z))
        case "g3d.drive":
            guard let n = target(), let throttle = num(1) else { return }
            ph.driveVehicle(n.body, throttle: throttle, steer: num(2) ?? 0, brake: num(3) ?? 0)
        case "g3d.jump":
            guard let n = target() else { return }
            ph.jumpCharacter(n.body, num(1))
        case "g3d.motor":
            guard let n = target(), let speed = num(1) else { return }
            ph.setMotor(n, speed)
        case "g3d.wake":
            ph.wakeAll()
        case "g3d.reset":
            ph.reset(scene)
        default:
            return
        }
        physicsAwake = !ph.sleeping
        needsDraw = true
        schedule()
    }
}
