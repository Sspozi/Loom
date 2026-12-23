@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class EditMenuMotionTests: XCTestCase {
    private let size = CGSize(width: 400, height: 300)

    private func open(at point: CGPoint) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile("TextField(\"Name\").frame(width: 400, height: 300)"), title: "", size: size, state: [:])
        screen.frame(size, scale: 1, time: 0)
        click(screen, point, button: 1)
        screen.frame(size, scale: 1, time: 1)
        return screen
    }

    private func click(_ screen: Screen, _ point: CGPoint, button: UInt32) {
        screen.down(point, button: button, clicks: 1, modifiers: 0)
        screen.up(point, button: button, clicks: 1, modifiers: 0)
    }

    private func pose(_ menu: EditMenu?, at time: Double, still: Bool = false) throws -> (scale: Double, opacity: Double, radius: Double, isMoving: Bool) {
        try XCTUnwrap(XCTUnwrap(menu).pose(at: time, still: still))
    }

    func testAMenuGrowsOutOfThePointerAndRests() throws {
        let screen = try open(at: CGPoint(x: 50, y: 40)), menu = screen.openMenu
        XCTAssertEqual(menu?.anchor, CGPoint(x: 50, y: 40))
        let first = try pose(menu, at: 1), middle = try pose(menu, at: 1.05), last = try pose(menu, at: 1.5)
        XCTAssertEqual(first.scale, 0.42, accuracy: 1e-9)
        XCTAssertEqual(first.opacity, 0)
        XCTAssertGreaterThan(first.radius, EditMenu.corner)
        XCTAssertTrue(first.isMoving)
        XCTAssertGreaterThan(middle.scale, first.scale)
        XCTAssertGreaterThan(middle.opacity, 0)
        XCTAssertEqual(last.scale, 1)
        XCTAssertEqual(last.opacity, 1)
        XCTAssertEqual(last.radius, EditMenu.corner)
        XCTAssertFalse(last.isMoving)
    }

    func testAMenuThatOpensUpwardsGrowsFromItsOtherCorner() throws {
        let menu = try XCTUnwrap(open(at: CGPoint(x: 390, y: 290)).openMenu)
        XCTAssertEqual(menu.anchor, CGPoint(x: menu.frame.maxX, y: menu.frame.maxY))
        XCTAssertEqual(EditMenu(at: CGPoint(x: -20, y: 40), enabled: [], in: size).anchor, CGPoint(x: 0, y: 40))
    }

    func testMovingThePointerDoesNotOpenTheMenuAgain() throws {
        let screen = try open(at: CGPoint(x: 50, y: 40))
        screen.move(CGPoint(x: 80, y: 60), held: false)
        screen.frame(size, scale: 1, time: 2)
        XCTAssertFalse(try pose(screen.openMenu, at: 2).isMoving)
    }

    func testAClosedMenuFadesAndTakesNoClicks() throws {
        let screen = try open(at: CGPoint(x: 50, y: 40))
        screen.frame(size, scale: 1, time: 2)
        screen.key("escape", modifiers: 0)
        XCTAssertNil(screen.openMenu)
        screen.frame(size, scale: 1, time: 2.1)
        let closing = try pose(screen.closingMenu, at: 2.2)
        XCTAssertGreaterThan(closing.opacity, 0)
        XCTAssertLessThan(closing.opacity, 1)
        XCTAssertEqual(closing.scale, 1)
        XCTAssertTrue(closing.isMoving)
        screen.frame(size, scale: 1, time: 2.2)
        XCTAssertNotNil(screen.closingMenu)
        screen.frame(size, scale: 1, time: 2.4)
        XCTAssertNil(screen.closingMenu)
    }

    func testAMenuReplacedByAnotherFadesWhileTheNextOneOpens() throws {
        let screen = try open(at: CGPoint(x: 50, y: 40))
        screen.frame(size, scale: 1, time: 2)
        click(screen, CGPoint(x: 390, y: 290), button: 1)
        click(screen, CGPoint(x: 390, y: 290), button: 1)
        screen.frame(size, scale: 1, time: 3)
        XCTAssertEqual(try pose(screen.openMenu, at: 3).opacity, 0)
        XCTAssertEqual(try pose(screen.closingMenu, at: 3).opacity, 1)
    }

    func testReducedMotionShowsAndRemovesTheMenuAtOnce() throws {
        let known = LoomStandardLibrary.reduceMotionOverride
        defer { LoomStandardLibrary.reduceMotionOverride = known }
        LoomStandardLibrary.reduceMotionOverride = true
        let screen = try open(at: CGPoint(x: 50, y: 40)), shown = try pose(screen.openMenu, at: 1, still: true)
        XCTAssertEqual(shown.scale, 1)
        XCTAssertEqual(shown.opacity, 1)
        XCTAssertFalse(shown.isMoving)
        screen.key("escape", modifiers: 0)
        screen.frame(size, scale: 1, time: 1.1)
        XCTAssertNil(screen.closingMenu)
    }
}
