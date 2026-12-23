@testable import LoomDesktop
import LoomCompiler
import XCTest

final class ShieldTests: XCTestCase {
    private let size = CGSize(width: 200, height: 200)

    private func open(_ source: String) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    func testOnlyAProtectedViewRaisesTheShield() throws {
        XCTAssertTrue(try open("Rect().fill(.red).frame(width: 40, height: 40).preventsCapture()").showsGuarded)
        XCTAssertFalse(try open("Rect().fill(.red).frame(width: 40, height: 40).preventsCapture(false)").showsGuarded)
        XCTAssertFalse(try open("Rect().fill(.red).frame(width: 40, height: 40)").showsGuarded)
    }

    func testStraightAndRotatedChildrenPublishEachStripOnce() throws {
        let screen = try open("""
        state angle = 0.0
        state opacity = 1.0
        ZStack {
            ScrollView(.horizontal) { Rect().frame(width: 400, height: 40) }.id("first").frame(width: 120, height: 40)
            ZStack {
                ScrollView(.horizontal) { Rect().frame(width: 400, height: 40).preventsCapture() }.id("second").frame(width: 120, height: 40)
            }.rotation(angle).opacity(opacity)
            Rect().frame(width: 10, height: 10)
        }
        """)
        for (index, angle) in [0.0, 30, 0, 0].enumerated() {
            screen.show(["angle": .double(angle), "opacity": .double(index == 1 || index == 2 ? 0.6 : 1)])
            screen.frame(size, scale: 1, time: Double(index + 1))
            XCTAssertTrue(screen.showsGuarded)
            XCTAssertEqual(screen.painter.strips.map { $0.element?.style.id }, ["first", "second"])
        }
    }

    func testTheShieldFollowsTheState() throws {
        let screen = try open("""
        state secret = false
        ZStack { Rect().fill(.red).frame(width: 40, height: 40).preventsCapture(secret) }
        """)
        XCTAssertFalse(screen.showsGuarded)
        for (time, secret) in [(1.0, true), (2, false)] {
            screen.show(["secret": .bool(secret)])
            screen.frame(size, scale: 1, time: time)
            XCTAssertEqual(screen.showsGuarded, secret)
        }
    }

    func testHiddenAndTransparentViewsNeedNoShield() throws {
        XCTAssertFalse(try open("ZStack { Rect().fill(.red).frame(width: 40, height: 40).preventsCapture().hidden() }").showsGuarded)
        XCTAssertFalse(try open("ZStack { Rect().fill(.red).frame(width: 40, height: 40).preventsCapture().opacity(0) }").showsGuarded)
        XCTAssertFalse(try open("ZStack { ZStack { Rect().fill(.red).frame(width: 40, height: 40).preventsCapture() }.hidden() }").showsGuarded)
    }

    func testAProtectedRowCountsWhileItIsInView() throws {
        let screen = try open("""
        ScrollView {
            VStack(spacing: 0) {
                Rect().fill(.blue).frame(width: 200, height: 600)
                Rect().fill(.red).frame(width: 200, height: 100).preventsCapture()
            }
        }.frame(width: 200, height: 200)
        """)
        XCTAssertFalse(screen.showsGuarded)
        let middle = CGPoint(x: 100, y: 100)
        screen.scroll(middle, dx: 0, dy: -500, precise: true)
        screen.frame(size, scale: 1, time: 1)
        XCTAssertTrue(screen.showsGuarded)
        screen.scroll(middle, dx: 0, dy: 500, precise: true)
        screen.frame(size, scale: 1, time: 2)
        XCTAssertFalse(screen.showsGuarded)
    }

    func testContentOutsideAProtectedContainerCounts() throws {
        let screen = try open("""
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                Rect().fill(.red).frame(width: 40, height: 40).offset(x: 300)
            }.frame(width: 40, height: 40).offset(x: -300).preventsCapture()
        }.frame(width: 200, height: 200, alignment: .topLeading)
        """)
        XCTAssertTrue(screen.showsGuarded)
    }

    func testAProtectedViewOfAnEmbeddedDocumentCounts() throws {
        let child = try open("Rect().fill(.red).frame(width: 40, height: 40).preventsCapture()")
        let screen = try Screen(document: LoomCompiler.compile("Media(\"child\").frame(width: 100, height: 100)"), title: "", size: size, state: [:])
        screen.embedded = { $0 == "child" ? child : nil }
        screen.frame(size, scale: 1, time: 0)
        XCTAssertTrue(screen.showsGuarded)
        screen.embedded = { _ in nil }
        screen.frame(size, scale: 1, time: 1)
        XCTAssertFalse(screen.showsGuarded)
    }
}
