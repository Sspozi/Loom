import XCTest
import LoomCore
@testable import Loom3D

final class SceneVisibilityTests: XCTestCase {
    private final class Window: LoomHostWindow {
        var frame = CGRect.zero
        var windowNumber = 0
        var backingScaleFactor: CGFloat = 2
        var isKeyWindow = false
        var focusTarget: LoomFocusTarget? { nil }
        func convertPoint(toScreen point: CGPoint) -> CGPoint { point }
        func convertPoint(fromScreen point: CGPoint) -> CGPoint { point }
        func makeKeyAndOrderFront(_ sender: Any?) {}
    }

    private var log: [String] = []

    private func follow(_ watch: SceneWindowWatch, _ window: Window?, _ name: String = "") {
        watch.follow(window) { [weak self] seen in
            XCTAssertTrue(seen === window)
            self?.log.append("watch " + name)
            return { self?.log.append("stop " + name) }
        }
    }

    func testAWindowIsWatchedOnceAndReleasedForTheNext() {
        let watch = SceneWindowWatch(), a = Window(), b = Window()
        follow(watch, nil)
        XCTAssertEqual(log, [])
        follow(watch, a, "a")
        follow(watch, a, "a")
        XCTAssertEqual(log, ["watch a"])
        follow(watch, b, "b")
        XCTAssertEqual(log, ["watch a", "stop a", "watch b"])
        follow(watch, nil)
        follow(watch, nil)
        XCTAssertEqual(log, ["watch a", "stop a", "watch b", "stop b"])
    }

    func testAClosedWindowIsStillReleased() {
        let watch = SceneWindowWatch()
        do {
            let window = Window()
            follow(watch, window, "a")
        }
        follow(watch, nil)
        XCTAssertEqual(log, ["watch a", "stop a"])
    }

    func testTheWatchEndsWithItsOwner() {
        let window = Window()
        var watch: SceneWindowWatch? = SceneWindowWatch()
        if let watch { follow(watch, window, "a") }
        watch = nil
        XCTAssertEqual(log, ["watch a", "stop a"])
    }

    func testHiddenScenesReleaseLaterAndShownOnesRedrawOnlyWhatWasReleased() {
        XCTAssertEqual(SceneMemoryStep(shown: false, isReleased: false, delay: 3), .release(after: 3))
        XCTAssertEqual(SceneMemoryStep(shown: false, isReleased: true, delay: 3), .release(after: 3))
        XCTAssertEqual(SceneMemoryStep(shown: true, isReleased: true, delay: 3), .redraw)
        XCTAssertEqual(SceneMemoryStep(shown: true, isReleased: false, delay: 3), .keep)
        XCTAssertEqual(SceneMemoryStep(shown: true, isReleased: nil, delay: 3), .keep)
        XCTAssertEqual(SceneMemoryStep(shown: false, isReleased: nil, delay: 3), .keep)
    }
}
