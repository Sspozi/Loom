import LoomCore
@testable import LoomUI
import XCTest

final class SpriteParticlesTests: XCTestCase {
    private func particles(_ options: LoomRecord, image: String = "", foreground: ColorRef? = nil) -> SpriteParticles {
        SpriteParticles(.record(options), image: image, foreground: foreground)
    }

    func testAnEmitterWithoutOptionsKeepsTheDefaults() {
        let plain = SpriteParticles(.null, image: "dot", foreground: .token("accent"))
        XCTAssertEqual(plain.texture, "dot")
        XCTAssertEqual(plain.textureSize, 8)
        XCTAssertEqual(plain.shownColors, [.token("accent")])
        XCTAssertFalse(plain.isAdditive)
        XCTAssertNil(plain.scales)
        let emission = plain.emission
        XCTAssertEqual([emission.birthRate, emission.lifetime, emission.speed, emission.scale], [10, 2, 40, 1])
        XCTAssertEqual(emission.angle, .pi / 2, accuracy: 1e-12)
        XCTAssertEqual([emission.lifetimeRange, emission.speedRange, emission.angleRange, emission.spin, emission.alphaSpeed], [0, 0, 0, 0, 0])
        XCTAssertEqual(emission.spread, .zero)
        XCTAssertEqual(emission.count, 0)
    }

    func testAnglesTurnToRadiansAndTheVerticalAxisFlips() {
        let emission = particles(["direction": .int(180), "emissionRange": .int(90), "spin": .int(-180), "spinRange": .int(360), "xAcceleration": .int(3),
                                  "yAcceleration": .int(5), "rangeX": .int(7), "rangeY": .int(9), "count": .int(12)]).emission
        XCTAssertEqual(emission.angle, -.pi, accuracy: 1e-12)
        XCTAssertEqual(emission.angleRange, .pi / 2, accuracy: 1e-12)
        XCTAssertEqual(emission.spin, -.pi, accuracy: 1e-12)
        XCTAssertEqual(emission.spinRange, 2 * .pi, accuracy: 1e-12)
        XCTAssertEqual(emission.acceleration, CGPoint(x: 3, y: -5))
        XCTAssertEqual(emission.spread, CGSize(width: 7, height: 9))
        XCTAssertEqual(emission.count, 12)
        XCTAssertEqual(particles(["count": .int(-4)]).emission.count, 0)
        XCTAssertEqual(particles(["count": .double(5e9)]).emission.count, 1_000_000)
    }

    func testColorsFallBackToTheTintAndAFileBringsItsOwn() {
        let tinted = particles(["color": .string("danger")], foreground: .token("text"))
        XCTAssertEqual(tinted.tint, .token("danger"))
        XCTAssertEqual(tinted.shownColors, [.token("danger")])
        XCTAssertTrue(tinted.ramp.isEmpty)
        let ramp = particles(["color": .string("danger"), "colors": .list([.string("accent"), .string("card")])])
        XCTAssertEqual(ramp.shownColors, [.token("accent"), .token("card")])
        let file = particles(["colors": .list([.string("accent")])], image: "Fire.sks")
        XCTAssertTrue(file.isFile)
        XCTAssertTrue(file.shownColors.isEmpty)
    }

    func testKeyframesAreSpreadEvenlyUnlessEachHasATime() throws {
        let options: LoomRecord = ["times": .list([.int(0), .double(0.2), .int(1)]), "scales": .list([.int(1), .null, .int(3)]), "alphas": .list([.int(1), .int(0)])]
        XCTAssertEqual(particles(options).scales, SpriteTrack(values: [1, 0, 3], times: [0, 0.2, 1]))
        XCTAssertEqual(particles(options).alphas, SpriteTrack(values: [1, 0], times: [0, 1]))
        XCTAssertEqual(particles(options).times(5), [0, 0.25, 0.5, 0.75, 1])
        XCTAssertEqual(SpriteTrack.times([], count: 1), [0])
        XCTAssertNil(particles(["scales": .int(2)]).scales)
    }

    func testLimitsLowerTheRateOfLongLivesAndTheCountOfUntrustedOnes() {
        let trusted = SpriteLimit(particles: 5000), untrusted = SpriteLimit(particles: 300)
        XCTAssertEqual(trusted.birthRate(20, lifetime: 2), 20)
        XCTAssertEqual(untrusted.birthRate(1000, lifetime: 3), 100, accuracy: 1e-9)
        XCTAssertEqual(untrusted.birthRate(60000, lifetime: 0), 30000, accuracy: 1e-6)
        XCTAssertEqual(trusted.count(0), 0)
        XCTAssertEqual(trusted.count(900_000), 900_000)
        XCTAssertEqual(untrusted.count(0), 30000)
        XCTAssertEqual(untrusted.count(20), 20)
        XCTAssertEqual(untrusted.count(900_000), 30000)
    }

    func testAnEmitterStandsUpsideDown() {
        XCTAssertEqual(particles(["x": .double(0.25)]).place.position(in: CGSize(width: 200, height: 80)), CGPoint(x: 50, y: 40))
        XCTAssertEqual(particles(["y": .double(0.25)]).place.position(in: CGSize(width: 200, height: 80)), CGPoint(x: 100, y: 60))
    }
}
