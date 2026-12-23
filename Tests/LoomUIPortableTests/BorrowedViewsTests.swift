import LoomCore
import XCTest

final class BorrowedViewsTests: XCTestCase {
    private final class Window {}

    private final class View {
        let name: String
        var children: [View] = []
        init(_ name: String) { self.name = name }
    }

    private typealias Borrowed = BorrowedViews<View, Window>

    private let home = View("home"), a = View("a"), b = View("b"), c = View("c")
    private let frame = CGRect(x: 1, y: 2, width: 3, height: 4)

    override func setUp() { home.children = [a, b, c] }

    private func borrow(_ view: View, _ borrowed: inout Borrowed) {
        borrowed.borrow(view, frame: frame, home: home, siblings: home.children, window: nil)
        home.children.removeAll { $0 === view }
    }

    private func giveBack(_ view: View, _ borrowed: inout Borrowed) throws {
        let (place, frame) = try XCTUnwrap(borrowed.giveBack(view, siblings: \.children))
        XCTAssertEqual(frame, self.frame)
        switch place {
        case let .above(sibling, parent): try parent.children.insert(view, at: XCTUnwrap(parent.children.firstIndex { $0 === sibling }) + 1)
        case let .bottom(parent): parent.children.insert(view, at: 0)
        case .content, .nowhere: XCTFail("the view has a home")
        }
    }

    private var order: String { home.children.map(\.name).joined() }

    func testAViewReturnsToItsPlaceAmongItsSiblings() throws {
        for view in [a, b, c] {
            var borrowed = Borrowed()
            borrow(view, &borrowed)
            XCTAssertTrue(borrowed.contains(view))
            try giveBack(view, &borrowed)
            XCTAssertEqual(order, "abc")
            XCTAssertFalse(borrowed.contains(view))
            XCTAssertNil(borrowed.giveBack(view, siblings: \.children))
        }
    }

    func testViewsGivenBackLastFirstKeepTheirOrder() throws {
        for views in [[a, b, c], [c, b, a], [b, c, a], [b, a, c]] {
            var borrowed = Borrowed()
            for view in views { borrow(view, &borrowed) }
            XCTAssertEqual(borrowed.lastFirst.map(\.name), views.reversed().map(\.name))
            for view in borrowed.lastFirst { try giveBack(view, &borrowed) }
            XCTAssertEqual(order, "abc")
        }
    }

    func testViewsGivenBackInAnyOrderKeepTheirOrder() throws {
        let orders = [[a, b, c], [a, c, b], [b, a, c], [b, c, a], [c, a, b], [c, b, a]]
        for taken in orders {
            for returned in orders {
                var borrowed = Borrowed()
                for view in taken { borrow(view, &borrowed) }
                for view in returned { try giveBack(view, &borrowed) }
                XCTAssertEqual(order, "abc")
            }
        }
    }

    func testAViewStaysAboveItsOtherSiblingsWhenItsNeighbourIsGone() throws {
        var borrowed = Borrowed()
        borrow(c, &borrowed)
        borrow(b, &borrowed)
        XCTAssertTrue(borrowed.release(b))
        try giveBack(c, &borrowed)
        XCTAssertEqual(order, "ac")
    }

    func testAViewFromAnotherHomeIsNotASibling() throws {
        let other = View("other")
        other.children = [View("d")]
        var borrowed = Borrowed()
        borrowed.borrow(other.children[0], frame: frame, home: other, siblings: other.children, window: nil)
        other.children = []
        borrow(a, &borrowed)
        borrow(b, &borrowed)
        try giveBack(b, &borrowed)
        XCTAssertEqual(order, "bc")
        try giveBack(a, &borrowed)
        XCTAssertEqual(order, "abc")
    }

    func testAWindowTakesItsContentBackWhileItLives() throws {
        var borrowed = Borrowed(), window: Window? = Window()
        borrowed.borrow(a, frame: frame, home: home, siblings: home.children, window: window)
        borrowed.borrow(b, frame: frame, home: nil, siblings: [], window: nil)
        guard case let .content(owner)? = borrowed.giveBack(a, siblings: \.children)?.place else { return XCTFail("the window lost its content") }
        XCTAssertTrue(owner === window)
        guard case .nowhere? = borrowed.giveBack(b, siblings: \.children)?.place else { return XCTFail("the view had no home") }
        borrowed.borrow(a, frame: frame, home: home, siblings: home.children, window: Window())
        window = nil
        guard case .bottom? = borrowed.giveBack(a, siblings: \.children)?.place else { return XCTFail("a closed window cannot take the view") }
    }

    func testAReleasedViewIsForgottenAndASecondLoanKeepsTheFirstPlace() throws {
        var borrowed = Borrowed()
        borrow(b, &borrowed)
        borrowed.borrow(b, frame: .zero, home: nil, siblings: [], window: nil)
        try giveBack(b, &borrowed)
        XCTAssertEqual(order, "abc")
        borrow(b, &borrowed)
        XCTAssertTrue(borrowed.release(b))
        XCTAssertFalse(borrowed.release(b))
        XCTAssertTrue(borrowed.lastFirst.isEmpty)
    }
}
