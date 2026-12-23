@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class MediaDustTests: XCTestCase {
    func testMediaDustSurvivesAStyleUpdateOnALeaf() throws {
        let size = CGSize(width: 120, height: 80)
        let document = try LoomCompiler.compile("""
        state shown = false
        Rect().fill("#446688").frame(width: 120, height: 80).cornerRadius(12).clip()
            .particles(style: "spoiler", revealed: shown)
            .onTap { shown = true }
        """)
        let screen = try Screen(document: document, title: "", size: size, state: [:])
        screen.frame(size, scale: 1, time: 0)
        let point = CGPoint(x: 60, y: 40)
        let element = try XCTUnwrap(screen.hit(point) { $0.style.onTap != nil }).element
        let dust = try XCTUnwrap(screen.painter.particleOverlays[ObjectIdentifier(element)]?.dust)
        screen.down(point, button: 0, clicks: 1, modifiers: 0)
        screen.up(point, button: 0, clicks: 1, modifiers: 0)
        screen.frame(size, scale: 1, time: 1)
        XCTAssertTrue(screen.painter.particleOverlays[ObjectIdentifier(element)]?.dust === dust)
        XCTAssertTrue(dust.fading)
        screen.frame(size, scale: 1, time: 1.31)
        XCTAssertFalse(dust.fading)
    }

    func testModifierUsesTheEmitterWithoutReplacingTheHostImage() throws {
        for view in ["Rect().fill(\"#222222\")", "Image(\"photo\")"] {
            let size = CGSize(width: 120, height: 80)
            let document = try LoomCompiler.compile("""
            \(view).frame(width: 120, height: 80)
                .particles(birthRate: 60, lifetime: 1, velocity: 40, emissionRange: 180, color: "#ffcc00", size: 6)
            """)
            let screen = try Screen(document: document, title: "", size: size, state: [:])
            screen.frame(size, scale: 1, time: 0)
            let particles = try XCTUnwrap(screen.painter.particleOverlays.values.first?.particles)
            XCTAssertEqual(particles.names, [""])
            XCTAssertEqual(particles.sides, [6])
            XCTAssertEqual(particles.sparks.first?.x, 60)
            XCTAssertEqual(particles.sparks.first?.y, 40)
            screen.frame(size, scale: 1, time: 0.5)
            XCTAssertEqual(particles.sparks.count, 31)
        }
    }

    func testInitialRevealAndReversal() {
        let dust = MediaDust()
        XCTAssertEqual(dust.update(revealed: true, at: 0), 0)
        XCTAssertFalse(dust.fading)
        XCTAssertEqual(dust.update(revealed: false, at: 1), 0)
        XCTAssertEqual(dust.update(revealed: true, at: 1.2), 0.5, accuracy: 1e-6)
        XCTAssertEqual(dust.update(revealed: true, at: 1.35), 0.25, accuracy: 1e-6)
        XCTAssertEqual(dust.update(revealed: true, at: 1.51), 0)
        XCTAssertFalse(dust.fading)
        XCTAssertEqual(dust.update(revealed: false, at: 2), 0)
        XCTAssertEqual(dust.update(revealed: false, at: 2.41), 1)
    }

    func testMovingDustUsesTheMarginAndSkipsRoundedHoles() {
        let bounds = CGRect(x: 0, y: 0, width: 120, height: 80)
        let hole = MediaDust.Hole(rect: bounds, radii: Radii(20))
        XCTAssertFalse(hole.contains(CGPoint(x: 1, y: 1)))
        XCTAssertTrue(hole.contains(CGPoint(x: 60, y: 40)))
        func sample(_ time: Double, _ stationary: Bool, _ limit: Int?, _ holes: [MediaDust.Hole]) -> [CGRect] {
            var result: [CGRect] = []
            MediaDust().draw(bounds, stationary: stationary, time: time, limit: limit, holes: holes) { x, y, side, _ in
                let rect = CGRect(x: x, y: y, width: side, height: side)
                if MediaDust.area(bounds, stationary: stationary).contains(rect) { result.append(rect) }
            }
            return result
        }
        let all = sample(1, false, nil, [])
        XCTAssertFalse(all.isEmpty)
        XCTAssertEqual(all, sample(1, false, nil, []))
        XCTAssertNotEqual(all, sample(1.1, false, nil, []))
        XCTAssertTrue(all.contains { !bounds.contains($0) })
        XCTAssertTrue(all.allSatisfy { bounds.insetBy(dx: -20, dy: -20).contains($0) })
        XCTAssertEqual(sample(1, false, nil, [hole]), all.filter { !hole.contains(CGPoint(x: $0.midX, y: $0.midY)) })
        XCTAssertLessThanOrEqual(sample(1, false, 300, []).count, 300)
        XCTAssertTrue(sample(1, true, nil, []).allSatisfy { bounds.contains($0) })
    }
}
