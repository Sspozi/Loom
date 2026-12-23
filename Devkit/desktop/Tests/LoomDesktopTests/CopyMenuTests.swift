@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class CopyMenuTests: XCTestCase {
    private let size = CGSize(width: 400, height: 100)
    private var events: [String] = [], copies: [String] = []
    private var copy: (String) -> Bool = { _ in false }

    override func setUp() {
        prepareDesktopText()
        copy = Screen.copy
        Screen.copy = { text in
            self.copies.append(text)
            return true
        }
    }

    override func tearDown() { Screen.copy = copy }

    private func open(_ source: String) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        screen.emitted = { name, args in
            self.events.append(([name] + args.map(\.text)).joined(separator: " "))
            return true
        }
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    private func point(_ screen: Screen, _ word: String) throws -> CGPoint {
        var label: Element?
        screen.change(0) { runtime in
            if runtime.root.kind == .text { label = runtime.root }
            runtime.root.forEachDescendant { if label == nil, $0.kind == .text { label = $0 } }
        }
        let placed = screen.type.placed(try XCTUnwrap(label)), text = placed.text, found = try XCTUnwrap(text.range(of: word))
        let start = text.utf8.distance(from: text.startIndex, to: found.lowerBound)
        let rect = try XCTUnwrap(placed.rects(start..<start + word.utf8.count).first)
        return CGPoint(x: rect.midX, y: rect.midY)
    }

    private func rightClick(_ screen: Screen, _ p: CGPoint) {
        screen.down(p, button: 1, clicks: 1, modifiers: 0)
        screen.up(p, button: 1, clicks: 1, modifiers: 0)
    }

    private func select(_ screen: Screen, _ p: CGPoint) {
        screen.down(p, button: 0, clicks: 2, modifiers: 0)
        screen.up(p, button: 0, clicks: 2, modifiers: 0)
    }

    private func choose(_ screen: Screen) throws {
        let row = try XCTUnwrap(screen.openMenu?.rows.first).frame, p = CGPoint(x: row.midX, y: row.midY)
        XCTAssertEqual(screen.openMenu?.rows.count, 1)
        screen.down(p, button: 0, clicks: 1, modifiers: 0)
        screen.up(p, button: 0, clicks: 1, modifiers: 0)
        XCTAssertNil(screen.openMenu)
    }

    func testTheSelectionIsCopiedFromAnywhereInItsText() throws {
        let screen = try open("Text(\"Hello brave world\").selectable().frame(width: 400, height: 100)")
        rightClick(screen, try point(screen, "world"))
        XCTAssertNil(screen.openMenu)
        select(screen, try point(screen, "brave"))
        for word in ["brave", "world"] {
            rightClick(screen, try point(screen, word))
            XCTAssertEqual(screen.openMenu?.rows.map(\.command), [.copy])
            try choose(screen)
            XCTAssertEqual(screen.selectedText, "brave")
        }
        rightClick(screen, CGPoint(x: 200, y: 5))
        XCTAssertNil(screen.openMenu)
        XCTAssertEqual(copies, ["brave", "brave"])
    }

    func testADoubleClickSelectsTheWholeLink() throws {
        let screen = try open("Text(\"See [our **full** terms](https://example.com/terms) or [telegram.org/blog](https://telegram.org/blog) now\").markdown().selectable().frame(width: 400, height: 100)")
        for (word, selected) in [("full", "our full terms"), ("telegram", "telegram.org/blog"), ("blog", "telegram.org/blog"), ("See", "See"), ("now", "now")] {
            select(screen, try point(screen, word))
            XCTAssertEqual(screen.selectedText, selected)
        }
        let link = try point(screen, "blog"), after = try point(screen, "now")
        screen.down(link, button: 0, clicks: 2, modifiers: 0)
        screen.move(after, held: true)
        XCTAssertEqual(screen.selectedText, "telegram.org/blog now")
        XCTAssertEqual(events, [])
    }

    func testAHiddenContainerDropsTheSelection() throws {
        let screen = try open("""
        state gone = false
        on hide() { gone = true }
        VStack { Text("Hello brave world").selectable().frame(width: 400, height: 100) }.hidden(gone)
        """)
        select(screen, try point(screen, "brave"))
        XCTAssertEqual(screen.selectedText, "brave")
        screen.send("hide")
        screen.frame(size, scale: 1, time: 1)
        XCTAssertNil(screen.selectedText)
    }

    func testALinkCopiesItsAddress() throws {
        let screen = try open("Text(\"See [our **full** terms](https://example.com/terms) now\").markdown().selectable().frame(width: 400, height: 100).onLink { emit(\"link\", url) }")
        rightClick(screen, try point(screen, "full"))
        XCTAssertEqual(screen.openMenu?.rows.map(\.command), [.copyLink])
        XCTAssertEqual(screen.selectedText, "our full terms")
        try choose(screen)
        XCTAssertEqual(copies, ["https://example.com/terms"])
        XCTAssertEqual(events, [])
    }

    func testAClickThatClosesTheMenuOpensNoLink() throws {
        let screen = try open("Text(\"Our [terms](https://example.com/terms) are long\").markdown().selectable().frame(width: 400, height: 100).onLink { emit(\"link\", url) }")
        let link = try point(screen, "terms")
        rightClick(screen, CGPoint(x: link.x + 3, y: link.y))
        XCTAssertNotNil(screen.openMenu)
        for expected in [[], ["link https://example.com/terms"]] {
            screen.down(link, button: 0, clicks: 1, modifiers: 0)
            screen.up(link, button: 0, clicks: 1, modifiers: 0)
            XCTAssertNil(screen.openMenu)
            XCTAssertEqual(events, expected)
        }
    }

    func testATextWithLinkHandlingCopiesTheWordOrAllOfIt() throws {
        let screen = try open("Text(\"Plain footer text\").frame(width: 400, height: 100).onLink { }")
        rightClick(screen, try point(screen, "footer"))
        try choose(screen)
        XCTAssertNil(screen.selectedText)
        rightClick(screen, CGPoint(x: 390, y: try point(screen, "footer").y))
        try choose(screen)
        XCTAssertEqual(copies, ["footer", "Plain footer text"])
    }

    func testARowKeepsItsOwnMenuUntilItsTextHasSomethingToCopy() throws {
        let screen = try open("""
        ZStack { Text("Hello world").selectable().frame(width: 400, height: 100) }.frame(width: 400, height: 100).onMenu { emit("row", x, y) }
        """)
        let word = try point(screen, "world")
        rightClick(screen, word)
        XCTAssertNil(screen.openMenu)
        XCTAssertEqual(events.map { $0.prefix(3) }, ["row"])
        select(screen, word)
        rightClick(screen, word)
        XCTAssertEqual(events.count, 1)
        try choose(screen)
        XCTAssertEqual(copies, ["world"])
    }

    func testTheTextsOwnMenuAndPlainTextStayAsTheyAre() throws {
        let own = try open("Text(\"Hello world\").selectable().frame(width: 400, height: 100).onMenu { emit(\"own\") }")
        select(own, try point(own, "world"))
        rightClick(own, try point(own, "world"))
        XCTAssertNil(own.openMenu)
        XCTAssertEqual(events, ["own"])
        let plain = try open("Text(\"Hello world\").frame(width: 400, height: 100)")
        rightClick(plain, try point(plain, "world"))
        XCTAssertNil(plain.openMenu)
    }

    func testAnOpenMenuTakesTheKeysBeforeTheDocument() throws {
        let screen = try open("""
        on key(name) { emit("key", name) }
        Text("Hello world").selectable().frame(width: 400, height: 100)
        """)
        select(screen, try point(screen, "world"))
        rightClick(screen, try point(screen, "world"))
        XCTAssertTrue(screen.takes("escape", modifiers: 0))
        XCTAssertNil(screen.openMenu)
        XCTAssertEqual(events, [])
    }

    func testTheKeyboardCopiesAndEscapeCloses() throws {
        let screen = try open("Text(\"Hello world\").selectable().frame(width: 400, height: 100)")
        select(screen, try point(screen, "world"))
        rightClick(screen, try point(screen, "world"))
        screen.key("escape", modifiers: 0)
        XCTAssertNil(screen.openMenu)
        XCTAssertEqual(copies, [])
        rightClick(screen, try point(screen, "world"))
        screen.key("down", modifiers: 0)
        screen.key("enter", modifiers: 0)
        XCTAssertEqual(copies, ["world"])
    }
}
