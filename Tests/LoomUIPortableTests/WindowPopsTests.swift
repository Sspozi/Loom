import LoomCore
import LoomGeometry
import XCTest

final class WindowPopsTests: XCTestCase {
    private final class Window {}

    func testOnlyTheLastHideOfAWindowClosesIt() {
        let window = Window(), other = Window()
        var pops = WindowPops<Window>()
        let first = pops.hide(window), second = pops.hide(window), third = pops.hide(other)
        XCTAssertFalse(pops.finish(first, of: window))
        XCTAssertFalse(pops.finish(third, of: window))
        XCTAssertTrue(pops.finish(second, of: window))
        XCTAssertFalse(pops.finish(second, of: window))
        XCTAssertTrue(pops.finish(third, of: other))
        XCTAssertEqual(pops.count, 0)
    }

    func testShowingAWindowAgainKeepsItOpen() {
        let window = Window(), other = Window()
        var pops = WindowPops<Window>()
        let hide = pops.hide(window), kept = pops.hide(other)
        pops.show(window)
        XCTAssertFalse(pops.finish(hide, of: window))
        XCTAssertTrue(pops.finish(kept, of: other))
        let again = pops.hide(window)
        XCTAssertNotEqual(again, hide)
        XCTAssertTrue(pops.finish(again, of: window))
    }

    func testAWindowThatIsGoneIsForgotten() {
        let window = Window()
        var pops = WindowPops<Window>()
        do {
            let gone = Window()
            _ = pops.hide(gone)
            XCTAssertEqual(pops.count, 1)
        }
        _ = pops.hide(window)
        XCTAssertEqual(pops.count, 1)
    }

    func testAWindowGrowsAwayAndComesBackToItsSize() throws {
        let size = CGSize(width: 101, height: 60), pivot = PixelPivot(size: size, scale: 1)
        let show = try XCTUnwrap(WindowPopScale(hiding: false, reducesMotion: false, size: size, scale: 1))
        let hide = try XCTUnwrap(WindowPopScale(hiding: true, reducesMotion: false, size: size, scale: 1))
        XCTAssertEqual(show.from, pivot.scaled(1.04))
        XCTAssertEqual(show.to, pivot.scaled(1))
        XCTAssertFalse(show.holds)
        XCTAssertEqual(hide.from, show.to)
        XCTAssertEqual(hide.to, show.from)
        XCTAssertTrue(hide.holds)
        XCTAssertEqual(WindowPopScale(hiding: true, reducesMotion: false, size: size, scale: nil), WindowPopScale(hiding: true, reducesMotion: false, size: size, scale: 2))
        XCTAssertNil(WindowPopScale(hiding: true, reducesMotion: true, size: size, scale: 1))
    }
}
