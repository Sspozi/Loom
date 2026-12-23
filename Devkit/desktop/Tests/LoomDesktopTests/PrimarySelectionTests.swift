@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class PrimarySelectionTests: XCTestCase {
    private let size = CGSize(width: 300, height: 120)
    private let offer = Screen.offerSelection, paste = Screen.pasteSelection, copy = Screen.copy
    private var offered: [String] = []
    private var copied: [String] = []
    private var pastes = 0
    private var events: [String] = []

    override func setUp() {
        Screen.offerSelection = { [unowned self] in offered.append($0) }
        Screen.pasteSelection = { [unowned self] in pastes += 1 }
        Screen.copy = { [unowned self] in copied.append($0); return true }
    }

    override func tearDown() { (Screen.offerSelection, Screen.pasteSelection, Screen.copy) = (offer, paste, copy) }

    private func open(_ body: String) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile("state shown = \"alpha beta\"\nZStack(alignment: .topLeading) { \(body) }"), title: "", size: size, state: [:])
        screen.emitted = { [unowned self] name, arguments in events.append(([name] + arguments.map(\.text)).joined(separator: " ")); return true }
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    private func press(_ screen: Screen, _ p: CGPoint, to end: CGPoint? = nil, button: UInt32 = 0, clicks: Int = 1, modifiers: UInt32 = 0) {
        screen.down(p, button: button, clicks: clicks, modifiers: modifiers)
        if let end { screen.move(end, held: true) }
        screen.up(end ?? p, button: button, clicks: clicks, modifiers: modifiers)
        screen.frame(size, scale: 1, time: 0)
    }

    private let field = "TextField(\"Name\", text: $shown).id(\"name\").frame(width: 300, height: 40).onChange { emit(\"name\", shown) }"
    private let left = CGPoint(x: 3, y: 20), right = CGPoint(x: 290, y: 20)

    func testAMouseSelectionInAFieldIsOffered() throws {
        prepareDesktopText()
        let screen = try open(field)
        press(screen, right)
        XCTAssertEqual(offered, [])
        press(screen, left, to: right)
        press(screen, left, clicks: 2)
        press(screen, left, clicks: 3)
        XCTAssertEqual(offered, ["alpha beta", "alpha", "alpha beta"])
        press(screen, left)
        screen.key("a", modifiers: 0)
        XCTAssertEqual(offered.count, 3)
        XCTAssertEqual(copied, [])
    }

    func testAMouseSelectionInTextIsOffered() throws {
        prepareDesktopText()
        let screen = try open("Text(shown).selectable().frame(width: 300, height: 40, alignment: .leading)")
        press(screen, CGPoint(x: 3, y: 20))
        XCTAssertEqual(offered, [])
        press(screen, CGPoint(x: 3, y: 20), clicks: 2)
        press(screen, CGPoint(x: 1, y: 20), to: right)
        XCTAssertEqual(offered, ["alpha", "alpha beta"])
        press(screen, CGPoint(x: 3, y: 20), clicks: 2)
        press(screen, CGPoint(x: 299, y: 20), modifiers: 1)
        XCTAssertEqual(offered.last, "alpha beta")
        XCTAssertEqual(offered.count, 4)
        XCTAssertEqual(copied, [])
    }

    func testSecretTextIsNeverOffered() throws {
        for body in [
            "TextField(\"Password\", text: $shown).secure().frame(width: 300, height: 40)",
            "TextField(\"Password\").secretField(\"password\").frame(width: 300, height: 40)",
            "KeyEntry(text: shown, selection: [0, 5]).frame(width: 300, height: 40).onChange { emit(\"edit\", newValue) }",
        ] {
            let screen = try open(body)
            press(screen, left)
            screen.type("hidden")
            for clicks in 1...3 { press(screen, left, to: right, clicks: clicks) }
            press(screen, left, clicks: 2)
        }
        XCTAssertEqual(offered, [])
    }

    func testAMiddleClickPastesAtThePointer() throws {
        prepareDesktopText()
        let screen = try open(field)
        var session: UInt32?
        screen.onFieldSync = { field, _ in session = field?.session }
        press(screen, left, button: 2)
        XCTAssertEqual(pastes, 1)
        XCTAssertTrue(screen.editing)
        screen.edit(4, session: try XCTUnwrap(session), range: nil, text: "new ", selected: nil)
        XCTAssertEqual(events, ["name new alpha beta"])
        press(screen, left, clicks: 3)
        press(screen, right, button: 2)
        screen.edit(4, session: try XCTUnwrap(session), range: nil, text: "!", selected: nil)
        XCTAssertEqual(events.last, "name new alpha beta!")
        XCTAssertEqual(offered, ["new alpha beta"])
    }

    func testAMiddleClickNeedsAFieldThatTakesText() throws {
        for body in [field + ".disabled(true)", field + ".busy(true)", "Rect().frame(width: 300, height: 40).onTap { emit(\"tap\") }", "Text(shown).selectable()"] {
            let screen = try open(body)
            press(screen, left, button: 2)
            XCTAssertFalse(screen.editing)
        }
        XCTAssertEqual(pastes, 0)
        XCTAssertEqual(events, [])
        Screen.pasteSelection = nil
        Screen.offerSelection = nil
        let screen = try open(field)
        press(screen, left, button: 2)
        XCTAssertFalse(screen.editing)
        press(screen, left, clicks: 2)
        XCTAssertEqual(offered, [])
    }

    func testTheClearButtonOfASearchFieldOffersNothing() throws {
        let screen = try open("SearchField(\"Search\", text: $shown).frame(width: 300, height: 40).onChange { emit(\"search\", shown) }")
        press(screen, CGPoint(x: 60, y: 20), clicks: 3)
        XCTAssertEqual(offered, ["alpha beta"])
        press(screen, CGPoint(x: 286, y: 20))
        XCTAssertEqual(events, ["search "])
        XCTAssertEqual(offered, ["alpha beta"])
    }

    func testAMiddleClickLeavesAFieldThatDeclinesTheFocus() throws {
        let screen = try open("TextField(\"Name\", text: $shown).frame(width: 300, height: 40).takesFocus(false)")
        press(screen, left, button: 2)
        XCTAssertFalse(screen.editing)
        XCTAssertEqual(pastes, 0)
    }
}
