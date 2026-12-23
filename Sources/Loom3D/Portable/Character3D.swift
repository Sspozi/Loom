import Foundation
import LoomSIMD
import LoomCore
import Loom3DPhysics

struct P3Character {
    var radius: Float
    var halfHeight: Float
    var step: Float
    var slopeCos: Float
    var jumpSpeed: Float
    var gravityScale: Float
    var offset = F3.zero
    var walk = F3.zero
    var vy: Float = 0
    var pendingJump: Float = 0
    var grounded = false
    var ground: Int32 = -1
    var mask: UInt32 = .max
}

extension ScenePhysics {
    static let characterBit: UInt32 = 0x1000_0000
    static let characterSkin: Float = 0.02
    static let maxCharacters = 16

    func makeCharacter(half: F3, offset: F3, mask: UInt32, _ r: LoomRecord) -> P3Character {
        let radius = max(0.02, min(max(half.x, half.z), limits.maxExtent))
        let slope = ScenePhysics.float(r, "slope", 45, 0...89)
        return P3Character(radius: radius, halfHeight: max(0, min(half.y, limits.maxExtent) - radius),
                           step: ScenePhysics.float(r, "step", 0.3, 0...radius * 4),
                           slopeCos: cos(slope * .pi / 180),
                           jumpSpeed: ScenePhysics.float(r, "jump", 5, 0...100),
                           gravityScale: ScenePhysics.float(r, "gravityScale", 1, -100...100), offset: offset, mask: mask)
    }

    func walkCharacter(_ body: Int32, _ v: F3) {
        guard var c = characters[body] else { return }
        c.walk = F3(max(-100, min(100, v.x)), 0, max(-100, min(100, v.z)))
        characters[body] = c
        world.wake(body)
        kicked = true
    }

    func jumpCharacter(_ body: Int32, _ speed: Float?) {
        guard var c = characters[body] else { return }
        c.pendingJump = max(0, min(100, speed ?? c.jumpSpeed))
        characters[body] = c
        world.wake(body)
        kicked = true
    }

    func stepCharacters(_ h: Float) {
        for body in characters.keys.sorted() {
            guard var c = characters[body], world.isValid(body) else { continue }
            moveCharacter(body, &c, h)
            characters[body] = c
        }
    }

    func moveCharacter(_ body: Int32, _ c: inout P3Character, _ h: Float) {
        let shape = P3QueryShape.capsule(halfHeight: c.halfHeight, radius: c.radius)
        let mask = c.mask & ~ScenePhysics.characterBit
        let skin = ScenePhysics.characterSkin
        let offset = c.offset
        func cast(_ from: F3, _ d: F3) -> P3ShapeCastHit? {
            world.shapeCast(shape, from: P3Transform(p: from + offset), translation: d, mask: mask, ignoringSeparatingInitialHits: true, ignoring: body)
        }
        func advance(_ p: inout F3, _ d: F3, _ hit: P3ShapeCastHit) {
            let length = simd_length(d)
            guard length > 1e-9 else { return }
            p += d * max(0, hit.fraction - skin / length)
        }
        let start = world.transform(body).p
        var p = start
        var carry = F3.zero
        if c.grounded, c.ground >= 0, world.isValid(c.ground), world.bodyType(c.ground) != .static {
            carry = world.linearVelocity(c.ground)
        }
        if c.pendingJump > 0 && c.grounded {
            c.vy = c.pendingJump
            c.grounded = false
        }
        c.pendingJump = 0
        if c.grounded { c.vy = 0 } else { c.vy = max(-200, c.vy + world.def.gravity.y * c.gravityScale * h) }

        var d = F3(c.walk.x + carry.x, 0, c.walk.z + carry.z) * h
        for _ in 0..<3 {
            guard simd_length_squared(d) > 1e-12 else { break }
            guard let hit = cast(p, d) else { p += d; break }
            let walkable = hit.normal.y >= c.slopeCos
            if !walkable, c.grounded, c.step > 0, stepUp(&p, d, c, cast) { break }
            let before = p
            advance(&p, d, hit)
            var rest = d - (p - before)
            var n = hit.normal
            if !walkable {
                n.y = 0
                let l = simd_length(n)
                guard l > 1e-6 else { break }
                n /= l
            }
            let into = simd_dot(rest, n)
            if into < 0 { rest -= n * into }
            if !walkable { rest.y = 0 }
            d = rest
        }

        let lift = c.vy > 0 ? 0 : max(0, carry.y * h)
        let dy = (c.vy + carry.y) * h - lift
        if dy > 0 {
            let up = F3(0, dy, 0)
            if let hit = cast(p, up) { advance(&p, up, hit); c.vy = 0 } else { p += up }
            c.grounded = false
            c.ground = -1
        } else {
            let snap: Float = c.grounded ? c.step * 0.5 + skin : skin
            let down = F3(0, dy - snap - skin, 0)
            if let hit = cast(p, down), hit.normal.y >= c.slopeCos {
                advance(&p, down, hit)
                if hit.body == c.ground && lift > 0 {
                    let rise = F3(0, lift, 0)
                    if let roof = cast(p, rise) { advance(&p, rise, roof) } else { p += rise }
                }
                c.grounded = true
                c.ground = hit.body
                c.vy = 0
            } else {
                let fall = F3(0, dy, 0)
                if let hit = cast(p, fall) { advance(&p, fall, hit) } else { p += fall }
                c.grounded = false
                c.ground = -1
            }
        }
        let v = (p - start) / h
        if v != world.linearVelocity(body) { world.setLinearVelocity(body, v) }
        if simd_length_squared(v) > 0 { world.wake(body) }
    }

    func stepUp(_ p: inout F3, _ d: F3, _ c: P3Character, _ cast: (F3, F3) -> P3ShapeCastHit?) -> Bool {
        let skin = ScenePhysics.characterSkin
        let upMove = F3(0, c.step, 0)
        let lift = cast(p, upMove).map { max(0, $0.fraction * c.step - skin) } ?? c.step
        guard lift > skin else { return false }
        let raised = p + F3(0, lift, 0)
        var d = F3(d.x, 0, d.z)
        let length = simd_length(d)
        guard length > 1e-6 else { return false }
        d *= max(length, c.radius) / length
        var ahead = raised + d
        if let hit = cast(raised, d) {
            guard hit.fraction > 0.05 else { return false }
            ahead = raised + d * max(0, hit.fraction - skin / max(simd_length(d), 1e-9))
        }
        let down = F3(0, -(lift + skin), 0)
        guard let floor = cast(ahead, down), floor.normal.y >= c.slopeCos else { return false }
        p = ahead + down * max(0, floor.fraction - skin / (lift + skin))
        return true
    }
}
