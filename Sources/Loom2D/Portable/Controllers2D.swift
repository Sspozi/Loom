import Foundation
import LoomCore
import LoomGame
import LoomSIMD

struct P2Controller {
    var body: Int32
    var id: String
    var tuning: LoomPlatformerTuning
    var state: LoomPlatformerState
    var input = LoomPlatformerInput()
    var keys: Bool
    var halfSize: V2
    var gravityScale: Float
    var jumpHeight: Float
    var category: UInt32
    var mask: UInt32

    init(body: Int32, id: String, spec r: LoomRecord, size: CGSize, scale s: Float, position: V2, category: UInt32, mask: UInt32) {
        var t = LoomPlatformerTuning()
        t.speed = P2Spec.float(r["speed"], 220, 0...20_000) / s
        t.acceleration = P2Spec.float(r["acceleration"], 2400, 0...200_000) / s
        t.deceleration = t.acceleration * 1.2
        t.airAcceleration = t.acceleration * P2Spec.float(r["airControl"], 0.65, 0...1)
        t.coyoteTime = P2Spec.float(r["coyote"], 0.1, 0...1)
        t.jumpBuffer = P2Spec.float(r["buffer"], 0.12, 0...1)
        t.slopeDegrees = P2Spec.float(r["slope"], 50, 0...89)
        t.airJumps = Int(P2Spec.float(r["airJumps"], 0, 0...8))
        t.snap = P2Spec.float(r["snap"], 8, 0...200) / s
        t.maxFallSpeed = P2Spec.float(r["maxFall"], 1200, 1...20_000) / s
        t.lowJumpGravity = P2Spec.float(r["lowJumpGravity"], 2.6, 1...10)
        t.fallGravity = P2Spec.float(r["fallGravity"], 1.7, 0.1...10)
        t.skin = 0.01
        self.body = body
        self.id = id
        tuning = t
        state = LoomPlatformerState(position: position)
        keys = r["keys"]?.isTruthy ?? true
        halfSize = vmax(V2(Float(size.width), Float(size.height)) / (2 * s) - V2(0.005, 0.005), V2(0.01, 0.01))
        gravityScale = P2Spec.float(r["gravityScale"], 1, -100...100)
        jumpHeight = P2Spec.float(r["jumpHeight"], 80, 0...20_000) / s
        self.category = category
        self.mask = mask
    }

    static func input(held k: Set<String>) -> LoomPlatformerInput {
        let left = k.contains("left") || k.contains("a"), right = k.contains("right") || k.contains("d")
        return LoomPlatformerInput(move: (right ? 1 : 0) - (left ? 1 : 0), jump: k.contains("space") || k.contains("up") || k.contains("w"), down: k.contains("down") || k.contains("s"))
    }

    mutating func step(_ h: Float, held: LoomPlatformerInput, in world: P2World) {
        var input = input
        if keys {
            input.move = max(-1, min(1, input.move + held.move))
            input.jump = input.jump || held.jump
            input.down = input.down || held.down
        }
        let g = world.gravity.y * gravityScale
        var t = tuning
        t.jumpSpeed = (2 * max(g, 0) * jumpHeight).squareRoot()
        let start = world.position(body)
        state.position = start
        LoomPlatformer.step(&state, input: input, tuning: t, gravity: g, halfSize: halfSize, dt: h,
                            world: P2PlatformerWorld(world: world, body: body, category: category, mask: mask))
        let v = (state.position - start) / h
        world.setLinearVelocity(body, v)
        if v != .zero { world.wake(body) }
    }

    func record(in world: P2World, scale s: Float) -> Value {
        func r1(_ v: Float) -> Value { .double((Double(v) * 10).rounded() / 10) }
        let p = world.position(body) * s, v = state.velocity * s
        return .record(LoomRecord(pairs: [
            ("x", r1(p.x)), ("y", r1(p.y)), ("vx", r1(v.x)), ("vy", r1(v.y)), ("grounded", .bool(state.grounded)),
            ("state", .string(state.mode.name)), ("facing", .int(state.facing < 0 ? -1 : 1)), ("wall", .int(Int(state.wall))),
            ("coyote", .double((Double(state.coyote) * 1000).rounded() / 1000)),
        ]))
    }
}
