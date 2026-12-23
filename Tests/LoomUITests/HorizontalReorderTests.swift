import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class HorizontalReorderTests: XCTestCase {
    private var events: [String] = []
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    static let source = """
    state chips = [["id": "all", "fixed": true], ["id": "a", "fixed": false], ["id": "b", "fixed": false], ["id": "c", "fixed": false], ["id": "add", "fixed": true]]
    VStack {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                for chip in chips key chip.id {
                    Text(chip.id).frame(width: 60, height: 30).background(.accent).cornerRadius(15).id(chip.id).moveDisabled(chip.fixed)
                }.onMove { emit("move", from, to) }
            }
        }.frame(height: 30)
    }.background(.background)
    """

    private func makeView(_ source: String = HorizontalReorderTests.source, width: CGFloat = 400, rtl: Bool = false) throws -> LoomView {
        let doc = try LoomCompiler.compile(source)
        let view = LoomView(document: try Document(data: doc.encoded()), context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: width, height: 100))
        if rtl { view.userInterfaceLayoutDirection = .rightToLeft }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 100), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        view.onEmit = { [weak self] name, args in self?.events.append(name + ":" + args.map { $0.text }.joined(separator: ",")) }
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func event(_ type: NSEvent.EventType, _ p: NSPoint, in view: LoomView) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [], timestamp: 0, windowNumber: view.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    private func chip(_ view: LoomView, _ id: String) throws -> Element { try XCTUnwrap(view.element(id: id)) }

    private func center(_ view: LoomView, _ id: String) throws -> NSPoint {
        let r = view.rect(of: try chip(view, id))
        return NSPoint(x: r.midX, y: r.midY)
    }

    private func keys(_ view: LoomView) throws -> [String] {
        var found: Element?
        view.runtime.root.forEachDescendant { if found == nil, $0.kind == .forEach { found = $0 } }
        return try XCTUnwrap(found).children.map { $0.key.text }
    }

    private func lift(_ view: LoomView) -> LoomLift? { view.reorder?.lift }

    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.005))
        }
    }

    func testATapWhileADroppedRowSettlesStillRuns() throws {
        let view = try makeView("""
        state rows = ["a", "b", "c"]
        VStack(spacing: 0) {
            for row in rows key row {
                Rect().frame(height: 20).fillWidth().background(.accent).id(row)
            }.onMove { emit("move", from, to) }
            Rect().frame(height: 20).fillWidth().background(.accent).id("button").onTap { emit("tap") }
        }
        """)
        let first = try center(view, "a")
        let second = try center(view, "b")
        let third = try center(view, "c")
        let button = try center(view, "button")
        view.mouseDown(with: event(.leftMouseDown, first, in: view))
        view.mouseDragged(with: event(.leftMouseDragged, second, in: view))
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: third.x, y: third.y + 5), in: view))
        view.mouseUp(with: event(.leftMouseUp, NSPoint(x: third.x, y: third.y + 5), in: view))
        XCTAssertTrue(view.reorder?.landing == true)
        view.mouseDown(with: event(.leftMouseDown, button, in: view))
        view.mouseUp(with: event(.leftMouseUp, button, in: view))
        XCTAssertEqual(events, ["move:0,2", "tap:"])
    }

    func testAChipFixedInsideAnIfDoesNotLift() throws {
        let view = try makeView(HorizontalReorderTests.source.replacingOccurrences(of: """
        Text(chip.id).frame(width: 60, height: 30).background(.accent).cornerRadius(15).id(chip.id).moveDisabled(chip.fixed)
        """, with: """
        if chip.fixed { Text(chip.id).frame(width: 60, height: 30).id(chip.id).moveDisabled(true) } else { Text(chip.id).frame(width: 60, height: 30).id(chip.id) }
        """))
        let start = try center(view, "all")
        view.mouseDown(with: event(.leftMouseDown, start, in: view))
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: start.x + 35, y: start.y), in: view))
        XCTAssertNil(lift(view))
        view.mouseUp(with: event(.leftMouseUp, NSPoint(x: start.x + 35, y: start.y), in: view))
    }

    func testAChipDragsAlongXWithAClearPlateAndNoGap() throws {
        let view = try makeView()
        let a = try chip(view, "a")
        let aRect = view.rect(of: a)
        let start = try center(view, "a")
        view.mouseDown(with: event(.leftMouseDown, start, in: view))
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: start.x, y: start.y + 40), in: view))
        XCTAssertNil(lift(view), "moving across the strip doesn't start a horizontal drag")
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: start.x + 35, y: start.y), in: view))
        let lifted = try XCTUnwrap(lift(view))
        XCTAssertTrue((a.renderObject as? CALayer)?.superlayer === lifted.content)
        XCTAssertNil(lifted.plate.backgroundColor, "a horizontal lift draws only the chip")
        let c = try center(view, "c")
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: c.x, y: start.y + 12), in: view))
        XCTAssertEqual(try keys(view), ["all", "b", "c", "a", "add"])
        XCTAssertEqual(lifted.plate.frame.minX, (aRect.minX + c.x - start.x).rounded())
        XCTAssertEqual(lifted.plate.frame.minY, aRect.minY, "the chip moves in x only")
        let spring = try XCTUnwrap(lifted.plate.animation(forKey: "loom.reorder.follow") as? CASpringAnimation)
        XCTAssertTrue(spring.isAdditive)
        XCTAssertEqual((spring.fromValue as? NSValue)?.pointValue, CGPoint(x: start.x - c.x, y: 0))
        XCTAssertNil(view.renderer.reorderGap?.superlayer, "no gap: the strip's own background shows through the empty slot")
        let bLayer = try XCTUnwrap(try chip(view, "b").renderObject as? CALayer)
        let slide = try XCTUnwrap((bLayer.animationKeys() ?? []).compactMap { bLayer.animation(forKey: $0) as? CABasicAnimation }.first { $0.keyPath == "position" })
        XCTAssertEqual(slide.duration, 0.25)
        XCTAssertNotEqual((slide.fromValue as? NSValue)?.pointValue.x, 0, "the neighbours slide sideways")
        view.mouseUp(with: event(.leftMouseUp, NSPoint(x: c.x, y: start.y), in: view))
        XCTAssertEqual(events, [])
        waitUntil { self.lift(view) == nil }
        XCTAssertNil(lift(view))
        XCTAssertEqual(events, ["move:1,3"])
        XCTAssertEqual(view.rect(of: a).minX, view.rect(of: try chip(view, "c")).maxX + 8)
    }

    func testAChipDragsToTheLeftInARightToLeftStrip() throws {
        let list = HorizontalReorderTests.source.replacingOccurrences(of: "HStack(spacing: 8)", with: "List(.horizontal, spacing: 8)")
        for source in [HorizontalReorderTests.source, list] {
            events = []
            let view = try makeView(source, rtl: true)
            let start = try center(view, "a")
            let b = try center(view, "b")
            let c = try center(view, "c")
            XCTAssertLessThan(c.x, start.x)
            view.mouseDown(with: event(.leftMouseDown, start, in: view))
            view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: start.x - 35, y: start.y), in: view))
            view.mouseDragged(with: event(.leftMouseDragged, b, in: view))
            XCTAssertEqual(view.reorder?.hole, 2)
            view.mouseDragged(with: event(.leftMouseDragged, c, in: view))
            XCTAssertEqual(view.reorder?.hole, 3)
            view.mouseUp(with: event(.leftMouseUp, c, in: view))
            waitUntil { self.lift(view) == nil }
            XCTAssertEqual(events, ["move:1,3"])
        }
    }

    func testTheFixedChipsNeitherLiftNorTakeTheHole() throws {
        let view = try makeView()
        let start = try center(view, "b")
        let first = try center(view, "all")
        view.mouseDown(with: event(.leftMouseDown, start, in: view))
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: start.x - 40, y: start.y), in: view))
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: first.x - 20, y: start.y), in: view))
        XCTAssertEqual(try keys(view), ["all", "b", "a", "c", "add"], "the hole stops at the first movable chip")
        view.mouseUp(with: event(.leftMouseUp, NSPoint(x: first.x - 20, y: start.y), in: view))
        waitUntil { self.lift(view) == nil }
        XCTAssertEqual(events, ["move:2,1"])
        let add = try center(view, "add")
        view.mouseDown(with: event(.leftMouseDown, add, in: view))
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: add.x - 80, y: add.y), in: view))
        XCTAssertNil(lift(view), "a fixed chip doesn't lift")
        view.mouseUp(with: event(.leftMouseUp, NSPoint(x: add.x - 80, y: add.y), in: view))
        XCTAssertEqual(try keys(view), ["all", "b", "a", "c", "add"])
    }

    func testAutoscrollPastTheRightEdge() throws {
        let view = try makeView(width: 200)
        var strip: Element?
        view.runtime.root.forEachDescendant { if strip == nil, $0.kind == .hscroll { strip = $0 } }
        let scroll = try XCTUnwrap(strip)
        let p = try center(view, "a")
        view.mouseDown(with: event(.leftMouseDown, p, in: view))
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: p.x + 40, y: p.y), in: view))
        XCTAssertEqual(scroll.scrollOffset.x, 0)
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: 212, y: p.y), in: view))
        XCTAssertEqual(scroll.scrollOffset.x, 12)
        view.mouseUp(with: event(.leftMouseUp, NSPoint(x: 212, y: p.y), in: view))
        waitUntil { self.lift(view) == nil }
    }

    func testVoiceOverMovesEarlierAndLater() throws {
        let view = try makeView()
        XCTAssertEqual(view.moveActions(for: try chip(view, "a")).map(\.name), ["Move Later"])
        XCTAssertEqual(view.moveActions(for: try chip(view, "b")).map(\.name), ["Move Earlier", "Move Later"])
        XCTAssertEqual(view.moveActions(for: try chip(view, "c")).map(\.name), ["Move Earlier"])
        XCTAssertEqual(view.moveActions(for: try chip(view, "all")).map(\.name), [])
        XCTAssertTrue(view.moveActions(for: try chip(view, "b")).last?.handler() ?? false)
        XCTAssertEqual(events, ["move:2,3"])
        XCTAssertEqual(try keys(view), ["all", "a", "c", "b", "add"])
    }
}
