import AppKit
import LoomCompiler
import LoomCore
import XCTest
@testable import LoomUI

final class OpeningPressTests: XCTestCase {
    private final class Window: NSWindow {
        var rightEvents: [NSEvent.EventType] = []
        var onMouseUp: ((NSEvent) -> Void)?
        override var canBecomeKey: Bool { true }

        override func sendEvent(_ event: NSEvent) {
            if event.type == .leftMouseUp { onMouseUp?(event) }
            if [.rightMouseDown, .rightMouseDragged, .rightMouseUp].contains(event.type) { rightEvents.append(event.type) }
            super.sendEvent(event)
        }
    }

    private func opener(action: String, present: @escaping (LoomView) -> Void) throws -> (Window, LoomView, NSPoint) {
        _ = NSApplication.shared
        let libraries = LoomLibraries([LoomLibrary(name: "ui", summary: "Presentation", functions: [
            LoomFunction(action, kind: .action, access: .app, summary: "Show the overlay")
        ])])
        libraries.implementAction("ui.\(action)") { _, call in
            if let view = call.origin as? LoomView { present(view) }
        }
        let document = try LoomCompiler.compile("""
        import ui
        state opened = false
        ZStack(alignment: .topLeading) {
            if !opened {
                Rect().frame(width: 100, height: 30).id("opener").tapOnPress()
                    .onTap { ui.\(action)(); opened = true }
            } else {
                Rect().frame(width: 100, height: 30).offset(x: 100, y: 60).id("replacement")
            }
        }
        """, libraries: libraries, trust: .app)
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let frame = NSRect(x: 200, y: 200, width: 360, height: 240)
        let window = Window(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = LoomView(document: document, context: context, frame: NSRect(origin: .zero, size: frame.size), trust: .app)
        window.contentView = view
        window.orderFront(nil)
        view.updateNow()
        let rect = view.rect(of: try XCTUnwrap(view.element(id: "opener")))
        return (window, view, view.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil))
    }

    private func event(_ type: NSEvent.EventType, _ point: NSPoint, in window: NSWindow, number: Int) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: TimeInterval(number), windowNumber: window.windowNumber, context: nil, eventNumber: number, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
    }

    private func menu(consumeOutsideClick: Bool = false) throws -> LoomMenuPresenter {
        let document = try LoomCompiler.compile("""
        VStack(spacing: 0) {
            Text("First").frame(width: 120, height: 30).id("menu.0").onTap { emit("menuPick", 0) }
            Text("Second").frame(width: 120, height: 30).id("menu.1").onTap { emit("menuPick", 1) }
        }
        """)
        return LoomMenuPresenter(entries: [LoomMenuEntry(title: "First"), LoomMenuEntry(title: "Second")], style: .init(backdrop: .veil, dark: false, fill: CGColor(gray: 1, alpha: 1), consumeOutsideClick: consumeOutsideClick)) { _ in
            LoomView(document: document)
        }
    }

    func testOutsideRightClickDoesNotOpenAnotherContextMenu() throws {
        let menu = try menu(consumeOutsideClick: true)
        let (window, view, point) = try opener(action: "menu") { _ in }
        defer { menu.close(); window.close() }
        menu.show(event: try event(.rightMouseUp, point, in: window, number: 1), from: view)
        NSApp.sendEvent(try event(.rightMouseDown, point, in: window, number: 2))
        XCTAssertTrue(menu.isClosed)
        NSApp.sendEvent(try event(.rightMouseDragged, point, in: window, number: 3))
        NSApp.sendEvent(try event(.rightMouseUp, point, in: window, number: 4))
        XCTAssertTrue(window.rightEvents.isEmpty)
        NSApp.sendEvent(try event(.rightMouseDown, point, in: window, number: 5))
        XCTAssertEqual(window.rightEvents, [.rightMouseDown])
    }

    func testOutsideClickDismissesWithoutActivatingTheOpener() throws {
        for consume in [true, false] {
            let menu = try menu(consumeOutsideClick: consume)
            var actions = 0, releases = 0
            let (window, view, point) = try opener(action: "menu") { _ in actions += 1 }
            defer { menu.close(); window.close() }
            window.onMouseUp = { _ in releases += 1 }
            menu.show(event: try event(.rightMouseUp, point, in: window, number: 1), from: view)
            NSApp.sendEvent(try event(.leftMouseDown, point, in: window, number: 2))
            XCTAssertEqual(menu.isClosed, consume)
            NSApp.sendEvent(try event(.leftMouseUp, point, in: window, number: 3))
            XCTAssertEqual(actions, consume ? 0 : 1)
            if consume {
                XCTAssertEqual(releases, 0)
                NSApp.sendEvent(try event(.leftMouseDown, point, in: window, number: 4))
                NSApp.sendEvent(try event(.leftMouseUp, point, in: window, number: 5))
                XCTAssertEqual(actions, 1)
            }
        }
    }

    func testPressMenuStaysOpenThroughOpeningClickAndRerender() throws {
        let menu = try menu()
        let (window, view, point) = try opener(action: "menu") { view in
            if let event = view.pressTapEvent?.appKitEvent { menu.show(event: event, from: view) }
        }
        defer { menu.close(); window.close() }
        var picks: [[Int]] = []
        menu.onPick = { picks.append($0) }

        let down = try event(.leftMouseDown, point, in: window, number: 1)
        view.mouseDown(with: down)
        XCTAssertEqual(menu.windows.count, 1)
        view.updateNow()
        XCTAssertNil(view.element(id: "opener"))
        XCTAssertNotNil(view.element(id: "replacement"))
        NSApp.sendEvent(down)
        NSApp.sendEvent(try event(.leftMouseUp, point, in: window, number: 2))
        XCTAssertFalse(menu.isClosed)
        XCTAssertEqual(picks, [])

        let outside = NSPoint(x: window.frame.width - 10, y: 10)
        NSApp.sendEvent(try event(.leftMouseDown, outside, in: window, number: 3))
        NSApp.sendEvent(try event(.leftMouseUp, outside, in: window, number: 4))
        XCTAssertTrue(menu.isClosed)
    }

    func testPressDragReleaseSelectsMenuItem() throws {
        let menu = try menu()
        let (window, view, point) = try opener(action: "menu") { view in
            if let event = view.pressTapEvent?.appKitEvent { menu.show(event: event, from: view) }
        }
        defer { menu.close(); window.close() }
        var picks: [[Int]] = []
        menu.onPick = { picks.append($0) }

        view.mouseDown(with: try event(.leftMouseDown, point, in: window, number: 1))
        let level = try XCTUnwrap(menu.levels.first)
        let row = level.content.rect(of: try XCTUnwrap(level.content.element(id: "menu.1")))
        let item = level.content.convert(NSPoint(x: row.midX, y: row.midY), to: nil)
        let target = window.convertPoint(fromScreen: level.window.convertPoint(toScreen: item))
        NSApp.sendEvent(try event(.leftMouseDragged, target, in: window, number: 2))
        XCTAssertTrue(picks.isEmpty)
        NSApp.sendEvent(try event(.leftMouseUp, target, in: window, number: 3))
        XCTAssertEqual(picks, [[1]])
        XCTAssertTrue(menu.isClosed)
    }

    func testMenuPresentedAfterTheTapStillOwnsTheOpeningRelease() throws {
        let menu = try menu()
        let (window, view, point) = try opener(action: "menu") { _ in }
        defer { menu.close(); window.close() }
        var picks: [[Int]] = []
        menu.onPick = { picks.append($0) }

        view.mouseDown(with: try event(.leftMouseDown, point, in: window, number: 1))
        view.updateNow()
        menu.show(event: try XCTUnwrap(view.pressTapEvent?.appKitEvent), from: view)
        let level = try XCTUnwrap(menu.levels.first)
        let row = level.content.rect(of: try XCTUnwrap(level.content.element(id: "menu.0")))
        let item = level.content.convert(NSPoint(x: row.midX, y: row.midY), to: nil)
        let screenPoint = window.convertPoint(toScreen: point)
        level.window.setFrameOrigin(NSPoint(x: screenPoint.x - item.x, y: screenPoint.y - item.y))
        NSApp.sendEvent(try event(.leftMouseUp, item, in: level.window, number: 2))
        XCTAssertFalse(menu.isClosed)
        XCTAssertEqual(picks, [])
        XCTAssertNil(view.pressTapEvent)
    }

    func testPressPopoverStaysOpenWhenTheAnchorMovesBeforeMouseUp() throws {
        let popover = NSPopover()
        popover.animates = false
        let controller = NSViewController()
        controller.view = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 60))
        popover.contentViewController = controller
        let anchor = NSView()
        let (window, view, point) = try opener(action: "popover") { view in
            LoomView.protectOpeningPress(in: view.window)
            guard let element = view.element(id: "opener") else { return }
            anchor.frame = view.rect(of: element)
            view.addSubview(anchor)
            popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
        }
        defer { popover.close(); window.close() }
        window.makeKey()
        window.onMouseUp = { [weak popover, weak anchor] event in
            guard let anchor, !anchor.bounds.contains(anchor.convert(event.locationInWindow, from: nil)) else { return }
            popover?.close()
        }

        view.mouseDown(with: try event(.leftMouseDown, point, in: window, number: 1))
        XCTAssertTrue(popover.isShown)
        view.updateNow()
        anchor.frame = view.rect(of: try XCTUnwrap(view.element(id: "replacement")))
        XCTAssertFalse(anchor.frame.contains(view.convert(point, from: nil)))
        NSApp.sendEvent(try event(.leftMouseUp, point, in: window, number: 2))
        XCTAssertTrue(popover.isShown)

        NSApp.sendEvent(try event(.leftMouseDown, point, in: window, number: 3))
        NSApp.sendEvent(try event(.leftMouseUp, point, in: window, number: 4))
        XCTAssertFalse(popover.isShown)
    }
}
