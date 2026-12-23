@testable import LoomNavigation
import XCTest

final class ScreenNavigationTests: XCTestCase {
    private final class Item {}

    func testATurnLocksUntilItsScreenArrives() {
        let root = Item(), chat = Item()
        var navigation = ScreenNavigation(root: root)
        XCTAssertNil(navigation.previous)
        navigation.stack.insert(chat, at: 1)
        XCTAssertTrue(navigation.previous === root)
        XCTAssertTrue(navigation.displayed === root)
        let turn = navigation.begin(chat)
        XCTAssertTrue(navigation.isLocked)
        XCTAssertFalse(navigation.hasLeft(turn))
        XCTAssertFalse(navigation.isCurrent(turn))
        navigation.show(turn)
        XCTAssertTrue(navigation.displayed === chat)
        XCTAssertTrue(navigation.hasLeft(turn))
        XCTAssertTrue(navigation.isCurrent(turn))
        navigation.unlock(after: turn)
        XCTAssertFalse(navigation.isLocked)
    }

    func testAnOlderTurnNeitherArrivesNorUnlocks() {
        let root = Item(), chat = Item(), profile = Item()
        var navigation = ScreenNavigation(root: root)
        let first = navigation.begin(chat)
        navigation.show(first)
        let second = navigation.begin(profile)
        XCTAssertFalse(navigation.isCurrent(first))
        navigation.unlock(after: first)
        XCTAssertTrue(navigation.isLocked)
        navigation.show(second)
        XCTAssertTrue(navigation.isCurrent(second))
        let back = navigation.begin(chat)
        navigation.show(back)
        XCTAssertFalse(navigation.isCurrent(first))
        XCTAssertTrue(navigation.isCurrent(back))
    }

    func testAReturnToTheSameScreenHasNotLeftIt() {
        let root = Item()
        var navigation = ScreenNavigation(root: root)
        let turn = navigation.begin(root)
        navigation.show(turn)
        XCTAssertFalse(navigation.hasLeft(turn))
        XCTAssertTrue(navigation.isCurrent(turn))
    }

    func testAScreenGetsItsFocusBackOnce() {
        let chat = Item(), profile = Item(), page = Item(), field = Item()
        var focus = ScreenFocus<Item>()
        focus.remember(nil, for: chat, page: page) { _ in true }
        focus.remember(page, for: chat, page: page) { _ in true }
        focus.remember(field, for: chat, page: page) { _ in false }
        XCTAssertEqual(focus.count, 0)
        focus.remember(field, for: chat, page: page) { $0 === field }
        XCTAssertNil(focus.take(for: profile) { _ in true })
        XCTAssertTrue(focus.take(for: chat) { _ in true } === field)
        XCTAssertNil(focus.take(for: chat) { _ in true })
    }

    func testAFocusThatCannotReturnIsForgotten() {
        let chat = Item(), page = Item(), field = Item()
        var focus = ScreenFocus<Item>()
        focus.remember(field, for: chat, page: page) { _ in true }
        XCTAssertNil(focus.take(for: chat) { _ in false })
        XCTAssertEqual(focus.count, 0)
        focus.remember(field, for: chat, page: page) { _ in true }
        focus.forget(chat)
        XCTAssertNil(focus.take(for: chat) { _ in true })
    }

    func testARememberedViewIsNotKeptAlive() {
        let chat = Item(), page = Item()
        var focus = ScreenFocus<Item>()
        weak var gone: Item?
        do {
            let field = Item()
            gone = field
            focus.remember(field, for: chat, page: page) { _ in true }
        }
        XCTAssertNil(gone)
        XCTAssertNil(focus.take(for: chat) { _ in true })
    }
}
