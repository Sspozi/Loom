import XCTest
@testable import LoomCore
@testable import LoomUI

final class GlassSpecParkingPolicyTests: XCTestCase {
    func testScrollAndParkingThresholds() {
        typealias Policy = LoomHostedGlassParkingPolicy
        let scroll = Element(node: 0, kind: .scroll, scope: .empty)
        let child = Element(node: 1, kind: .vstack, scope: .empty)
        scroll.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        child.frame = CGRect(x: 0, y: 130, width: 10, height: 10)
        XCTAssertNil(Policy.hostedGlassNear(child, margin: 0))
        child.parent = scroll
        XCTAssertEqual(Policy.hostedGlassNear(child, margin: 10), false)
        XCTAssertTrue(Policy.parksHostedGlass(frame: child.frame, visible: scroll.frame, hosted: false, keep: 40, attach: 10))
        XCTAssertFalse(Policy.parksHostedGlass(frame: child.frame, visible: scroll.frame, hosted: true, keep: 40, attach: 10))
        var offsets = [ObjectIdentifier: CGPoint]()
        var travel: CGFloat = 0
        Policy.noteHostedGlassScroll(scroll, scrolls: &offsets, travel: &travel)
        XCTAssertEqual(travel, .greatestFiniteMagnitude)
        travel = 0
        scroll.scrollOffset = CGPoint(x: -5, y: 35)
        Policy.noteHostedGlassScroll(scroll, scrolls: &offsets, travel: &travel)
        XCTAssertEqual(travel, 40)
        XCTAssertEqual(Policy.hostedGlassNear(child, margin: 0), true)
        XCTAssertTrue(Policy.shouldUpdate(visible: scroll.frame, lastChecked: scroll.frame, travel: travel, step: 40))
        XCTAssertFalse(Policy.shouldUpdate(visible: scroll.frame, lastChecked: scroll.frame, travel: 39, step: 40))
        XCTAssertFalse(Policy.shouldRecycle(poolCount: 16))
    }

    private let screen = CGRect(x: 0, y: 0, width: 100, height: 100)

    private func glass(rendered: Bool = true) -> Element {
        let e = Element(node: 1, kind: .vstack, scope: .empty)
        e.frame = CGRect(x: 0, y: 0, width: 10, height: 10)
        e.rendered = rendered
        return e
    }

    private func below(_ distance: CGFloat) -> () -> CGRect {
        { CGRect(x: 0, y: 100 + distance, width: 10, height: 10) }
    }

    func testALiveGlassIsParkedOnlyFarFromTheScreen() {
        typealias Policy = LoomHostedGlassParkingPolicy
        XCTAssertEqual(Policy.live(glass(), blends: false, visible: screen, frame: below(0)), .keep)
        XCTAssertEqual(Policy.live(glass(), blends: false, visible: screen, frame: below(239)), .keep)
        XCTAssertEqual(Policy.live(glass(), blends: false, visible: screen, frame: below(241)), .park)
        XCTAssertEqual(Policy.live(glass(rendered: false), blends: false, visible: screen, frame: below(241)), .keep)
        XCTAssertEqual(Policy.live(glass(), blends: true, visible: screen, frame: below(241)), .forget)
        XCTAssertEqual(Policy.live(nil, blends: false, visible: screen, frame: below(0)), .forget)
    }

    func testAParkedGlassComesBackBeforeItIsSeen() {
        typealias Policy = LoomHostedGlassParkingPolicy
        XCTAssertEqual(Policy.parked(glass(), visible: screen, frame: below(119)), .attach)
        XCTAssertEqual(Policy.parked(glass(), visible: screen, frame: below(121)), .keep)
        XCTAssertEqual(Policy.parked(glass(rendered: false), visible: screen, frame: below(0)), .keep)
        XCTAssertEqual(Policy.parked(nil, visible: screen, frame: below(0)), .forget)
        for distance in stride(from: 0 as CGFloat, through: 300, by: 20) where Policy.live(glass(), blends: false, visible: screen, frame: below(distance)) == .park {
            XCTAssertEqual(Policy.parked(glass(), visible: screen, frame: below(distance)), .keep)
        }
    }

    func testAGlassInAListIsMeasuredAgainstTheList() {
        typealias Policy = LoomHostedGlassParkingPolicy
        let list = Element(node: 0, kind: .scroll, scope: .empty)
        list.frame = screen
        let row = glass()
        row.parent = list
        func unused() -> CGRect { XCTFail("the place on the screen is not needed"); return .zero }
        for (y, live, parked) in [(210, .keep, .attach), (330, .keep, .keep), (350, .park, .keep)] as [(CGFloat, Policy.Step, Policy.Step)] {
            row.frame.origin.y = y
            XCTAssertEqual(Policy.live(row, blends: false, visible: screen, frame: unused), live)
            XCTAssertEqual(Policy.parked(row, visible: screen, frame: unused), parked)
        }
        list.scrollOffset.y = 100
        XCTAssertEqual(Policy.live(row, blends: false, visible: screen, frame: unused), .keep)
    }

    func testTheSweepWaitsForFortyPoints() {
        typealias Policy = LoomHostedGlassParkingPolicy
        XCTAssertFalse(Policy.shouldUpdate(visible: screen.offsetBy(dx: 0, dy: 39), lastChecked: screen, travel: 39))
        XCTAssertTrue(Policy.shouldUpdate(visible: screen.offsetBy(dx: 0, dy: 40), lastChecked: screen, travel: 0))
        XCTAssertTrue(Policy.shouldUpdate(visible: screen, lastChecked: screen, travel: 40))
        XCTAssertTrue(Policy.parksHostedGlass(frame: below(130)(), visible: screen, hosted: false))
        XCTAssertFalse(Policy.parksHostedGlass(frame: below(130)(), visible: screen, hosted: true))
    }
}
