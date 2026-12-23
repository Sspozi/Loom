import XCTest
@testable import LoomUI

final class ControlPlacementTests: XCTestCase {
    private final class Plain: LoomControlPlacement {}

    private final class Pinned: LoomControlPlacement {
        var hitPolicy: LoomNativeHitPolicy { .none }
        var followsAncestorOpacity: Bool { true }
        func frame(for rect: CGRect) -> CGRect { CGRect(x: rect.minX, y: rect.minY, width: 40, height: 20) }
    }

    func testAControlFillsItsSlotAndTakesHitsUnlessItSaysOtherwise() {
        let plain: LoomControlPlacement = Plain(), slot = CGRect(x: 3, y: 5, width: 100, height: 80)
        XCTAssertEqual(plain.frame(for: slot), slot)
        XCTAssertEqual([plain.followsAncestorOpacity, plain.followsAncestorMotion, plain.followsAncestorTransforms, plain.drawsOutsideFrame, plain.clipsToScrollViewport],
                       [false, false, false, false, false])
        XCTAssertFalse(plain.hitPolicy.passes(isHitItself: true, isClipped: false))
    }

    func testAControlsOwnPlacementIsUsedThroughTheProtocol() {
        let pinned: LoomControlPlacement = Pinned()
        XCTAssertEqual(pinned.frame(for: CGRect(x: 3, y: 5, width: 100, height: 80)), CGRect(x: 3, y: 5, width: 40, height: 20))
        XCTAssertTrue(pinned.followsAncestorOpacity)
        XCTAssertTrue(pinned.hitPolicy.passes(isHitItself: true, isClipped: false))
    }
}
