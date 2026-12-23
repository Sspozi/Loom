import Foundation
import LoomCore
import LoomGame
import LoomUI
import LoomSIMD

final class LoomGame2D {
    struct Sprite {
        unowned let element: Element
        var spec: Value
        var sheet: LoomSpriteSheet
        var atlas: String
        var animator: LoomSpriteAnimator
        var clip: String?
        var flip: Bool?
        var playing: Bool
        let layer: LoomPluginLayer
        var shown: Int32 = -1
        var shownFlip = false
        var shownAtlas = false
    }

    struct Chunk {
        let layer: LoomPluginLayer
        var drawn = false
        var attached = false
        var lastSeen = 0
    }

    struct Tilemap {
        weak var element: Element?
        var spec: Value
        var mapValue: Value
        var map: LoomTilemap
        var scale: Float
        var origin: CGPoint
        var draw: Set<String>?
        var collide: Bool
        var category: UInt32
        var mask: UInt32
        var friction: Float
        let root: LoomPluginLayer
        var atlasKeys: [String]
        var chunks: [Int: Chunk] = [:]
        var bodies: [Int32]
        var dirty: [Bool]
        var anyDirty = true
        var triggers: [String] = []
        var blocked: [UInt8]?
        var collisionCodes: LoomTileCodeTable?
        var visible = SIMD4<Int32>(0, 0, -1, -1)
        var pendingChunks = false
        var layout: P2TileLayout { P2TileLayout(map, origin: origin, scale: scale) }
        var columns: Int { layout.columns }
        var rows: Int { layout.rows }
    }

    static let chunkTiles = P2TileLayout.chunkTiles
    static let maxChunkImages: [LoomTrust: Int] = [.untrusted: 48, .user: 160, .app: 512]
    static let chunkDrawsPerFrame = 6

    var clock = LoomFixedClock(hz: 120)
    var tickEvery = Int.max
    var fixedTicking = false
    var declaredLayers: [String] = []
    var layerNames: [String] = []
    var worldSize: CGSize?
    var camera: P2Camera?
    var rig = LoomCameraRig()
    var cameraShown = CGPoint(x: CGFloat.nan, y: CGFloat.nan)
    var cameraZoomShown: CGFloat = 1
    var cameraSizeShown = CGSize.zero
    var controllers: [P2Controller] = []
    private var controllerIndices: [Int32: Int] = [:]
    var sprites: [Sprite] = []
    var spriteIndex: [ObjectIdentifier: Int] = [:]
    var tilemaps: [Tilemap] = []
    var tilemapIndex: [ObjectIdentifier: Int] = [:]
    var tileBodies: [Int32: Int] = [:]
    var atlases: [String: CGImage] = [:]
    struct TileCrops {
        let layout: (Int, Int, Int, Int, Int, Int)
        var images: [CGImage?] = []
    }
    var crops: [String: TileCrops] = [:]
    var loading: [String: LoomImageRequest] = [:]
    var heldKeys: Set<String> = []
    var notes: [(String, [Value])] = []
    var frame = 0
    let pathfinder = LoomGridPathfinder()
    var pathScratch: [SIMD2<Int32>] = []

    var wantsClock: Bool {
        !controllers.isEmpty || fixedTicking || sprites.contains { $0.playing && $0.animator.speed > 0 && !$0.animator.finished && $0.sheet.clips.indices.contains($0.animator.clip) && $0.sheet.clips[$0.animator.clip].fps > 0 } || (camera != nil && !rig.settled)
    }

    func bits(_ v: Value?) -> UInt32? {
        LoomGameValues.layerBits(v, names: &layerNames, limit: 29)
    }

    func controllerIndex(_ body: Int32) -> Int? {
        controllerIndices[body]
    }

    func setController(_ controller: P2Controller) {
        if let index = controllerIndices[controller.body] {
            controllers[index] = controller
        } else {
            controllerIndices[controller.body] = controllers.count
            controllers.append(controller)
        }
    }

    func removeController(_ body: Int32) {
        guard let index = controllerIndices.removeValue(forKey: body) else { return }
        controllers.remove(at: index)
        for shifted in index..<controllers.count {
            controllerIndices[controllers[shifted].body] = shifted
        }
    }
}

extension LoomPhysicsPlugin {
    func applyGameConfig(_ r: LoomRecord?) {
        let g = game
        let declared = (r?["layers"]?.asList ?? []).prefix(29).compactMap { $0.asString }
        if declared != g.declaredLayers {
            g.declaredLayers = declared
            g.layerNames = declared
        }
        g.clock.setHz(Int(config.hz.rounded()))
        let timeScale = r?["timeScale"]?.asDouble ?? 1
        let bounded = view?.trust == .untrusted || view?.effectBudget != nil
        g.clock.setTimeScale(bounded ? min(1, timeScale) : timeScale)
        g.clock.maxSteps = min(view?.effectBudget?.stepsPerFrame ?? 16, LoomPhysicsPlugin.maxStepsPerFrame * max(1, Int(g.clock.timeScale.rounded(.up))))
        let cap = Loom2D.maxTicksPerSecond[view?.trust ?? .untrusted] ?? 15
        let wanted = min(r?["tickHz"]?.asDouble ?? 60, cap)
        g.tickEvery = LoomFixedClock.ticksEvery(hz: g.clock.hz, tickHz: wanted)
        g.fixedTicking = handlers.contains("fixedTick")
        g.worldSize = P2Spec.worldSize(r?["world"])
        applyCameraConfig(r?["camera"])
    }

    func applyCameraConfig(_ v: Value?) {
        let g = game
        guard let v, v != .null else {
            if g.camera != nil, let layer = container?.renderObject as? LoomPluginLayer {
                LoomLayerTransaction.begin(animated: false)
                layer.sublayerTransform = LoomPluginLayerPose.identity
                LoomLayerTransaction.commit()
            }
            g.camera = nil
            return
        }
        var rig = g.rig
        let cam = P2Camera(v, worldSize: g.worldSize, rig: &rig)
        rig.seed(config.seed)
        if g.camera?.target != cam.target || g.camera?.fixed != cam.fixed { g.cameraShown = CGPoint(x: CGFloat.nan, y: CGFloat.nan) }
        let restart = g.camera == nil || g.camera?.target != cam.target
        let moved = g.camera?.fixed != cam.fixed
        g.camera = cam
        g.rig = rig
        placeCamera(snap: restart || moved && config.paused, aim: moved)
    }

    func placeCamera(snap: Bool, aim: Bool) {
        guard let cam = game.camera else { return }
        game.rig.fit(viewHalf: cam.viewHalf(containerSize))
        guard snap || aim, let p = cameraTargetPoint() else { return }
        let target = SIMD3(Float(p.x), Float(p.y), 0)
        if snap { game.rig.reset(to: target) } else { game.rig.aim(at: target) }
    }

    func resizeCamera() {
        guard let cam = game.camera else { return }
        let centred = cam.target.isEmpty
        placeCamera(snap: game.rig.viewHalf == .zero || centred && config.paused, aim: centred)
    }

    var cameraView: P2CameraView? {
        guard let cam = game.camera, !game.cameraShown.x.isNaN else { return nil }
        return P2CameraView(center: game.cameraShown, size: containerSize, zoom: cam.zoom)
    }

    var boundsSize: CGSize { game.worldSize ?? containerSize }

    func cameraTargetPoint() -> CGPoint? {
        guard let cam = game.camera else { return nil }
        if let f = cam.fixed { return CGPoint(x: CGFloat(f.x), y: CGFloat(f.y)) }
        guard !cam.target.isEmpty else { return CGPoint(x: containerSize.width / 2, y: containerSize.height / 2) }
        if let i = body(named: cam.target) {
            let p = world.position(bodies[i].id) * config.scale
            return CGPoint(x: CGFloat(p.x), y: CGFloat(p.y))
        }
        if let e = view?.element(withId: cam.target), let c = container {
            var o = CGPoint(x: e.frame.midX + e.style.offsetX, y: e.frame.midY + e.style.offsetY)
            var p = e.parent
            while let x = p, x !== c { o.x += x.frame.minX; o.y += x.frame.minY; p = x.parent }
            return o
        }
        return nil
    }

    func stepCamera(_ h: Float) {
        guard let cam = game.camera else { return }
        game.rig.viewHalf = cam.viewHalf(containerSize)
        guard let p = cameraTargetPoint() else { return }
        var v = SIMD3<Float>(0, 0, 0)
        if !cam.target.isEmpty, let i = body(named: cam.target) {
            let bv = world.linearVelocity(bodies[i].id) * config.scale
            v = SIMD3(bv.x, bv.y, 0)
        }
        game.rig.step(target: SIMD3(Float(p.x), Float(p.y), 0), velocity: v, dt: h)
    }

    func cameraCenter(_ alpha: Float) -> CGPoint? {
        guard game.camera != nil, game.rig.started else { return nil }
        let c = game.rig.interpolated(alpha)
        return CGPoint(x: CGFloat(c.x), y: CGFloat(c.y))
    }

    func applyCamera(_ alpha: Float) {
        guard let cam = game.camera, let c = container, let layer = c.renderObject as? LoomPluginLayer else { return }
        if !game.rig.started, let p = cameraTargetPoint() {
            game.rig.viewHalf = cam.viewHalf(containerSize)
            game.rig.reset(to: SIMD3(Float(p.x), Float(p.y), 0))
        }
        guard let center = cameraCenter(alpha) else { return }
        let z = CGFloat(cam.zoom)
        let snapped = cam.snapped(center, scale: view?.window?.backingScaleFactor ?? 2)
        guard snapped != game.cameraShown || z != game.cameraZoomShown || containerSize != game.cameraSizeShown else { return }
        game.cameraShown = snapped
        game.cameraSizeShown = containerSize
        game.cameraZoomShown = z
        let offset = P2CameraView(center: snapped, size: containerSize, zoom: cam.zoom).offset
        let t = LoomPluginLayerPose.scale(x: z, y: z, movedBy: offset)
        let wasDisabled = LoomLayerTransaction.actionsDisabled
        LoomLayerTransaction.disableActions()
        layer.sublayerTransform = t
        LoomLayerTransaction.actionsDisabled = wasDisabled
    }

    func contentPoint(_ q: CGPoint) -> CGPoint { cameraView?.content(q) ?? q }

    func shownPoint(_ p: V2) -> V2 { cameraView?.shown(p) ?? p }

    func contentTransformHere(for element: Element) -> CGAffineTransform? {
        guard element === container, let shown = cameraView else { return nil }
        let origin = shown.contentOrigin, z = CGFloat(shown.zoom)
        return CGAffineTransform(translationX: origin.x, y: origin.y).scaledBy(x: 1 / z, y: 1 / z)
    }

    func visibleRect() -> CGRect { cameraView?.visible ?? CGRect(origin: .zero, size: containerSize) }

    func addController(body: Int32, element e: Element, spec r: LoomRecord, size: CGSize) {
        game.setController(P2Controller(body: body, id: e.style.id, spec: r, size: size, scale: config.scale, position: world.position(body),
                                        category: game.bits(r["layer"]) ?? LoomPhysicsMaterial.bits(r["category"], default: 1),
                                        mask: game.bits(r["collidesWith"]) ?? LoomPhysicsMaterial.bits(r["mask"], default: .max)))
    }

    func stepControllers(_ h: Float) {
        let held = P2Controller.input(held: game.heldKeys)
        for i in game.controllers.indices where world.isValid(game.controllers[i].body) {
            game.controllers[i].step(h, held: held, in: world)
            let c = game.controllers[i]
            if c.state.landed, handlers.contains("land"), game.notes.count < LoomPhysicsPlugin.maxEventsPerFrame {
                game.notes.append(("land", [.string(c.id), .double(Double((c.state.landingSpeed * config.scale).rounded()))]))
            }
            if c.state.jumped, handlers.contains("jump"), game.notes.count < LoomPhysicsPlugin.maxEventsPerFrame {
                game.notes.append(("jump", [.string(c.id)]))
            }
        }
    }

    func syncSprite(_ e: Element) -> Bool {
        let key = ObjectIdentifier(e)
        guard case let .record(r) = e.style.game, r["kind"]?.asString == "sprite" else { return false }
        if let i = game.spriteIndex[key], game.sprites[i].element === e {
            if game.sprites[i].spec != e.style.game { updateSprite(i, r) }
            attachSpriteLayer(i)
            return true
        }
        guard let parsed = LoomGameValues.spriteSheet(r["sheet"]) else { return false }
        if view?.effectBudget != nil, !admitsSprite(parsed.sheet, parsed.pixels) { return false }
        let atlas = registerAtlas(parsed.sheet.image, pixels: parsed.pixels)
        let layer = LoomPlainLayer.make()
        layer.magnificationFilter = .nearest
        layer.minificationFilter = .nearest
        layer.contentsGravity = .resize
        layer.actions = ["contents": NSNull(), "contentsRect": NSNull(), "transform": NSNull(), "bounds": NSNull(), "position": NSNull()]
        game.sprites.append(LoomGame2D.Sprite(element: e, spec: .null, sheet: parsed.sheet, atlas: atlas, animator: LoomSpriteAnimator(clip: 0), clip: nil, flip: nil, playing: true, layer: layer))
        let i = game.sprites.count - 1
        game.spriteIndex[key] = i
        updateSprite(i, r)
        attachSpriteLayer(i)
        return true
    }

    func admitsSprite(_ sheet: LoomSpriteSheet, _ art: LoomPixelArt?) -> Bool {
        let caps = view?.effectBudget?.continuous ?? LoomContinuousBudget.plugin
        let all = worlds
        let shown = all.reduce(0) { $0 + $1.game.sprites.count }
        let frames = sheet.clips.reduce(0) { $0 + $1.frames.count }
        guard let art, art.width * art.height <= caps.spritePixels, frames <= caps.spriteFrames, shown < caps.sprites else {
            recordAdmissionFailure("Sprite", "Plugin sprites draw pixels art of at most \(caps.spritePixels) pixels and \(caps.spriteFrames) frames, \(caps.sprites) sprites at once")
            return false
        }
        let key = "pixels:" + sheet.image + ":" + String(art.indices.count) + ":" + String(art.palette.count)
        guard game.atlases[key] == nil else { return true }
        let drawn = all.reduce(0) { total, w in total + w.game.atlases.values.reduce(0) { $0 + $1.width * $1.height } }
        guard drawn + art.width * art.height <= caps.spritePixels * 4 else {
            recordAdmissionFailure("Sprite", "Plugin sprite sheets hold at most \(caps.spritePixels * 4) pixels together")
            return false
        }
        return true
    }

    func updateSprite(_ i: Int, _ r: LoomRecord) {
        var s = game.sprites[i]
        s.spec = .record(r)
        let clip = r["clip"]?.asString
        if clip != s.clip {
            s.clip = clip
            if let clip, let k = s.sheet.clipIndex(clip) {
                s.animator.play(k)
                var fired: [(Int, String)] = []
                s.animator.start(s.sheet) { fired.append(($0, $1)) }
                for (c, n) in fired { queueSpriteEvent(s, c, n) }
            }
        }
        s.flip = r["flip"].flatMap { $0 == .null ? nil : $0.isTruthy }
        s.playing = r["playing"]?.isTruthy ?? true
        s.animator.speed = P2Spec.float(r["speed"], 1, 0...16)
        game.sprites[i] = s
    }

    func attachSpriteLayer(_ i: Int) {
        let s = game.sprites[i]
        guard let host = s.element.renderObject as? LoomPluginLayer else { return }
        if s.layer.superlayer !== host {
            LoomLayerTransaction.begin(animated: false)
            host.addSublayer(s.layer)
            LoomLayerTransaction.commit()
            game.sprites[i].shown = -1
        }
        if s.layer.frame != host.bounds {
            LoomLayerTransaction.begin(animated: false)
            s.layer.frame = host.bounds
            LoomLayerTransaction.commit()
        }
        drawSprite(i)
    }

    func queueSpriteEvent(_ s: LoomGame2D.Sprite, _ clip: Int, _ name: String) {
        guard handlers.contains("spriteEvent"), game.notes.count < LoomPhysicsPlugin.maxEventsPerFrame else { return }
        game.notes.append(("spriteEvent", [.string(name), .string(s.element.style.id), .string(s.sheet.clips[clip].name)]))
    }

    func stepSprites(_ h: Double) {
        for i in game.sprites.indices {
            var s = game.sprites[i]
            if s.clip == nil, let at = index[ObjectIdentifier(s.element)] {
                var mode: String?
                if let c = game.controllerIndex(bodies[at].id) {
                    mode = game.controllers[c].state.mode.name
                } else if bodies[at].steering != nil || bodies[at].walking {
                    mode = "walk"
                } else if s.sheet.clipIndex("walk") == s.animator.clip {
                    mode = "idle"
                }
                if let mode, let k = s.sheet.clipIndex(mode), k != s.animator.clip {
                    let current = s.sheet.clips.indices.contains(s.animator.clip) ? s.sheet.clips[s.animator.clip] : nil
                    if current?.loop != false || s.animator.finished {
                        s.animator.play(k)
                        let sprite = s
                        s.animator.start(s.sheet) { clip, name in queueSpriteEvent(sprite, clip, name) }
                    }
                }
            }
            guard s.playing else {
                game.sprites[i].animator = s.animator
                continue
            }
            let sprite = s
            var animator = s.animator
            animator.advance(h, sheet: sprite.sheet, event: { clip, name in self.queueSpriteEvent(sprite, clip, name) }, ended: { clip in
                if self.handlers.contains("spriteEnd"), self.game.notes.count < LoomPhysicsPlugin.maxEventsPerFrame {
                    self.game.notes.append(("spriteEnd", [.string(sprite.element.style.id), .string(sprite.sheet.clips[clip].name)]))
                }
            })
            game.sprites[i].animator = animator
        }
    }

    func drawSprite(_ i: Int) {
        let s = game.sprites[i]
        guard let atlas = game.atlases[s.atlas] else { return }
        let frame = s.animator.frame(in: s.sheet)
        var flip = s.flip ?? false
        if s.flip == nil, let at = index[ObjectIdentifier(s.element)] {
            if let c = game.controllerIndex(bodies[at].id) {
                flip = game.controllers[c].state.facing < 0
            } else {
                flip = bodies[at].facing < 0
            }
        }
        guard frame != s.shown || flip != s.shownFlip || !s.shownAtlas else { return }
        guard let rect = P2Atlas.unitRect(s.sheet.sourceRect(frame: frame), width: atlas.width, height: atlas.height) else {
            s.layer.contents = nil
            game.sprites[i].shownAtlas = false
            return
        }
        s.layer.contents = atlas
        s.layer.contentsRect = rect
        s.layer.transform = flip ? LoomPluginLayerPose.scale(x: -1, y: 1) : LoomPluginLayerPose.identity
        game.sprites[i].shown = frame
        game.sprites[i].shownFlip = flip
        game.sprites[i].shownAtlas = true
    }

    func pruneSprites(_ seen: Set<ObjectIdentifier>) {
        guard game.sprites.count != seen.count else { return }
        var kept: [LoomGame2D.Sprite] = []
        for s in game.sprites {
            if seen.contains(ObjectIdentifier(s.element)) { kept.append(s) } else { s.layer.removeFromSuperlayer() }
        }
        game.sprites = kept
        game.spriteIndex = Dictionary(uniqueKeysWithValues: kept.enumerated().map { (ObjectIdentifier($0.element.element), $0.offset) })
    }


    func registerAtlas(_ image: String, pixels: LoomPixelArt?) -> String {
        if let art = pixels {
            let key = "pixels:" + image + ":" + String(art.indices.count) + ":" + String(art.palette.count)
            if game.atlases[key] == nil, let img = LoomPhysicsPlugin.image(art) { game.atlases[key] = img }
            return key
        }
        let key = "image:" + image
        if game.atlases[key] == nil, game.loading[key] == nil, let source = view?.images {
            var delivered: CGImage?
            var sync = true
            let request = source.loadImage(image, size: .zero, scale: 1) { [weak self] img, _ in
                guard let img else { return }
                if sync {
                    delivered = img
                } else {
                    self?.atlasLoaded(key, img)
                }
            }
            sync = false
            if let delivered { game.atlases[key] = delivered } else if let request { game.loading[key] = request }
        }
        return key
    }

    func atlasLoaded(_ key: String, _ image: CGImage) {
        game.loading[key] = nil
        game.atlases[key] = image
        game.crops[key] = nil
        for i in game.sprites.indices where game.sprites[i].atlas == key { game.sprites[i].shownAtlas = false; drawSprite(i) }
        for i in game.tilemaps.indices {
            for k in game.tilemaps[i].chunks.keys { game.tilemaps[i].chunks[k]?.drawn = false }
            game.tilemaps[i].visible = SIMD4(0, 0, -1, -1)
        }
        cullTilemaps()
    }

    static func image(_ art: LoomPixelArt) -> CGImage? {
        let bytes = art.premultipliedRGBA()
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: art.width, height: art.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: art.width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    func crop(_ key: String, _ ts: LoomTileset, _ local: UInt32) -> CGImage? {
        guard let atlas = game.atlases[key], local < 1 << 20 else { return nil }
        let i = Int(local)
        let layout = (ts.tileWidth, ts.tileHeight, ts.columns, ts.margin, ts.spacing, ts.tileCount)
        if let cache = game.crops[key], cache.layout == layout, cache.images.indices.contains(i), let image = cache.images[i] {
            return image
        }
        let r = ts.sourceRect(local: local)
        guard P2Atlas.contains(r, width: atlas.width, height: atlas.height) else { return nil }
        let c = atlas.cropping(to: CGRect(x: r.x, y: r.y, width: r.width, height: r.height))
        guard i < 16_384 else { return c }
        if game.crops[key].map({ $0.layout == layout }) != true {
            game.crops[key] = LoomGame2D.TileCrops(layout: layout)
        }
        let have = game.crops[key]?.images.count ?? 0
        if have <= i { game.crops[key]?.images.append(contentsOf: repeatElement(nil, count: i + 1 - have)) }
        game.crops[key]?.images[i] = c
        return c
    }


    func syncTilemap(_ e: Element, origin: CGPoint) -> Bool {
        guard case let .record(r) = e.style.game, r["kind"]?.asString == "tilemap" else { return false }
        guard view?.effectBudget == nil else {
            recordAdmissionFailure("Tilemap", "Tilemaps are not available under an effect budget")
            return false
        }
        let key = ObjectIdentifier(e)
        let o = CGPoint(x: origin.x + e.style.offsetX, y: origin.y + e.style.offsetY)
        guard abs(o.x) <= 1e7, abs(o.y) <= 1e7 else {
            recordAdmissionFailure("Tilemap", "Tilemap origin is outside the supported range")
            return false
        }
        if let i = game.tilemapIndex[key], game.tilemaps[i].element === e {
            if game.tilemaps[i].mapValue == r["map"] {
                if game.tilemaps[i].spec != e.style.game || game.tilemaps[i].origin != o {
                    configureTilemap(i, r, origin: o)
                }
                attachTilemapRoot(i)
                return true
            }
            removeTilemap(i)
        }
        guard let parsed = LoomGameValues.tilemap(r["map"]) else {
            recordAdmissionFailure("Tilemap", "Tilemap dimensions or cell data are invalid")
            return false
        }
        let root = LoomPlainLayer.make()
        root.actions = ["sublayers": NSNull(), "bounds": NSNull(), "position": NSNull()]
        root.anchorPoint = .zero
        let keys = parsed.map.tilesets.map { registerAtlas($0.image, pixels: parsed.pixels[$0.image]) }
        var t = LoomGame2D.Tilemap(element: e, spec: .null, mapValue: r["map"] ?? .null, map: parsed.map, scale: 1, origin: o, draw: nil, collide: true,
                                   category: 1, mask: .max, friction: 0.6, root: root, atlasKeys: keys, bodies: [], dirty: [])
        let chunks = t.layout.columns * t.layout.rows
        t.bodies = Array(repeating: -1, count: chunks)
        t.dirty = Array(repeating: true, count: chunks)
        t.anyDirty = true
        game.tilemaps.append(t)
        let i = game.tilemaps.count - 1
        game.tilemapIndex[key] = i
        configureTilemap(i, r, origin: o)
        attachTilemapRoot(i)
        return true
    }

    func configureTilemap(_ i: Int, _ r: LoomRecord, origin: CGPoint) {
        var t = game.tilemaps[i]
        let scale = P2Spec.float(r["scale"], 1, 0.01...64)
        let draw = r["draw"]?.asList.map { Set($0.compactMap { $0.asString }) }
        let collide = r["collide"]?.isTruthy ?? true
        let category = game.bits(r["layer"]) ?? 1
        let mask = game.bits(r["collidesWith"]) ?? .max
        let friction = P2Spec.float(r["friction"], 0.6, 0...10)
        let geometry = scale != t.scale || origin != t.origin || collide != t.collide || category != t.category || mask != t.mask || friction != t.friction
        let redraw = scale != t.scale || draw != t.draw
        t.spec = .record(r)
        t.scale = scale
        t.draw = draw
        t.collide = collide
        t.category = category
        t.mask = mask
        t.friction = friction
        t.origin = origin
        if geometry {
            for k in t.dirty.indices { t.dirty[k] = true }
            t.anyDirty = true
        }
        if redraw {
            for k in t.chunks.keys { t.chunks[k]?.drawn = false }
            t.visible = SIMD4(0, 0, -1, -1)
        }
        game.tilemaps[i] = t
        rebuildTileColliders(i)
    }

    func attachTilemapRoot(_ i: Int) {
        let t = game.tilemaps[i]
        guard let host = t.element?.renderObject as? LoomPluginLayer else { return }
        LoomLayerTransaction.begin(animated: false)
        if t.root.superlayer !== host { host.addSublayer(t.root) }
        let size = t.layout.size
        if t.root.bounds.size != size { t.root.bounds = CGRect(origin: .zero, size: size) }
        if t.root.position != .zero { t.root.position = .zero }
        LoomLayerTransaction.commit()
        cullTilemap(i)
    }

    func removeTilemap(_ i: Int) {
        let t = game.tilemaps[i]
        for b in t.bodies where b >= 0 {
            world.destroyBody(b)
            game.tileBodies[b] = nil
        }
        t.root.removeFromSuperlayer()
        game.tilemaps.remove(at: i)
        for shifted in i..<game.tilemaps.count {
            for body in game.tilemaps[shifted].bodies where body >= 0 { game.tileBodies[body] = shifted }
        }
        game.tilemapIndex = Dictionary(uniqueKeysWithValues: game.tilemaps.enumerated().compactMap { entry in entry.element.element.map { (ObjectIdentifier($0), entry.offset) } })
    }

    func pruneTilemaps(_ seen: Set<ObjectIdentifier>) {
        var i = game.tilemaps.count - 1
        while i >= 0 {
            let live = game.tilemaps[i].element.map { seen.contains(ObjectIdentifier($0)) } ?? false
            if !live { removeTilemap(i) }
            i -= 1
        }
    }

    func rebuildTileColliders(_ i: Int) {
        guard game.tilemaps[i].anyDirty else { return }
        let n = LoomGame2D.chunkTiles
        var t = game.tilemaps[i]
        t.anyDirty = false
        if t.collide && t.collisionCodes == nil {
            t.collisionCodes = LoomTileCodeTable(t.map, cells: n * n)
        }
        let s = config.scale
        let layout = t.layout, columns = layout.columns
        var shape = P2ShapeDef()
        shape.friction = t.friction
        shape.categoryBits = t.category
        shape.maskBits = t.mask
        for k in t.dirty.indices where t.dirty[k] {
            t.dirty[k] = false
            if t.bodies[k] >= 0 {
                world.destroyBody(t.bodies[k])
                game.tileBodies[t.bodies[k]] = nil
                t.bodies[k] = -1
            }
            guard t.collide else { continue }
            let cx = k % columns, cy = k / columns
            let c = t.map.colliders(region: LoomTileRect(x: cx * n, y: cy * n, width: n, height: n), codeTable: t.collisionCodes)
            let b = world.createTileBody(c, layout: layout, scale: s, shape: shape) { name in
                if let known = t.triggers.firstIndex(of: name) { return Int32(known + 1) }
                guard t.triggers.count < 4096 else { return 0 }
                t.triggers.append(name)
                return Int32(t.triggers.count)
            }
            guard b >= 0 else { continue }
            t.bodies[k] = b
            game.tileBodies[b] = i
        }
        game.tilemaps[i] = t
        for c in game.controllers { world.wake(c.body) }
        for b in bodies where b.dynamic { world.wake(b.id) }
    }

    func tileSensorID(_ shape: Int32, _ body: Int32) -> String? {
        guard let i = game.tileBodies[body], i < game.tilemaps.count else { return nil }
        let u = Int(world.shapeUserData(shape))
        if u > 0, u <= game.tilemaps[i].triggers.count { return game.tilemaps[i].triggers[u - 1] }
        return game.tilemaps[i].element?.style.id
    }

    func cullTilemaps() {
        for i in game.tilemaps.indices { cullTilemap(i) }
    }

    func cullTilemap(_ i: Int) {
        var t = game.tilemaps[i]
        let layout = t.layout, columns = layout.columns
        guard let range = layout.chunks(in: visibleRect()) else { return }
        guard range != t.visible || t.pendingChunks else { return }
        t.visible = range
        t.pendingChunks = false
        game.frame += 1
        LoomLayerTransaction.begin(animated: false)
        var draws = 0
        if range.x <= range.z && range.y <= range.w {
            for cy in Int(range.y)...Int(range.w) {
                for cx in Int(range.x)...Int(range.z) {
                    let k = cy * columns + cx
                    var chunk = t.chunks[k] ?? LoomGame2D.Chunk(layer: makeChunkLayer(layout.chunkFrame(cx, cy)))
                    if !chunk.drawn {
                        if draws < LoomGame2D.chunkDrawsPerFrame {
                            chunk.layer.contents = renderChunk(t, cx, cy)
                            chunk.drawn = true
                            draws += 1
                        } else {
                            t.pendingChunks = true
                        }
                    }
                    if !chunk.attached {
                        t.root.addSublayer(chunk.layer)
                        chunk.attached = true
                    }
                    chunk.lastSeen = game.frame
                    t.chunks[k] = chunk
                }
            }
        }
        for (k, chunk) in t.chunks where chunk.attached && chunk.lastSeen != game.frame {
            chunk.layer.removeFromSuperlayer()
            t.chunks[k]?.attached = false
        }
        let budget = LoomGame2D.maxChunkImages[view?.trust ?? .untrusted] ?? 48
        if t.chunks.count > budget {
            let old = t.chunks.filter { !$0.value.attached }.sorted { $0.value.lastSeen < $1.value.lastSeen }
            for (k, _) in old.prefix(t.chunks.count - budget) { t.chunks[k] = nil }
        }
        LoomLayerTransaction.commit()
        game.tilemaps[i] = t
        startChunkFramesIfNeeded()
    }

    func startChunkFramesIfNeeded() {
        guard stopFrames == nil, stopChunkFrames == nil, let view, game.tilemaps.contains(where: { $0.pendingChunks }) else { return }
        stopChunkFrames = view.loomFrames(maxFps: config.displayHz) { [weak self] _ in self?.drawPendingChunks() }
    }

    func drawPendingChunks() {
        guard stopChunkFrames != nil else { return }
        cullTilemaps()
        if !game.tilemaps.contains(where: { $0.pendingChunks }) { endChunkFrames() }
    }

    func endChunkFrames() {
        stopChunkFrames?()
        stopChunkFrames = nil
    }

    func makeChunkLayer(_ frame: CGRect) -> LoomPluginLayer {
        let l = LoomPlainLayer.make()
        l.frame = frame
        l.magnificationFilter = .nearest
        l.minificationFilter = .nearest
        l.contentsGravity = .resize
        l.actions = ["contents": NSNull(), "position": NSNull(), "bounds": NSNull(), "onOrderIn": NSNull(), "onOrderOut": NSNull()]
        return l
    }

    func renderChunk(_ t: LoomGame2D.Tilemap, _ cx: Int, _ cy: Int) -> CGImage? {
        let n = LoomGame2D.chunkTiles
        let tw = t.map.tileWidth, th = t.map.tileHeight
        let w = n * tw, h = n * th
        guard w > 0, h > 0, w <= 16_384, h <= 16_384,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .none
        var any = false
        for layer in t.map.layers where layer.visible && layer.hasValidExtent && (t.draw?.contains(layer.name) ?? true) {
            ctx.setAlpha(CGFloat(layer.opacity))
            for ty in 0..<n {
                let y = cy * n + ty
                guard y < layer.height else { break }
                for tx in 0..<n {
                    let x = cx * n + tx
                    guard x < layer.width else { break }
                    let gid = layer.gids[y * layer.width + x]
                    guard gid != 0, let (k, local) = t.map.tileset(for: gid) else { continue }
                    let ts = t.map.tilesets[k]
                    guard k < t.atlasKeys.count, let img = crop(t.atlasKeys[k], ts, local) else { continue }
                    let rect = CGRect(x: tx * tw, y: h - (ty + 1) * th, width: ts.tileWidth, height: ts.tileHeight)
                    let flags = gid & (LoomTilemap.flipHorizontal | LoomTilemap.flipVertical | LoomTilemap.flipDiagonal)
                    if flags == 0 {
                        ctx.draw(img, in: rect)
                    } else {
                        ctx.saveGState()
                        ctx.translateBy(x: rect.midX, y: rect.midY)
                        ctx.scaleBy(x: 1, y: -1)
                        var m = CGAffineTransform.identity
                        if flags & LoomTilemap.flipDiagonal != 0 { m = CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0) }
                        if flags & LoomTilemap.flipHorizontal != 0 { m = m.concatenating(CGAffineTransform(scaleX: -1, y: 1)) }
                        if flags & LoomTilemap.flipVertical != 0 { m = m.concatenating(CGAffineTransform(scaleX: 1, y: -1)) }
                        ctx.concatenate(m)
                        ctx.scaleBy(x: 1, y: -1)
                        ctx.draw(img, in: CGRect(x: -rect.width / 2, y: -rect.height / 2, width: rect.width, height: rect.height))
                        ctx.restoreGState()
                    }
                    any = true
                }
            }
        }
        return any ? ctx.makeImage() : nil
    }

    func tilemapAt(_ p: CGPoint, layer: String?) -> (index: Int, layer: Int, x: Int, y: Int)? {
        for (i, t) in game.tilemaps.enumerated() {
            guard let at = t.layout.tile(at: p), let l = t.map.layerIndex(named: layer) else { continue }
            return (i, l, at.x, at.y)
        }
        return nil
    }

    func setTile(_ p: CGPoint, gid: UInt32, layer: String?) {
        guard let hit = tilemapAt(p, layer: layer) else { return }
        let i = hit.index
        guard game.tilemaps[i].map.layers[hit.layer].gid(hit.x, hit.y) != gid else { return }
        let k = game.tilemaps[i].layout.chunk(ofTile: hit.x, hit.y)
        guard game.tilemaps[i].dirty.indices.contains(k) else { return }
        game.tilemaps[i].map.setGid(layer: hit.layer, x: hit.x, y: hit.y, gid: gid)
        game.tilemaps[i].dirty[k] = true
        game.tilemaps[i].anyDirty = true
        game.tilemaps[i].chunks[k]?.drawn = false
        game.tilemaps[i].visible = SIMD4(0, 0, -1, -1)
        if game.tilemaps[i].blocked != nil, game.tilemaps[i].map.layers[hit.layer].collides {
            let cell = hit.y * game.tilemaps[i].map.width + hit.x
            if game.tilemaps[i].blocked?.indices.contains(cell) == true {
                let blocked = game.tilemaps[i].map.cellBlocksPath(hit.x, hit.y)
                game.tilemaps[i].blocked?[cell] = blocked ? LoomGridPathfinder.blockedValue : 0
            }
        }
        rebuildTileColliders(i)
        cullTilemap(i)
    }

    func path(from a: CGPoint, to b: CGPoint, diagonal: Bool) -> Value {
        guard let i = game.tilemaps.firstIndex(where: { t in t.map.layers.contains { $0.collides } }) ?? (game.tilemaps.isEmpty ? nil : 0) else { return .null }
        var t = game.tilemaps[i]
        if t.blocked == nil { t.blocked = t.map.blockedGrid().map { $0 == 0 ? 0 : LoomGridPathfinder.blockedValue } }
        game.tilemaps[i] = t
        let layout = t.layout
        guard let from = layout.cell(at: a), let to = layout.cell(at: b), let blocked = t.blocked else { return .null }
        let budget = (view?.trust ?? .untrusted) == .untrusted ? 65_536 : 1 << 20
        guard game.pathfinder.findPath(width: t.map.width, height: t.map.height, blocked: blocked, from: from, to: to, diagonal: diagonal, smooth: true, maxExpanded: budget, into: &game.pathScratch) else { return .null }
        return .list(game.pathScratch.map { c in
            let p = layout.center(of: c)
            return .list([.double(Double(p.x)), .double(Double(p.y))])
        })
    }

    func mapObjects(_ type: String?) -> Value {
        var out: [Value] = []
        for t in game.tilemaps {
            let s = CGFloat(t.scale)
            for o in t.map.objects where type == nil || o.type == type || o.name == type {
                guard out.count < 4096 else { break }
                out.append(.record(LoomRecord(pairs: [
                    ("id", .int(o.id)), ("name", .string(o.name)), ("type", .string(o.type)),
                    ("x", .double(Double(t.origin.x + CGFloat(o.x) * s))), ("y", .double(Double(t.origin.y + CGFloat(o.y) * s))),
                    ("w", .double(Double(CGFloat(o.width) * s))), ("h", .double(Double(CGFloat(o.height) * s))),
                    ("props", .record(LoomRecord(o.properties.mapValues { .string($0) }))),
                ])))
            }
        }
        return .list(out)
    }


    func performGame(_ name: String, _ args: [Value]) -> Bool {
        let s = config.scale
        func controller() -> Int? { args.first?.asString.flatMap { body(named: $0) }.flatMap { game.controllerIndex(bodies[$0].id) } }
        switch name {
        case "p2d.input":
            guard let i = controller() else { return true }
            game.controllers[i].input = LoomPlatformerInput(move: max(-1, min(1, args.finiteFloat(at: 1) ?? 0)), jump: args.count > 2 && args[2].isTruthy, down: args.count > 3 && args[3].isTruthy)
            world.wake(game.controllers[i].body)
        case "p2d.velocity", "p2d.push":
            guard let i = controller(), let x = args.finiteFloat(at: 1), let y = args.finiteFloat(at: 2) else { return false }
            let v = V2(max(-20_000, min(20_000, x)), max(-20_000, min(20_000, y))) / s
            game.controllers[i].state.velocity = name == "p2d.push" ? game.controllers[i].state.velocity + v : v
            if game.controllers[i].state.velocity.y < 0 { game.controllers[i].state.grounded = false }
        case "p2d.play":
            guard let id = args.first?.asString, let clip = args.count > 1 ? args[1].asString : nil else { return true }
            for i in game.sprites.indices where game.sprites[i].element.style.id == id {
                guard let k = game.sprites[i].sheet.clipIndex(clip) else { continue }
                game.sprites[i].animator.play(k, restart: args.count > 2 && args[2].isTruthy)
                let sprite = game.sprites[i]
                game.sprites[i].animator.start(sprite.sheet) { c, n in self.queueSpriteEvent(sprite, c, n) }
                drawSprite(i)
            }
        case "p2d.cameraShake":
            game.rig.shake(max(0, min(1, args.finiteFloat(at: 0) ?? 0.5)))
        case "p2d.setTile":
            guard let x = args.finiteFloat(at: 0), let y = args.finiteFloat(at: 1), let gid = args.finiteFloat(at: 2), gid >= 0, gid < Float(1 << 28) else { return true }
            setTile(CGPoint(x: CGFloat(x), y: CGFloat(y)), gid: UInt32(gid), layer: args.count > 3 ? args[3].asString : nil)
        default:
            return false
        }
        startIfNeeded()
        return true
    }

    func queryGame(_ name: String, _ args: [Value]) -> Value? {
        switch name {
        case "p2d.controller":
            guard let id = args.first?.asString, let b = body(named: id), let i = game.controllerIndex(bodies[b].id) else { return .null }
            return game.controllers[i].record(in: world, scale: config.scale)
        case "p2d.camera":
            guard game.camera != nil else { return .null }
            let r = visibleRect()
            return .record(LoomRecord(pairs: [("x", .double(Double(r.minX))), ("y", .double(Double(r.minY))), ("w", .double(Double(r.width))), ("h", .double(Double(r.height)))]))
        case "p2d.time":
            return .double((game.clock.time * 10_000).rounded() / 10_000)
        case "p2d.path":
            guard let x1 = args.finiteDouble(at: 0), let y1 = args.finiteDouble(at: 1), let x2 = args.finiteDouble(at: 2), let y2 = args.finiteDouble(at: 3) else { return .null }
            return path(from: CGPoint(x: x1, y: y1), to: CGPoint(x: x2, y: y2), diagonal: args.count > 4 ? args[4].isTruthy : true)
        case "p2d.tile":
            guard let x = args.finiteDouble(at: 0), let y = args.finiteDouble(at: 1), let hit = tilemapAt(CGPoint(x: x, y: y), layer: args.count > 2 ? args[2].asString : nil) else { return .int(0) }
            return .int(Int(game.tilemaps[hit.index].map.layers[hit.layer].gid(hit.x, hit.y) & LoomTilemap.gidMask))
        case "p2d.objects":
            return mapObjects(args.first?.asString)
        default:
            return nil
        }
    }

    func layerMask(_ args: [Value], _ i: Int) -> UInt32 {
        guard i < args.count, args[i] != .null else { return ~UInt32(0x4000_0000) }
        return (game.bits(args[i]) ?? .max) & ~UInt32(0x4000_0000)
    }


    func renderGame(_ alpha: Float) {
        applyCamera(alpha)
        for i in game.sprites.indices { drawSprite(i) }
        if !game.tilemaps.isEmpty { cullTilemaps() }
    }

    func dispatchGameNotes(_ view: LoomView) {
        guard !game.notes.isEmpty else { return }
        let notes = game.notes
        game.notes.removeAll(keepingCapacity: true)
        for (name, args) in notes { _ = view.handle(name, args) }
    }

    func runFixedTick(_ view: LoomView) {
        _ = view.handle("fixedTick", [.double(Double(game.tickEvery) / Double(game.clock.hz))])
    }
}
