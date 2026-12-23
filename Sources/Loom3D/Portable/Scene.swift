import Foundation
import LoomSIMD
import LoomCore
import Loom3DPhysics

public final class MeshEntry {
    public private(set) var lo: F3
    public private(set) var hi: F3
    public private(set) var triangles: Int
    var data: MeshData?
    var upload: ModelUpload3D?

    var terrainPage: MeshEntry?
    var vertexOffset: UInt32 = 0
    var terrainWords: [UInt32]?
    var terrainBase: TerrainBaseVertices?
    enum Geometry { case ordinary, terrain, smoothPage, blockQuads }
    var geometry: Geometry = .ordinary
    var terrainUpload: Bool { geometry != .ordinary }
    var sharedTerrainIndices: Bool { geometry == .smoothPage }
    var packedQuads: Bool { geometry == .blockQuads }

    init(lo: F3, hi: F3, triangles: Int) {
        self.lo = lo
        self.hi = hi
        self.triangles = triangles
    }

    init(_ data: MeshData) {
        lo = data.lo
        hi = data.hi
        triangles = data.triangles
        self.data = data
    }
    func update(_ data: MeshData) {
        lo = data.lo
        hi = data.hi
        triangles = data.triangles
        self.data = data
        upload = nil
    }

}

protocol TerrainUpload3D: ModelUpload3D {
    var vertexBytes: Int { get }
}

struct TerrainBaseVertices {
    let upload: TerrainUpload3D
    let offset: UInt32
}

protocol MaterialInputs3D: AnyObject {
    func refresh()
}

public enum MeshLibrary {
    static var primitives: [String: MeshEntry] = [:]
    static var voxels: [Value: MeshEntry] = [:]
    static var voxelOrder: [Value] = []
    static let maxCachedModels = 128

    public static func primitive(_ shape: String) -> MeshEntry {
        let shape = ["sphere", "plane", "cylinder"].contains(shape) ? shape : "box"
        if let m = primitives[shape] { return m }
        let data: MeshData
        switch shape {
        case "sphere": data = Primitives.sphere()
        case "plane": data = Primitives.plane()
        case "cylinder": data = Primitives.cylinder()
        default: data = Primitives.box()
        }
        let m = MeshEntry(data)
        primitives[shape] = m
        return m
    }

    public static func voxelSource(_ v: Value) -> Value3DSource? {
        guard case let .record(r) = v, let size = r["size"]?.asList, let palette = r["palette"]?.asList, let grid = r["grid"]?.asString else { return nil }
        guard size.count == 3, (1...64).contains(palette.count) else { return nil }
        let dimensions = size.compactMap { $0.asInt }, colors = palette.compactMap { $0.asInt }
        guard dimensions.count == 3, colors.count == palette.count else { return nil }
        return Value3DSource(size: dimensions, palette: colors, grid: grid, scale: Scene3DModel.float(r["scale"], 1.0 / 16))
    }

    public static func voxel(_ v: Value) -> MeshEntry? {
        if let m = voxels[v] { return m }
        guard let src = voxelSource(v), let model = VoxelModel(src) else { return nil }
        let m = MeshEntry(VoxelMesher.mesh(model))
        if voxels.count >= maxCachedModels, let old = voxelOrder.first {
            voxels[old] = nil
            voxelOrder.removeFirst()
        }
        voxels[v] = m
        voxelOrder.append(v)
        return m
    }
}

public final class Node3D {
    public enum Kind: UInt8 { case mesh, voxels, light, group, panel, model, terrain, grass, particles }
    public enum LightKind: UInt8 { case directional, ambient, point }

    public weak var element: Element?
    public internal(set) var kind: Kind = .group
    var terrain: TerrainInstance?
    var parent = -1
    var spec: Value = .null
    public internal(set) var mesh: MeshEntry?
    public internal(set) var modelName = ""
    public internal(set) var modelAsset: Model3DAsset?
    public internal(set) var animPlayer: AnimationPlayer3D?
    var playSpec: Value = .null
    var clipSpeed: Float? {
        guard case let .record(r) = playSpec, let speed = r["speed"] else { return speedSpec }
        return Scene3DModel.float(speed, 1)
    }
    var stopSpec = false
    var speedSpec: Float? = nil
    var timeSpec: Float? = nil
    var eventsSpec: Value = .null
    var mixSpec: Value = .null
    var hasColorOverride = false
    var hasMaterialOverride = false
    var attachJoint = ""
    var attachTargetId = ""
    var needsJointWorld = false
    var color: UInt32 = 0xFFFF_FFFF
    var material: UInt8 = 1
    var materialShader: SceneMaterialShader?
    var glyph: GlyphMaterial3D?
    var glyphIndex = -1
    var glyphMaterialSlots: [Int] = []
    var grass: GlyphGrass3D?
    var swaySpec: SwaySpec3D?
    var sway = SwayState3D()
    var liveSpeed: Float = 0
    var livePhase: Float = 0
    var particles: ParticlesSpec3D?
    var lastLivePosition: F3?
    var roughness: UInt8 = 128
    var metalness: UInt8 = 0
    var size = F3(1, 1, 1)
    var pos = F3(0, 0, 0), rot = F3(0, 0, 0), scl = F3(1, 1, 1)
    var shownPos = F3(0, 0, 0), shownRot = F3(0, 0, 0), shownScl = F3(1, 1, 1)
    var fromPos = F3(0, 0, 0), fromRot = F3(0, 0, 0), fromScl = F3(1, 1, 1)
    var tweenStart: Double = -1
    var tweenDuration: Double = 0
    var tweenCurve: LoomCurve?
    var tweenEnd: Double = -1
    var velocity = F3(0, 0, 0)
    var spin = F3(0, 0, 0)
    var wrapLo: Float = 0, wrapHi: Float = 0
    var moving = false
    var castShadow = true, receiveShadow = true, visible = true
    public internal(set) var shown = true
    var rig: CharacterRig3D?
    var partName = ""
    var modelPart: Model3DPart?

    var meshFilter: MeshFilter3D?
    var materialColors: MaterialColors3D?
    var materialTints: [MaterialTint3D] = []
    var hiddenSubmeshes: Set<ObjectIdentifier> = []
    var visibleBounds: (F3, F3)?

    var modelBounds: (F3, F3)? {
        guard let asset = modelAsset else { return nil }
        if !hiddenSubmeshes.isEmpty, partName.isEmpty { return visibleBounds }
        if partName.isEmpty { return (asset.lo, asset.hi) }
        guard let part = modelPart, !part.pieces.isEmpty else { return nil }
        if !hiddenSubmeshes.isEmpty {
            let shown = part.pieces.filter { $0.submesh < asset.submeshes.count && !hiddenSubmeshes.contains(ObjectIdentifier(asset.submeshes[$0.submesh])) }
            guard !shown.isEmpty else { return nil }
        }
        return (part.lo, part.hi)
    }

    var pickBounds: (F3, F3)? {
        guard partName.isEmpty, let asset = modelAsset, asset.skeleton != nil, !asset.clips.isEmpty else { return modelBounds }
        guard let player = animPlayer else { return hiddenSubmeshes.isEmpty ? (asset.bindLo, asset.bindHi) : visibleBounds }
        player.ensureEvaluated()
        return asset.posedBounds(player.skinMatrices, hidden: hiddenSubmeshes) ?? modelBounds
    }

    func applyMaterialColors() {
        materialTints.removeAll(keepingCapacity: true)
        guard let colors = materialColors, let asset = modelAsset else { return }
        materialTints = asset.materials.map { colors.tint(for: $0.glyphKey) }
    }

    func applyMeshFilter() {
        hiddenSubmeshes.removeAll(keepingCapacity: true)
        visibleBounds = nil
        guard let filter = meshFilter, let asset = modelAsset else { return }
        var lo = F3(repeating: .greatestFiniteMagnitude), hi = F3(repeating: -.greatestFiniteMagnitude)
        for sub in asset.submeshes {
            if filter.hides(sub.name) {
                hiddenSubmeshes.insert(ObjectIdentifier(sub))
            } else {
                lo = simd_min(lo, sub.lo)
                hi = simd_max(hi, sub.hi)
            }
        }
        if lo.x <= hi.x { visibleBounds = (lo, hi) }
    }
    public internal(set) var asciiStyle: UInt8 = 0
    var asciiExposure: Float = 1
    var asciiFill: Float = 0
    var asciiEdges = true
    var asciiDetail: Float = 1
    var hoverable = true
    var asciiTint = F4.zero
    var tag: Int32 = -1
    public internal(set) var id = ""
    public internal(set) var world = M4(diagonal: F4(1, 1, 1, 1))
    var instance = M4(diagonal: F4(1, 1, 1, 1))
    var localMatrix = M4(diagonal: F4(1, 1, 1, 1))
    public internal(set) var lo = F3(0, 0, 0), hi = F3(0, 0, 0)
    var hasBounds = false
    var meshFlags: UInt32 = 0, meshOffset: UInt32 = 0
    var terrainVisibility = TerrainVisibility.unknown
    var batch = -1
    var lightKind: LightKind = .directional
    var lightColor = F3(1, 1, 1)
    var intensity: Float = 1
    var direction = F3(-0.4, -1, -0.3)
    var shadow = true
    var range: Float = 8
    var ticks = false
    var panelWidth: Float = 0
    var panelMode: UInt8 = 0
    var panelDepth: UInt8 = 0
    var panelBevel: Float = 0
    var panelShade: Float = 1
    var bodySpec: Value = .null
    var jointSpec: Value = .null
    var body: Int32 = -1
    var deformedMesh: MeshEntry?
    var physicsBroken = false
    var bodyType: P3BodyType = .dynamic
    var driven = false
    var follows = false
    var navmesh = false
    var poseDirty = false
    var bodyDirty = false
    var bodyAwake = false
    var bodyPos = F3(0, 0, 0)
    var bodyRot = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
    var joints: [Int32] = []
    var brokenJoints: Set<Int> = []
    var jointsPending = false
    var jointsDirty = false
    var seen = 0
    var liveIndex = -1

    init(_ element: Element) { self.element = element }

    public var worldPosition: F3 { F3(world.columns.3.x, world.columns.3.y, world.columns.3.z) }

    public func ensurePoseEvaluated() {
        animPlayer?.ensureEvaluated()
    }

    public func jointWorldMatrix(named name: String) -> M4? {
        guard let asset = modelAsset, let skel = asset.skeleton, let idx = skel.jointIndex(named: name) else { return nil }
        ensurePoseEvaluated()
        let jointLocal = animPlayer.flatMap { idx < $0.globalPose.count ? $0.globalPose[idx] : nil } ?? skel.bindGlobal[idx]
        return instance * jointLocal
    }

    public func jointWorldPosition(named name: String) -> F3? {
        guard let m = jointWorldMatrix(named: name) else { return nil }
        return F3(m.columns.3.x, m.columns.3.y, m.columns.3.z)
    }
}

struct SceneMaterialShader: Hashable {
    static let kind: UInt8 = 4
    let name: String
    let args: [Value]
    let textures: Value?
}

struct BatchKey: Hashable {
    let mesh: ObjectIdentifier
    let material: UInt8
    var shader: SceneMaterialShader? = nil
}

struct Batch {
    let mesh: MeshEntry
    var material: UInt8 = 1
    var shader: SceneMaterialShader?
    var mainCount = 0
    var shadowDirty = false
    var count = 0
    var start = 0
}

public struct SceneLimits {
    public var nodes: Int
    public var triangles: Int
    public var textureBytes: Int
    public var frameBudgetMs: Double
    public var ticksPerSecond: Double

    public static func forTrust(_ t: LoomTrust) -> SceneLimits {
        switch t {
        case .untrusted: return SceneLimits(nodes: 500, triangles: 100_000, textureBytes: 24 << 20, frameBudgetMs: 4, ticksPerSecond: 30)
        case .user: return SceneLimits(nodes: 5000, triangles: 1_000_000, textureBytes: 96 << 20, frameBudgetMs: 8, ticksPerSecond: 60)
        case .app: return SceneLimits(nodes: 20000, triangles: 4_000_000, textureBytes: 256 << 20, frameBudgetMs: 12, ticksPerSecond: 0)
        }
    }
}

public final class Scene3DModel {
    public internal(set) var nodes: [Node3D] = [] {
        didSet { cachedNavigationNodes = nil }
    }
    private var cachedNavigationNodes: [Node3D]?
    var batches: [Batch] = []
    var batchIndex: [BatchKey: Int] = [:]
    var usesMaterialShaders = false
    var shaderLibrary: Int?
    var materialTextures: [Value: MaterialInputs3D] = [:]
    var scale: Float = 1
    var terrains: [Node3D] = []
    private var nodesWithoutTerrainChunks: [Node3D]?
    var authoredNodes: [Node3D] { nodesWithoutTerrainChunks ?? nodes }
    var terrainAssets: [Value: TerrainAsset] = [:]
    public internal(set) var hasTerrainWork = false
    var nextTerrainMesh = 0
    var batchesDirty = true
    var glyphTable: [GlyphGPU] = [] { didSet { glyphTableVersion &+= 1 } }
    private(set) var glyphTableVersion = 0
    var rippleIds: [String] = []
    var swayNodes: [Node3D] = []
    var liveNodes: [Node3D] = []
    var particleNodes: [Node3D] = []
    var gust: Float = 1
    var particleCentre = F3(0, 0, 0)
    var sceneWindVelocity = F3(0, 0, 0)
    public internal(set) var shimmering = false
    var grassPushers: [(id: String, radius: Float)] = []
    public internal(set) var swaying = false
    var viewPlanes: [F4] = []
    static let maxSwayNodes = 2048
    let dust = DustPuffs3D()
    let glyphCodes = GlyphCodes3D()
    var hasWater = false
    var hasCutout = false

    var particlesActive: Bool { particleNodes.contains { $0.shown && ($0.particles?.count ?? 0) > 0 } }
    var swayingGrass = false
    var ids: [String: Int] = [:]
    var tags: [String: Int32] = [:]
    var structureDirty = true
    public internal(set) var panels: [Node3D] = []
    var panelNodes: [ObjectIdentifier: Node3D] = [:]
    var modelResolver: ((_ name: String, _ trust: LoomTrust) -> Model3DAsset?)?
    var trust: LoomTrust = .app
    var allowsPhysics = true
    public internal(set) var animatingModels = false
    var modelEvents: [(name: String, id: String, clip: String)] = []
    var hasCrossAttachments = false
    var hasPendingModels = false
    var hasRigs = false
    var wind = F3.zero
    var visibilityDirty = true
    var asciiStylesDirty = true
    private var animatedAscii = false

    var hasAnimatedAsciiNodes: Bool {
        if asciiStylesDirty {
            animatedAscii = nodes.contains { $0.asciiStyle == AsciiNodeStyle.water.rawValue || $0.asciiStyle == AsciiNodeStyle.grass.rawValue }
            asciiStylesDirty = false
        }
        return animatedAscii
    }
    public internal(set) var missingParts: [String] = []

    func resolvePart(_ n: Node3D) {
        guard !n.partName.isEmpty, let asset = n.modelAsset else {
            n.modelPart = nil
            return
        }
        n.modelPart = asset.part(named: n.partName)
        if n.modelPart == nil {
            let note = "\(n.modelName) has no part \(n.partName)"
            if !missingParts.contains(note), missingParts.count < 16 {
                missingParts.append(note)
                NSLog("Loom3D: Model %@ has no part %@; nothing is drawn", n.modelName, n.partName)
            }
        }
    }

    func existing(_ c: Element) -> Node3D? {
        if !panelNodes.isEmpty, c.style.panel3d != .null { return panelNodes[ObjectIdentifier(c)] }
        return c.renderObject as? Node3D
    }

    func attach(_ n: Node3D, _ c: Element) {
        if c.style.panel3d != .null { panelNodes[ObjectIdentifier(c)] = n } else { c.renderObject = n }
    }
    public internal(set) var time: Double = 0
    var limits = SceneLimits.forTrust(.app)
    public internal(set) var moving = false
    public internal(set) var tweening = false
    public internal(set) var droppedNodes = 0
    var bodiesChanged = false
    var hasBodies = false

    public init() {}

    static func float(_ v: Value?, _ fallback: Float) -> Float {
        guard let d = v?.asDouble, d.isFinite else { return fallback }
        return Float(max(-1e6, min(1e6, d)))
    }

    static func vec(_ v: Value?, _ fallback: F3) -> F3 {
        guard let v else { return fallback }
        if let d = v.asDouble, d.isFinite { let f = Float(max(-1e6, min(1e6, d))); return F3(f, f, f) }
        guard let l = v.asList, l.count >= 3 else { return fallback }
        return F3(float(l[0], fallback.x), float(l[1], fallback.y), float(l[2], fallback.z))
    }

    public static func color(_ v: Value?, _ fallback: UInt32) -> UInt32 { SceneColor3D.packed(v, fallback) }

    static func rgb(_ c: UInt32) -> F3 {
        F3(Float(c & 255), Float((c >> 8) & 255), Float((c >> 16) & 255)) / 255
    }

    func tagId(_ s: String) -> Int32 {
        if let t = tags[s] { return t }
        let t = Int32(tags.count)
        tags[s] = t
        return t
    }

    private func resolveModelAsset(_ name: String) -> Model3DAsset? {
        if let resolver = modelResolver {
            return resolver(name, trust)
        }
        return ModelLibrary.asset(named: name, trust: trust)
    }

    func refreshPendingModels() -> Bool {
        guard hasPendingModels else { return false }
        var resolvedAny = false
        var stillPending = false
        for n in nodes where n.kind == .model && n.modelAsset == nil && !n.modelName.isEmpty {
            if let asset = resolveModelAsset(n.modelName) {
                bindAsset(asset, to: n, initial: true)
                resolvedAny = true
            } else {
                stillPending = true
            }
        }
        hasPendingModels = stillPending
        if resolvedAny { structureDirty = true }
        return resolvedAny
    }

    private func bindAsset(_ asset: Model3DAsset, to n: Node3D, initial: Bool) {
        n.modelAsset = asset
        let player = AnimationPlayer3D(asset: asset)
        n.animPlayer = player
        applyCustomEvents(n.eventsSpec, to: player)
        if let spd = n.speedSpec { player.setSpeed(spd) }
        applyPlaySpec(n.playSpec, stop: n.stopSpec, to: player, force: true)
        if let t = n.timeSpec { player.setTime(t) }
        applyMix(n.mixSpec, to: player)
        resolvePart(n)
        n.applyMeshFilter()
        n.applyMaterialColors()
    }

    private func applyMix(_ value: Value, to player: AnimationPlayer3D) {
        guard let list = value.asList else {
            if player.layerCount > 0 { player.setLayers([]) }
            return
        }
        var specs: [AnimationLayer3D] = []
        specs.reserveCapacity(min(list.count, AnimationPlayer3D.maxLayers))
        for item in list.prefix(AnimationPlayer3D.maxLayers) {
            guard case let .record(r) = item, let clip = r["clip"]?.asString, !clip.isEmpty else { continue }
            let joint = r["joint"]?.asString
            let sync = r["sync"].map { $0.isTruthy }
            specs.append(AnimationLayer3D(clip: clip, weight: Scene3DModel.float(r["weight"], 1), joint: joint, sync: sync, loop: r["loop"]?.isTruthy ?? true, additive: r["additive"]?.isTruthy ?? false))
        }
        player.setLayers(specs)
    }

    private func applyCustomEvents(_ value: Value, to player: AnimationPlayer3D) {
        guard value != .null else {
            player.setCustomEvents([:])
            return
        }
        var map: [String: [AnimationEvent3D]] = [:]
        func parseList(_ list: [Value]) -> [AnimationEvent3D] {
            var out: [AnimationEvent3D] = []
            for item in list {
                if let pair = item.asList, pair.count >= 2, let t = pair[0].asDouble, t.isFinite, let name = pair[1].asString, !name.isEmpty {
                    out.append(AnimationEvent3D(time: Float(max(0, t)), name: name))
                } else if case let .record(er) = item, let t = er["time"]?.asDouble, t.isFinite, let name = er["name"]?.asString, !name.isEmpty {
                    out.append(AnimationEvent3D(time: Float(max(0, t)), name: name))
                }
            }
            return out
        }
        if case let .record(rec) = value {
            for k in rec.keys {
                if let list = rec[k]?.asList {
                    let parsed = parseList(list)
                    if !parsed.isEmpty { map[k] = parsed }
                }
            }
        } else if let list = value.asList {
            let parsed = parseList(list)
            if !parsed.isEmpty { map[""] = parsed }
        }
        player.setCustomEvents(map)
    }

    private func applyPlaySpec(_ value: Value, stop: Bool, to player: AnimationPlayer3D, force: Bool) {
        if stop {
            player.stop()
            return
        }
        if case let .string(clip) = value {
            if force || player.clipName != clip || !player.playing {
                player.play(clip: clip, loop: true, blend: 0)
            }
        } else if case let .record(pr) = value, let clip = pr["clip"]?.asString ?? pr["_0"]?.asString {
            let loop = pr["loop"]?.isTruthy ?? true
            let blend = Scene3DModel.float(pr["blend"], 0)
            let speed = pr["speed"].map { Scene3DModel.float($0, 1) }
            let startTime = pr["time"].map { Scene3DModel.float($0, 0) }
            if !force && startTime == nil && player.playing && player.clipName == clip && player.loop == loop {
                if let speed { player.setSpeed(speed) }
                return
            }
            player.play(clip: clip, loop: loop, blend: blend, speed: speed, startTime: startTime)
        }
    }

    func apply(_ n: Node3D, _ v: Value, element e: Element, initial: Bool) {
        n.spec = v
        guard case let .record(r) = v else {
            n.kind = .group
            if n.bodySpec != .null || n.jointSpec != .null {
                n.bodySpec = .null
                n.jointSpec = .null
                bodiesChanged = true
            }
            return
        }
        let oldPos = n.pos, oldRot = n.rot, oldScl = n.scl, oldSize = n.size
        let oldMesh = n.mesh, oldMaterial = n.material, oldGlyph = n.glyph, oldShader = n.materialShader
        let oldAttachJoint = n.attachJoint, oldAttachTarget = n.attachTargetId
        if n.terrain != nil && r["kind"]?.asString != "terrain" {
            n.terrain = nil
            structureDirty = true
        }
        switch r["kind"]?.asString ?? "group" {
        case "terrain":
            n.kind = .terrain
            n.mesh = nil
            n.modelAsset = nil
            n.animPlayer = nil
            n.modelName = ""
            applyTerrain(n, r["terrain"] ?? .record(LoomRecord([:])))
            structureDirty = true
        case "mesh":
            n.kind = .mesh
            n.mesh = MeshLibrary.primitive(r["shape"]?.asString ?? "box")
            n.modelAsset = nil
            n.animPlayer = nil
            n.modelName = ""
        case "voxels":
            n.kind = .voxels
            n.mesh = r["model"].flatMap { MeshLibrary.voxel($0) }
            n.modelAsset = nil
            n.animPlayer = nil
            n.modelName = ""
        case "model":
            n.kind = .model
            n.mesh = nil
            let name = r["asset"]?.asString ?? ""
            let assetChanged = n.modelName != name || n.modelAsset == nil
            n.modelName = name
            let playVal = r["play"] ?? .null
            let stopVal = r["stop"]?.isTruthy ?? false
            let speedVal = r["speed"].map { Scene3DModel.float($0, 1) }
            let timeVal = r["time"].map { Scene3DModel.float($0, 0) }
            let eventsVal = r["events"] ?? .null
            let mixVal = r["mix"] ?? .null
            let mixChanged = mixVal != n.mixSpec
            n.mixSpec = mixVal
            let playChanged = playVal != n.playSpec || stopVal != n.stopSpec
            let resuming = n.stopSpec && !stopVal && playVal == n.playSpec
            let speedChanged = speedVal != n.speedSpec
            let timeChanged = timeVal != n.timeSpec
            let eventsChanged = eventsVal != n.eventsSpec
            n.playSpec = playVal
            n.stopSpec = stopVal
            n.speedSpec = speedVal
            n.timeSpec = timeVal
            n.eventsSpec = eventsVal
            if assetChanged {
                if !name.isEmpty, let asset = resolveModelAsset(name) {
                    bindAsset(asset, to: n, initial: initial)
                } else {
                    n.modelAsset = nil
                    n.animPlayer = nil
                    if !name.isEmpty { hasPendingModels = true }
                }
                structureDirty = true
            } else if let player = n.animPlayer {
                if eventsChanged { applyCustomEvents(eventsVal, to: player) }
                if speedChanged, let s = speedVal { player.setSpeed(s) }
                if playChanged {
                    let pausedClip = player.clipName, pausedTime = player.time, queued = player.pendingEvents.count
                    let finished = !player.loop && player.clipIndex >= 0
                        && (player.speed < 0 ? player.time <= 0 : player.time >= player.asset.clips[player.clipIndex].duration)
                    applyPlaySpec(playVal, stop: stopVal, to: player, force: false)
                    if resuming && !finished && player.clipName == pausedClip {
                        player.setTime(pausedTime)
                        player.pendingEvents.removeLast(player.pendingEvents.count - queued)
                    }
                }
                if timeChanged, let t = timeVal { player.setTime(t) }
                if mixChanged { applyMix(mixVal, to: player) }
            }
            let partName = r["part"]?.asString.map { String($0.prefix(200)) } ?? ""
            if partName != n.partName || assetChanged {
                n.partName = partName
                resolvePart(n)
            }
        case "particles":
            n.kind = .particles
            n.mesh = nil
            n.modelAsset = nil
            n.animPlayer = nil
            n.modelName = ""
            let spec = ParticlesSpec3D(r["particles"], codes: glyphCodes)
            if n.particles != spec { n.particles = spec; batchesDirty = true }
        case "grass":
            n.kind = .grass
            n.mesh = nil
            n.modelAsset = nil
            n.animPlayer = nil
            n.modelName = ""
            let grassSpec = r["grass"] ?? .null
            if n.grass?.spec != grassSpec {
                n.grass = GlyphGrass3D(spec: grassSpec, budget: GlyphGrass3D.cardBudget(trust), codes: glyphCodes)
                batchesDirty = true
            }
        case "light":
            n.kind = .light
            n.mesh = nil
            n.modelAsset = nil
            n.animPlayer = nil
            n.modelName = ""
        case "panel":
            n.kind = .panel
            n.mesh = nil
            n.modelAsset = nil
            n.animPlayer = nil
            n.modelName = ""
            if case let .record(pr) = e.style.panel3d {
                n.panelMode = pr["mode"]?.asString == "texture" ? 1 : 0
                n.panelWidth = max(0, min(1000, Scene3DModel.float(pr["width"], 0)))
                n.panelBevel = max(0, min(1000, Scene3DModel.float(pr["bevel"], 0)))
                n.panelShade = max(0, min(1, Scene3DModel.float(pr["shade"], 1)))
                switch pr["depth"]?.asString {
                case "front": n.panelDepth = 1
                case "back": n.panelDepth = 2
                default: n.panelDepth = 0
                }
            }
        default:
            n.kind = .group
            n.mesh = nil
            n.modelAsset = nil
            n.animPlayer = nil
            n.modelName = ""
        }
        if let att = r["attach"] {
            if case let .string(j) = att {
                n.attachJoint = j
                n.attachTargetId = ""
            } else if case let .record(ar) = att {
                n.attachJoint = ar["joint"]?.asString ?? ar["_0"]?.asString ?? ""
                n.attachTargetId = ar["to"]?.asString ?? ""
            } else {
                n.attachJoint = ""
                n.attachTargetId = ""
            }
        } else {
            n.attachJoint = ""
            n.attachTargetId = ""
        }
        if n.attachJoint != oldAttachJoint || n.attachTargetId != oldAttachTarget {
            structureDirty = true
        }
        n.size = Scene3DModel.vec(r["size"], F3(1, 1, 1))
        let pos = Scene3DModel.vec(r["position"], F3(0, 0, 0))
        let rot = Scene3DModel.vec(r["rotation"], F3(0, 0, 0))
        let scl = Scene3DModel.vec(r["scale"], F3(1, 1, 1))
        let duration = e.style.animationCurve?.duration ?? e.style.animation
        if !initial, duration > 0, pos != n.pos || rot != n.rot || scl != n.scl {
            let curve = Scene3DModel.tweenCurve(e.style.animationCurve)
            var start = time
            if let curve, curve.isLinear, n.tweenStart < 0, n.tweenEnd >= 0, time >= n.tweenEnd, time - n.tweenEnd < min(0.25, curve.duration) {
                start = n.tweenEnd
            }
            n.fromPos = n.shownPos
            n.fromRot = n.shownRot
            n.fromScl = n.shownScl
            n.tweenStart = start
            n.tweenDuration = curve.map { $0.delay + $0.duration } ?? min(duration, 10)
            n.tweenCurve = curve
        } else if initial || duration <= 0 {
            n.shownPos = pos; n.shownRot = rot; n.shownScl = scl
            n.tweenStart = -1
        }
        n.pos = pos; n.rot = rot; n.scl = scl
        n.hasColorOverride = r["color"] != nil
        n.color = Scene3DModel.color(r["color"], 0xFFFF_FFFF)
        n.material = 1
        n.materialShader = nil
        n.glyph = nil
        n.roughness = 128
        n.metalness = 0
        n.hasMaterialOverride = r["material"] != nil
        if let m = r["material"] {
            if case let .record(mr) = m {
                let kind = mr["case"]?.asString ?? "lambert"
                n.material = kind == "unlit" ? 0 : (kind == "pbr" ? 2 : (kind == "glyphs" || kind == "water" ? 3 : 1))
                n.glyph = kind == "glyphs" ? GlyphMaterial3D(mr, codes: glyphCodes) : (kind == "water" ? GlyphMaterial3D(water: mr, codes: glyphCodes) : nil)
                if kind == "shader" {
                    if trust == .app, case let .string(name)? = mr["_0"] ?? mr["name"], !name.isEmpty, name.utf8.count <= 200 {
                        n.material = SceneMaterialShader.kind
                        n.materialShader = SceneMaterialShader(name: name, args: Array((mr["args"]?.asList ?? []).prefix(8)), textures: mr["textures"])
                        usesMaterialShaders = true
                    }
                } else if let c = mr["_0"] ?? mr["color"] {
                    n.color = Scene3DModel.color(c, n.color)
                    n.hasColorOverride = true
                }
                n.roughness = UInt8(max(0, min(1, Scene3DModel.float(mr["roughness"], 0.5))) * 255)
                n.metalness = UInt8(max(0, min(1, Scene3DModel.float(mr["metalness"], 0))) * 255)
            } else if let s = m.asString {
                n.material = s == "unlit" ? 0 : (s == "pbr" ? 2 : (s == "glyphs" || s == "water" ? 3 : 1))
                n.glyph = s == "glyphs" ? GlyphMaterial3D(nil) : (s == "water" ? GlyphMaterial3D(water: nil) : nil)
            }
        }
        if let mv = r["move"] {
            n.velocity = Scene3DModel.vec(mv, F3(0, 0, 0))
        } else {
            n.velocity = F3(0, 0, 0)
        }
        n.spin = Scene3DModel.vec(r["spin"], F3(0, 0, 0))
        if let w = r["wrap"]?.asList, w.count == 2 {
            n.wrapLo = Scene3DModel.float(w[0], 0)
            n.wrapHi = Scene3DModel.float(w[1], 0)
        } else {
            n.wrapLo = 0; n.wrapHi = 0
        }
        n.moving = n.velocity != F3(0, 0, 0) || n.spin != F3(0, 0, 0)
        let oldStyle = n.asciiStyle, oldVisible = n.visible
        defer {
            if n.asciiStyle != oldStyle { asciiStylesDirty = true }
            if n.visible != oldVisible { visibilityDirty = true }
        }
        n.asciiStyle = AsciiNodeStyle.parse(r["ascii"])
        n.asciiDetail = Scene3DModel.float(r["asciiDetail"], 1).rounded().clamped(1...4)
        if let tint = r["asciiTint"] {
            n.asciiTint = F4(AsciiColor.oklab(Scene3DModel.rgb(Scene3DModel.color(tint, 0xFFFF_FFFF))), Scene3DModel.float(r["asciiTintMix"], 0.7).clamped(0...1))
        } else {
            n.asciiTint = .zero
        }
        if n.asciiDetail >= 2 {
            if n.asciiStyle == AsciiNodeStyle.hero.rawValue { n.asciiStyle = AsciiNodeStyle.heroDetail.rawValue }
            if n.asciiStyle == AsciiNodeStyle.standard.rawValue { n.asciiStyle = AsciiNodeStyle.standardDetail.rawValue }
        }
        n.asciiExposure = Scene3DModel.float(r["asciiExposure"], 1).clamped(0.25...2)
        n.asciiFill = Scene3DModel.float(r["asciiFill"], 0).clamped(0...1)
        n.asciiEdges = r["asciiEdges"]?.isTruthy ?? true
        if n.kind == .model, let rigSpec = RigSpec.parse(r) {
            if let rig = n.rig { rig.update(spec: rigSpec) } else { n.rig = CharacterRig3D(spec: rigSpec) }
            hasRigs = true
        } else if let rig = n.rig {
            if let player = n.animPlayer { rig.releaseLocomotion(speed: n.clipSpeed, player: player) }
            n.rig = nil
            n.animPlayer?.rig = nil
            n.animPlayer?.markPoseDirty()
        }
        n.castShadow = r["castShadow"]?.isTruthy ?? true
        n.receiveShadow = r["receiveShadow"]?.isTruthy ?? true
        n.visible = r["visible"]?.isTruthy ?? true
        n.hoverable = r["hoverable"]?.isTruthy ?? true
        let colors = n.kind == .model ? MaterialColors3D(r["materialColors"]) : nil
        if colors != n.materialColors {
            n.materialColors = colors
            n.applyMaterialColors()
        }
        let filter = MeshFilter3D(r["meshes"])
        if filter != n.meshFilter || (filter != nil && n.hiddenSubmeshes.isEmpty) {
            n.meshFilter = filter
            n.applyMeshFilter()
        }
        let sway = SwaySpec3D(r["sway"])
        if (sway == nil) != (n.swaySpec == nil) { batchesDirty = true }
        n.swaySpec = sway
        if sway == nil { n.sway = SwayState3D() }
        let navmesh = r["navmesh"]?.isTruthy ?? false
        if n.navmesh != navmesh {
            n.navmesh = navmesh
            cachedNavigationNodes = nil
        }
        n.tag = r["tag"]?.asString.map { tagId($0) } ?? -1
        if n.kind == .light {
            switch r["light"]?.asString {
            case "ambient": n.lightKind = .ambient
            case "point": n.lightKind = .point
            default: n.lightKind = .directional
            }
            n.lightColor = Scene3DModel.rgb(Scene3DModel.color(r["color"], 0xFFFF_FFFF))
            n.intensity = max(0, min(100, Scene3DModel.float(r["intensity"], n.lightKind == .ambient ? 0.4 : 1)))
            var d = Scene3DModel.vec(r["direction"], F3(-0.4, -1, -0.3))
            if simd_length(d) < 1e-4 { d = F3(0, -1, 0) }
            n.direction = simd_normalize(d)
            n.shadow = r["shadow"]?.isTruthy ?? true
            n.range = max(0.01, Scene3DModel.float(r["range"], 8))
        }
        if n.id != e.style.id {
            n.id = e.style.id
            structureDirty = true
        }
        let body = allowsPhysics ? r["body"] ?? .null : .null
        let joints = allowsPhysics ? r["joints"] ?? .null : .null
        if body != n.bodySpec || joints != n.jointSpec || oldMesh !== n.mesh {
            if body != n.bodySpec || oldMesh !== n.mesh { n.bodyDirty = true }
            if n.jointSpec != joints { n.brokenJoints.removeAll() }
            n.bodySpec = body
            n.jointSpec = joints
            n.jointsPending = true
            n.jointsDirty = true
            bodiesChanged = true
        }
        if body != .null {
            hasBodies = true
            if !initial && (pos != oldPos || rot != oldRot) { n.poseDirty = true; bodiesChanged = true }
            if !initial && (scl != oldScl || n.size != oldSize) { n.bodyDirty = true; bodiesChanged = true }
        }
        if oldMesh !== n.mesh || oldMaterial != n.material || oldGlyph != n.glyph || oldShader != n.materialShader { batchesDirty = true }
        if n.kind != .grass { n.grass = nil }
        if n.kind != .particles { n.particles = nil }
    }

    func sync(_ root: Element) -> Bool {
        var changed = false
        var structural = structureDirty
        func walk(_ e: Element) {
            for c in e.children where c.touched {
                let panel = c.style.panel3d != .null
                if !c.dirty.isDisjoint(with: [.children, .created]) || c.style.hidden { structural = true }
                let v = c.style.node3d
                if v != .null {
                    if let n = existing(c) {
                        if n.spec != v || c.dirty.contains(.created) {
                            apply(n, v, element: c, initial: false)
                            changed = true
                        } else if n.id != c.style.id {
                            n.id = c.style.id
                            structural = true
                        }
                    } else {
                        let n = Node3D(c)
                        attach(n, c)
                        apply(n, v, element: c, initial: true)
                        structural = true
                    }
                }
                if panel { continue }
                walk(c)
                c.touched = false
                c.dirty = []
            }
        }
        walk(root)
        for n in panels {
            guard let c = n.element, c.style.panel3d != .null else { continue }
            let v = c.style.node3d
            if v != .null, n.spec != v {
                apply(n, v, element: c, initial: false)
                changed = true
            }
        }
        if !structural {
            for n in authoredNodes where n.element == nil { structural = true; break }
        }
        if structural || structureDirty {
            rebuild(root)
            changed = true
        }
        return changed
    }

    func rebuild(_ root: Element) {
        var out: [Node3D] = []
        out.reserveCapacity(nodes.count)
        ids.removeAll(keepingCapacity: true)
        droppedNodes = 0
        let cap = limits.nodes
        terrains.removeAll(keepingCapacity: true)
        hasTerrainWork = false
        let side = LoomTerrainLimits.cells(trust)
        var terrainCells = side * side
        var livePanels: [Node3D] = []
        func walk(_ e: Element, _ parent: Int) {
            for c in e.children where !c.style.hidden {
                var p = parent
                if c.style.node3d != .null {
                    let n: Node3D
                    if let found = existing(c) {
                        n = found
                    } else {
                        n = Node3D(c)
                        attach(n, c)
                        apply(n, c.style.node3d, element: c, initial: true)
                    }
                    if out.count >= cap {
                        droppedNodes += 1
                        c.touched = false
                        c.dirty = []
                        c.forEachDescendant { d in d.touched = false; d.dirty = [] }
                        continue
                    }
                    n.parent = parent
                    n.needsJointWorld = false
                    n.id = c.style.id
                    if !n.id.isEmpty, ids[n.id] == nil { ids[n.id] = out.count }
                    p = out.count
                    out.append(n)
                    if n.kind == .terrain { appendTerrain(n, parent: p, out: &out, cellBudget: &terrainCells) }
                    if n.kind == .panel {
                        livePanels.append(n)
                        continue
                    }
                }
                c.touched = false
                c.dirty = []
                walk(c, p)
            }
        }
        walk(root, -1)
        nodes = out
        panels = livePanels
        hasCrossAttachments = false
        for n in nodes where !n.attachJoint.isEmpty || !n.attachTargetId.isEmpty {
            if !n.attachTargetId.isEmpty {
                hasCrossAttachments = true
                if !n.attachJoint.isEmpty, let targetIdx = ids[n.attachTargetId] {
                    nodes[targetIdx].needsJointWorld = true
                }
            } else {
                var cursor = n.parent
                while cursor >= 0 && cursor < nodes.count {
                    if nodes[cursor].kind == .model {
                        nodes[cursor].needsJointWorld = true
                        break
                    }
                    cursor = nodes[cursor].parent
                }
            }
        }
        if !panelNodes.isEmpty || !livePanels.isEmpty {
            var keep: [ObjectIdentifier: Node3D] = [:]
            for n in livePanels { if let e = n.element { keep[ObjectIdentifier(e)] = n } }
            panelNodes = keep
        }
        if terrains.isEmpty {
            nodesWithoutTerrainChunks = nil
        } else {
            var authored: [Node3D] = []
            var index = 0
            while index < nodes.count {
                let node = nodes[index]
                authored.append(node)
                index += 1
                if node.kind == .terrain { index += node.terrain?.chunks.count ?? 0 }
            }
            nodesWithoutTerrainChunks = authored
        }
        structureDirty = false
        batchesDirty = true
        visibilityDirty = true
        asciiStylesDirty = true
        if hasBodies { bodiesChanged = true }
    }

    func rebuildBatches() {
        batches.removeAll(keepingCapacity: true)
        batchIndex.removeAll(keepingCapacity: true)
        glyphTable.removeAll(keepingCapacity: true)
        rippleIds.removeAll(keepingCapacity: true)
        swayNodes.removeAll(keepingCapacity: true)
        liveNodes.removeAll(keepingCapacity: true)
        particleNodes.removeAll(keepingCapacity: true)
        shimmering = false
        grassPushers.removeAll(keepingCapacity: true)
        swayingGrass = false
        hasWater = false
        hasCutout = false
        var glyphSlots: [GlyphMaterial3D: Int] = [:]
        func slot(_ g: GlyphMaterial3D) -> Int {
            if let slot = glyphSlots[g] { return slot }
            guard glyphTable.count < GlyphMaterial3D.maxPerScene else {
                #if DEBUG
                print("Loom3D: a scene draws at most \(GlyphMaterial3D.maxPerScene) distinct glyph materials; the rest draw as plain surfaces")
                #endif
                return -1
            }
            glyphSlots[g] = glyphTable.count
            glyphTable.append(g.gpu)
            return glyphTable.count - 1
        }
        for n in nodes {
            n.glyphIndex = -1
            n.glyphMaterialSlots.removeAll(keepingCapacity: true)
            if let g = n.glyph, n.material == 3 {
                if g.water { hasWater = true }
                if g.cutout > 0 || g.variants.contains(where: { $0.glyph.cutout > 0 }) { hasCutout = true }
                if g.live.enabled || g.variants.contains(where: { $0.glyph.live.enabled }) { liveNodes.append(n) }
                if g.live.rate > 0 || g.variants.contains(where: { $0.glyph.live.rate > 0 }) { shimmering = true }
                for id in g.ripples where rippleIds.count < GlyphMaterial3D.maxRipples && !rippleIds.contains(id) { rippleIds.append(id) }
                n.glyphIndex = slot(g)
                if !g.variants.isEmpty, let asset = n.modelAsset {
                    n.glyphMaterialSlots = asset.materials.map { m in g.glyph(forMaterial: m.glyphKey).map(slot) ?? n.glyphIndex }
                }
            }
            if n.kind == .grass, let g = n.grass, g.sway > 0, !g.cards.isEmpty { swayingGrass = true }
            if n.kind == .grass, let g = n.grass, g.live.rate > 0, !g.cards.isEmpty { shimmering = true }
            if n.kind == .grass, let g = n.grass {
                for id in g.push where grassPushers.count < 4 && !grassPushers.contains(where: { $0.id == id }) { grassPushers.append((id, g.pushRadius)) }
            }
            if n.swaySpec != nil, swayNodes.count < Self.maxSwayNodes { swayNodes.append(n) }
            if n.kind == .particles, n.particles != nil, particleNodes.count < ParticlesSpec3D.maxCandidates { particleNodes.append(n) }
            guard let m = n.deformedMesh ?? n.mesh, n.kind == .mesh || n.kind == .voxels else { n.batch = -1; continue }
            let drawMesh = m.terrainPage ?? m
            let key = BatchKey(mesh: ObjectIdentifier(drawMesh), material: n.material, shader: n.materialShader)
            if let i = batchIndex[key] {
                n.batch = i
            } else {
                n.batch = batches.count
                batchIndex[key] = batches.count
                batches.append(Batch(mesh: drawMesh, material: n.material, shader: n.materialShader))
            }
        }
        batchesDirty = false
    }

    static func tweenCurve(_ curve: LoomCurve?) -> LoomCurve? {
        guard var curve, curve.duration > 0 else { return nil }
        if case .timing("default") = curve.kind { return nil }
        curve.duration = min(curve.duration, 10)
        curve.delay = max(0, min(curve.delay, 10))
        return curve
    }

    @inline(__always)
    static func ease(_ t: Double) -> Float {
        let x = Float(max(0, min(1, t)))
        return x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
    }

    private func ancestorModel(_ parentIdx: Int, buf: [Node3D]) -> Node3D? {
        var cursor = parentIdx
        while cursor >= 0 {
            let candidate = buf[cursor]
            if candidate.kind == .model { return candidate }
            cursor = candidate.parent
        }
        return nil
    }

    public func update(dt: Float = 0) {
        let dt = dt.isFinite ? max(0, min(dt, 1)) : 0
        var anyMoving = false, anyTween = false, anyModelAnim = false
        let t = Float(time)
        func updateNodes(_ active: [Node3D], in buf: [Node3D]) {
            let count = active.count
            for i in 0..<count {
                let n = active[i]
                if n.tweenStart >= 0 {
                    let elapsed = time - n.tweenStart
                    let p = n.tweenDuration > 0 ? elapsed / n.tweenDuration : 1
                    if p >= 1 {
                        n.shownPos = n.pos; n.shownRot = n.rot; n.shownScl = n.scl
                        n.tweenEnd = n.tweenStart + n.tweenDuration
                        n.tweenStart = -1
                    } else {
                        let k = n.tweenCurve.map { Float($0.progress(at: elapsed)) } ?? Scene3DModel.ease(p)
                        n.shownPos = n.fromPos + (n.pos - n.fromPos) * k
                        n.shownRot = n.fromRot + (n.rot - n.fromRot) * k
                        n.shownScl = n.fromScl + (n.scl - n.fromScl) * k
                        anyTween = true
                    }
                }
                if n.kind == .model, let player = n.animPlayer {
                    if dt > 0 { player.advance(dt: dt) }
                    if !player.pendingEvents.isEmpty {
                        let nid = idOf(n)
                        for ev in player.pendingEvents where modelEvents.count < 16 {
                            modelEvents.append((ev.name, nid, ev.clip))
                        }
                        player.pendingEvents.removeAll(keepingCapacity: true)
                    }
                    if player.isActive { anyModelAnim = true }
                }
                if n.driven {
                    if n.physicsBroken {
                        n.hasBounds = false
                        continue
                    }
                    if let mesh = n.deformedMesh {
                        n.lo = mesh.lo
                        n.hi = mesh.hi
                        n.hasBounds = n.shown && mesh.triangles > 0
                        n.instance = matrix_identity_float4x4
                        n.world = M3D.trs(n.bodyPos, .zero, F3(repeating: 1))
                        continue
                    }
                    let local = M3D.tqs(n.bodyPos, n.bodyRot, n.shownScl)
                    n.localMatrix = local
                    n.world = local
                    n.hasBounds = false
                    if let m = n.mesh, n.shown {
                        let s = n.size
                        var inst = local
                        inst.columns.0 *= s.x
                        inst.columns.1 *= s.y
                        inst.columns.2 *= s.z
                        n.instance = inst
                        (n.lo, n.hi) = M3D.transformBounds(inst, m.lo, m.hi)
                        n.hasBounds = true
                    } else if n.kind == .model, let bounds = n.modelBounds, n.shown {
                        var inst = local
                        if n.size != F3(1, 1, 1) {
                            inst.columns.0 *= n.size.x
                            inst.columns.1 *= n.size.y
                            inst.columns.2 *= n.size.z
                        }
                        n.instance = inst
                        (n.lo, n.hi) = M3D.transformBounds(inst, bounds.0, bounds.1)
                        n.hasBounds = true
                        if n.needsJointWorld { n.ensurePoseEvaluated() }
                    }
                    continue
                }
                var p = n.shownPos
                var r = n.shownRot
                if n.moving {
                    anyMoving = true
                    p += n.velocity * t
                    r += n.spin * t
                    let w = n.wrapHi - n.wrapLo
                    if w > 0 {
                        for a in 0..<3 where n.velocity[a] != 0 {
                            let x = p[a] - n.wrapLo
                            p[a] = n.wrapLo + x - (x / w).rounded(.down) * w
                        }
                    }
                }
                var local = M3D.trs(p, r, n.shownScl)
                if n.swaySpec != nil, n.sway.active {
                    local = M3D.trs(p, .zero, F3(1, 1, 1)) * n.sway.matrix * M3D.trs(.zero, r, n.shownScl)
                }
                n.localMatrix = local
                if n.parent >= 0 {
                    if !n.attachJoint.isEmpty && n.attachTargetId.isEmpty,
                       let modelNode = ancestorModel(n.parent, buf: buf),
                       let jointWorld = modelNode.jointWorldMatrix(named: n.attachJoint) {
                        n.world = jointWorld * local
                    } else {
                        n.world = buf[n.parent].world * local
                    }
                } else {
                    n.world = local
                }
                n.hasBounds = false
                if let m = n.mesh, n.shown {
                    let s = n.size
                    var inst = n.world
                    inst.columns.0 *= s.x
                    inst.columns.1 *= s.y
                    inst.columns.2 *= s.z
                    n.instance = inst
                    (n.lo, n.hi) = M3D.transformBounds(inst, m.lo, m.hi)
                    n.hasBounds = true
                } else if n.kind == .model, let bounds = n.modelBounds, n.shown {
                    var inst = n.world
                    if n.size != F3(1, 1, 1) {
                        inst.columns.0 *= n.size.x
                        inst.columns.1 *= n.size.y
                        inst.columns.2 *= n.size.z
                    }
                    n.instance = inst
                    (n.lo, n.hi) = M3D.transformBounds(inst, bounds.0, bounds.1)
                    n.hasBounds = true
                    if n.needsJointWorld { n.ensurePoseEvaluated() }
                } else if n.kind == .terrain, !hasCrossAttachments {
                    n.terrain?.updateBounds(of: n)
                } else if n.kind == .grass, let grass = n.grass, n.shown, !grass.cards.isEmpty {
                    n.instance = n.world
                    (n.lo, n.hi) = M3D.transformBounds(n.world, grass.lo, grass.hi)
                    n.hasBounds = true
                }
            }
            if hasCrossAttachments {
                var reattached = [Bool](repeating: false, count: count)
                for i in 0..<count {
                    let n = buf[i]
                    if !n.attachJoint.isEmpty && !n.attachTargetId.isEmpty,
                       let targetIdx = ids[n.attachTargetId],
                       let jointWorld = buf[targetIdx].jointWorldMatrix(named: n.attachJoint) {
                        n.world = jointWorld * n.localMatrix
                        reattached[i] = true
                    } else if n.attachJoint.isEmpty && !n.attachTargetId.isEmpty, let targetIdx = ids[n.attachTargetId], targetIdx != i {
                        n.world = buf[targetIdx].world * n.localMatrix
                        reattached[i] = true
                    } else if n.parent >= 0 && reattached[n.parent] {
                        n.world = buf[n.parent].world * n.localMatrix
                        reattached[i] = true
                    } else {
                        continue
                    }
                    if let m = n.mesh, n.shown {
                        let s = n.size
                        var inst = n.world
                        inst.columns.0 *= s.x
                        inst.columns.1 *= s.y
                        inst.columns.2 *= s.z
                        n.instance = inst
                        (n.lo, n.hi) = M3D.transformBounds(inst, m.lo, m.hi)
                        n.hasBounds = true
                    } else if n.kind == .model, let bounds = n.modelBounds, n.shown {
                        var inst = n.world
                        if n.size != F3(1, 1, 1) {
                            inst.columns.0 *= n.size.x
                            inst.columns.1 *= n.size.y
                            inst.columns.2 *= n.size.z
                        }
                        n.instance = inst
                        (n.lo, n.hi) = M3D.transformBounds(inst, bounds.0, bounds.1)
                        n.hasBounds = true
                    }
                }
            }
            var i = count - 1
            while i >= 0 {
                let n = active[i]
                if n.hasBounds, n.parent >= 0 {
                    let p = buf[n.parent]
                    if p.hasBounds && (p.kind == .group || p.kind == .terrain) {
                        p.lo = simd_min(p.lo, n.lo)
                        p.hi = simd_max(p.hi, n.hi)
                    } else if p.kind == .group || p.kind == .terrain {
                        p.lo = n.lo; p.hi = n.hi
                        p.hasBounds = true
                    }
                }
                i -= 1
            }
        }
        if visibilityDirty {
            propagateVisibility()
            visibilityDirty = false
        }
        stepSway(dt)
        stepLive(dt)
        if !hasCrossAttachments, let nodesWithoutTerrainChunks {
            updateNodes(nodesWithoutTerrainChunks, in: nodes)
        } else {
            updateNodes(nodes, in: nodes)
        }
        moving = anyMoving
        tweening = anyTween
        animatingModels = anyModelAnim
        if hasRigs { stepRigs(dt) }
    }

    static func visible(_ planes: [F4], _ lo: F3, _ hi: F3, margin: Float) -> Bool {
        guard planes.count == 6 else { return true }
        let c = (lo + hi) * 0.5, e = (hi - lo) * 0.5
        for p in planes {
            let n = F3(p.x, p.y, p.z)
            if simd_dot(n, c) + p.w + simd_dot(simd_abs(n), e) < -margin { return false }
        }
        return true
    }

    func stepLive(_ dt: Float) {
        guard !liveNodes.isEmpty, dt > 0 else { return }
        for n in liveNodes {
            let p = n.worldPosition
            var speed = n.lastLivePosition.map { simd_length(p - $0) / dt } ?? 0
            if n.kind == .model, let player = n.animPlayer, player.isActive, n.modelAsset?.skeleton != nil { speed += 1 }
            if n.swaySpec != nil { speed += simd_length(n.sway.velocity) * 2 }
            n.liveSpeed += (min(speed, 12) - n.liveSpeed) * min(1, dt * 8)
            n.livePhase = (n.livePhase + n.liveSpeed * dt).truncatingRemainder(dividingBy: 32)
            n.lastLivePosition = p
        }
    }

    func stepSway(_ dt: Float) {
        swaying = false
        guard !swayNodes.isEmpty, dt > 0 else { return }
        let t = Float(time)
        let flat = F3(wind.x, 0, wind.z)
        let strength = simd_length(flat)
        let dir = strength > 1e-3 ? simd_normalize(flat) : F3(0.94, 0, 0.34)
        let gustScale = (strength > 1e-3 ? min(2, 0.4 + strength * 0.3) : 1) * gust
        var movers: [String: F3?] = [:]
        func mover(_ id: String) -> F3? {
            if let known = movers[id] { return known }
            let p = node(id).flatMap { $0.shown ? $0.worldPosition : nil }
            movers[id] = p
            return p
        }
        for n in swayNodes where n.shown {
            guard let spec = n.swaySpec else { continue }
            let base = n.worldPosition
            var target = SIMD2<Float>.zero
            var pushed = false
            for id in spec.push {
                guard let m = mover(id) else { continue }
                let d = SIMD2(base.x - m.x, base.z - m.z)
                let dist = simd_length(d)
                guard dist < spec.radius, dist > 1e-3 else { continue }
                let k = 1 - dist / spec.radius
                target += d / dist * (k * k * 0.6 * spec.amount)
                pushed = true
            }
            if n.sway.kick != spec.kick {
                if n.sway.kick != .null || n.sway.kicks > 0 {
                    var h = n.id.utf8.reduce(UInt32(2_166_136_261)) { ($0 ^ UInt32($1)) &* 16_777_619 } &+ n.sway.kicks &* 0x9E37_79B9
                    h ^= h >> 15; h = h &* 0x2C1B_3C6D; h ^= h >> 12
                    let angle = Float(h & 0xFFFF) / 65535 * 2 * .pi
                    n.sway.velocity += SIMD2(cos(angle), sin(angle)) * (4 * spec.amount)
                }
                n.sway.kick = spec.kick
                n.sway.kicks &+= 1
            }
            let settled = simd_length(n.sway.tilt) < 1e-3 && simd_length(n.sway.velocity) < 1e-3
            if !spec.wind && !pushed && settled {
                if n.sway.active { n.sway.active = false; n.sway.tilt = .zero; n.sway.velocity = .zero }
                continue
            }
            if n.hasBounds, !Self.visible(viewPlanes, n.lo, n.hi, margin: 1), settled || spec.wind { continue }
            if spec.wind {
                let phase = (base.x * dir.x + base.z * dir.z) * 0.8
                let gust = 0.55 + 0.3 * sin(t * 1.3 - phase) + 0.15 * sin(t * 2.9 - phase * 1.7 + base.x * 0.3)
                target += SIMD2(dir.x, dir.z) * (gust * 0.07 * gustScale * spec.amount)
            }
            n.sway.step(target: target, spec: spec, dt: dt)
            n.sway.active = true
            swaying = true
        }
    }

    static func playClipName(_ spec: Value) -> String? {
        if let s = spec.asString { return s }
        if case let .record(r) = spec { return r["clip"]?.asString ?? r["_0"]?.asString }
        return nil
    }

    func stepRigs(_ dt: Float) {
        var any = false
        for i in nodes.indices {
            let n = nodes[i]
            guard let rig = n.rig else { continue }
            any = true
            guard n.kind == .model, n.shown, let player = n.animPlayer, player.asset.skeleton != nil else { continue }
            if player.rig !== rig { player.rig = rig }
            rig.time = Float(time)
            rig.sceneWind = wind
            if let look = rig.spec.lookAt {
                rig.lookTarget = look.point ?? look.node.flatMap { node($0)?.worldPosition }
            }
            var end = i + 1
            while end < nodes.count, nodes[end].parent >= i, nodes[end].parent < end { end += 1 }
            let skip = i ..< end
            rig.probe = rig.spec.footIK == nil ? nil : { [weak self] x, z, top, bottom in
                self?.groundProbe(x, z, top: top, bottom: bottom, skipping: skip)
            }
            rig.step(node: RigNode3D(instance: n.instance, position: n.worldPosition, speed: n.clipSpeed), player: player, dt: dt, docClip: Scene3DModel.playClipName(n.playSpec))
            rig.probe = nil
            if !rig.footsteps.isEmpty {
                if let color = rig.spec.footIK?.dust {
                    for step in rig.footsteps { dust.spawn(at: step, color: color, time: time) }
                }
                rig.footsteps.removeAll(keepingCapacity: true)
            }
            if rig.active { animatingModels = true }
            if !player.pendingEvents.isEmpty {
                let nid = idOf(n)
                for ev in player.pendingEvents where modelEvents.count < 16 { modelEvents.append((ev.name, nid, ev.clip)) }
                player.pendingEvents.removeAll(keepingCapacity: true)
            }
        }
        if !any { hasRigs = false }
    }

    func groundProbe(_ x: Float, _ z: Float, top: Float, bottom: Float, skipping skip: Range<Int>) -> CharacterRig3D.GroundHit? {
        guard let y0 = groundHeight(x, z, top: top, bottom: bottom, skipping: skip) else { return nil }
        let e: Float = 0.1
        func slope(_ dx: Float, _ dz: Float) -> Float {
            let ahead = groundHeight(x + dx, z + dz, top: top, bottom: bottom - 1, skipping: skip).map { $0 - y0 }
            let behind = groundHeight(x - dx, z - dz, top: top, bottom: bottom - 1, skipping: skip).map { y0 - $0 }
            let candidates = [ahead, behind].compactMap { $0 }.filter { abs($0) < e * 1.2 }
            guard let gentle = candidates.min(by: { abs($0) < abs($1) }) else { return 0 }
            return gentle / e
        }
        let sx = slope(e, 0), sz = slope(0, e)
        let n = RigMath.normalized(F3(-sx, 1, -sz), F3(0, 1, 0))
        return CharacterRig3D.GroundHit(height: y0, normal: n.y < 0 ? -n : n)
    }

    func groundHeight(_ x: Float, _ z: Float, top: Float, bottom: Float, skipping skip: Range<Int>) -> Float? {
        guard x.isFinite, z.isFinite, top.isFinite, bottom.isFinite, top > bottom else { return nil }
        let origin = F3(x, top, z), down = F3(0, -1, 0)
        let reach = top - bottom
        var best: Float?
        for n in terrains where n.shown {
            guard let terrain = n.terrain, terrain.grid.samples != nil else { continue }
            let inv = n.terrainMatrix.inverse
            let o = inv * F4(origin, 1), d = inv * F4(down, 0)
            if let hit = terrain.grid.ray(F3(o.x, o.y, o.z), F3(d.x, d.y, d.z)), hit.distance >= 0, hit.distance <= reach,
               best.map({ hit.distance < $0 }) ?? true { best = hit.distance }
        }
        for i in nodes.indices where !skip.contains(i) {
            let n = nodes[i]
            guard n.hasBounds, !n.moving, n.kind == .mesh || n.kind == .voxels, let m = n.deformedMesh ?? n.mesh else { continue }
            guard x >= n.lo.x, x <= n.hi.x, z >= n.lo.z, z <= n.hi.z, n.lo.y <= top, n.hi.y >= bottom,
                  n.hi.x - n.lo.x >= 0.25, n.hi.z - n.lo.z >= 0.25 else { continue }
            if n.parent >= 0, n.parent < nodes.count, nodes[n.parent].kind == .terrain { continue }
            let inv = n.instance.inverse
            let o = inv * F4(origin, 1), d = inv * F4(down, 0)
            guard let t = M3D.rayBox(F3(o.x, o.y, o.z), F3(d.x, d.y, d.z), m.lo, m.hi), t >= 0, t <= reach else { continue }
            if best.map({ t < $0 }) ?? true { best = t }
        }
        return best.map { top - $0 }
    }

    func propagateVisibility() {
        for n in nodes {
            n.shown = n.visible && (n.parent < 0 || n.parent >= nodes.count || nodes[n.parent].shown)
        }
    }

    func navigationNodes() -> [Node3D] {
        if let cachedNavigationNodes { return cachedNavigationNodes }
        let result = nodes.filter { $0.navmesh }
        cachedNavigationNodes = result
        return result
    }

    public func node(_ id: String) -> Node3D? {
        guard let index = ids[id], nodes.indices.contains(index) else { return nil }
        return nodes[index]
    }

    public func hit(_ id: String, tag: String, margin: Float = 0) -> String? {
        guard abs(margin) <= 1e6, let a = node(id), a.hasBounds, let t = tags[tag] else { return nil }
        let m = F3(margin, 0, margin)
        let alo = a.lo + m, ahi = a.hi - m
        for n in nodes where n.tag == t && n.hasBounds && n !== a && n.shown {
            if alo.x < n.hi.x && ahi.x > n.lo.x && alo.y < n.hi.y && ahi.y > n.lo.y && alo.z < n.hi.z && ahi.z > n.lo.z {
                return idOf(n)
            }
        }
        return nil
    }

    func idOf(_ n: Node3D) -> String {
        var x: Node3D? = n
        while let c = x {
            if !c.id.isEmpty { return c.id }
            x = c.parent >= 0 && c.parent < nodes.count ? nodes[c.parent] : nil
        }
        return ""
    }

    func hoverable(_ n: Node3D) -> Bool {
        var cursor: Node3D? = n
        while let c = cursor {
            if !c.hoverable { return false }
            cursor = c.parent >= 0 && c.parent < nodes.count ? nodes[c.parent] : nil
        }
        return true
    }

    public func pick(origin o: F3, direction d: F3, hovering: Bool = false) -> (id: String, point: F3)? {
        guard abs(o.x) <= 1e9, abs(o.y) <= 1e9, abs(o.z) <= 1e9,
              abs(d.x) <= 1e6, abs(d.y) <= 1e6, abs(d.z) <= 1e6 else { return nil }
        var best: (Float, Node3D)?
        for n in nodes where n.hasBounds && (n.mesh != nil || n.modelAsset != nil) && n.shown {
            if n.parent >= 0, nodes[n.parent].kind == .terrain { continue }
            if hovering, !hoverable(n) { continue }
            guard M3D.rayBox(o, d, n.lo, n.hi) != nil else { continue }
            let localLo: F3
            let localHi: F3
            if let m = n.deformedMesh ?? n.mesh {
                localLo = m.lo; localHi = m.hi
            } else if let bounds = n.pickBounds {
                localLo = bounds.0; localHi = bounds.1
            } else {
                continue
            }
            let inv = n.instance.inverse
            let lo4 = inv * F4(o, 1), ld4 = inv * F4(d, 0)
            guard let t = M3D.rayBox(F3(lo4.x, lo4.y, lo4.z), F3(ld4.x, ld4.y, ld4.z), localLo, localHi) else { continue }
            if best.map({ t < $0.0 }) ?? true { best = (t, n) }
        }
        for n in terrains where n.shown && (!hovering || hoverable(n)) {
            guard let terrain = n.terrain, terrain.grid.samples != nil else { continue }
            let inv = n.terrainMatrix.inverse
            let origin = inv * F4(o, 1), dir = inv * F4(d, 0)
            if let hit = terrain.grid.ray(F3(origin.x, origin.y, origin.z), F3(dir.x, dir.y, dir.z)),
               best.map({ hit.distance < $0.0 }) ?? true { best = (hit.distance, n) }
        }
        guard let (t, n) = best else { return nil }
        return (idOf(n), o + d * t)
    }

}
