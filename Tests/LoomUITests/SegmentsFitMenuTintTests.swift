import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class SegmentsFitMenuTintTests: XCTestCase {
    private func hosted(_ source: String, width: CGFloat = 600) throws -> (LoomView, NSWindow) {
        let doc = try LoomCompiler.compile(source)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: width, height: 200))
        window.contentView = view
        view.updateNow()
        addTeardownBlock { window.contentView = nil }
        return (view, window)
    }

    private func layer(_ view: LoomView, _ id: String = "s") throws -> SegmentsLayer {
        try XCTUnwrap(view.element(id: id)?.renderObject as? SegmentsLayer)
    }

    private func rightClick(_ view: LoomView, _ window: NSWindow, segment index: Int, id: String = "s") throws {
        let l = try layer(view, id)
        let slot = l.slotFrames[index]
        let p = l.convert(CGPoint(x: slot.midX, y: slot.midY), to: view.layer)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: p.x, y: view.bounds.height - p.y), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        view.rightMouseDown(with: event)
        view.updateNow()
    }

    func testFitSizesTitlesOnlySegmentsToTheirContentWithoutTheFloor() throws {
        let (v, _) = try hosted("""
        VStack(alignment: .leading) {
            Segments(titles: ["A", "B"], selected: 0).id("plain")
            Segments(titles: ["A", "B"], selected: 0, fit: true).id("fit")
        }
        """)
        let plain = try XCTUnwrap(v.element(id: "plain"))
        let fit = try XCTUnwrap(v.element(id: "fit"))
        let l = try layer(v, "fit")
        let content = l.labelLayers.reduce(CGFloat(6)) { $0 + ceil($1.bounds.width) + 32 }
        XCTAssertEqual(plain.frame.width, 2 * 68 + 6)
        XCTAssertEqual(fit.frame.width, content)
        XCTAssertLessThan(fit.frame.width, plain.frame.width)
        XCTAssertEqual(l.slotFrames.map(\.width), l.labelLayers.map { ceil($0.bounds.width) + 32 })
    }

    func testFitSegmentsScrollWhenTheirTitlesDoNotFit() throws {
        let (v, _) = try hosted("""
        VStack(alignment: .leading) {
            Segments(titles: ["Posts", "Media", "Files", "Links", "Voice", "Music", "Groups"], selected: 6, fit: true).id("s")
        }
        """, width: 260)
        let e = try XCTUnwrap(v.element(id: "s"))
        let l = try layer(v)
        XCTAssertEqual(e.frame.width, 260)
        XCTAssertGreaterThan(l.maximumScrollOffset, 0)
        XCTAssertEqual(l.scrollOffset, l.maximumScrollOffset)
    }

    func testATintedGlassDrawsWhiteTitlesAndAWhitePillAtFifteenPercent() throws {
        let (v, _) = try hosted("""
        state tint = nil
        VStack(alignment: .leading) {
            Segments(titles: ["One", "Two"], selected: 0).glass(tint: tint, tintAlpha: 0.88).id("s")
        }
        """)
        let l = try layer(v)
        let standard = try XCTUnwrap(l.selectionLayer.backgroundColor)
        XCTAssertEqual(standard.alpha, 0.075, accuracy: 0.001)
        v.runtime.set("tint", .string("#3B4F7A"))
        v.updateNow()
        let tinted = try XCTUnwrap(l.selectionLayer.backgroundColor?.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil))
        XCTAssertEqual(tinted.alpha, 0.15, accuracy: 0.001)
        XCTAssertEqual(tinted.components?[0] ?? 0, 1, accuracy: 0.001)
        XCTAssertEqual(tinted.components?[2] ?? 0, 1, accuracy: 0.001)
        v.runtime.set("tint", .null)
        v.updateNow()
        XCTAssertEqual(l.selectionLayer.backgroundColor?.alpha ?? 0, 0.075, accuracy: 0.001)
    }

    func testRetainedSegmentActionsCheckTheCurrentOptions() throws {
        let (view, _) = try hosted("""
        state titles = ["All", "Missed", "Outgoing"]
        state filter = 0
        Segments(titles: titles, binding: $filter).id("s")
        """)
        let element = try XCTUnwrap(view.element(id: "s"))
        let actions = view.segmentActions(for: element)
        let outgoing = try XCTUnwrap(actions.last?.handler)
        view.runtime.set("titles", .list([.string("All"), .string("Missed")]))
        view.updateNow()
        XCTAssertFalse(outgoing())
        XCTAssertEqual(view.runtime.value(of: "filter")?.asInt, 0)
        view.runtime.set("titles", .list([.string("All"), .string("Missed"), .string("Incoming")]))
        view.updateNow()
        XCTAssertFalse(outgoing())
        XCTAssertTrue(view.segmentActions(for: element).last?.handler() ?? false)
        XCTAssertEqual(view.runtime.value(of: "filter")?.asInt, 2)
    }

    func testRemovedSegmentCannotBePickedOnRelease() throws {
        let (view, _) = try hosted("""
        state titles = ["All", "Missed", "Outgoing"]
        state filter = 0
        Segments(titles: titles, binding: $filter, position: 0.5).frame(width: 400).id("s")
        """)
        let segments = try layer(view)
        let slot = try XCTUnwrap(segments.slotFrames.last)
        let point = CGPoint(x: slot.midX, y: slot.midY)
        segments.press(at: point)
        view.runtime.set("titles", .list([.string("All"), .string("Missed")]))
        view.updateNow()
        XCTAssertTrue(segments.bounds.contains(point))
        XCTAssertNil(segments.release(at: point))
        XCTAssertEqual(segments.selectedIndex, 0)
        let slots = segments.slotFrames
        XCTAssertEqual(slots.count, 2)
        XCTAssertEqual(segments.selectionLayer.frame, LoomSegmentsGeometry.selectionFrame(at: 0.5, slots: slots))
    }

    func testOnMenuGetsTheSegmentUnderThePointer() throws {
        let (v, window) = try hosted("""
        state picked = -2
        state taps = 0
        VStack(alignment: .leading) {
            Segments(titles: ["One", "Two", "Three"], selected: 0).onMenu { picked = segment }.onTap { taps += 1 }.id("s")
        }
        """)
        try rightClick(v, window, segment: 2)
        XCTAssertEqual(v.runtime.value(of: "picked"), .int(2))
        try rightClick(v, window, segment: 0)
        XCTAssertEqual(v.runtime.value(of: "picked"), .int(0))
        XCTAssertEqual(v.runtime.value(of: "taps"), .int(0))
    }

    func testOnMenuOutsideASegmentsGetsMinusOneAndOtherViewsStillGetTheirPoint() throws {
        let (v, window) = try hosted("""
        state picked = -2
        state px = -1
        VStack(alignment: .leading) {
            Segments(titles: ["One", "Two"], selected: 0).id("s")
            Rect().frame(width: 100, height: 40).onMenu { picked = segment
                px = x }.id("r")
        }
        """)
        let e = try XCTUnwrap(v.element(id: "r"))
        let frame = v.absoluteFrame(e)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: frame.minX + 30, y: v.bounds.height - frame.midY), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        v.rightMouseDown(with: event)
        v.updateNow()
        XCTAssertEqual(v.runtime.value(of: "picked"), .int(-1))
        XCTAssertEqual(v.runtime.value(of: "px")?.asDouble ?? -1, 30, accuracy: 0.5)
    }

    func testOnTapStillHasNoSegmentLocal() {
        XCTAssertThrowsError(try LoomCompiler.compile("""
        state picked = 0
        VStack { Rect().frame(width: 10, height: 10).onTap { picked = segment } }
        """))
    }

    func testOverflowingSegmentsOwnHorizontalSwipes() throws {
        let source = """
        VStack(alignment: .leading) {
            Segments(titles: ["Posts", "Media", "Files", "Links", "Voice", "Music", "Groups"], selected: 0, fit: true).id("s")
        }
        """
        let (narrow, _) = try hosted(source, width: 260)
        let (wide, _) = try hosted(source, width: 900)
        func center(_ v: LoomView) throws -> NSPoint {
            let frame = v.absoluteFrame(try XCTUnwrap(v.element(id: "s")))
            return v.convert(NSPoint(x: frame.midX, y: frame.midY), to: nil)
        }
        XCTAssertTrue(narrow.ownsHorizontalSwipe(atWindowPoint: try center(narrow), edgeZone: { _ in 0 }))
        XCTAssertFalse(wide.ownsHorizontalSwipe(atWindowPoint: try center(wide), edgeZone: { _ in 0 }))
    }

    func testVoiceOverShowMenuOnASegmentOpensItsMenuForThatSegment() throws {
        let (v, _) = try hosted("""
        state picked = -2
        VStack(alignment: .leading) {
            Segments(titles: [["id": "a", "title": "One"], ["id": "b", "title": "Two"]], selected: 0).onMenu { picked = segment }.id("s")
        }.accessibility("Tabs", role: "tabGroup")
        """)
        let group = try XCTUnwrap((v.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }.first { $0.accessibilityRole() == .tabGroup })
        let items = (group.accessibilityChildren() ?? []).compactMap { $0 as? LoomSegmentAccessibilityItem }
        XCTAssertEqual(items.map { $0.accessibilityLabel() ?? "" }, ["One", "Two"])
        XCTAssertEqual(group.accessibilityLabel(), "Tabs")
        XCTAssertTrue(items[1].accessibilityPerformShowMenu())
        v.updateNow()
        XCTAssertEqual(v.runtime.value(of: "picked"), .int(1))
    }

    func testAFractionalPositionScrollsTheMovingPillIntoView() throws {
        let (v, _) = try hosted("""
        state pos = 0
        VStack(alignment: .leading) {
            Segments(titles: ["Posts", "Media", "Files", "Links", "Voice", "Music", "Groups"], selected: 0, position: pos, fit: true).id("s")
        }
        """, width: 260)
        let l = try layer(v)
        XCTAssertEqual(l.scrollOffset, 0)
        v.runtime.set("pos", .double(5.5))
        v.updateNow()
        let pill = l.selectionLayer.frame
        XCTAssertGreaterThan(l.scrollOffset, 0)
        XCTAssertLessThanOrEqual(pill.maxX, l.bounds.width - 3 + 0.5)
        XCTAssertGreaterThanOrEqual(pill.minX, 3 - 0.5)
        let expected = LoomSegmentsGeometry.selectionFrame(at: 5.5, slots: l.slotFrames)
        XCTAssertEqual(pill.midX, expected.midX, accuracy: 0.5)
    }

    func testAPositionGivenWithTheFirstSelectionPlacesThePill() throws {
        let (v, _) = try hosted("""
        VStack(alignment: .leading) {
            Segments(titles: ["One", "Two", "Three"], selected: 1, position: 1.5).id("s")
        }
        """)
        let l = try layer(v)
        let slots = l.slotFrames
        XCTAssertEqual(l.selectionLayer.frame.midX, LoomSegmentsGeometry.selectionFrame(at: 1.5, slots: slots).midX, accuracy: 0.5)
        XCTAssertGreaterThan(l.selectionLayer.frame.midX, slots[1].midX + 1)
    }
}
