import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class CollageDragTests: XCTestCase {
    var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.contentView = nil; $0.close() }
        windows = []
    }

    func makeView(_ source: String) throws -> LoomView {
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    func testDragReadsTheHeldModifiers() throws {
        let view = try makeView("""
        state mods = nil
        state free = nil
        Rect().frame(width: 80, height: 60).onDrag { mods = modifiers; free = contains(modifiers, "shift") }.id("tile")
        """)
        let frame = view.absoluteFrame(try XCTUnwrap(view.element(id: "tile")))
        view.gestureMouseDown(CGPoint(x: frame.minX + 10, y: frame.minY + 10))
        XCTAssertTrue(view.gestureMouseDragged(CGPoint(x: frame.minX + 30, y: frame.minY + 20)))
        XCTAssertEqual(view.runtime.value(of: "mods"), LoomView.keyModifiers(LoomModifierFlags(NSEvent.modifierFlags)))
        XCTAssertEqual(view.runtime.value(of: "free"), .bool(NSEvent.modifierFlags.contains(.shift)))
    }

    func testDragReportsTheGrabPointInTheViewsOwnCoordinates() throws {
        let view = try makeView("""
        state gx = -1
        state gy = -1
        state last = false
        ZStack(alignment: .topLeading) { VStack(spacing: 0) { Rect().frame(width: 80, height: 60).onDrag { gx = x; gy = y; last = ended }.id("tile") }.padding(leading: 100, top: 50) }
        """)
        view.gestureMouseDown(CGPoint(x: 130, y: 70))
        XCTAssertTrue(view.gestureMouseDragged(CGPoint(x: 150, y: 90)))
        XCTAssertEqual(view.runtime.value(of: "gx")?.asDouble, 30)
        XCTAssertEqual(view.runtime.value(of: "gy")?.asDouble, 20)
        XCTAssertTrue(view.gestureMouseUp(CGPoint(x: 160, y: 95)))
        XCTAssertEqual(view.runtime.value(of: "gx")?.asDouble, 30, "the grab point stays the mouse-down point")
        XCTAssertEqual(view.runtime.value(of: "last"), .bool(true))
    }

    func testDoubleTapRunsOnTheSecondClickWithThePointInTheViewsOwnCoordinates() throws {
        let view = try makeView("""
        state moved = false
        state doubles = 0
        state px = -1
        state py = -1
        ZStack(alignment: .topLeading) { VStack(spacing: 0) { Rect().frame(width: 80, height: 60).onDrag { moved = true }.onDoubleTap { doubles += 1; px = x; py = y }.id("tile") }.padding(leading: 100, top: 50) }
        """)
        func event(_ type: NSEvent.EventType, _ p: CGPoint, clicks: Int) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
        }
        func click(_ p: CGPoint, clicks: Int, dragTo: CGPoint? = nil) {
            view.mouseDown(with: event(.leftMouseDown, p, clicks: clicks))
            if let dragTo { view.mouseDragged(with: event(.leftMouseDragged, dragTo, clicks: clicks)) }
            view.mouseUp(with: event(.leftMouseUp, dragTo ?? p, clicks: clicks))
        }
        click(CGPoint(x: 130, y: 70), clicks: 1)
        XCTAssertEqual(view.runtime.value(of: "doubles")?.asInt, 0)
        click(CGPoint(x: 10, y: 10), clicks: 2)
        XCTAssertEqual(view.runtime.value(of: "doubles")?.asInt, 0, "outside the view")
        click(CGPoint(x: 130, y: 70), clicks: 2)
        XCTAssertEqual(view.runtime.value(of: "doubles")?.asInt, 1)
        XCTAssertEqual(view.runtime.value(of: "px")?.asDouble, 30)
        XCTAssertEqual(view.runtime.value(of: "py")?.asDouble, 20)
        click(CGPoint(x: 130, y: 70), clicks: 3)
        XCTAssertEqual(view.runtime.value(of: "doubles")?.asInt, 1)
        click(CGPoint(x: 130, y: 70), clicks: 2, dragTo: CGPoint(x: 150, y: 90))
        XCTAssertEqual(view.runtime.value(of: "moved"), .bool(true))
        XCTAssertEqual(view.runtime.value(of: "doubles")?.asInt, 1, "a click that ended a drag is not a double tap")
    }

    static let collage = """
    state order = [0, 1, 2]
    state frames = [["x": 0, "y": 0, "w": 200, "h": 200], ["x": 202, "y": 0, "w": 198, "h": 99], ["x": 202, "y": 101, "w": 198, "h": 99]]
    state dragging = -1
    state ddx = 0
    state ddy = 0
    state gx = 0
    state gy = 0
    ZStack(alignment: .topLeading) {
        for i in range(0, count(order)) key order[i] {
            let slot = order[i]
            let f = frames[i]
            let lifted = dragging == slot
            let w = lifted ? min(f.w, 150) : f.w
            let h = lifted ? min(f.h, 150) : f.h
            VStack(alignment: .leading, spacing: 0) { Rect().fill("#3a6ea5").frame(width: w, height: h)
                .offset(x: lifted ? ddx - (w - f.w) * gx / f.w : 0, y: lifted ? ddy - (h - f.h) * gy / f.h : 0)
                .onDrag {
                    if ended {
                        let px = f.x + gx + dx
                        let py = f.y + gy + dy
                        let target = px > 201 ? (py > 100 ? 2 : 1) : 0
                        dragging = -1
                        if target != i {
                            let held = order[target]
                            order[target] = slot
                            order[i] = held
                        }
                    } else {
                        dragging = slot
                        ddx = dx
                        ddy = dy
                        gx = x
                        gy = y
                    }
                }.id("t" + str(slot)) }.padding(leading: f.x, top: f.y)
        }
    }.frame(width: 400, height: 200)
    """

    func testCollageTileLiftsShrinksAroundTheGrabPointAndReorders() throws {
        let view = try makeView(CollageDragTests.collage)
        view.gestureMouseDown(CGPoint(x: 100, y: 50))
        XCTAssertTrue(view.gestureMouseDragged(CGPoint(x: 120, y: 60)))
        let tile = try XCTUnwrap(view.element(id: "t0"))
        XCTAssertEqual(tile.frame.size, CGSize(width: 150, height: 150))
        let l = try XCTUnwrap(tile.renderObject as? CALayer)
        XCTAssertEqual(l.frame.minX, 20 - (150 - 200) * 100 / 200, accuracy: 0.01, "shrinks around the grab point like legacy fitted(150)")
        XCTAssertEqual(l.frame.minY, 10 - (150 - 200) * 50 / 200, accuracy: 0.01)
        let other = try XCTUnwrap(view.element(id: "t1")?.renderObject as? CALayer)
        XCTAssertEqual(other.frame.origin, CGPoint(x: 202, y: 0), "the other tiles stay put while dragging, as legacy")
        XCTAssertTrue(view.gestureMouseUp(CGPoint(x: 300, y: 150)))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "order"), .list([.int(2), .int(1), .int(0)]))
        let moved = try XCTUnwrap(view.element(id: "t0"))
        XCTAssertEqual(moved.frame.size, CGSize(width: 198, height: 99))
        XCTAssertEqual(view.runtime.value(of: "dragging")?.asDouble, -1)
    }

    func testMovingAKeyLastRaisesItsLayerAboveTheOthers() throws {
        let view = try makeView("""
        state order = [0, 1, 2]
        ZStack(alignment: .topLeading) {
            for slot in order key slot { Rect().fill("#3a6ea5").frame(width: 100, height: 100).offset(x: slot * 40).id("r" + str(slot)) }
        }.frame(width: 300, height: 100).id("host")
        """)
        let r0 = try XCTUnwrap(view.element(id: "r0")?.renderObject as? CALayer)
        let host = try XCTUnwrap(r0.superlayer)
        XCTAssertTrue(host.sublayers?.first === r0)
        view.runtime.set("order", .list([.int(1), .int(2), .int(0)]))
        view.updateNow()
        XCTAssertTrue(view.element(id: "r0")?.renderObject === r0, "the same layer moves")
        XCTAssertTrue(host.sublayers?.last === r0, "a dragged tile listed last draws above the others")
    }
}
