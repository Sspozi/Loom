import LoomCoreAnimation
import XCTest

final class OpacityFollowTests: XCTestCase {
    func testAViewThatNeverFadedIsLeftAlone() {
        var held: Float?, reads = 0
        func shown() -> Float {
            reads += 1
            return 0.4
        }
        XCTAssertNil(LoomOpacityFollow.next(1, shown: shown(), held: &held))
        XCTAssertNil(held)
        XCTAssertEqual(reads, 0)
    }

    func testAnOpacityIsSetOnceAndRemembered() {
        var held: Float?
        XCTAssertEqual(LoomOpacityFollow.next(0.5, shown: 1, held: &held), 0.5)
        XCTAssertEqual(held, 0.5)
        XCTAssertNil(LoomOpacityFollow.next(0.5, shown: 0.5, held: &held))
        XCTAssertEqual(held, 0.5)
    }

    func testAnOpacityThatSomethingElseChangedIsSetAgain() {
        var held: Float? = 0.5
        XCTAssertEqual(LoomOpacityFollow.next(0.5, shown: 0.9, held: &held), 0.5)
        XCTAssertEqual(LoomOpacityFollow.next(0.2, shown: 0.9, held: &held), 0.2)
        XCTAssertEqual(held, 0.2)
    }

    func testFullOpacityComesBackOnceAndIsForgotten() {
        var held: Float? = 0.5
        XCTAssertEqual(LoomOpacityFollow.next(1, shown: 0.5, held: &held), 1)
        XCTAssertNil(held)
        XCTAssertNil(LoomOpacityFollow.next(1, shown: 0.3, held: &held))
    }

    func testFullOpacityThatIsAlreadyShownIsOnlyForgotten() {
        var held: Float? = 0.5
        XCTAssertNil(LoomOpacityFollow.next(1, shown: 1, held: &held))
        XCTAssertNil(held)
    }
}
