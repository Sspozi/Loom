import XCTest
import AppKit
@testable import Loom2D
@testable import LoomUI
import LoomCompiler
import LoomCore
import LoomGame

final class GameCoreTests: XCTestCase {
    override func setUp() {
        Loom2D.install()
    }

    static let art = #"""
    pixels tiles(palette: ["g": "#4caf50", "d": "#795548", "s": "#9e9e9e", "y": "#ffeb3b"], size: [32, 8], data: """
    gggggggg dddddddd ssssssss yyyyyyyy
    gggggggg dddddddd ssssssss yyyyyyyy
    dddddddd dddddddd ssssssss yyyyyyyy
    dddddddd dddddddd ssssssss yyyyyyyy
    dddddddd dddddddd ssssssss yyyyyyyy
    dddddddd dddddddd ssssssss yyyyyyyy
    dddddddd dddddddd ssssssss yyyyyyyy
    dddddddd dddddddd ssssssss yyyyyyyy
    """)
    pixels heroArt(palette: ["r": "#e53935", "b": "#1e88e5"], size: [16, 8], data: """
    rrrrrrrr bbbbbbbb
    rrrrrrrr bbbbbbbb
    rrrrrrrr bbbbbbbb
    rrrrrrrr bbbbbbbb
    rrrrrrrr bbbbbbbb
    rrrrrrrr bbbbbbbb
    rrrrrrrr bbbbbbbb
    rrrrrrrr bbbbbbbb
    """)
    spritesheet hero(image: "heroArt", frame: 8, clips: [
        "idle": ["frames": [0], "fps": 0],
        "run": ["frames": [0, 1], "fps": 10, "events": ["0": "run-start", "1": "step"]],
        "jump": ["frames": [1]],
        "fall": ["frames": [0]]
    ])
    """#

    static let level = #"""
    tilemap level(tileset: "tiles", tile: 8, legend: ["#": 0, "=": 2, "/": 1, "^": 3], collision: ["#": .solid, "=": .oneWay, "/": .slopeRight], triggers: ["^": "spikes"], markers: ["@": "spawn"], data: """
    ........................................
    ........................................
    ........................................
    ........................................
    ..........====..........................
    ........................................
    .@...........................^^.........
    ...................../##################
    ########......########################..
    ########################################
    """)
    """#

    func view(_ source: String, trust: LoomTrust = .app, size: CGSize = CGSize(width: 320, height: 160)) throws -> (LoomView, LoomPhysicsPlugin) {
        let doc = try LoomCompiler.compile(source)
        let v = LoomView(document: doc, frame: NSRect(origin: .zero, size: size), trust: trust)
        v.startSources()
        v.updateNow()
        let p = try XCTUnwrap(v.plugin(LoomPhysicsPlugin.self))
        return (v, p)
    }

    func run(_ p: LoomPhysicsPlugin, frames: Int, hz: Double) {
        for _ in 0..<frames { p.tick(1 / hz) }
    }

    func position(_ p: LoomPhysicsPlugin, _ id: String) -> V2 {
        let i = p.body(named: id)!
        return p.world.position(p.bodies[i].id) * p.config.scale
    }

    func testGameDocumentCompilesWithTilemapSpritesAndController() throws {
        let source = GameCoreTests.art + GameCoreTests.level + #"""
        import p2d
        state lands = 0
        on land(id, speed) { lands += 1 }
        Physics(gravity: [0, 900], bounds: false, layers: ["hero", "ground", "coin"], world: [320, 80]) {
            Tilemap("level", scale: 1, layer: "ground")
            Sprite("hero").offset(x: 12, y: 20).body(.platformer, layer: "hero", collidesWith: ["ground", "coin"], speed: 80, jumpHeight: 20).id("hero")
        }.frame(width: 320, height: 80)
        """#
        let (v, p) = try view(source)
        XCTAssertEqual(p.game.tilemaps.count, 1)
        XCTAssertEqual(p.game.sprites.count, 1)
        XCTAssertEqual(p.game.controllers.count, 1)
        let t = p.game.tilemaps[0]
        XCTAssertEqual(t.element?.frame.size, CGSize(width: 320, height: 80))
        XCTAssertEqual(t.map.objects.count, 1)
        XCTAssertEqual(t.map.objects[0].x, 8)
        XCTAssertGreaterThan(t.bodies.filter { $0 >= 0 }.count, 0)
        run(p, frames: 120, hz: 60)
        let c = p.game.controllers[0]
        XCTAssertTrue(c.state.grounded)
        XCTAssertEqual(Double(position(p, "hero").y), 64 - 4 - 0.5, accuracy: 0.6)
        XCTAssertEqual(v.runtime.value(of: "lands"), .int(1))
        XCTAssertNotNil(p.game.sprites[0].layer.contents)
    }

    func platformerSource(tickHz: Int = 60, extra: String = "") -> String {
        GameCoreTests.art + GameCoreTests.level + """
        import p2d
        state ticks = 0
        state hits = 0
        on fixedTick(dt) { ticks += 1 }
        on sensor(a, b) { if a == "spikes" { hits += 1 } }
        \(extra)
        Physics(gravity: [0, 900], bounds: false, tickHz: \(tickHz), layers: ["hero", "ground"], world: [320, 80]) {
            Tilemap("level", scale: 1, layer: "ground")
            Rectangle().frame(width: 10, height: 10).offset(x: 100, y: 0).body(.dynamic).id("box")
            Sprite("hero").offset(x: 12, y: 20).body(.platformer, layer: "hero", collidesWith: ["ground"], speed: 80, jumpHeight: 20).id("hero")
        }.frame(width: 320, height: 80)
        """
    }

    func drive(_ p: LoomPhysicsPlugin, seconds: Double, hz: Double) -> [V2] {
        var trace: [V2] = []
        let frames = Int((seconds * hz).rounded())
        for f in 0..<frames {
            let ms = Int((Double(f) / hz * 1000).rounded())
            p.perform("p2d.input", [.string("hero"), .double(ms < 3500 ? 1 : 0), .bool(ms % 1000 >= 500 && ms % 1000 < 700)])
            p.tick(1 / hz)
            if f % Int(hz / 10) == Int(hz / 10) - 1 { trace.append(position(p, "hero")) }
        }
        return trace
    }

    func testIdenticalResultsAt60And120Hz() throws {
        let (v60, p60) = try view(platformerSource())
        let (v120, p120) = try view(platformerSource())
        let a = drive(p60, seconds: 4, hz: 60)
        let b = drive(p120, seconds: 4, hz: 120)
        XCTAssertEqual(a.count, b.count)
        for (x, y) in zip(a, b) { XCTAssertEqual(x, y) }
        XCTAssertEqual(position(p60, "box"), position(p120, "box"))
        XCTAssertEqual(p60.game.clock.steps, p120.game.clock.steps)
        XCTAssertEqual(v60.runtime.value(of: "ticks"), v120.runtime.value(of: "ticks"))
        XCTAssertEqual(v60.runtime.value(of: "ticks"), .int(240))
        XCTAssertGreaterThan(a.last!.x, 150)
        XCTAssertNotEqual(a.map { $0.y }.min(), a.last?.y)
    }

    func place(_ p: LoomPhysicsPlugin, _ id: String, _ x: Float, _ y: Float) {
        let i = p.body(named: id)!
        let q = V2(x, y) / p.config.scale
        p.world.setTransform(p.bodies[i].id, position: q, angle: 0)
        if let c = p.game.controllerIndex(p.bodies[i].id) {
            p.game.controllers[c].state.position = q
            p.game.controllers[c].state.velocity = .zero
        }
    }

    func testFrozenSpriteStopsRequestingTicksUntilSpeedChanges() throws {
        let (v, p) = try view(GameCoreTests.art + """
        import p2d
        state rate = 0
        Physics(bounds: false) {
            Sprite("hero", clip: "run", speed: rate).id("s")
        }.frame(width: 100, height: 100)
        """)
        XCTAssertFalse(p.game.wantsClock)
        p.stepSprites(0.11)
        p.drawSprite(0)
        XCTAssertEqual(p.game.sprites.first?.shown, 0)
        v.runtime.set("rate", .int(1))
        v.updateNow()
        XCTAssertTrue(p.game.wantsClock)
        p.stepSprites(0.11)
        p.drawSprite(0)
        XCTAssertEqual(p.game.sprites.first?.shown, 1)
        v.runtime.set("rate", .int(0))
        v.updateNow()
        XCTAssertFalse(p.game.wantsClock)
    }

    func testPauseAndTimeScale() throws {
        let (v, p) = try view(platformerSource(extra: "state slow = false"))
        run(p, frames: 60, hz: 60)
        let steps = p.game.clock.steps
        p.game.clock.paused = true
        let before = position(p, "box")
        run(p, frames: 30, hz: 60)
        XCTAssertEqual(p.game.clock.steps, steps)
        XCTAssertEqual(position(p, "box"), before)
        p.game.clock.paused = false
        p.game.clock.setTimeScale(0.5)
        run(p, frames: 60, hz: 60)
        XCTAssertEqual(p.game.clock.steps - steps, 60)
        XCTAssertEqual(v.runtime.value(of: "ticks"), .int(90))
        XCTAssertEqual(p.query("p2d.time", []).asDouble ?? 0, 1.5, accuracy: 1e-6)
    }

    func testTimeScaleAndPauseFromDocument() throws {
        let source = """
        import p2d
        state scale = 0.25
        Physics(gravity: [0, 900], timeScale: scale) {
            Rectangle().frame(width: 10, height: 10).body(.dynamic).id("a")
        }.frame(width: 200, height: 400)
        """
        let (v, p) = try view(source)
        run(p, frames: 60, hz: 60)
        XCTAssertEqual(p.game.clock.steps, 30)
        v.runtime.set("scale", .double(0))
        v.updateNow()
        let y = position(p, "a").y
        run(p, frames: 30, hz: 60)
        XCTAssertEqual(position(p, "a").y, y)
    }

    func testGameTimeRemainsContinuousWhenTheDocumentChangesPhysicsHz() throws {
        let (view, physics) = try view("""
        import p2d
        state rate = 120
        state ticks = 0
        on fixedTick(dt) { ticks += 1 }
        Physics(gravity: [0, 0], bounds: false, hz: rate) {
            Circle().frame(width: 16, height: 16).body(.dynamic)
        }.frame(width: 100, height: 100)
        """)
        func gameTime() throws -> Double { try XCTUnwrap(physics.query("p2d.time", []).asDouble) }

        run(physics, frames: 60, hz: 60)
        XCTAssertEqual(try gameTime(), 1, accuracy: 1e-6)
        view.runtime.set("rate", .int(60))
        view.updateNow()
        XCTAssertEqual(physics.game.clock.hz, 60)
        XCTAssertEqual(try gameTime(), 1, accuracy: 1e-6)
        run(physics, frames: 30, hz: 60)
        XCTAssertEqual(try gameTime(), 1.5, accuracy: 1e-6)

        view.runtime.set("rate", .int(120))
        view.updateNow()
        XCTAssertEqual(physics.game.clock.hz, 120)
        XCTAssertEqual(try gameTime(), 1.5, accuracy: 1e-6)
        run(physics, frames: 30, hz: 60)
        XCTAssertEqual(try gameTime(), 2, accuracy: 1e-6)
    }

    func testCollisionLayersAndSensorMasks() throws {
        let source = """
        import p2d
        state touched = ""
        on sensor(a, b) { touched = touched + a + ":" + b + ";" }
        Physics(gravity: [0, 900], bounds: false, layers: ["player", "enemy", "ground"]) {
            Rectangle().frame(width: 200, height: 20).offset(x: 0, y: 180).body(.static, layer: "ground").id("floor")
            Rectangle().frame(width: 10, height: 10).offset(x: 20, y: 0).body(.dynamic, layer: "player", collidesWith: ["ground"]).id("p")
            Rectangle().frame(width: 10, height: 10).offset(x: 20, y: 40).body(.dynamic, layer: "enemy", collidesWith: ["ground"]).id("e")
            Rectangle().frame(width: 10, height: 10).offset(x: 120, y: 0).body(.dynamic, layer: "enemy", collidesWith: []).id("ghost")
            Rectangle().frame(width: 40, height: 40).offset(x: 0, y: 140).body(.sensor, layer: "ground", collidesWith: ["enemy"]).id("zone")
        }.frame(width: 200, height: 200)
        """
        let (v, p) = try view(source)
        run(p, frames: 120, hz: 60)
        XCTAssertEqual(Double(position(p, "p").y), 175, accuracy: 1)
        XCTAssertEqual(Double(position(p, "e").y), 175, accuracy: 1)
        XCTAssertGreaterThan(position(p, "ghost").y, 200)
        let touched = v.runtime.value(of: "touched")?.asString ?? ""
        XCTAssertTrue(touched.contains("zone:e"), touched)
        XCTAssertFalse(touched.contains("zone:p"), touched)
        XCTAssertEqual(p.query("p2d.raycast", [.double(25), .double(-50), .double(25), .double(300), .list([.string("player")])]).asRecord?["id"]?.asString, "p")
        XCTAssertEqual(p.query("p2d.raycast", [.double(25), .double(-50), .double(25), .double(300), .string("ground")]).asRecord?["id"]?.asString, "floor")
    }

    func testUnlistedLayerNamesKeepTheirBitsWhenTheConfigChanges() throws {
        let source = """
        import p2d
        state slow = false
        Physics(gravity: [0, 0], bounds: false, timeScale: slow ? 0.5 : 1) {
            Rectangle().frame(width: 20, height: 100).offset(x: 50, y: 0).body(.static, layer: "wall").id("wall")
            Rectangle().frame(width: 20, height: 100).offset(x: 120, y: 0).body(.static, layer: "door").id("door")
        }.frame(width: 200, height: 100)
        """
        let (v, p) = try view(source)
        let ray: [Value] = [.double(0), .double(50), .double(200), .double(50), .string("door")]
        XCTAssertEqual(p.query("p2d.raycast", ray).asRecord?["id"]?.asString, "door")
        v.runtime.set("slow", .bool(true))
        v.updateNow()
        XCTAssertEqual(p.game.clock.timeScale, 0.5)
        XCTAssertEqual(p.query("p2d.raycast", ray).asRecord?["id"]?.asString, "door")
    }

    func testTilemapCollidersOneWayTriggersAndSetTile() throws {
        let (v, p) = try view(platformerSource())
        let t = p.game.tilemaps[0]
        XCTAssertEqual(t.columns, 3)
        XCTAssertEqual(t.rows, 1)
        XCTAssertEqual(p.query("p2d.tile", [.double(4), .double(68)]), .int(1))
        XCTAssertEqual(p.query("p2d.tile", [.double(4), .double(4)]), .int(0))
        XCTAssertEqual(p.query("p2d.raycast", [.double(84), .double(0), .double(84), .double(80)]).asRecord?["y"]?.asDouble ?? 0, 32, accuracy: 0.5)
        XCTAssertEqual(p.query("p2d.raycast", [.double(60), .double(0), .double(60), .double(80)]).asRecord?["y"]?.asDouble ?? 0, 64, accuracy: 0.5)
        p.perform("p2d.setTile", [.double(60), .double(68), .double(0)])
        XCTAssertEqual(p.query("p2d.tile", [.double(60), .double(68)]), .int(0))
        XCTAssertEqual(p.query("p2d.raycast", [.double(60), .double(0), .double(60), .double(80)]).asRecord?["y"]?.asDouble ?? 0, 72, accuracy: 0.5)
        p.perform("p2d.setTile", [.double(60), .double(68), .double(1)])
        XCTAssertEqual(p.query("p2d.raycast", [.double(60), .double(0), .double(60), .double(80)]).asRecord?["y"]?.asDouble ?? 0, 64, accuracy: 0.5)
        let objects = p.query("p2d.objects", [.string("spawn")]).asList ?? []
        XCTAssertEqual(objects.count, 1)
        _ = v
    }

    func testRemovingATilemapKeepsTriggerNamesOfLaterTilemaps() throws {
        let (v, p) = try view(GameCoreTests.art + #"""
        import p2d
        tilemap first(tileset: "tiles", tile: 8, legend: ["^": 3], triggers: ["^": "door"], data: "^..")
        tilemap second(tileset: "tiles", tile: 8, legend: ["^": 3], triggers: ["^": "spikes"], data: ".^.")
        tilemap third(tileset: "tiles", tile: 8, legend: ["^": 3], triggers: ["^": "lava"], data: "..^")
        state showFirst = true
        state touched = ""
        on sensor(a, b) { touched = touched + a + ";" }
        Physics(gravity: [0, 0], bounds: false) {
            if showFirst { Tilemap("first") }
            Tilemap("second")
            Tilemap("third")
            Rectangle().frame(width: 4, height: 4).offset(x: 100, y: 0).body(.dynamic).id("box")
        }.frame(width: 24, height: 8)
        """#)
        XCTAssertEqual(p.game.tilemaps.count, 3)
        v.runtime.set("showFirst", .bool(false))
        v.updateNow()
        XCTAssertEqual(p.game.tilemaps.count, 2)
        for (i, tilemap) in p.game.tilemaps.enumerated() {
            for body in tilemap.bodies where body >= 0 { XCTAssertEqual(p.game.tileBodies[body], i) }
        }
        place(p, "box", 12, 4)
        run(p, frames: 6, hz: 60)
        XCTAssertEqual(v.runtime.value(of: "touched"), .string("spikes;"))
        place(p, "box", 20, 4)
        run(p, frames: 6, hz: 60)
        XCTAssertEqual(v.runtime.value(of: "touched"), .string("spikes;lava;"))
    }

    func testPlatformerReachesSlopeAndTriggersSpikes() throws {
        let (v, p) = try view(platformerSource())
        place(p, "hero", 150, 52)
        var maxClimb: Float = 100
        for _ in 0..<360 {
            p.perform("p2d.input", [.string("hero"), .double(1), .bool(false)])
            p.tick(1 / 60)
            maxClimb = min(maxClimb, position(p, "hero").y)
        }
        XCTAssertLessThan(maxClimb, 56)
        XCTAssertGreaterThanOrEqual(v.runtime.value(of: "hits")?.asInt ?? 0, 1)
        let rec = p.query("p2d.controller", [.string("hero")]).asRecord
        XCTAssertNotNil(rec?["grounded"])
    }

    func testOneWayPlatformFromBelowAndDropThrough() throws {
        let (_, p) = try view(platformerSource())
        place(p, "hero", 96, 52)
        run(p, frames: 60, hz: 60)
        XCTAssertEqual(Double(position(p, "hero").y), 72 - 4, accuracy: 1)
        p.perform("p2d.velocity", [.string("hero"), .double(0), .double(-350)])
        var top: Float = 100
        for _ in 0..<150 {
            p.tick(1 / 60)
            top = min(top, position(p, "hero").y)
        }
        XCTAssertLessThan(top, 32)
        XCTAssertEqual(Double(position(p, "hero").y), 32 - 4, accuracy: 1)
        XCTAssertTrue(p.game.controllers[0].state.grounded)
        p.perform("p2d.input", [.string("hero"), .double(0), .bool(true), .bool(true)])
        run(p, frames: 40, hz: 60)
        XCTAssertGreaterThan(position(p, "hero").y, 40)
    }

    func testSpriteClipsFollowControllerAndFireEvents() throws {
        let (v, p) = try view(platformerSource(extra: "state steps = 0\non spriteEvent(name, id, clip) { if name == \"step\" { steps += 1 } }"))
        run(p, frames: 40, hz: 60)
        XCTAssertEqual(p.game.sprites[0].sheet.clips[p.game.sprites[0].animator.clip].name, "idle")
        for _ in 0..<60 {
            p.perform("p2d.input", [.string("hero"), .double(1), .bool(false)])
            p.tick(1 / 60)
        }
        XCTAssertEqual(p.game.sprites[0].sheet.clips[p.game.sprites[0].animator.clip].name, "run")
        XCTAssertGreaterThanOrEqual(v.runtime.value(of: "steps")?.asInt ?? 0, 4)
        p.perform("p2d.play", [.string("hero"), .string("jump")])
        XCTAssertEqual(p.game.sprites[0].shown, 1)
    }

    func testSpriteReturnsAfterAMissingFrame() throws {
        let (v, p) = try view(GameCoreTests.art + """
        import p2d
        Physics(bounds: false) {
            Sprite("hero", clip: "run").id("s")
        }.frame(width: 100, height: 100)
        """)
        defer { withExtendedLifetime(v) {} }
        let sprite = try XCTUnwrap(p.game.sprites.first)
        let atlas = try XCTUnwrap(p.game.atlases[sprite.atlas])
        let first = try XCTUnwrap(atlas.cropping(to: CGRect(x: 0, y: 0, width: 8, height: 8)))
        p.atlasLoaded(sprite.atlas, first)
        XCTAssertNotNil(sprite.layer.contents)
        p.stepSprites(0.11)
        p.drawSprite(0)
        XCTAssertNil(sprite.layer.contents)
        p.stepSprites(0.11)
        p.drawSprite(0)
        XCTAssertNotNil(sprite.layer.contents)
        XCTAssertEqual(sprite.layer.contentsRect.width, 1)
        p.atlasLoaded(sprite.atlas, atlas)
        XCTAssertEqual(sprite.layer.contentsRect.width, 0.5)
    }

    func testExplicitClipAndSpriteEnd() throws {
        let source = GameCoreTests.art + """
        import p2d
        state ended = ""
        on spriteEnd(id, clip) { ended = clip }
        Physics(bounds: false) {
            Sprite("hero", clip: "jump").id("s")
        }.frame(width: 100, height: 100)
        """
        let (_, p) = try view(source)
        XCTAssertEqual(p.game.sprites.count, 1)
        XCTAssertEqual(p.game.sprites[0].shown, 1)
        XCTAssertEqual(p.game.sprites[0].layer.contentsRect.width, 0.5, accuracy: 1e-6)
    }

    func testControllerClipFiresItsFirstFrameEventBeforeAdvancing() throws {
        let (view, physics) = try view(platformerSource(extra: """
        state events = []
        on spriteEvent(name, id, clip) { events.append(name) }
        """))
        run(physics, frames: 40, hz: 60)
        XCTAssertEqual(physics.game.controllers[0].state.mode, .idle)
        XCTAssertEqual(view.runtime.value(of: "events"), .list([]))

        physics.perform("p2d.input", [.string("hero"), .double(1), .bool(false)])
        run(physics, frames: 3, hz: 60)
        let sprite = physics.game.sprites[0]
        XCTAssertEqual(sprite.sheet.clips[sprite.animator.clip].name, "run")
        XCTAssertEqual(sprite.animator.index, 0)
        XCTAssertEqual(view.runtime.value(of: "events"), .list([.string("run-start")]))

        run(physics, frames: 5, hz: 60)
        XCTAssertEqual(view.runtime.value(of: "events"), .list([.string("run-start"), .string("step")]))
    }

    func testPlatformerActionsKeepTheirTargetsAfterRemovingAndAddingControllers() throws {
        let (view, physics) = try view("""
        import p2d
        state runners = range(3)
        Physics(gravity: [0, 0], bounds: false) {
            for i in runners key i {
                Rect().frame(width: 8, height: 8).offset(x: 20 + i * 24, y: 20)
                    .body(.platformer, keys: false).id("runner-\\(i)")
            }
        }.frame(width: 100, height: 100)
        """)
        func velocity(_ id: String) -> Double? {
            physics.query("p2d.controller", [.string(id)]).asRecord?["vx"]?.asDouble
        }

        XCTAssertEqual(velocity("runner-2"), 0)
        view.runtime.set("runners", .list([.int(0), .int(2)]))
        view.updateNow()
        XCTAssertNil(velocity("runner-1"))
        physics.perform("p2d.velocity", [.string("runner-2"), .int(42), .int(0)])
        XCTAssertEqual(velocity("runner-2"), 42)
        XCTAssertEqual(velocity("runner-0"), 0)

        view.runtime.set("runners", .list([.int(0), .int(2), .int(1)]))
        view.updateNow()
        physics.perform("p2d.velocity", [.string("runner-1"), .int(-30), .int(0)])
        XCTAssertEqual(velocity("runner-1"), -30)
        XCTAssertEqual(velocity("runner-2"), 42)
    }

    func testCameraFollowDeadZoneBoundsShakeAndHitMapping() throws {
        let source = """
        import p2d
        Physics(gravity: [0, 0], bounds: false, world: [1000, 200], camera: .follow("hero", smoothing: 0, deadZone: [20, 20])) {
            Rectangle().frame(width: 10, height: 10).offset(x: 45, y: 45).body(.kinematic).id("hero")
            Rectangle().frame(width: 10, height: 10).offset(x: 595, y: 45).body(.static).id("far")
        }.frame(width: 200, height: 100)
        """
        let (_, p) = try view(source, size: CGSize(width: 200, height: 100))
        run(p, frames: 2, hz: 60)
        XCTAssertEqual(p.game.cameraShown, CGPoint(x: 100, y: 50))
        let i = p.body(named: "hero")!
        p.world.setTransform(p.bodies[i].id, position: V2(600, 150) / p.config.scale, angle: 0)
        run(p, frames: 3, hz: 60)
        XCTAssertEqual(Double(p.game.cameraShown.x), 590, accuracy: 0.6)
        XCTAssertEqual(Double(p.game.cameraShown.y), 140, accuracy: 0.6)
        let rect = p.query("p2d.camera", []).asRecord
        XCTAssertEqual(rect?["x"]?.asDouble ?? 0, 490, accuracy: 0.6)
        XCTAssertEqual(p.query("p2d.pointQuery", [.double(600), .double(50)]).asString, "far")
        let t = try XCTUnwrap(p.contentTransform(for: p.container!))
        let mapped = CGPoint(x: 110, y: 0).applying(t)
        XCTAssertEqual(Double(mapped.x), 600, accuracy: 0.6)
        p.world.setTransform(p.bodies[i].id, position: V2(990, 150) / p.config.scale, angle: 0)
        run(p, frames: 3, hz: 60)
        XCTAssertEqual(Double(p.game.cameraShown.x), 900, accuracy: 0.6)
        let still = p.game.cameraShown
        p.perform("p2d.cameraShake", [.double(1)])
        run(p, frames: 3, hz: 60)
        XCTAssertNotEqual(p.game.cameraShown, still)
        run(p, frames: 180, hz: 60)
        XCTAssertEqual(Double(p.game.cameraShown.x), 900, accuracy: 0.6)
    }

    func testSpatialAudioPositionsAreSeenThroughTheCamera() throws {
        let (view, p) = try view("""
        Physics(bounds: false, camera: .fixed(at: [600, 50])) {
            Rectangle().frame(width: 10, height: 10).offset(x: 595, y: 45).body(.static).id("bell")
            Rectangle().frame(width: 10, height: 10).offset(x: 615, y: 65).id("lamp")
        }.frame(width: 200, height: 100)
        """, size: CGSize(width: 200, height: 100))
        run(p, frames: 2, hz: 60)
        let origin = try view.absoluteFrame(XCTUnwrap(p.container)).origin
        for (id, x, y) in [("bell", 100.0, 50.0), ("lamp", 120.0, 70.0)] {
            let element = try XCTUnwrap(view.element(withId: id))
            XCTAssertTrue(p.spatialContains(element), id)
            guard let position = p.spatialPosition(of: element) else { continue }
            XCTAssertEqual(Double(position.x), Double(origin.x) + x, accuracy: 0.6, id)
            XCTAssertEqual(Double(position.y), Double(origin.y) + y, accuracy: 0.6, id)
        }
    }

    func testCameraFollowsAResizeWithoutMoving() throws {
        for paused in [true, false] {
            let (view, p) = try view("""
            state w = 200
            HStack {
                Physics(paused: \(paused), bounds: false, camera: .fixed(at: [600, 50])) {
                    Rectangle().frame(width: 10, height: 10).offset(x: 595, y: 45).body(.static)
                }.frame(width: w, height: 100)
            }
            """, size: CGSize(width: 400, height: 100))
            for width in [200.0, 400, 120] {
                view.runtime.set("w", .double(width))
                view.updateNow()
                run(p, frames: 2, hz: 60)
                let container = try XCTUnwrap(p.container)
                XCTAssertEqual(container.frame.width, width)
                let layer = try XCTUnwrap(container.renderObject as? CALayer)
                XCTAssertEqual(layer.sublayerTransform.m41, width / 2 - 600, accuracy: 0.6, "\(paused) \(width)")
                let mapped = try CGPoint(x: width / 2, y: 50).applying(XCTUnwrap(p.contentTransform(for: container)))
                XCTAssertEqual(mapped.x, 600, accuracy: 0.6, "\(paused) \(width)")
            }
        }
    }

    func testIdleCameraMovesToANewPointAndStaysInsideItsBounds() throws {
        for paused in [true, false] {
            let (view, p) = try view("""
            state x = 0
            Physics(paused: \(paused), bounds: false, world: [1000, 1000], camera: .fixed(at: [x, 500])) {
                Rectangle().frame(width: 10, height: 10).offset(x: 595, y: 45).body(.static)
            }.frame(width: 200, height: 200)
            """, size: CGSize(width: 200, height: 200))
            run(p, frames: 2, hz: 60)
            XCTAssertEqual(p.game.cameraShown, CGPoint(x: 100, y: 500), "\(paused)")
            for (x, shown) in [(600.0, 600.0), (2000, 900), (-50, 100)] {
                view.runtime.set("x", .double(x))
                view.updateNow()
                if !paused {
                    XCTAssertNotNil(p.stopFrames)
                    run(p, frames: 180, hz: 60)
                }
                XCTAssertEqual(p.game.cameraShown.x, shown, accuracy: 0.6, "\(paused) \(x)")
            }
        }
    }

    func testTurningOffTheCameraRestoresTheUntransformedView() throws {
        let (view, physics) = try view("""
        import p2d
        state cameraOn = true
        Physics(bounds: false, camera: cameraOn ? .fixed(at: [140, 50], zoom: 2) : nil) {
            Rectangle().frame(width: 10, height: 10).offset(x: 135, y: 45).id("target").onTap { }
        }.frame(width: 200, height: 100)
        """, size: CGSize(width: 200, height: 100))
        run(physics, frames: 2, hz: 60)
        let container = try XCTUnwrap(physics.container)
        let layer = try XCTUnwrap(container.renderObject as? CALayer)
        func target(at x: CGFloat) -> String? {
            view.hit(view.runtime.root, CGPoint(x: x, y: 50)) { $0.style.onTap != nil }?.0.style.id
        }

        XCTAssertEqual(layer.sublayerTransform.m11, 2)
        XCTAssertEqual(target(at: 100), "target")
        view.runtime.set("cameraOn", .bool(false))
        view.updateNow()
        let transform = layer.sublayerTransform
        XCTAssertTrue(CATransform3DIsIdentity(transform), "scale = \(transform.m11), x translation = \(transform.m41)")
        XCTAssertNil(physics.contentTransform(for: container))
        XCTAssertEqual(target(at: 140), "target")
        XCTAssertNil(target(at: 100))

        view.runtime.set("cameraOn", .bool(true))
        view.updateNow()
        run(physics, frames: 2, hz: 60)
        XCTAssertEqual(layer.sublayerTransform.m11, 2)
        XCTAssertEqual(target(at: 100), "target")
    }

    func testTileEditsRefreshAlreadyComputedPaths() throws {
        let source = GameCoreTests.art + #"""
        import p2d
        tilemap corridor(tileset: "tiles", tile: 8, legend: ["#": 0], collision: ["#": .solid], data: "...")
        Physics(bounds: false) {
            Tilemap("corridor")
        }.frame(width: 24, height: 8)
        """#
        let (v, p) = try view(source)
        let args: [Value] = [.int(4), .int(4), .int(20), .int(4)]
        let original = p.query("p2d.path", args)
        XCTAssertNotNil(original.asList)
        p.perform("p2d.setTile", [.int(12), .int(4), .int(1)])
        XCTAssertEqual(p.query("p2d.tile", [.int(12), .int(4)]), .int(1))
        XCTAssertEqual(p.query("p2d.path", args), .null)
        p.perform("p2d.setTile", [.int(12), .int(4), .int(0)])
        XCTAssertEqual(p.query("p2d.path", args), original)
        withExtendedLifetime(v) {}
    }

    func testTileCropsRespectTheLayoutOfEachTileset() throws {
        let (v, p) = try view(GameCoreTests.art + """
        import p2d
        Physics(bounds: false) {
            Sprite("hero", clip: "idle").id("s")
        }.frame(width: 100, height: 100)
        """)
        defer { withExtendedLifetime(v) {} }
        let key = try XCTUnwrap(p.game.sprites.first?.atlas)
        var tiles = LoomTileset(image: "heroArt", tileWidth: 8, tileHeight: 8, columns: 2, tileCount: 2)
        let large = try XCTUnwrap(p.crop(key, tiles, 1))
        XCTAssertEqual(large.width, 8)
        XCTAssertTrue(p.crop(key, tiles, 1) === large)
        tiles.tileWidth = 4
        let small = try XCTUnwrap(p.crop(key, tiles, 1))
        XCTAssertEqual(small.width, 4)
        XCTAssertTrue(p.crop(key, tiles, 1) === small)
        tiles.spacing = 12
        XCTAssertNil(p.crop(key, tiles, 1))
        tiles.spacing = 0
        tiles.tileCount = 1
        XCTAssertNil(p.crop(key, tiles, 1))
    }

    func testTilemapChunksDrawNormalAndVerticallyFlippedTiles() throws {
        let gids = (["1"] + Array(repeating: "0", count: 32) + [String(LoomTilemap.flipVertical | 1)]).joined(separator: ",")
        let source = """
        import p2d
        pixels bands(palette: ["r": "#ff0000", "b": "#0000ff"], size: [4, 4], data: "rrrr rrrr bbbb bbbb")
        tilemap board(tiled: \"\"\"
        {"width":17,"height":2,"tilewidth":4,"tileheight":4,"orientation":"orthogonal",
         "tilesets":[{"firstgid":1,"image":"bands","imagewidth":4,"imageheight":4,"tilewidth":4,"tileheight":4,"columns":1,"tilecount":1}],
         "layers":[{"type":"tilelayer","name":"ground","width":17,"height":2,"data":[\(gids)]}]}
        \"\"\")
        Physics(bounds: false) { Tilemap("board", collide: false) }.frame(width: 68, height: 8)
        """
        let (view, physics) = try view(source, size: CGSize(width: 68, height: 8))
        let map = try XCTUnwrap(physics.game.tilemaps.first)
        func bitmap(at index: Int) throws -> CGImage {
            let contents = try XCTUnwrap(map.chunks[index]?.layer.contents)
            return try XCTUnwrap(CFGetTypeID(contents as CFTypeRef) == CGImage.typeID ? contents as! CGImage : nil)
        }
        let first = try bitmap(at: 0)
        let edge = try bitmap(at: 1)

        func pixel(_ image: CGImage, x: Int, y: Int) throws -> [UInt8] {
            let data = try XCTUnwrap(image.dataProvider?.data) as Data
            let offset = y * image.bytesPerRow + x * 4
            return Array(data[offset..<(offset + 4)])
        }

        XCTAssertEqual(try pixel(first, x: 1, y: 0), [255, 0, 0, 255])
        XCTAssertEqual(try pixel(first, x: 1, y: 3), [0, 0, 255, 255])
        XCTAssertEqual(try pixel(edge, x: 1, y: 4), [0, 0, 255, 255])
        XCTAssertEqual(try pixel(edge, x: 1, y: 7), [255, 0, 0, 255])
        XCTAssertEqual(try pixel(edge, x: 4, y: 7), [0, 0, 0, 0])
        withExtendedLifetime(view) {}
    }

    func testTileEditsRefreshPathsAcrossCollidingLayers() throws {
        let source = GameCoreTests.art + #"""
        import p2d
        tilemap corridor(tiled: """
        {"width":4,"height":1,"tilewidth":8,"tileheight":8,"orientation":"orthogonal",
         "tilesets":[{"firstgid":1,"image":"tiles","imagewidth":32,"imageheight":8,"tilewidth":8,"tileheight":8,"columns":4,"tilecount":4,
           "tiles":[{"id":0,"type":"solid"},{"id":1,"type":"oneWay"},{"id":2,"type":"slopeRight"}]}],
         "layers":[
           {"type":"tilelayer","name":"floor","width":4,"height":1,"data":[0,1,2147483651,0],
            "properties":[{"name":"collides","type":"bool","value":true}]},
           {"type":"tilelayer","name":"walls","width":2,"height":1,"data":[0,1],
            "properties":[{"name":"collides","type":"bool","value":true}]},
           {"type":"tilelayer","name":"paint","width":4,"height":1,"data":[0,0,0,0],
            "properties":[{"name":"collides","type":"bool","value":false}]}]}
        """)
        Physics(bounds: false) {
            Tilemap("corridor")
        }.frame(width: 32, height: 8)
        """#
        let (v, p) = try view(source)
        let args: [Value] = [.int(4), .int(4), .int(28), .int(4)]
        func path() -> Value { p.query("p2d.path", args) }
        func paint(_ gid: Int, on layer: String, x: Int = 12) {
            p.perform("p2d.setTile", [.int(x), .int(4), .int(gid), .string(layer)])
        }

        XCTAssertEqual(path(), .null)
        paint(2, on: "floor")
        XCTAssertEqual(path(), .null)
        paint(0, on: "walls")
        XCTAssertEqual(path(), .null)
        paint(0, on: "floor", x: 20)
        let open = path()
        XCTAssertNotNil(open.asList)
        paint(1, on: "paint")
        XCTAssertEqual(path(), open)
        paint(3, on: "floor")
        XCTAssertEqual(path(), .null)
        paint(0, on: "floor")
        XCTAssertEqual(path(), open)
        withExtendedLifetime(v) {}
    }

    func testPathOnTilemapAvoidsSolidTiles() throws {
        let (_, p) = try view(platformerSource())
        let path = p.query("p2d.path", [.double(4), .double(4), .double(316), .double(52)]).asList ?? []
        XCTAssertGreaterThan(path.count, 1)
        let points = path.compactMap { $0.asList?.compactMap { $0.asDouble } }
        XCTAssertEqual(points.count, path.count)
        XCTAssertEqual(points.first, [4, 4])
        XCTAssertEqual(points.last, [316, 52])
        for pt in points {
            XCTAssertEqual(pt.count, 2)
            XCTAssertEqual(p.query("p2d.tile", [.double(pt[0]), .double(pt[1])]), .int(0))
        }
        for k in 1..<points.count {
            let a = points[k - 1], b = points[k]
            for step in 0...20 {
                let t = Double(step) / 20
                XCTAssertEqual(p.query("p2d.tile", [.double(a[0] + (b[0] - a[0]) * t), .double(a[1] + (b[1] - a[1]) * t)]), .int(0))
            }
        }
        XCTAssertEqual(p.query("p2d.path", [.double(4), .double(4), .double(4), .double(76)]), .null)
    }

    func testTiledImportCompiles() throws {
        let source = """
        import p2d
        pixels sheet(palette: ["a": "#ff0000"], size: [16, 8], data: \"\"\"
        aaaaaaaaaaaaaaaa
        aaaaaaaaaaaaaaaa
        aaaaaaaaaaaaaaaa
        aaaaaaaaaaaaaaaa
        aaaaaaaaaaaaaaaa
        aaaaaaaaaaaaaaaa
        aaaaaaaaaaaaaaaa
        aaaaaaaaaaaaaaaa
        \"\"\")
        tilemap world(tiled: \"\"\"
        {"width":4,"height":2,"tilewidth":8,"tileheight":8,"orientation":"orthogonal",
         "tilesets":[{"firstgid":1,"image":"sheet","imagewidth":16,"imageheight":8,"tilewidth":8,"tileheight":8,"columns":2,"tilecount":2,
           "tiles":[{"id":0,"properties":[{"name":"collision","type":"string","value":"solid"}]}]}],
         "layers":[{"type":"tilelayer","name":"ground","width":4,"height":2,"data":[0,0,0,2,1,1,1,1]},
                   {"type":"objectgroup","name":"things","objects":[{"id":1,"name":"door","type":"exit","x":24,"y":0,"width":8,"height":8}]}]}
        \"\"\")
        Physics(bounds: false) {
            Tilemap("world")
        }.frame(width: 32, height: 16)
        """
        let (_, p) = try view(source)
        XCTAssertEqual(p.game.tilemaps.count, 1)
        XCTAssertEqual(p.query("p2d.tile", [.double(28), .double(4)]), .int(2))
        XCTAssertEqual(p.query("p2d.objects", [.string("exit")]).asList?.count, 1)
        XCTAssertEqual(p.query("p2d.raycast", [.double(4), .double(0), .double(4), .double(16)]).asRecord?["y"]?.asDouble ?? 0, 8, accuracy: 0.5)
        XCTAssertEqual(p.query("p2d.raycast", [.double(28), .double(0), .double(28), .double(7)]), .null)
    }

    func testCompilerRejectsBadGameSyntax() {
        let bad = [
            "import p2d\nPhysics { Tilemap(\"missing\") }",
            "import p2d\nPhysics { Sprite(\"nope\") }",
            "import p2d\nPhysics(camera: .orbit) { }",
            "import p2d\nPhysics(camera: .follow(\"a\", wobble: 1)) { }",
            "import p2d\nPhysics { Rectangle().body(.platformer, flyHeight: 2) }",
            "tilemap m(tile: 8, data: \"ab\")",
            "spritesheet s(frame: 8)",
            "pixels p(size: [2, 2], palette: [\"a\": \"#fff\"], data: \"ab\\nab\")",
        ]
        for src in bad {
            XCTAssertThrowsError(try LoomCompiler.compile(src), src)
        }
    }

    func testStillWorldDrawsEveryVisibleTilemapChunkWithoutStepping() throws {
        let rows = Array(repeating: String(repeating: "#", count: 80), count: 60).joined(separator: "\n")
        for options in ["paused: true, bounds: false", "bounds: false"] {
            let (view, physics) = try view("""
            import p2d
            \(GameCoreTests.art)
            tilemap board(tileset: "tiles", tile: 8, legend: ["#": 0], data: \"\"\"
            \(rows)
            \"\"\")
            Physics(\(options)) { Tilemap("board") }.frame(width: 640, height: 480)
            """, size: CGSize(width: 640, height: 480))
            func drawn() -> Int { physics.game.tilemaps[0].chunks.values.filter { $0.layer.contents != nil }.count }
            XCTAssertEqual(physics.game.tilemaps[0].chunks.count, 20)
            XCTAssertLessThan(drawn(), 20)
            for frame in 1...3 {
                let before = drawn()
                view.frameClock?.deliver(Double(frame))
                XCTAssertLessThanOrEqual(drawn() - before, LoomGame2D.chunkDrawsPerFrame)
            }
            XCTAssertEqual(drawn(), 20, options)
            XCTAssertEqual(physics.stats.steps, 0)
            XCTAssertEqual(view.frameClock?.subscriberCount, 0)
        }
    }

    func testPausedWorldDrawsTheTilemapChunksUnderItsCamera() throws {
        let rows = Array(repeating: String(repeating: "#", count: 80), count: 60).joined(separator: "\n")
        let (_, physics) = try view("""
        import p2d
        \(GameCoreTests.art)
        tilemap board(tileset: "tiles", tile: 8, legend: ["#": 0], data: \"\"\"
        \(rows)
        \"\"\")
        Physics(paused: true, bounds: false, camera: .fixed(at: [600, 440])) { Tilemap("board") }.frame(width: 100, height: 100)
        """, size: CGSize(width: 100, height: 100))
        XCTAssertNotNil(physics.game.tilemaps[0].chunks[19]?.layer.contents)
    }

    func testChunkLayersKeepPixelArtSharpAndDoNotAnimate() throws {
        let (_, physics) = try view("""
        import p2d
        \(GameCoreTests.art)
        tilemap board(tileset: "tiles", tile: 8, legend: ["#": 0], data: "#")
        Physics(paused: true, bounds: false) { Tilemap("board") }.frame(width: 100, height: 100)
        """, size: CGSize(width: 100, height: 100))
        let layer = try XCTUnwrap(physics.game.tilemaps[0].chunks[0]?.layer)
        XCTAssertEqual(layer.magnificationFilter, .nearest)
        XCTAssertEqual(layer.minificationFilter, .nearest)
        XCTAssertEqual(layer.contentsGravity, .resize)
        for key in ["contents", "position", "bounds", "onOrderIn", "onOrderOut"] {
            XCTAssertTrue(layer.actions?[key] is NSNull, key)
        }
    }

    func testCompilerRejectsAssetValuesOutsideTheRuntimeLimits() throws {
        let art = "pixels t(palette: [\"a\": \"#ff0000\"], size: [2, 4], data: \"aa\\naa\\naa\\naa\")\n"
        func sheet(_ arguments: String) -> String {
            "import p2d\n" + art + "spritesheet s(image: \"t\", frame: 2, \(arguments))\nPhysics { Sprite(\"s\") }"
        }
        func map(_ arguments: String) -> String {
            "import p2d\n" + art + "tilemap m(tileset: \"t\", tile: 2, legend: [\"#\": 0], \(arguments))\nPhysics { Tilemap(\"m\") }"
        }
        func assertMessage(_ source: String, _ message: String, line: UInt = #line) {
            XCTAssertThrowsError(try LoomCompiler.compile(source), line: line) { XCTAssertTrue("\($0)".contains(message), "\($0)", line: line) }
        }
        for frame in ["3000000000", "-1", "65536"] {
            assertMessage(sheet("clips: [\"idle\": [\"frames\": \(frame)]]"), "frame indexes 0…65535")
        }
        for label in ["margin", "spacing"] {
            for value in ["-2", "1025", "5000000000000000000"] {
                assertMessage(sheet("\(label): \(value)"), "spritesheet \(label): is 0…1024 pixels")
                assertMessage(map("\(label): \(value), data: \"#\""), "tilemap \(label): is 0…1024 pixels")
            }
        }
        for columns in ["0", "4097", "9000000000000000000"] {
            assertMessage(sheet("columns: \(columns)"), "spritesheet columns: is 1…4096")
            assertMessage(map("columns: \(columns), data: \"#\""), "tilemap columns: is 1…4096")
        }
        let wide = String(repeating: "#", count: 1025), tall = Array(repeating: "#", count: 1024).joined(separator: "\\n")
        assertMessage(map("layers: [\"a\": \"\(wide)\", \"b\": \"\(tall)\"]"), "cells over all layers")
        XCTAssertNoThrow(try LoomCompiler.compile(sheet("margin: 0, spacing: 1024, columns: 4096, clips: [\"idle\": [\"frames\": 65535]]")))
        XCTAssertNoThrow(try LoomCompiler.compile(map("layers: [\"a\": \"#\", \"b\": \"##\"]")))
    }

    func testUntrustedTilemapBudgetsAndNoPerFrameGrowth() throws {
        let rows = (0..<64).map { y in String(repeating: y % 7 == 0 ? "#" : ".", count: 256) }.joined(separator: "\n")
        let source = """
        import p2d
        pixels t(palette: ["a": "#ff0000"], size: [8, 8], data: "\(String(repeating: "aaaaaaaa\\n", count: 7))aaaaaaaa")
        tilemap big(tileset: "t", tile: 8, legend: ["#": 0], collision: ["#": .solid], data: \"\"\"
        \(rows)
        \"\"\")
        Physics(bounds: false, camera: .follow("hero", smoothing: 0)) {
            Tilemap("big")
            Rectangle().frame(width: 8, height: 8).offset(x: 4, y: 20).body(.kinematic).id("hero")
        }.frame(width: 200, height: 100)
        """
        let (_, p) = try view(source, trust: .untrusted)
        let i = p.body(named: "hero")!
        for k in 0..<400 {
            p.world.setTransform(p.bodies[i].id, position: V2(Float(k) * 5, 60) / p.config.scale, angle: 0)
            p.tick(1 / 60)
            XCTAssertLessThanOrEqual(p.game.tilemaps[0].chunks.values.filter { $0.layer.contents != nil }.count, 48)
        }
        XCTAssertGreaterThan(p.game.tilemaps[0].chunks.count, 0)
    }

    func testTilemapCollidersFollowAChangedPhysicsScale() throws {
        let (v, p) = try view(GameCoreTests.art + """

        import p2d
        state unit = 50.0
        tilemap floor(tileset: "tiles", tile: 16, legend: ["#": 0], collision: ["#": .solid], data: \"\"\"
        ..........
        ..........
        ..........
        ..........
        ##########
        \"\"\")
        Physics(gravity: [0, 900], bounds: false, scale: unit) {
            Tilemap("floor")
            Rect().frame(width: 16, height: 16).offset(x: 40, y: 8).body(.dynamic).id("box")
        }.frame(width: 160, height: 80)
        """, size: CGSize(width: 160, height: 80))
        v.runtime.set("unit", .double(100))
        v.updateNow()
        run(p, frames: 180, hz: 60)
        XCTAssertEqual(Double(position(p, "box").y), 56, accuracy: 2)
    }

    func testTilemapCollidesMustNameItsLayers() {
        func source(_ collides: String) -> String {
            GameCoreTests.art + """

            tilemap floor(tileset: "tiles", tile: 8, legend: ["#": 0], layers: ["back": "#", "ground": "#"], collides: \(collides))
            import p2d
            Physics { Tilemap("floor") }
            """
        }
        XCTAssertNoThrow(try LoomCompiler.compile(source("[\"ground\"]")))
        for wrong in ["\"ground\"", "[\"grund\"]", "[1]"] {
            XCTAssertThrowsError(try LoomCompiler.compile(source(wrong)), wrong)
        }
    }

    func testSpriteEventsOutsideTheClipAreRejected() {
        func source(_ position: String) -> String {
            GameCoreTests.art + """

            spritesheet runner(image: "heroArt", frame: 8, clips: ["run": ["frames": [0, 1], "events": ["\(position)": "step"]]])
            import p2d
            Physics { Sprite("runner") }
            """
        }
        XCTAssertNoThrow(try LoomCompiler.compile(source("1")))
        for wrong in ["2", "-1"] {
            XCTAssertThrowsError(try LoomCompiler.compile(source(wrong)), wrong)
        }
    }
}

private extension Value {
    var asRecord: LoomRecord? {
        if case let .record(r) = self { return r }
        return nil
    }
}
