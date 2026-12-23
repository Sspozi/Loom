import XCTest
import Foundation
import LoomSIMD
@testable import LoomGame

struct BoxWorld: LoomPlatformerWorld {
    struct Box {
        var lo: SIMD2<Float>
        var hi: SIMD2<Float>
        var oneWay = false
        var velocity = SIMD2<Float>(0, 0)
    }

    var boxes: [Box]

    func cast(halfSize: SIMD2<Float>, from: SIMD2<Float>, by d: SIMD2<Float>, oneWay: Bool) -> LoomCastHit? {
        var best: LoomCastHit?
        for (i, b) in boxes.enumerated() {
            if b.oneWay && !oneWay { continue }
            let lo = b.lo - halfSize, hi = b.hi - (-halfSize)
            let inside = from.x > lo.x && from.x < hi.x && from.y > lo.y && from.y < hi.y
            if inside { if b.oneWay { continue } else { return LoomCastHit(fraction: 0, normal: simd_normalize(-d), body: Int32(i)) } }
            var tEnter: Float = -.infinity, tExit: Float = .infinity
            var normal = SIMD2<Float>(0, 0)
            var miss = false
            for axis in 0..<2 {
                if abs(d[axis]) < 1e-12 {
                    if from[axis] <= lo[axis] || from[axis] >= hi[axis] { miss = true }
                    continue
                }
                var t1 = (lo[axis] - from[axis]) / d[axis], t2 = (hi[axis] - from[axis]) / d[axis]
                var n = SIMD2<Float>(0, 0)
                n[axis] = -1
                if t1 > t2 { swap(&t1, &t2); n[axis] = 1 }
                if t1 > tEnter { tEnter = t1; normal = n }
                tExit = min(tExit, t2)
            }
            if miss || tEnter > tExit || tEnter < 0 || tEnter > 1 { continue }
            if b.oneWay && normal.y > -0.5 { continue }
            if best == nil || tEnter < best!.fraction {
                best = LoomCastHit(fraction: tEnter, normal: normal, body: Int32(i), velocity: b.velocity, oneWay: b.oneWay)
            }
        }
        return best
    }
}

final class CoreTests: XCTestCase {
    func testPixelArtParserPreservesWhitespaceAndUnicodeGraphemes() throws {
        let palette: [(key: Character, rgba: UInt32)] = [("a", 0x112233FF), ("b", 0x667788FF), ("K", 0xCCDD00FF)]
        let ascii = try LoomPixelArt.parse("a\tb \r\n.\u{000B}a", width: 2, height: 2, palette: palette)
        XCTAssertEqual(ascii.indices, [1, 2, 0, 1])
        XCTAssertEqual(ascii.palette, [0, 0x112233FF, 0x667788FF, 0xCCDD00FF])

        let unicode = try LoomPixelArt.parse("K\u{2003}a", width: 2, height: 1, palette: palette)
        XCTAssertEqual(unicode.indices, [3, 1])
        let combined = try LoomPixelArt.parse("e\u{301}", width: 1, height: 1, palette: [("é", 0xABCDEF80)])
        XCTAssertEqual(combined.indices, [1])

        XCTAssertThrowsError(try LoomPixelArt.parse("a?\u{301}", width: 2, height: 1, palette: palette)) {
            XCTAssertEqual($0 as? LoomPixelArtError, LoomPixelArtError("pixels data uses \"?\u{301}\", which is not in the palette"))
        }
    }

    func testPixelArtMixedRunsAndSinglePixels() {
        XCTAssertEqual(LoomPixelArt.decode("A1B2CBA", width: 3, height: 2, colors: 3), [0, 1, 2, 2, 1, 0])
        XCTAssertNil(LoomPixelArt.decode("A1B2CBD", width: 3, height: 2, colors: 3))
        XCTAssertNil(LoomPixelArt.decode("A1B2CBAA", width: 3, height: 2, colors: 3))
        XCTAssertNil(LoomPixelArt.decode("0A", width: 1, height: 1, colors: 2))
        XCTAssertNil(LoomPixelArt.decode("00A", width: 1, height: 1, colors: 2))
        XCTAssertNil(LoomPixelArt.decode("A0", width: 1, height: 1, colors: 2))
        XCTAssertNil(LoomPixelArt.decode("2A00", width: 2, height: 1, colors: 2))
    }

    func testPixelArtPremultipliesPaletteChannelsIndependently() {
        let art = LoomPixelArt(width: 4, height: 2,
                               palette: [0xFFFFFFFF, 0xFE010580, 0xFA8040FF, 0xABCDEF00],
                               indices: [1, 0, 2, 1, 3, 5, 2, 0])
        XCTAssertEqual(art.premultipliedRGBA(), [
            127, 0, 2, 128, 0, 0, 0, 0, 250, 128, 64, 255, 127, 0, 2, 128,
            0, 0, 0, 0, 0, 0, 0, 0, 250, 128, 64, 255, 0, 0, 0, 0,
        ])
    }

    func run(_ clock: inout LoomFixedClock, frameHz: Double, seconds: Double) -> [Int] {
        var out: [Int] = []
        for _ in 0..<Int((seconds * frameHz).rounded()) { out.append(clock.advance(1 / frameHz)) }
        return out
    }

    func testFixedClockStepsTheSameAt60And120Hz() {
        var a = LoomFixedClock(hz: 120), b = LoomFixedClock(hz: 120)
        let sixty = run(&a, frameHz: 60, seconds: 3)
        let oneTwenty = run(&b, frameHz: 120, seconds: 3)
        XCTAssertEqual(a.steps, 360)
        XCTAssertEqual(b.steps, 360)
        XCTAssertTrue(sixty.allSatisfy { $0 == 2 })
        XCTAssertTrue(oneTwenty.allSatisfy { $0 == 1 })
        XCTAssertEqual(a.alpha, 0)
        for hz in [30.0, 75, 90, 144, 165, 240] {
            var c = LoomFixedClock(hz: 120, maxSteps: 8)
            _ = run(&c, frameHz: hz, seconds: 10)
            XCTAssertEqual(c.steps, 1200, "\(hz) Hz")
        }
    }

    func testFixedClockPauseTimeScaleAndDroppedSteps() {
        var c = LoomFixedClock(hz: 60)
        c.paused = true
        XCTAssertEqual(c.advance(1), 0)
        c.paused = false
        c.setTimeScale(0.25)
        _ = run(&c, frameHz: 60, seconds: 4)
        XCTAssertEqual(c.steps, 60)
        c.setTimeScale(.nan)
        XCTAssertEqual(c.timeScale, 1)
        c.setTimeScale(100)
        XCTAssertEqual(c.timeScale, LoomFixedClock.maxTimeScale)
        c.setTimeScale(1)
        let before = c.steps
        XCTAssertEqual(c.advance(10), 4)
        XCTAssertEqual(c.steps - before, 4)
        XCTAssertGreaterThan(c.dropped, 0)
        XCTAssertEqual(LoomFixedClock.ticksEvery(hz: 120, tickHz: 60), 2)
        XCTAssertEqual(LoomFixedClock.ticksEvery(hz: 120, tickHz: 15), 8)
        XCTAssertEqual(LoomFixedClock.ticksEvery(hz: 120, tickHz: 50), 3)
    }

    func testFixedClockInterpolationAlpha() {
        var c = LoomFixedClock(hz: 60)
        XCTAssertEqual(c.advance(1 / 120), 0)
        XCTAssertEqual(c.alpha, 0.5, accuracy: 1e-6)
        XCTAssertEqual(c.advance(1 / 120), 1)
        XCTAssertEqual(c.alpha, 0, accuracy: 1e-6)
    }

    func testFixedClockResetClearsTimeFromEarlierStepRates() {
        var clock = LoomFixedClock(hz: 120)
        XCTAssertEqual(clock.advance(1 / 60), 2)
        clock.setHz(60)
        XCTAssertEqual(clock.advance(1 / 60), 1)
        XCTAssertEqual(clock.time, 1 / 30, accuracy: 1e-12)

        clock.reset()
        XCTAssertEqual(clock.time, 0)
        XCTAssertEqual(clock.steps, 0)
        XCTAssertEqual(clock.advance(1 / 60), 1)
        XCTAssertEqual(clock.time, 1 / 60, accuracy: 1e-12)
    }

    func testCameraSettlesAtDistantWorldCoordinates() {
        var rig = LoomCameraRig()
        rig.reset(to: SIMD3(9800, 0, 0))
        let target = SIMD3<Float>(10000, 0, 0)
        rig.step(target: target, velocity: .zero, dt: 1 / 120)
        XCTAssertLessThan(rig.position.x, target.x)
        XCTAssertFalse(rig.settled)
        for _ in 0..<600 { rig.step(target: target, velocity: .zero, dt: 1 / 120) }
        XCTAssertEqual(rig.position, target)
        XCTAssertTrue(rig.settled)
    }

    func testCameraIsNotSettledWhileTheLastShakeIsStillDrawn() {
        var rig = LoomCameraRig()
        rig.smoothing = 0
        rig.seed(7)
        rig.reset(to: .zero)
        rig.shake(1)
        while rig.trauma > 0 { rig.step(target: .zero, velocity: .zero, dt: 1 / 60) }
        XCTAssertNotEqual(rig.interpolated(0.5), .zero)
        XCTAssertFalse(rig.settled)
        rig.step(target: .zero, velocity: .zero, dt: 1 / 60)
        XCTAssertEqual(rig.interpolated(0.5), .zero)
        XCTAssertTrue(rig.settled)
    }

    func testCameraResetClearsActiveShakeTrauma() {
        var rig = LoomCameraRig()
        rig.smoothing = 0
        rig.seed(7)
        rig.reset(to: .zero)
        rig.shake(0.9)
        rig.step(target: .zero, velocity: .zero, dt: 1 / 60)
        XCTAssertGreaterThan(rig.trauma, 0)

        let spawn = SIMD3<Float>(100, 50, 0)
        rig.reset(to: spawn)
        XCTAssertEqual(rig.trauma, 0)
        XCTAssertEqual(rig.shakeOffset, .zero)
        XCTAssertTrue(rig.settled)

        rig.step(target: spawn, velocity: .zero, dt: 1 / 60)
        XCTAssertEqual(rig.shakeOffset, .zero)
        XCTAssertEqual(rig.interpolated(0.5), spawn)
    }

    func testCameraDeadZoneBoundsLookAheadAndShake() {
        var cam = LoomCameraRig()
        cam.smoothing = 0
        cam.deadZone = SIMD3(100, 60, 0)
        cam.reset(to: SIMD3(200, 100, 0))
        cam.step(target: SIMD3(240, 120, 0), velocity: .zero, dt: 1 / 60)
        XCTAssertEqual(cam.position, SIMD3(200, 100, 0))
        cam.step(target: SIMD3(300, 100, 0), velocity: .zero, dt: 1 / 60)
        XCTAssertEqual(cam.position.x, 250, accuracy: 1e-4)
        cam.boundsMin = SIMD3(0, 0, 0)
        cam.boundsMax = SIMD3(1000, 300, 0)
        cam.viewHalf = SIMD3(200, 150, 0)
        cam.step(target: SIMD3(2000, -500, 0), velocity: .zero, dt: 1 / 60)
        XCTAssertEqual(cam.position.x, 800, accuracy: 1e-4)
        XCTAssertEqual(cam.position.y, 150, accuracy: 1e-4)
        cam.viewHalf = SIMD3(800, 150, 0)
        cam.step(target: SIMD3(0, 0, 0), velocity: .zero, dt: 1 / 60)
        XCTAssertEqual(cam.position.x, 500, accuracy: 1e-4)

        var look = LoomCameraRig()
        look.smoothing = 0
        look.lookAhead = SIMD3(0.5, 0, 0)
        look.lookAheadSmoothing = 0
        look.reset(to: .zero)
        look.step(target: .zero, velocity: SIMD3(100, 0, 0), dt: 1 / 60)
        XCTAssertEqual(look.position.x, 50, accuracy: 1e-4)

        var smooth = LoomCameraRig()
        smooth.smoothing = 0.2
        smooth.reset(to: .zero)
        for _ in 0..<12 { smooth.step(target: SIMD3(100, 0, 0), velocity: .zero, dt: 1 / 60) }
        var twice = LoomCameraRig()
        twice.smoothing = 0.2
        twice.reset(to: .zero)
        for _ in 0..<24 { twice.step(target: SIMD3(100, 0, 0), velocity: .zero, dt: 1 / 120) }
        XCTAssertEqual(smooth.position.x, twice.position.x, accuracy: 1e-3)
        XCTAssertEqual(smooth.position.x, 100 * (1 - exp(-1)), accuracy: 0.01)

        var shaky = LoomCameraRig()
        shaky.smoothing = 0
        shaky.seed(7)
        shaky.reset(to: .zero)
        shaky.shake(1)
        var peak: Float = 0
        for _ in 0..<120 {
            shaky.step(target: .zero, velocity: .zero, dt: 1 / 60)
            peak = max(peak, simd_length(shaky.shakeOffset))
            XCTAssertLessThanOrEqual(abs(shaky.shakeOffset.x), 8.001)
        }
        XCTAssertGreaterThan(peak, 2)
        XCTAssertEqual(shaky.trauma, 0)
        XCTAssertEqual(shaky.shakeOffset, .zero)
        shaky.step(target: .zero, velocity: .zero, dt: 1 / 60)
        XCTAssertTrue(shaky.settled)
        let mid = shaky.interpolated(0.5)
        XCTAssertEqual(mid, .zero)
    }

    func testPixelColorRefusesASignInPlaceOfAHexDigit() {
        XCTAssertNil(LoomPixelArt.color("#+fffff"))
        XCTAssertNil(LoomPixelArt.color("+fffffff"))
        XCTAssertEqual(LoomPixelArt.color("#fff"), 0xFFFF_FFFF)
    }

    func sheet() -> LoomSpriteSheet {
        LoomSpriteSheet(image: "hero", frameWidth: 16, frameHeight: 16, columns: 4, margin: 1, spacing: 2, clips: [
            LoomSpriteClip(name: "idle", frames: [0, 1], fps: 2),
            LoomSpriteClip(name: "run", frames: [4, 5, 6, 7], fps: 10, events: [LoomSpriteEvent(frame: 1, name: "step"), LoomSpriteEvent(frame: 3, name: "step")]),
            LoomSpriteClip(name: "land", frames: [8, 9], fps: 10, loop: false, next: "idle"),
            LoomSpriteClip(name: "die", frames: [10, 11], fps: 10, loop: false),
        ])
    }

    func testSpriteAdvanceAcrossMultipleLoopsAtExactBoundary() {
        let s = sheet()
        var run = LoomSpriteAnimator(clip: 1)
        var events: [String] = []
        run.advance(1.4, sheet: s, event: { _, name in events.append(name) }, ended: { _ in })
        XCTAssertEqual(run.frame(in: s), 6)
        XCTAssertEqual(run.time, 0)
        XCTAssertEqual(events, Array(repeating: "step", count: 7))
        var land = LoomSpriteAnimator(clip: 2)
        land.advance(0.75, sheet: s, event: { _, _ in }, ended: { _ in })
        XCTAssertEqual(land.clip, 0)
        XCTAssertEqual(land.index, 1)
        XCTAssertEqual(land.time, 0.05, accuracy: 1e-12)
    }

    func testSpriteAdvanceMatchesSeekAtFrameBoundary() {
        let s = sheet()
        var reference = LoomSpriteAnimator(clip: 1)
        reference.seek(0.3, sheet: s)
        var run = LoomSpriteAnimator(clip: 1)
        var events: [String] = []
        run.advance(0.3, sheet: s, event: { _, name in events.append(name) }, ended: { _ in })
        XCTAssertEqual(run.frame(in: s), reference.frame(in: s))
        XCTAssertEqual(events, ["step", "step"])
        run.advance(0.09999, sheet: s, event: { _, _ in }, ended: { _ in })
        XCTAssertEqual(run.frame(in: s), 7)
    }

    func testSpriteSeekKeepsTheCurrentFrameForItsFullDuration() {
        let s = sheet()
        var run = LoomSpriteAnimator(clip: 1)
        run.seek(0.3, sheet: s)
        XCTAssertEqual(run.frame(in: s), 7)
        run.advance(0.05, sheet: s, event: { _, _ in }, ended: { _ in })
        XCTAssertEqual(run.frame(in: s), 7)
        var land = LoomSpriteAnimator(clip: 2)
        land.seek(0.15, sheet: s)
        XCTAssertFalse(land.finished)
        var ended: [Int] = []
        land.advance(0.06, sheet: s, event: { _, _ in }, ended: { ended.append($0) })
        XCTAssertEqual(ended, [2])
        XCTAssertEqual(land.clip, 0)
        var die = LoomSpriteAnimator(clip: 3)
        die.seek(0.2, sheet: s)
        XCTAssertTrue(die.finished)
        XCTAssertEqual(die.frame(in: s), 11)
    }

    func testSpriteClipsEventsAndStateSwitching() {
        let s = sheet()
        XCTAssertEqual(s.sourceRect(frame: 5).x, 1 + 18)
        XCTAssertEqual(s.sourceRect(frame: 5).y, 1 + 18)
        var a = LoomSpriteAnimator()
        var events: [String] = []
        var ends: [Int] = []
        a.play(1)
        XCTAssertEqual(a.frame(in: s), 4)
        for _ in 0..<40 { a.advance(1 / 120, sheet: s, event: { _, n in events.append(n) }, ended: { ends.append($0) }) }
        XCTAssertEqual(a.frame(in: s), 7)
        XCTAssertEqual(events, ["step", "step"])
        a.advance(0.1, sheet: s, event: { _, n in events.append(n) }, ended: { ends.append($0) })
        XCTAssertEqual(a.frame(in: s), 4)
        a.play(2)
        a.advance(0.25, sheet: s, event: { _, _ in }, ended: { ends.append($0) })
        XCTAssertEqual(ends, [2])
        XCTAssertEqual(a.clip, 0)
        a.play(3)
        a.advance(1, sheet: s, event: { _, _ in }, ended: { ends.append($0) })
        XCTAssertTrue(a.finished)
        XCTAssertEqual(a.frame(in: s), 11)
        XCTAssertFalse(a.advance(1, sheet: s, event: { _, _ in }, ended: { _ in }))
        a.play(3)
        XCTAssertTrue(a.finished)
        a.play(3, restart: true)
        XCTAssertFalse(a.finished)
        var b = LoomSpriteAnimator(clip: 1)
        b.speed = 2
        b.advance(0.1, sheet: s, event: { _, _ in }, ended: { _ in })
        XCTAssertEqual(b.frame(in: s), 6)
        b.seek(0.35, sheet: s)
        XCTAssertEqual(b.frame(in: s), 7)
        var at60 = LoomSpriteAnimator(clip: 1), at120 = LoomSpriteAnimator(clip: 1)
        for _ in 0..<61 { at60.advance(1 / 60, sheet: s, event: { _, _ in }, ended: { _ in }) }
        for _ in 0..<122 { at120.advance(1 / 120, sheet: s, event: { _, _ in }, ended: { _ in }) }
        XCTAssertEqual(at60.frame(in: s), at120.frame(in: s))
    }

    func level() -> BoxWorld {
        BoxWorld(boxes: [
            .init(lo: SIMD2(-50, 10), hi: SIMD2(50, 12)),
            .init(lo: SIMD2(5, 7.5), hi: SIMD2(8, 7.8), oneWay: true),
            .init(lo: SIMD2(12, 0), hi: SIMD2(13, 10)),
            .init(lo: SIMD2(-20, -2), hi: SIMD2(-18, 10)),
        ])
    }

    func simulate(_ world: BoxWorld, _ s: inout LoomPlatformerState, _ input: (Int) -> LoomPlatformerInput, steps: Int, hz: Float = 120, tuning: LoomPlatformerTuning = LoomPlatformerTuning(), trace: ((LoomPlatformerState) -> Void)? = nil) {
        for i in 0..<steps {
            LoomPlatformer.step(&s, input: input(i), tuning: tuning, gravity: 30, halfSize: SIMD2(0.4, 0.5), dt: 1 / hz, world: world)
            trace?(s)
        }
    }

    func groundChanges(_ world: BoxWorld, _ s: inout LoomPlatformerState, _ input: (Int) -> LoomPlatformerInput, steps: Int, hz: Float, tuning: LoomPlatformerTuning = LoomPlatformerTuning()) -> [String] {
        var changes: [String] = []
        var wasGrounded = s.grounded
        simulate(world, &s, input, steps: steps, hz: hz, tuning: tuning) {
            if $0.landed { changes.append("land") }
            if wasGrounded && !$0.grounded { changes.append("fall") }
            wasGrounded = $0.grounded
        }
        return changes
    }

    func testGroundJumpDoesNotRequireGracePeriods() {
        let w = level()
        for (coyote, buffer): (Float, Float) in [(0, 0), (0, 0.1), (0.1, 0)] {
            var tuning = LoomPlatformerTuning()
            tuning.coyoteTime = coyote
            tuning.jumpBuffer = buffer
            tuning.airJumps = 1
            var state = LoomPlatformerState(position: SIMD2(0, 5))
            simulate(w, &state, { _ in LoomPlatformerInput() }, steps: 120, tuning: tuning)
            XCTAssertTrue(state.grounded)
            simulate(w, &state, { _ in LoomPlatformerInput(jump: true) }, steps: 1, tuning: tuning)
            XCTAssertTrue(state.jumped)
            XCTAssertLessThan(state.velocity.y, 0)
            XCTAssertEqual(state.airJumps, 1)
            simulate(w, &state, { _ in LoomPlatformerInput(jump: true) }, steps: 1, tuning: tuning)
            XCTAssertFalse(state.jumped)
        }
    }

    func testPlatformerLandsRunsAndStopsAtWalls() {
        let w = level()
        var s = LoomPlatformerState(position: SIMD2(0, 5))
        var landed = 0
        simulate(w, &s, { _ in LoomPlatformerInput() }, steps: 120) { if $0.landed { landed += 1 } }
        XCTAssertTrue(s.grounded)
        XCTAssertEqual(landed, 1)
        XCTAssertEqual(s.position.y, 9.5 - 0.01, accuracy: 0.002)
        XCTAssertEqual(s.mode, .idle)
        simulate(w, &s, { _ in LoomPlatformerInput(move: 1) }, steps: 360)
        XCTAssertEqual(s.position.x, 12 - 0.4 - 0.01, accuracy: 0.01)
        XCTAssertEqual(s.wall, 1)
        XCTAssertEqual(s.velocity.x, 0)
        XCTAssertTrue(s.grounded)
    }

    func testVariableJumpHeightCoyoteTimeAndJumpBuffer() {
        let w = level()
        func apex(holdSteps: Int) -> Float {
            var s = LoomPlatformerState(position: SIMD2(-10, 9.49))
            simulate(w, &s, { _ in LoomPlatformerInput() }, steps: 5)
            var top = s.position.y
            simulate(w, &s, { i in LoomPlatformerInput(jump: i < holdSteps) }, steps: 240) { top = min(top, $0.position.y) }
            return 9.49 - top
        }
        let tap = apex(holdSteps: 2), hold = apex(holdSteps: 200)
        let t = LoomPlatformerTuning()
        XCTAssertEqual(hold, t.jumpSpeed * t.jumpSpeed / (2 * 30), accuracy: 0.15)
        XCTAssertLessThan(tap, hold * 0.6)
        XCTAssertGreaterThan(tap, 0.3)

        var buffered = LoomPlatformerState(position: SIMD2(-10, 7))
        var jumpedAt = -1
        simulate(w, &buffered, { i in LoomPlatformerInput(jump: i < 400) }, steps: 400) { st in if st.jumped && jumpedAt < 0 { jumpedAt = 1 } }
        XCTAssertEqual(jumpedAt, -1, "a held jump from before landing is not a fresh press")
        var late = LoomPlatformerState(position: SIMD2(-10, 9.0))
        var jumps = 0
        simulate(w, &late, { i in LoomPlatformerInput(jump: i == 3) }, steps: 30) { if $0.jumped { jumps += 1 } }
        XCTAssertEqual(jumps, 1, "a press shortly before landing is buffered")

        var probe = LoomPlatformerState(position: SIMD2(49.0, 9.49))
        var leftAt = -1
        var step = 0
        simulate(w, &probe, { _ in LoomPlatformerInput(move: 1) }, steps: 200) { st in
            step += 1
            if !st.grounded && leftAt < 0 { leftAt = step }
        }
        XCTAssertGreaterThan(leftAt, 0)
        var noCoyote = LoomPlatformerTuning()
        noCoyote.coyoteTime = 0
        var withCoyote = 0, without = 0
        var b = LoomPlatformerState(position: SIMD2(49.0, 9.49))
        simulate(w, &b, { i in LoomPlatformerInput(move: 1, jump: i == leftAt + 4) }, steps: leftAt + 8) { if $0.jumped { withCoyote += 1 } }
        var c = LoomPlatformerState(position: SIMD2(49.0, 9.49))
        simulate(w, &c, { i in LoomPlatformerInput(move: 1, jump: i == leftAt + 4) }, steps: leftAt + 8, tuning: noCoyote) { if $0.jumped { without += 1 } }
        XCTAssertEqual(withCoyote, 1)
        XCTAssertEqual(without, 0)
    }

    func testEachDropLandsOnTheNextFloor() {
        let floors: [Float] = [6, 6.16, 6.5, 7.2, 8]
        let w = BoxWorld(boxes: floors.map { .init(lo: SIMD2(-50, $0), hi: SIMD2(50, $0 + 0.04), oneWay: $0 < 8) })
        for (move, hz): (Float, Float) in [(0, 30), (0, 60), (0, 120), (0, 240), (1, 60), (1, 120)] {
            var s = LoomPlatformerState(position: SIMD2(0, 5.2))
            simulate(w, &s, { _ in LoomPlatformerInput(move: move) }, steps: Int(hz / 2), hz: hz)
            for floor in 1..<floors.count {
                simulate(w, &s, { i in LoomPlatformerInput(move: move, jump: i == 0, down: true) }, steps: Int(hz / 2), hz: hz)
                XCTAssertEqual(s.groundBody, Int32(floor), "move \(move) at \(hz) Hz")
            }
        }
    }

    func testDropFromAMovingPlatformLandsBelowIt() {
        func groundsTouched(_ boxes: [BoxWorld.Box], movingFirstBy speed: Float) -> [Int32] {
            var w = BoxWorld(boxes: boxes)
            var s = LoomPlatformerState(position: SIMD2(0, 5.49))
            var grounds: [Int32] = []
            for i in 0..<90 {
                simulate(w, &s, { _ in LoomPlatformerInput(jump: i == 12, down: true) }, steps: 1)
                if s.grounded && grounds.last != s.groundBody { grounds.append(s.groundBody) }
                w.boxes[0].lo.y += speed / 120
                w.boxes[0].hi.y += speed / 120
            }
            return grounds
        }
        let below = BoxWorld.Box(lo: SIMD2(-5, 6.9), hi: SIMD2(5, 7), oneWay: true)
        let floor = BoxWorld.Box(lo: SIMD2(-5, 10), hi: SIMD2(5, 12))
        for speed: Float in [-2, 0.5, 2] {
            let lift = BoxWorld.Box(lo: SIMD2(-5, 6), hi: SIMD2(5, 6.1), oneWay: true, velocity: SIMD2(0, speed))
            XCTAssertEqual(groundsTouched([lift, below, floor], movingFirstBy: speed), [0, 1], "speed \(speed)")
        }
        let withoutVelocity = BoxWorld.Box(lo: SIMD2(-5, 6), hi: SIMD2(5, 6.1), oneWay: true)
        XCTAssertEqual(groundsTouched([withoutVelocity, floor], movingFirstBy: 1), [0, 1])
    }

    func testOneWayPlatformsPassUpwardLandAndDropThrough() {
        let w = level()
        var s = LoomPlatformerState(position: SIMD2(6.5, 9.49))
        simulate(w, &s, { _ in LoomPlatformerInput() }, steps: 3)
        var maxUp: Float = 10
        simulate(w, &s, { i in LoomPlatformerInput(jump: i < 60) }, steps: 240) { maxUp = min(maxUp, $0.position.y) }
        XCTAssertLessThan(maxUp, 6.9)
        XCTAssertTrue(s.grounded)
        XCTAssertTrue(s.groundOneWay)
        XCTAssertEqual(s.position.y, 7.5 - 0.5 - 0.01, accuracy: 0.01)
        simulate(w, &s, { i in LoomPlatformerInput(jump: i == 2, down: true) }, steps: 120)
        XCTAssertTrue(s.grounded)
        XCTAssertFalse(s.groundOneWay)
        XCTAssertEqual(s.position.y, 9.49, accuracy: 0.01)
    }

    func testCharacterStandsStillWithoutSnapping() {
        var tuning = LoomPlatformerTuning()
        tuning.snap = 0
        for (skin, hz): (Float, Float) in [(0.01, 60), (0.01, 120), (0, 60), (0, 120)] {
            tuning.skin = skin
            for height in stride(from: Float(5), to: 6, by: 0.1) {
                var s = LoomPlatformerState(position: SIMD2(0, height))
                let changes = groundChanges(level(), &s, { _ in LoomPlatformerInput() }, steps: 180, hz: hz, tuning: tuning)
                XCTAssertEqual(changes, ["land"], "skin \(skin) at \(hz) Hz from \(height)")
            }
        }
    }

    func testStepsAsHighAsSnapAreWalkedDown() {
        var tuning = LoomPlatformerTuning()
        for (snap, hz): (Float, Float) in [(0.16, 60), (0.16, 120), (0.25, 60), (0.25, 120)] {
            tuning.snap = snap
            let stairs = BoxWorld(boxes: (0..<20).map { i in
                .init(lo: SIMD2(Float(i) * 2, 3 + Float(i) * snap), hi: SIMD2(Float(i) * 2 + 2, 20))
            })
            var s = LoomPlatformerState(position: SIMD2(1, 2.4))
            let changes = groundChanges(stairs, &s, { _ in LoomPlatformerInput(move: 1) }, steps: Int(hz) * 5, hz: hz, tuning: tuning)
            XCTAssertEqual(changes, ["land"], "snap \(snap) at \(hz) Hz")
            XCTAssertGreaterThan(s.position.x, 25)
        }
    }

    func testDropThroughLandsOnceOnTheFloorBelow() {
        let w = BoxWorld(boxes: [
            .init(lo: SIMD2(-50, 10), hi: SIMD2(0.2, 12)),
            .init(lo: SIMD2(0.2, 10.2), hi: SIMD2(50, 12)),
            .init(lo: SIMD2(-5, 9.4), hi: SIMD2(5, 9.5), oneWay: true),
        ])
        for (move, hz): (Float, Float) in [(0, 60), (0, 120), (1, 60), (1, 120)] {
            var s = LoomPlatformerState(position: SIMD2(0, 8.5))
            simulate(w, &s, { _ in LoomPlatformerInput() }, steps: 60, hz: hz)
            XCTAssertTrue(s.groundOneWay)
            let changes = groundChanges(w, &s, { i in LoomPlatformerInput(move: move, jump: i == 0, down: true) }, steps: 60, hz: hz)
            XCTAssertEqual(changes, ["fall", "land"], "move \(move) at \(hz) Hz")
            XCTAssertFalse(s.groundOneWay)
        }
    }

    func testMovingPlatformCarriesAndResultsMatchAcrossRates() {
        var w = level()
        w.boxes[0].velocity = SIMD2(2, 0)
        var s = LoomPlatformerState(position: SIMD2(0, 9.49))
        simulate(w, &s, { _ in LoomPlatformerInput() }, steps: 120)
        XCTAssertEqual(s.position.x, 2, accuracy: 0.05)

        var a = LoomPlatformerState(position: SIMD2(-5, 3)), b = a
        let script: (Int) -> LoomPlatformerInput = { i in LoomPlatformerInput(move: i % 90 < 50 ? 1 : -0.5, jump: i % 70 < 20) }
        simulate(level(), &a, script, steps: 600)
        simulate(level(), &b, script, steps: 600)
        XCTAssertEqual(a, b)
    }
}
