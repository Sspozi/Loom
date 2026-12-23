@testable import LoomDesktop
import LoomCore
import XCTest

final class HostMenuTests: XCTestCase {
    private let size = CGSize(width: 400, height: 300)
    private var events: [String] = []
    private var folder = URL(fileURLWithPath: NSTemporaryDirectory())

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "".write(to: folder.appendingPathComponent("prelude.loom"), atomically: true, encoding: .utf8)
        try """
        [{"name": "ui", "summary": "Host", "functions": [
          {"name": "menu", "summary": "Menu", "kind": "action", "access": "user", "parameters": ["event", "items", "hoverEvent", "options"], "parameterTypes": ["string", "[any]", "string", "record"], "optional": 2},
          {"name": "menu", "summary": "Menu", "kind": "async", "access": "user", "parameters": ["items"], "parameterTypes": ["[any]"], "returnType": "any"},
          {"name": "menuUpdate", "summary": "Update", "kind": "action", "access": "user", "parameters": ["items"], "parameterTypes": ["[any]"]}
        ]}]
        """.write(to: folder.appendingPathComponent("TelegramLibraries.json"), atomically: true, encoding: .utf8)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func open(_ source: String) throws -> Screen {
        let page = folder.appendingPathComponent(UUID().uuidString + ".loom")
        try ("import ui\n" + source).write(to: page, atomically: true, encoding: .utf8)
        let screen = try Screen(Options([page.path, "--prelude", folder.appendingPathComponent("prelude.loom").path]))
        screen.clock.uptime = { 0 }
        screen.emitted = { name, args in
            self.events.append(([name] + args.map(\.text)).joined(separator: " "))
            return true
        }
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    private func page(_ items: String) -> String {
        """
        on picked(id) { emit("pick", id) }
        on opened() { emit("open") }
        on closed() { emit("close") }
        Rect().fillWidth().fillHeight().onMenu { ui.menu("picked", \(items), "", ["open": "opened", "close": "closed"]) }.onTap { emit("tap") }
        """
    }

    private let actions = """
    ["Reply", ["separator": true], ["title": "Info", "header": true], ["title": "Pin", "id": "pin", "enabled": false], ["title": "Mute", "id": "mute", "items": [["title": "Hour", "id": 60], ["title": "Day", "id": 1440]]], ["title": "Delete", "id": "delete", "destructive": true]]
    """

    private func click(_ screen: Screen, _ p: CGPoint, button: UInt32 = 0) {
        screen.move(p, held: false)
        screen.down(p, button: button, clicks: 1, modifiers: 0)
        screen.up(p, button: button, clicks: 1, modifiers: 0)
    }

    private func middle(_ screen: Screen, _ level: Int, _ row: Int) throws -> CGPoint {
        let frame = try XCTUnwrap(screen.hostMenu).levels[level].frame(of: row)
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    private func element(_ id: String, in screen: Screen) -> Element? {
        func find(_ e: Element) -> Element? { e.style.id == id ? e : e.children.lazy.compactMap(find).first }
        return find(screen.runtime.root)
    }

    private func delivered() -> [String] {
        for _ in 0..<3 {
            let turn = expectation(description: "main queue")
            DispatchQueue.main.async { turn.fulfill() }
            wait(for: [turn], timeout: 10)
        }
        return events
    }

    private func titles(_ screen: Screen, _ level: Int = 0) -> [String] { screen.hostMenu?.levels[level].entries.map(\.title) ?? [] }

    func testARightClickOpensTheMenuAndAPickRunsItsHandler() throws {
        let screen = try open(page(actions)), point = CGPoint(x: 40, y: 30)
        click(screen, point, button: 1)
        XCTAssertEqual(titles(screen), ["Reply", "", "Info", "Pin", "Mute", "Delete"])
        XCTAssertEqual(screen.hostMenu?.levels.first?.frame.origin, point)
        XCTAssertEqual(delivered(), ["open"])
        for row in [1, 2, 3] {
            click(screen, try middle(screen, 0, row))
            XCTAssertNotNil(screen.hostMenu)
        }
        click(screen, try middle(screen, 0, 5))
        XCTAssertNil(screen.hostMenu)
        click(screen, point, button: 1)
        click(screen, try middle(screen, 0, 0))
        XCTAssertEqual(delivered(), ["open", "pick delete", "close", "open", "pick 0", "close"])
    }

    func testAClickOutsideOnlyClosesTheMenuAndARightClickMovesIt() throws {
        let screen = try open(page(actions))
        click(screen, CGPoint(x: 40, y: 30), button: 1)
        click(screen, CGPoint(x: 380, y: 20))
        XCTAssertNil(screen.hostMenu)
        XCTAssertEqual(delivered(), ["open", "close"])
        click(screen, CGPoint(x: 40, y: 30), button: 1)
        click(screen, CGPoint(x: 220, y: 40), button: 1)
        XCTAssertEqual(screen.hostMenu?.levels.first?.frame.origin, CGPoint(x: 220, y: 40))
        XCTAssertEqual(delivered(), ["open", "close", "open", "close", "open"])
    }

    func testAClickThatClosesTheMenuOpensNoLink() throws {
        prepareDesktopText()
        let screen = try open("""
        on picked(id) { emit("pick", id) }
        ZStack(alignment: .topLeading) {
            Text("[A long link that fills the line](https://example.com)").markdown().frame(width: 400, height: 40).onLink { emit("link") }.onMenu { ui.menu("picked", ["One"]) }
        }
        """)
        let point = CGPoint(x: 40, y: 20), beside = CGPoint(x: 38, y: 20)
        click(screen, point)
        XCTAssertEqual(delivered(), ["link"])
        click(screen, point, button: 1)
        XCTAssertNotNil(screen.hostMenu)
        click(screen, beside)
        XCTAssertNil(screen.hostMenu)
        XCTAssertEqual(delivered(), ["link"])
        click(screen, beside)
        XCTAssertEqual(delivered(), ["link", "link"])
    }

    func testAnAwaitedMenuReturnsThePickOrNil() throws {
        let screen = try open("""
        Rect().fillWidth().fillHeight().onTap { let picked = await ui.menu([["title": "One", "id": "one"], "Two"]); emit("got", picked ?? "none") }
        """)
        click(screen, CGPoint(x: 40, y: 30))
        click(screen, try middle(screen, 0, 1))
        click(screen, CGPoint(x: 40, y: 30))
        XCTAssertTrue(screen.takes("escape", modifiers: 0))
        XCTAssertNil(screen.hostMenu)
        XCTAssertEqual(delivered(), ["got 1", "got none"])
    }

    func testRestingOnARowOpensItsSubmenuAndLeavingClosesIt() throws {
        let screen = try open(page(actions))
        click(screen, CGPoint(x: 40, y: 30), button: 1)
        screen.move(try middle(screen, 0, 4), held: false)
        screen.frame(size, scale: 1, time: 0.1)
        XCTAssertEqual(screen.hostMenu?.levels.count, 1)
        screen.frame(size, scale: 1, time: 0.2)
        XCTAssertEqual(titles(screen, 1), ["Hour", "Day"])
        let levels = try XCTUnwrap(screen.hostMenu).levels
        XCTAssertGreaterThan(levels[1].frame.midX, levels[0].frame.maxX)
        screen.move(try middle(screen, 0, 0), held: false)
        screen.move(try middle(screen, 1, 1), held: false)
        screen.frame(size, scale: 1, time: 0.5)
        XCTAssertEqual(screen.hostMenu?.levels.count, 2)
        screen.move(try middle(screen, 0, 0), held: false)
        screen.frame(size, scale: 1, time: 0.7)
        XCTAssertEqual(screen.hostMenu?.levels.count, 1)
        screen.move(try middle(screen, 0, 4), held: false)
        screen.frame(size, scale: 1, time: 0.9)
        click(screen, try middle(screen, 1, 1))
        XCTAssertEqual(delivered(), ["open", "pick 1440", "close"])
        click(screen, CGPoint(x: 40, y: 30), button: 1)
        click(screen, try middle(screen, 0, 4))
        XCTAssertEqual(delivered().suffix(3), ["open", "pick mute", "close"])
    }

    func testTheKeyboardWalksTheMenuAndItsSubmenu() throws {
        let screen = try open(page(actions))
        func press(_ keys: String...) { for key in keys { XCTAssertTrue(screen.takes(key, modifiers: 0)) } }
        func selected() -> [Int?] { screen.hostMenu?.levels.map(\.selected) ?? [] }
        click(screen, CGPoint(x: 40, y: 30), button: 1)
        press("down")
        XCTAssertEqual(selected(), [0])
        press("down")
        XCTAssertEqual(selected(), [4])
        press("right")
        XCTAssertEqual(selected(), [4, 0])
        press("left")
        XCTAssertEqual(selected(), [4])
        press("up", "up")
        XCTAssertEqual(selected(), [5])
        press("down", "down", "enter", "down", "enter")
        XCTAssertEqual(delivered(), ["open", "pick 1440", "close"])
        click(screen, CGPoint(x: 40, y: 30), button: 1)
        press("up", "up", "right", "escape")
        XCTAssertEqual(selected(), [4])
        press("escape")
        XCTAssertNil(screen.hostMenu)
        XCTAssertEqual(delivered().suffix(2), ["open", "close"])
    }

    private func type(_ screen: Screen, _ text: String, at time: Double, session: UInt32 = 0) {
        screen.frame(size, scale: 1, time: time)
        screen.edit(0, session: session, range: nil, text: text, selected: nil)
    }

    func testTypingTheFirstLettersSelectsARow() throws {
        let screen = try open(page(actions))
        func selected() -> [Int?] { screen.hostMenu?.levels.map(\.selected) ?? [] }
        type(screen, "r", at: 0.1)
        XCTAssertEqual(events, [])
        click(screen, CGPoint(x: 40, y: 30), button: 1)
        for (step, (text, row)) in [("d", 5), ("m", 4), ("p", 4), ("i", 4), ("R", 0)].enumerated() {
            type(screen, text, at: 1 + Double(step))
            XCTAssertEqual(selected(), [row], text)
        }
        type(screen, "m", at: 10)
        XCTAssertTrue(screen.takes("right", modifiers: 0))
        type(screen, "d", at: 11)
        XCTAssertEqual(selected(), [4, 1])
        XCTAssertTrue(screen.takes("enter", modifiers: 0))
        XCTAssertEqual(delivered(), ["open", "pick 1440", "close"])
    }

    func testLettersTypedQuicklyAddUpAlsoWithSpaces() throws {
        let screen = try open(page("[\"Copy\", \"Copy Link\", \"Clear All\"]"))
        click(screen, CGPoint(x: 40, y: 30), button: 1)
        for (step, text) in ["c", "o", "p", "y"].enumerated() { type(screen, text, at: 1 + Double(step) / 16) }
        XCTAssertEqual(screen.hostMenu?.levels.first?.selected, 0)
        XCTAssertTrue(screen.takes("space", modifiers: 0))
        type(screen, "l", at: 1.25)
        XCTAssertEqual(screen.hostMenu?.levels.first?.selected, 1)
        type(screen, "cl", at: 2)
        XCTAssertEqual(screen.hostMenu?.levels.first?.selected, 2)
        XCTAssertEqual(events, [])
    }

    func testTypingWithAFocusedFieldGoesToTheMenu() throws {
        let screen = try open("""
        state text = "word"
        on picked(id) { emit("pick", id) }
        VStack { TextField("Name", text: $text).id("input"); Rect().fillWidth().fillHeight().onTap { ui.menu("picked", ["One", "Two"]) }.takesFocus(false) }
        """)
        var session: UInt32 = 0
        screen.onFieldSync = { field, _ in session = field?.session ?? session }
        XCTAssertTrue(screen.focus(on: "input"))
        click(screen, CGPoint(x: 200, y: 200))
        XCTAssertNotNil(screen.hostMenu)
        type(screen, "t", at: 1, session: session)
        XCTAssertEqual(screen.hostMenu?.levels.first?.selected, 1)
        XCTAssertEqual(screen.runtime.value(of: "text"), .string("word"))
        XCTAssertTrue(screen.editing)
    }

    func testTheShortcutOfARowPicksIt() throws {
        let items = """
        [["title": "Copy", "id": "copy", "key": "⌘C"], ["title": "Send", "id": "send", "key": "⌘↩"], ["title": "Reply", "id": "reply", "key": "⌘R", "enabled": false], ["title": "Zoom", "id": "zoom", "key": "⌘Z"]]
        """
        let screen = try open(page(items)), control: UInt32 = 18
        func pick(_ press: () -> Void) -> [String] {
            events = []
            click(screen, CGPoint(x: 40, y: 30), button: 1)
            press()
            return delivered()
        }
        XCTAssertEqual(pick { XCTAssertTrue(screen.takesShortcut("c", modifiers: control)) }, ["open", "pick copy", "close"])
        XCTAssertEqual(pick { XCTAssertTrue(screen.takes("enter", modifiers: control)) }, ["open", "pick send", "close"])
        XCTAssertEqual(pick { XCTAssertTrue(screen.takesShortcut("r", modifiers: control)) }, ["open"])
        XCTAssertNotNil(screen.hostMenu)
        for (key, modifiers) in [("z", control), ("c", control | 1), ("c", control | 4), ("s", control)] {
            XCTAssertTrue(screen.takesShortcut(key, modifiers: modifiers))
            XCTAssertNotNil(screen.hostMenu, key)
        }
        XCTAssertTrue(screen.takes("enter", modifiers: 1))
        XCTAssertNotNil(screen.hostMenu)
        XCTAssertTrue(screen.takes("escape", modifiers: 0))
        XCTAssertFalse(screen.takesShortcut("c", modifiers: control))
    }

    func testLeavingTheMenuFromAnotherRowClosesTheSubmenu() throws {
        let screen = try open(page(actions))
        click(screen, CGPoint(x: 40, y: 30), button: 1)
        screen.move(try middle(screen, 0, 4), held: false)
        screen.frame(size, scale: 1, time: 0.2)
        XCTAssertEqual(screen.hostMenu?.levels.count, 2)
        screen.move(try middle(screen, 0, 0), held: false)
        screen.move(CGPoint(x: 390, y: 290), held: false)
        screen.frame(size, scale: 1, time: 0.4)
        XCTAssertEqual(screen.hostMenu?.levels.count, 1)
    }

    func testEnterRunsTheItemThatShowsItAsItsKey() throws {
        let screen = try open(page("[\"One\", [\"title\": \"Send\", \"id\": \"send\", \"key\": \"↩\"]]"))
        click(screen, CGPoint(x: 40, y: 30), button: 1)
        XCTAssertTrue(screen.takes("enter", modifiers: 0))
        XCTAssertNil(screen.hostMenu)
        XCTAssertEqual(delivered(), ["open", "pick send", "close"])
    }

    func testTheMenuStaysInsideTheWindowAndScrolls() throws {
        let screen = try open(page("map(range(40), i => \"Row \" + str(i))"))
        click(screen, CGPoint(x: 390, y: 290), button: 1)
        let level = try XCTUnwrap(screen.hostMenu?.levels.first)
        XCTAssertTrue(CGRect(origin: .zero, size: size).contains(level.frame))
        XCTAssertTrue(screen.takes("up", modifiers: 0))
        let last = try XCTUnwrap(screen.hostMenu?.levels.first)
        XCTAssertEqual(last.selected, 39)
        XCTAssertLessThanOrEqual(last.frame(of: 39).maxY, last.frame.maxY)
        screen.scroll(CGPoint(x: level.frame.midX, y: level.frame.midY), dx: 0, dy: 10000, precise: false)
        click(screen, try middle(screen, 0, 1))
        XCTAssertEqual(delivered(), ["open", "pick 1", "close"])
        click(screen, CGPoint(x: 40, y: 30), button: 1)
        screen.frame(CGSize(width: 300, height: 200), scale: 1, time: 1)
        XCTAssertNil(screen.hostMenu)
    }

    func testAPressCanDragToAnItem() throws {
        let screen = try open("""
        on picked(id) { emit("pick", id) }
        Rect().fillWidth().fillHeight().tapOnPress().onTap { ui.menu("picked", ["One", "Two"]) }
        """)
        screen.down(CGPoint(x: 40, y: 30), button: 0, clicks: 1, modifiers: 0)
        let row = try middle(screen, 0, 1)
        screen.move(row, held: true)
        screen.up(row, button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(delivered(), ["pick 1"])
        XCTAssertNil(screen.hostMenu)
    }

    func testAnUpdateKeepsTheMenuAndTheSelectedRow() throws {
        let screen = try open("""
        on picked(id) { emit("pick", id) }
        on more() { ui.menuUpdate([["title": "New", "id": "new"], ["title": "Beta", "id": "b"], ["title": "Alpha", "id": "a"]]) }
        Rect().fillWidth().fillHeight().onTap { ui.menu("picked", [["title": "A", "id": "a"], ["title": "B", "id": "b"]]) }
        """)
        click(screen, CGPoint(x: 40, y: 30))
        XCTAssertTrue(screen.takes("down", modifiers: 0))
        screen.send("more")
        XCTAssertEqual(titles(screen), ["New", "Beta", "Alpha"])
        XCTAssertEqual(screen.hostMenu?.levels.first?.selected, 2)
        XCTAssertEqual(screen.hostMenu?.levels.first?.frame.origin, CGPoint(x: 40, y: 30))
        XCTAssertTrue(screen.takes("enter", modifiers: 0))
        XCTAssertEqual(delivered(), ["pick a"])
    }

    func testAScreenReaderPressOpensTheMenuAtTheControl() throws {
        let screen = try open("""
        on picked(id) { emit("pick", id) }
        ZStack(alignment: .topLeading) { Button { Text("More") }.frame(width: 60, height: 40).margin(leading: 20, top: 10).onTap { ui.menu("picked", ["One"]) } }
        """)
        let button = try XCTUnwrap(screen.accessNodes().first { $0.label == "More" })
        screen.perform(button, .press, value: 0, text: "")
        XCTAssertEqual(screen.hostMenu?.levels.first?.frame.origin, CGPoint(x: 50, y: 30))
        XCTAssertTrue(screen.takes("down", modifiers: 0))
        XCTAssertTrue(screen.takes("enter", modifiers: 0))
        XCTAssertEqual(delivered(), ["pick 0"])
    }

    func testAScreenReaderMenuOpensAtTheControlAndNotAtTheLastClick() throws {
        let screen = try open("""
        on picked(id) { emit("pick", id) }
        ZStack(alignment: .topLeading) { Button("More") { }.frame(width: 60, height: 40).margin(leading: 20, top: 10).onMenu { ui.menu("picked", ["One"]) } }
        """)
        click(screen, CGPoint(x: 300, y: 200))
        let button = try XCTUnwrap(screen.accessNodes().first { $0.label == "More" })
        screen.perform(button, .menu, value: 0, text: "")
        XCTAssertEqual(screen.hostMenu?.levels.first?.frame.origin, CGPoint(x: 50, y: 30))
    }

    func testAnEmbeddedScreenShowsItsMenuOverTheWholeWindow() throws {
        let child = try open("""
        on picked(id) { emit("pick", id) }
        Rect().fillWidth().fillHeight().onMenu { ui.menu("picked", ["One", "Two", "Three"]) }
        """)
        let window = try open("ZStack(alignment: .topLeading) { Media(\"screen:child\").frame(width: 80, height: 40).margin(leading: 100, top: 50) }")
        window.embedded = { $0 == "screen:child" ? child : nil }
        window.frame(size, scale: 1, time: 0)
        click(window, CGPoint(x: 120, y: 70), button: 1)
        XCTAssertNil(child.hostMenu)
        XCTAssertEqual(window.hostMenu?.levels.first?.frame.origin, CGPoint(x: 120, y: 70))
        click(window, try middle(window, 0, 2))
        XCTAssertEqual(delivered(), ["pick 2"])
    }

    func testARowWithoutAnIDOnlyOpensItsSubmenuAndNullMeansMissing() throws {
        let screen = try open(page("""
        [["separator": true], ["title": "More", "id": nil, "items": ["Inner"]], ["separator": true], ["separator": true], ["title": "Last", "id": nil, "enabled": nil, "picks": nil], ["separator": true]]
        """))
        click(screen, CGPoint(x: 40, y: 30), button: 1)
        XCTAssertEqual(titles(screen), ["More", "", "Last"])
        click(screen, try middle(screen, 0, 0))
        XCTAssertEqual(titles(screen, 1), ["Inner"])
        click(screen, try middle(screen, 0, 2))
        XCTAssertEqual(delivered(), ["open", "pick 4", "close"])
    }

    func testAHeldFingerOpensTheMenuThereAndNotThroughAMenu() throws {
        let screen = try open(page(actions)), far = CGPoint(x: 200, y: 60)
        click(screen, CGPoint(x: 10, y: 10))
        XCTAssertNotNil(screen.holdDelay(far))
        screen.hold(far)
        XCTAssertEqual(screen.hostMenu?.levels.first?.frame.origin, far)
        XCTAssertNil(screen.holdDelay(far))
    }

    func testTextDoesNotReachTheFieldUnderTheMenu() throws {
        let screen = try open("""
        on picked(id) { emit("pick", id) }
        VStack(spacing: 0) {
            TextField("Name").id("name").frame(width: 200, height: 40)
            Rect().fillWidth().fillHeight().onMenu { ui.menu("picked", ["One"]) }
        }
        """)
        var session: UInt32 = 0
        screen.onFieldSync = { field, _ in session = UInt32(field?.editor.sessionID ?? 0) }
        XCTAssertTrue(screen.focus(on: "name"))
        screen.edit(0, session: session, range: nil, text: "a", selected: nil)
        click(screen, CGPoint(x: 200, y: 200), button: 1)
        XCTAssertNotNil(screen.hostMenu)
        XCTAssertTrue(screen.editing)
        for kind: UInt32 in [0, 1, 4] { screen.edit(kind, session: session, range: nil, text: "x", selected: nil) }
        screen.type("y")
        XCTAssertEqual(screen.text("name"), "a")
        XCTAssertTrue(screen.takes("escape", modifiers: 0))
        screen.edit(0, session: session, range: nil, text: "b", selected: nil)
        XCTAssertEqual(screen.text("name"), "ab")
    }

    func testAnUpdateForgetsTheSubmenuThatWasAboutToOpen() throws {
        let screen = try open(page(actions))
        click(screen, CGPoint(x: 40, y: 30), button: 1)
        screen.move(try middle(screen, 0, 4), held: false)
        screen.updateMenu([.string("Only")])
        screen.frame(size, scale: 1, time: 1)
        XCTAssertEqual(screen.hostMenu?.levels.count, 1)
        XCTAssertEqual(titles(screen), ["Only"])
    }

    func testLosingTheWindowFocusClosesTheMenu() throws {
        let active = Screen.isWindowActive
        defer { Screen.isWindowActive = active }
        var isActive = true
        Screen.isWindowActive = { isActive }
        let screen = try open("Rect().fillWidth().fillHeight().onTap { let picked = await ui.menu([\"One\"]); emit(\"got\", picked ?? \"none\") }")
        click(screen, CGPoint(x: 40, y: 30))
        screen.frame(size, scale: 1, time: 0.1)
        XCTAssertNotNil(screen.hostMenu)
        isActive = false
        screen.frame(size, scale: 1, time: 0.2)
        XCTAssertNil(screen.hostMenu)
        XCTAssertEqual(delivered(), ["got none"])
    }

    func testAMenuBelongsToTheScreenThatOpenedIt() throws {
        let child = try open("Rect().fillWidth().fillHeight().onTap { let picked = await ui.menu([\"One\"]); emit(\"got\", picked ?? \"none\") }")
        let window = try open("""
        state shown = true
        ZStack(alignment: .topLeading) { if shown { Media("screen:child").frame(width: 80, height: 40) } }
        """)
        window.embedded = { $0 == "screen:child" ? child : nil }
        window.frame(size, scale: 1, time: 0)
        click(window, CGPoint(x: 20, y: 20))
        window.updateMenu([.string("Other")])
        XCTAssertEqual(titles(window), ["One"])
        child.updateMenu([.string("New")])
        XCTAssertEqual(titles(window), ["New"])
        window.frame(size, scale: 1, time: 0.1)
        XCTAssertNotNil(window.hostMenu)
        window.change(0) { $0.set("shown", .bool(false)) }
        window.frame(size, scale: 1, time: 0.2)
        XCTAssertNil(window.hostMenu)
        XCTAssertEqual(delivered(), ["got none"])
    }

    func testADragEndsOnceWhenItsMenuOpens() throws {
        for source in [
            "Rect().fillWidth().fillHeight().onLongPress(delay: 0.2) { ui.menu(\"picked\", [\"One\"]) }.onDrag { emit(\"drag\", ended) }",
            "Rect().fillWidth().fillHeight().onDrag { emit(\"drag\", ended); if ended { ui.menu(\"picked\", [\"One\"]) } }",
        ] {
            events = []
            let screen = try open("on picked(id) { emit(\"pick\", id) }\n" + source), start = CGPoint(x: 40, y: 30)
            screen.down(start, button: 0, clicks: 1, modifiers: 0)
            if source.contains("onLongPress") {
                screen.frame(size, scale: 1, time: 0.3)
            } else {
                screen.move(CGPoint(x: 60, y: 30), held: true)
            }
            screen.up(CGPoint(x: 60, y: 30), button: 0, clicks: 1, modifiers: 0)
            XCTAssertEqual(delivered().filter { $0 == "drag true" }.count, 1, source)
        }
    }

    func testASeekBarIsLetGoWhenAMenuOpens() throws {
        let screen = try open("""
        state value = 0
        Slider(value, min: 0, max: 100, lineWidth: 3).linear(["live": false]).frame(width: 400, height: 40).onChange { value = newValue }.onScrub { emit("scrub", phase) }
        """)
        screen.down(CGPoint(x: 100, y: 20), button: 0, clicks: 1, modifiers: 0)
        screen.move(CGPoint(x: 200, y: 20), held: true)
        let value = screen.runtime.value(of: "value")
        events = []
        XCTAssertTrue(screen.showMenu([.string("One")]) { _ in })
        XCTAssertEqual(events, ["scrub end"])
        XCTAssertTrue(screen.takes("escape", modifiers: 0))
        screen.move(CGPoint(x: 300, y: 20), held: true)
        screen.up(CGPoint(x: 300, y: 20), button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(events.filter { $0 != "scrub hover" }, ["scrub end"])
        XCTAssertEqual(screen.runtime.value(of: "value"), value)
    }

    func testNoTooltipCoversTheMenu() throws {
        let screen = try open("""
        on picked(id) { emit("pick", id) }
        Rect().fillWidth().fillHeight().tooltip("Tip").onMenu { ui.menu("picked", ["One"]) }
        """)
        screen.move(CGPoint(x: 40, y: 30), held: false)
        screen.frame(size, scale: 1, time: 1.5)
        XCTAssertNotNil(screen.tooltip)
        click(screen, CGPoint(x: 40, y: 30), button: 1)
        screen.frame(size, scale: 1, time: 5)
        XCTAssertNotNil(screen.hostMenu)
        XCTAssertNil(screen.tooltip)
    }

    func testAFocusedControlOpensTheMenuAtItsMiddleAndKeepsTheFocus() throws {
        let screen = try open("""
        on picked(id) { emit("pick", id) }
        ZStack(alignment: .topLeading) { Rect().frame(width: 60, height: 40).margin(leading: 20, top: 10).onTap { ui.menu("picked", ["One", "Two"]) }.id("more") }
        """)
        screen.move(CGPoint(x: 300, y: 200), held: false)
        for key in ["space", "enter"] {
            if screen.focused == nil { screen.key("tab", modifiers: 0) }
            XCTAssertTrue(screen.takes(key, modifiers: 0))
            XCTAssertEqual(screen.hostMenu?.levels.first?.frame.origin, CGPoint(x: 50, y: 30))
            for next in ["down", "down", "enter"] { XCTAssertTrue(screen.takes(next, modifiers: 0)) }
            XCTAssertNil(screen.hostMenu)
            XCTAssertEqual(screen.focused?.style.id, "more")
        }
        XCTAssertEqual(delivered(), ["pick 1", "pick 1"])
        XCTAssertTrue(screen.takes("space", modifiers: 0))
        XCTAssertTrue(screen.takes("escape", modifiers: 0))
        XCTAssertNil(screen.hostMenu)
        XCTAssertNotNil(screen.focused)
        XCTAssertTrue(screen.takes("escape", modifiers: 0))
        XCTAssertNil(screen.focused)
    }

    private func withGlass(_ body: () throws -> Void) rethrows {
        let supported = GlassSetting.supported
        GlassSetting.requested = .gpui
        GlassSetting.supported = { true }
        defer {
            GlassSetting.requested = nil
            GlassSetting.supported = supported
        }
        try body()
    }

    func testOpeningAMenuLetsGoOfAPressedGlassButton() throws {
        try withGlass {
            let screen = try open("""
            on picked(id) { emit("pick", id) }
            ZStack(alignment: .topLeading) {
                ZStack {}.frame(width: 80, height: 40).glass(radius: 20, interactive: true).tapOnPress().onTap { ui.menu("picked", ["One"]) }
            }
            """)
            screen.painter.glass.send = { _ in true }
            screen.down(CGPoint(x: 40, y: 20), button: 0, clicks: 1, modifiers: 0)
            XCTAssertNotNil(screen.hostMenu)
            XCTAssertNil(screen.pressingGlass)
            XCTAssertEqual(screen.painter.swells.values.map(\.press.pressed), [false])
        }
    }

    func testTheMenuIsGlassWhereItCanBeDrawn() throws {
        try withGlass {
            let screen = try open(page(actions)), glass = screen.painter.glass
            var accepts = true, sent = 0
            glass.send = { _ in
                sent += 1
                return accepts
            }
            click(screen, CGPoint(x: 40, y: 30), button: 1)
            screen.frame(size, scale: 1, time: 0.1)
            XCTAssertEqual([sent, glass.builds], [1, 1])
            screen.frame(size, scale: 1, time: 0.2)
            XCTAssertEqual([sent, glass.builds], [2, 1])
            for key in ["up", "up", "right"] { XCTAssertTrue(screen.takes(key, modifiers: 0)) }
            screen.frame(size, scale: 1, time: 0.3)
            XCTAssertEqual([sent, glass.builds], [4, 2])
            accepts = false
            screen.frame(size, scale: 1, time: 0.4)
            XCTAssertNotNil(screen.hostMenu)
            GlassSetting.requested = .flat
            screen.frame(size, scale: 1, time: 0.5)
            XCTAssertEqual(sent, 6)
        }
    }

    private func listWithAMenu() throws -> (screen: Screen, list: Element, open: () -> Void) {
        let screen = try open("ZStack { ScrollView { Rect().frame(width: 400, height: 3000) }.id(\"list\") }.frame(width: 400, height: 300)")
        return (screen, try XCTUnwrap(element("list", in: screen)), {
            XCTAssertTrue(screen.showMenu((0..<40).map { .string("Row \($0)") }) { _ in self.events.append("closed") })
        })
    }

    func testAGlideEndsWhenAMenuOpensAndDoesNotScrollTheMenu() throws {
        let (screen, list, openMenu) = try listWithAMenu(), over = CGPoint(x: 60, y: 100)
        XCTAssertTrue(screen.scroll(over, dx: 0, dy: -40, precise: true))
        XCTAssertFalse(screen.lift())
        XCTAssertTrue(screen.glide(over, dx: 0, dy: -10))
        XCTAssertEqual(list.scrollOffset.y, 50)
        openMenu()
        XCTAssertTrue(try XCTUnwrap(screen.hostMenu).levels[0].frame.contains(over))
        XCTAssertFalse(screen.glide(over, dx: 0, dy: -10))
        XCTAssertEqual(list.scrollOffset.y, 50)
        XCTAssertEqual(screen.hostMenu?.levels[0].scroll, 0)
    }

    func testAWheelStepOverAMenuDoesNotMoveTheListUnderIt() throws {
        let (screen, list, openMenu) = try listWithAMenu(), over = CGPoint(x: 60, y: 100), beside = CGPoint(x: 350, y: 100)
        openMenu()
        XCTAssertTrue(screen.scroll(over, dx: 0, dy: -40, precise: false))
        XCTAssertEqual(screen.hostMenu?.levels[0].scroll, 40)
        XCTAssertTrue(screen.scroll(beside, dx: 0, dy: -40, precise: false))
        XCTAssertTrue(screen.scroll(over, dx: 0, dy: -40, precise: true))
        XCTAssertFalse(screen.glide(over, dx: 0, dy: -10))
        XCTAssertEqual(screen.hostMenu?.levels[0].scroll, 80)
        XCTAssertEqual(list.scrollOffset.y, 0)
        XCTAssertTrue(screen.takes("escape", modifiers: 0))
        XCTAssertTrue(screen.scroll(over, dx: 0, dy: -40, precise: false))
        XCTAssertEqual(list.scrollOffset.y, 40)
    }

    func testAHeldScrollBarIsReleasedWhenAMenuOpens() throws {
        let (screen, list, openMenu) = try listWithAMenu()
        let knob = try XCTUnwrap(ScrollBar.Track(list)).knob, start = CGPoint(x: knob.midX, y: knob.midY)
        screen.down(start, button: 0, clicks: 1, modifiers: 0)
        screen.move(CGPoint(x: start.x, y: start.y + 20), held: true)
        XCTAssertTrue(screen.bar.isPressed)
        let offset = list.scrollOffset.y
        XCTAssertGreaterThan(offset, 0)
        openMenu()
        XCTAssertFalse(screen.bar.isPressed)
        screen.move(CGPoint(x: start.x, y: start.y + 120), held: true)
        screen.frame(size, scale: 1, time: 0.1)
        XCTAssertEqual(list.scrollOffset.y, offset)
        screen.up(CGPoint(x: start.x, y: start.y + 120), button: 0, clicks: 1, modifiers: 0)
        XCTAssertNotNil(screen.hostMenu)
        XCTAssertTrue(screen.takes("escape", modifiers: 0))
        screen.move(CGPoint(x: start.x, y: start.y + 60), held: true)
        XCTAssertEqual(list.scrollOffset.y, offset)
        XCTAssertEqual(events, ["closed"])
    }
}
