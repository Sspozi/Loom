import LoomCompiler
import LoomCore
import XCTest

final class HoverHandlerTests: XCTestCase {
    private let source = """
    VStack {
        Rect().id("a").onHover { emit("a", hovering, x, y) }
        Rect().id("b").onHover { emit("b", hovering, x, y) }
        Rect().id("plain").onHover { emit("plain", hovering) }
        Rect().id("quiet")
    }
    """

    private final class Pointer {
        let runtime: LoomRuntime
        let handler: LoomHoverHandler
        var events: [String] = []
        var searches = 0
        var leave: CGPoint? = CGPoint(x: -1, y: -2)
        var onEvent: ((Pointer) -> Void)?
        var onSearch: ((Pointer) -> Void)?

        init(_ source: String) throws {
            runtime = LoomRuntime(document: try LoomCompiler.compile(source), trust: .app)
            handler = LoomHoverHandler()
        }

        func element(_ id: String) throws -> Element {
            var found: Element?
            runtime.root.forEachDescendant { if $0.style.id == id { found = $0 } }
            return try XCTUnwrap(found)
        }

        func update(_ id: String?, _ x: CGFloat = 0, _ y: CGFloat = 0, _ cause: LoomHoverHandler.Cause = .move) throws {
            handler.update(try id.map { (try element($0), CGPoint(x: x, y: y)) }, cause: cause, leavingAt: { _ in leave }, perform: { _, e, arguments in
                events.append(([e.style.id] + arguments.enumerated().map { $0.offset == 0 ? ($0.element.isTruthy ? "in" : "out") : "\(Int($0.element.asDouble ?? -99))" }).joined(separator: " "))
                onEvent?(self)
            }, searchAgain: {
                searches += 1
                onSearch?(self)
            })
        }
    }

    func testAMoveTellsTheOldViewBeforeTheNewOne() throws {
        let pointer = try Pointer(source)
        try pointer.update("a", 1, 2)
        try pointer.update("a", 1, 2)
        try pointer.update("b", 3, 4)
        try pointer.update("plain", 5, 6)
        try pointer.update("plain", 7, 8)
        try pointer.update(nil)
        try pointer.update(nil)
        XCTAssertEqual(pointer.events, ["a in 1 2", "a in 1 2", "a out -1 -2", "b in 3 4", "b out -1 -2", "plain in", "plain out"])
        XCTAssertEqual(pointer.searches, 0)
        XCTAssertNil(pointer.handler.element)
    }

    func testAViewThatCannotSayWhereThePointerLeftGetsTheLastPoint() throws {
        let pointer = try Pointer(source)
        pointer.leave = nil
        try pointer.update("a", 1, 2)
        try pointer.update(nil)
        XCTAssertEqual(pointer.events, ["a in 1 2", "a out 1 2"])
    }

    func testMovingContentRepeatsNothingThatStayedInPlace() throws {
        let pointer = try Pointer(source)
        try pointer.update("a", 1, 2, .content)
        try pointer.update("a", 1, 2, .content)
        XCTAssertEqual(pointer.events, ["a in 1 2"])
        try pointer.update("a", 1, 3, .content)
        XCTAssertEqual(pointer.events, ["a in 1 2", "a in 1 3"])
    }

    func testMovingContentLooksAgainAfterTheOldViewReacted() throws {
        let pointer = try Pointer(source)
        try pointer.update("a", 1, 2)
        pointer.onSearch = { try? $0.update("plain", 0, 0, .content) }
        try pointer.update("b", 3, 4, .content)
        XCTAssertEqual(pointer.events, ["a in 1 2", "a out -1 -2", "plain in"])
        XCTAssertEqual(pointer.searches, 1)
        XCTAssertTrue(pointer.handler.element === (try pointer.element("plain")))
    }

    func testAViewFoundWhileTheOldOneReactsIsNotSearchedAgain() throws {
        let pointer = try Pointer(source)
        try pointer.update("a", 1, 2)
        pointer.onEvent = {
            $0.onEvent = nil
            try? $0.update("b", 9, 9, .content)
        }
        try pointer.update("plain", 0, 0, .content)
        XCTAssertEqual(pointer.events, ["a in 1 2", "a out -1 -2", "b in 9 9"])
        XCTAssertEqual(pointer.searches, 0)
    }

    func testOnlyAKeepingHandlerHoldsARemovedView() throws {
        func hovered(keeps: Bool) throws -> LoomHoverHandler {
            let pointer = try Pointer(source), handler = LoomHoverHandler(keepsElement: keeps)
            handler.update((try pointer.element("a"), .zero), cause: .move, leavingAt: { _ in nil }, perform: { _, _, _ in }, searchAgain: {})
            XCTAssertNotNil(handler.element)
            return handler
        }
        XCTAssertNotNil(try hovered(keeps: true).element)
        XCTAssertNil(try hovered(keeps: false).element)
    }
}
