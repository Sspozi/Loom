import AppKit
import XCTest
@testable import LoomUI

final class MediaDustLayerTests: XCTestCase {
    private func makeDust() -> LoomMediaDustLayer {
        let dust = LoomMediaDustLayer(mode: .moving)
        dust.layout(in: CGRect(x: 0, y: 0, width: 120, height: 80), particles: nil)
        return dust
    }

    private func isPlaying(_ dust: LoomMediaDustLayer) -> Bool {
        dust.speed != 0
    }

    private func finishCurrentFade() {
        let finished = expectation(description: "Current reveal timer finishes")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { finished.fulfill() }
        wait(for: [finished], timeout: 3)
    }

    func testSpeckleMatchesTheLegacyTextSpeckleAsset() throws {
        let speckle = try XCTUnwrap(SpoilerDust.speckle)
        var pixels = [UInt8](repeating: 0, count: 64)
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(data: &pixels, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(speckle, in: CGRect(x: 0, y: 0, width: 4, height: 4))
        let asset: [UInt8] = [
            73, 73, 73, 73, 229, 229, 229, 230, 229, 229, 229, 230, 73, 73, 73, 73,
            229, 229, 229, 230, 255, 255, 255, 255, 255, 255, 255, 255, 229, 229, 229, 230,
            229, 229, 229, 230, 255, 255, 255, 255, 255, 255, 255, 255, 230, 230, 230, 231,
            74, 74, 74, 74, 230, 230, 230, 231, 228, 228, 228, 228, 74, 74, 74, 74,
        ]
        XCTAssertEqual(pixels, asset)
    }

    func testHostLayoutCutAndWindowFreeze() {
        let dust = makeDust()
        XCTAssertEqual(dust.frame, CGRect(x: -20, y: -20, width: 160, height: 120))
        XCTAssertEqual(dust.emitterSize, CGSize(width: 160, height: 120))
        XCTAssertEqual(dust.emitterCells?.first?.birthRate ?? 0, 384, accuracy: 0.01)
        XCTAssertEqual(dust.value(forKeyPath: "emitterBehaviors.fingerAttractor.radius") as? CGFloat, 160)
        XCTAssertEqual(dust.value(forKeyPath: "emitterBehaviors.fingerAttractor.falloff") as? CGFloat, -80)
        XCTAssertNotNil(dust.animation(forKey: "emitterBehaviors.randomAttractor0.position"))
        XCTAssertNotNil(dust.animation(forKey: "emitterBehaviors.randomAttractor1.falloff"))

        dust.cut([(CGRect(x: 10, y: 20, width: 60, height: 30), 15)])
        let expected = CGMutablePath()
        expected.addRect(CGRect(x: 0, y: 0, width: 160, height: 120))
        expected.addRoundedRect(in: CGRect(x: 30, y: 40, width: 60, height: 30), cornerWidth: 15, cornerHeight: 15)
        XCTAssertEqual((dust.mask as? CAShapeLayer)?.path, expected)
        XCTAssertEqual((dust.mask as? CAShapeLayer)?.fillRule, .evenOdd)

        XCTAssertTrue(isPlaying(dust))
        dust.windowFrozen = true
        XCTAssertFalse(isPlaying(dust))
        dust.windowFrozen = false
        XCTAssertTrue(isPlaying(dust))
    }

    func testDustWandersOverTheWholeMediaAfterItGrows() throws {
        let dust = makeDust()
        func reach() throws -> CGSize {
            let wander = try XCTUnwrap(dust.animation(forKey: "emitterBehaviors.randomAttractor1.position") as? CAKeyframeAnimation)
            let points = try XCTUnwrap(wander.values as? [NSValue]).map(\.pointValue)
            return CGSize(width: points.map(\.x).max() ?? 0, height: points.map(\.y).max() ?? 0)
        }
        XCTAssertLessThan(try reach().width, 160)
        dust.layout(in: CGRect(x: 0, y: 0, width: 960, height: 760), particles: nil)
        XCTAssertGreaterThan(try reach().width, 160)
        XCTAssertGreaterThan(try reach().height, 120)
        let grown = dust.animation(forKey: "emitterBehaviors.randomAttractor1.position")
        dust.layout(in: CGRect(x: 0, y: 0, width: 960, height: 760), particles: nil)
        XCTAssertTrue(dust.animation(forKey: "emitterBehaviors.randomAttractor1.position") === grown)
    }

    func testObsoleteTimerCannotFreezeNewReveal() {
        let dust = makeDust(), ordinaryReveal = makeDust()
        dust.setRevealed(true, animated: true)
        ordinaryReveal.setRevealed(true, animated: true)
        Thread.sleep(forTimeInterval: 0.5)
        let overdueTimersDrained = expectation(description: "Old reveal timers run before the new reveal timer")
        DispatchQueue.main.async {
            XCTAssertFalse(self.isPlaying(ordinaryReveal), "The ordinary reveal proves the overdue timer batch ran")
            XCTAssertTrue(dust.revealed)
            XCTAssertTrue(self.isPlaying(dust), "An obsolete timer must not freeze the new reveal")
            overdueTimersDrained.fulfill()
        }
        dust.setRevealed(false, animated: true)
        dust.setRevealed(true, animated: true)
        XCTAssertTrue(isPlaying(dust))
        wait(for: [overdueTimersDrained], timeout: 3)
        finishCurrentFade()
        XCTAssertFalse(isPlaying(dust))
        XCTAssertEqual(dust.opacity, 0)
        dust.setRevealed(false, animated: true)
        XCTAssertTrue(isPlaying(dust))
        XCTAssertEqual(dust.opacity, 1)
    }

    func testRepeatedRevealKeepsItsTimerAndHidingInvalidatesIt() {
        let repeatedReveal = makeDust(), hidden = makeDust()
        repeatedReveal.setRevealed(true, animated: true)
        hidden.setRevealed(true, animated: true)
        Thread.sleep(forTimeInterval: 0.5)
        let overdueTimersDrained = expectation(description: "Repeated reveal keeps its timer and hiding invalidates it")
        DispatchQueue.main.async {
            XCTAssertTrue(repeatedReveal.revealed)
            XCTAssertFalse(self.isPlaying(repeatedReveal), "An unchanged reveal must not invalidate its pending completion")
            XCTAssertFalse(hidden.revealed)
            XCTAssertTrue(self.isPlaying(hidden))
            XCTAssertEqual(hidden.opacity, 1)
            overdueTimersDrained.fulfill()
        }
        repeatedReveal.setRevealed(true, animated: true)
        hidden.setRevealed(false, animated: true)
        wait(for: [overdueTimersDrained], timeout: 3)
    }

    func testSupersededTimersDoNotRetainTheLayer() {
        weak var weakDust: LoomMediaDustLayer?
        autoreleasepool {
            CATransaction.begin()
            let dust = self.makeDust()
            weakDust = dust
            for revealed in [true, false, true] {
                dust.setRevealed(revealed, animated: true)
            }
            CATransaction.commit()
        }
        XCTAssertNil(weakDust)
        finishCurrentFade()
        XCTAssertNil(weakDust)
    }
}
