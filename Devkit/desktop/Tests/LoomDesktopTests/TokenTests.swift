@testable import LoomDesktop
import CLoomHost
import LoomCompiler
import LoomCore
import XCTest

final class TokenTests: XCTestCase {
    private let size = CGSize(width: 300, height: 200)
    private var events: [String] = []

    private func open(_ field: String, people: Int = 3, named: Bool = true, query: String = "", rightToLeft: Bool = false) throws -> Screen {
        try show("""
        state people = \(list(people, named: named))
        state query = "\(query)"
        on add(id) { people = people + [["id": id, "title": "Added"]] }
        on drop(id) { people = filter(people, p => p.id != id) }
        on replace(id, text) { people = people + [["id": id, "title": "Added"]]; query = text }
        on read() { emit("query", query) }
        VStack(spacing: 0, alignment: .leading) {
            \(field)
                .onRemove { emit("remove", id == nil ? "nil" : id); people = filter(people, p => p.id != id) }
                .onChange { emit("change", newValue) }
            Spacer()
        }
        """, rightToLeft: rightToLeft)
    }

    private func list(_ people: Int, named: Bool = true) -> String {
        "[" + (0..<people).map { "[\"id\": \($0 + 1), \"title\": \"\(named ? "P\($0 + 1)" : "")\"]" }.joined(separator: ", ") + "]"
    }

    private func show(_ source: String, rightToLeft: Bool = false) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:], rightToLeft: rightToLeft)
        screen.emitted = { name, args in
            self.events.append(([name] + args.map(\.text)).joined(separator: " "))
            return true
        }
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    private static let plain = "TokenField(\"Find\", text: $query, tokens: people).id(\"t\")"

    private func click(_ screen: Screen, _ down: CGPoint, releasedAt up: CGPoint? = nil) {
        screen.down(down, button: 0, clicks: 1, modifiers: 0)
        screen.up(up ?? down, button: 0, clicks: 1, modifiers: 0)
        screen.frame(size, scale: 1, time: 0)
    }

    private func press(_ screen: Screen, _ keys: String..., modifiers: UInt32 = 0) {
        for key in keys {
            screen.key(key, modifiers: modifiers)
            screen.frame(size, scale: 1, time: 0)
        }
    }

    private func type(_ screen: Screen, _ text: String) {
        screen.type(text)
        screen.frame(size, scale: 1, time: 0)
    }

    private func tokens(_ screen: Screen) -> [Access.Node] { screen.accessNodes().filter { $0.role == .button } }
    private func selected(_ screen: Screen) -> [String] { tokens(screen).filter { $0.selected == true }.map(\.label) }
    private func field(_ screen: Screen) throws -> Access.Node { try XCTUnwrap(screen.accessNodes().first { $0.role == .field }) }

    private func element(_ screen: Screen, _ id: String) throws -> Element {
        func find(_ e: Element) -> Element? { e.style.id == id ? e : e.children.lazy.compactMap(find).first }
        return try XCTUnwrap(find(screen.runtime.root))
    }

    private func query(_ screen: Screen) -> String? {
        events = []
        screen.send("read")
        return events.last
    }

    private func measuresText() -> Bool {
        let image = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: image) }
        return loom_host_capture(image.path, 96, 96, 1, { _, _, _, _ in }, { _, _, _, _, _, _ in }, { _, _, _, _, _ in }, { _, _, _ in }, { _ in false })
    }

    private func frame(_ screen: Screen, _ index: Int) -> CGRect { tokens(screen).dropFirst(index).first?.frame ?? .zero }

    private func body(_ screen: Screen, _ index: Int) -> CGPoint {
        let frame = frame(screen, index)
        return CGPoint(x: frame.minX + 4, y: frame.midY)
    }

    private func clear(_ screen: Screen, _ index: Int) -> CGPoint {
        let frame = frame(screen, index)
        return CGPoint(x: frame.maxX - 14.5, y: frame.midY)
    }

    func testTokensWrapBeforeTheRowEndsAndLeaveRoomForTheText() {
        let row = TokenList.place([60, 80, 90], in: 340)
        XCTAssertEqual(row.origins, [CGPoint(x: 5, y: 4), CGPoint(x: 70, y: 4), CGPoint(x: 155, y: 4)])
        XCTAssertEqual(row.end, CGPoint(x: 250, y: 4))
        let text = TokenList.place([60, 80, 90], in: 339)
        XCTAssertEqual(text.origins, row.origins)
        XCTAssertEqual(text.end, CGPoint(x: 5, y: 30))
        let wrapped = TokenList.place([60, 80, 90], in: 254)
        XCTAssertEqual(wrapped.origins, [CGPoint(x: 5, y: 4), CGPoint(x: 70, y: 4), CGPoint(x: 5, y: 30)])
        XCTAssertEqual(wrapped.end, CGPoint(x: 100, y: 30))
        XCTAssertEqual(TokenList.place([], in: 0).end, CGPoint(x: 5, y: 4))
        XCTAssertEqual(TokenList.place([500, 500], in: 100).origins.map(\.y), [4, 30])
    }

    func testTheFieldGrowsWithItsRowsUpToFour() throws {
        func height(_ people: Int) throws -> CGFloat {
            let screen = try show("""
            state people = \(list(people, named: false))
            state query = ""
            VStack(spacing: 0, alignment: .leading) {
                TokenField("Find", text: $query, tokens: people)
                TextField("Below")
                Spacer()
            }
            """)
            return try XCTUnwrap(screen.accessNodes().first { $0.label == "Below" }).frame.minY
        }
        XCTAssertEqual(try [0, 7, 8, 40].map(height), [30, 56, 56, 108])
        let screen = try open(Self.plain, people: 8, named: false)
        XCTAssertEqual(tokens(screen).map(\.frame.minX), [5, 44, 83, 122, 161, 200, 239, 5])
        XCTAssertEqual(tokens(screen).map(\.frame.minY), [4, 4, 4, 4, 4, 4, 4, 30])
    }

    func testLongTitlesAreShortenedToTheField() throws {
        XCTAssertTrue(measuresText())
        let titles = ["A", "A longer title", String(repeating: "A long title ", count: 20)].map { "\"\($0)\"" }.joined(separator: ", ")
        let screen = try open("TokenField(\"Find\", text: $query, tokens: [\(titles)])")
        let frames = tokens(screen).map(\.frame), widths = frames.map(\.width)
        XCTAssertEqual(widths, widths.sorted())
        XCTAssertEqual(Set(widths).count, 3)
        XCTAssertEqual(frames.map(\.height), [22, 22, 22])
        XCTAssertEqual(frames.last?.minY, 30)
        XCTAssertGreaterThan(widths.last ?? 0, 200)
        XCTAssertLessThanOrEqual(frames.last?.maxX ?? .infinity, 295)
    }

    func testPaddingWiderThanTheFieldKeepsItsLayout() throws {
        let screen = try open(Self.plain + ".padding(20).frame(width: 20)"), field = try element(screen, "t"), list = screen.type.tokens(field)
        XCTAssertLessThan(field.frame.width, field.style.padding.horizontal)
        XCTAssertTrue(screen.type.tokens(field, width: 0) === list)
    }

    func testTheTextMovesBackWhenARemovedTokenMakesRoom() throws {
        XCTAssertTrue(measuresText())
        let screen = try open(Self.plain, query: String(repeating: "m", count: 12))
        var session: UInt32?
        screen.onFieldSync = { field, _ in session = field?.session }
        screen.focus(on: "t")
        press(screen, "end")
        let id = try XCTUnwrap(session)
        XCTAssertEqual(screen.caret(id, 0..<0)?.width, 0)
        click(screen, clear(screen, 0))
        XCTAssertGreaterThan(try XCTUnwrap(screen.caret(id, 0..<0)).width, 0)
    }

    func testTokensMirrorInARightToLeftWindow() throws {
        let screen = try open(Self.plain, rightToLeft: true)
        let first = frame(screen, 0)
        XCTAssertEqual(first.maxX, 295, accuracy: 0.01)
        XCTAssertEqual(frame(screen, 1).maxX, first.minX - 5, accuracy: 0.01)
        click(screen, CGPoint(x: first.minX + 14.5, y: first.midY))
        XCTAssertEqual(events, ["remove 1"])
        click(screen, CGPoint(x: frame(screen, 0).maxX - 4, y: first.midY))
        XCTAssertEqual(selected(screen), ["P2"])
        press(screen, "left")
        XCTAssertEqual(selected(screen), ["P3"])
        press(screen, "right", "right")
        XCTAssertEqual(selected(screen), ["P2"])
    }

    func testTheCaretFollowsTheTokens() throws {
        func caret(_ screen: Screen) throws -> CGRect {
            var session: UInt32?
            screen.onFieldSync = { field, _ in session = field?.session }
            screen.focus(on: "t")
            return try XCTUnwrap(screen.caret(XCTUnwrap(session), 0..<0))
        }
        let plain = try show("VStack { TextField(\"\").id(\"t\").font(size: 13) }")
        let drop = try caret(plain).midY - field(plain).frame.midY
        for people in [3, 8] {
            let screen = try open(Self.plain, people: people), caret = try caret(screen), last = frame(screen, people - 1)
            XCTAssertEqual(caret.minX, last.maxX + 10, accuracy: 0.01)
            XCTAssertEqual(caret.midY, last.midY + drop, accuracy: 0.01)
        }
        let screen = try open(Self.plain, rightToLeft: true)
        XCTAssertEqual(try caret(screen).maxX, frame(screen, 2).minX - 10, accuracy: 0.01)
    }

    func testAClickedTokenTakesFocusAndBackspace() throws {
        let screen = try open(Self.plain, query: "abc")
        click(screen, body(screen, 1))
        XCTAssertTrue(screen.editing)
        XCTAssertEqual(selected(screen), ["P2"])
        press(screen, "backspace")
        XCTAssertEqual(events, ["remove 2"])
        XCTAssertEqual(selected(screen), ["P3"])
        press(screen, "backspace")
        XCTAssertEqual(events, ["remove 2", "remove 3"])
        XCTAssertEqual(selected(screen), [])
        XCTAssertEqual(query(screen), "query abc")
        press(screen, "backspace")
        XCTAssertEqual(query(screen), "query ab")
    }

    func testTheClearGlyphRemovesItsTokenWhenPressedAndReleasedOnIt() throws {
        let screen = try open(Self.plain)
        click(screen, clear(screen, 1), releasedAt: clear(screen, 0))
        click(screen, clear(screen, 1), releasedAt: CGPoint(x: 150, y: 100))
        XCTAssertEqual(events, [])
        XCTAssertFalse(screen.editing)
        click(screen, clear(screen, 1))
        XCTAssertEqual(events, ["remove 2"])
        XCTAssertEqual(tokens(screen).map(\.label), ["P1", "P3"])
        XCTAssertFalse(screen.editing)
        click(screen, clear(screen, 0), releasedAt: body(screen, 0))
        XCTAssertEqual(events, ["remove 2"])
        XCTAssertEqual(selected(screen), ["P1"])
    }

    func testAPressedTokenLeavesAnotherFieldFocusedUntilItIsReleased() throws {
        let screen = try show("""
        state people = \(list(3))
        state query = ""
        VStack(spacing: 0, alignment: .leading) {
            TokenField("Find", text: $query, tokens: people).onRemove { people = filter(people, p => p.id != id) }
            TextField("Other").id("other")
            Spacer()
        }
        """)
        func focused() -> [String] { screen.accessNodes().filter(\.focused).map(\.label) }
        screen.focus(on: "other")
        click(screen, clear(screen, 0))
        XCTAssertEqual(tokens(screen).map(\.label), ["P2", "P3"])
        XCTAssertEqual(focused(), ["Other"])
        click(screen, body(screen, 0), releasedAt: CGPoint(x: 150, y: 150))
        XCTAssertEqual(focused(), ["Other"])
        click(screen, body(screen, 0))
        XCTAssertEqual(focused(), ["Find"])
        XCTAssertEqual(selected(screen), ["P2"])
    }

    func testAPressDoesNotRemoveATokenThatReplacedThePressedOne() throws {
        let screen = try open(Self.plain, people: 1)
        screen.down(clear(screen, 0), button: 0, clicks: 1, modifiers: 0)
        for name in ["drop", "add"] {
            screen.send(name, [.int(1)])
            screen.frame(size, scale: 1, time: 0)
        }
        XCTAssertEqual(tokens(screen).map(\.label), ["Added"])
        screen.up(clear(screen, 0), button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(events, [])
    }

    func testReturningToTheTextDeselectsTheToken() throws {
        let screen = try open(Self.plain)
        click(screen, body(screen, 0))
        XCTAssertEqual(selected(screen), ["P1"])
        let text = try field(screen)
        click(screen, CGPoint(x: text.frame.midX, y: text.frame.midY))
        XCTAssertEqual(selected(screen), [])
        click(screen, body(screen, 0))
        XCTAssertEqual(selected(screen), ["P1"])
        screen.perform(text, .focus, value: .nan, text: "")
        XCTAssertEqual(selected(screen), [])
        press(screen, "backspace")
        XCTAssertEqual(selected(screen), ["P3"])
        XCTAssertEqual(events, [])
    }

    func testCommandsOfAnEmptyTextDeselectTheToken() throws {
        let commands: [(Screen, UInt64) throws -> Void] = [
            { screen, _ in screen.key("a", modifiers: 16) },
            { screen, _ in screen.key("end", modifiers: 16) },
            { screen, session in XCTAssertTrue(screen.imePerformAction(105, session: session)) },
            { screen, _ in try screen.perform(self.field(screen), .edit, value: .nan, text: "") },
        ]
        for (index, command) in commands.enumerated() {
            let screen = try open(Self.plain)
            var session: UInt64?
            screen.onFieldSync = { field, _ in session = field?.editor.sessionID }
            click(screen, body(screen, 1))
            XCTAssertEqual(selected(screen), ["P2"])
            try command(screen, XCTUnwrap(session))
            XCTAssertEqual(selected(screen), [], "\(index)")
        }
    }

    func testAClickBesideTheTokensShowsTheText() throws {
        let screen = try open(Self.plain, people: 40, named: false)
        XCTAssertEqual(try field(screen).frame, .zero)
        click(screen, CGPoint(x: 2, y: 50))
        XCTAssertEqual(try field(screen).frame.maxY, 104)
    }

    func testAFieldThatPassesTheFocusOnKeepsTheOtherCaret() throws {
        let screen = try show("""
        state people = \(list(2))
        state query = ""
        state other = "abc"
        VStack(spacing: 0) {
            TokenField("Find", text: $query, tokens: people).id("t").onFocus { emit("focus") }
            TextField("Other", text: $other).id("other")
        }
        """)
        var moved = false
        screen.emitted = { [weak screen] _, _ in
            guard !moved else { return true }
            moved = true
            return screen?.focus(on: "other") == true
        }
        click(screen, body(screen, 0))
        XCTAssertTrue(moved)
        type(screen, "d")
        XCTAssertEqual(screen.runtime.value(of: "other"), .string("abcd"))
    }

    func testKeysBeforeTheNextFrameRemoveEachTokenOnce() throws {
        let screen = try open(Self.plain)
        screen.focus(on: "t")
        for _ in 0..<4 { screen.key("backspace", modifiers: 0) }
        XCTAssertEqual(events, ["remove 3", "remove 2"])
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(tokens(screen).map(\.label), ["P1"])
    }

    func testATokenKeptByTheScreenCanBeRemovedAgain() throws {
        let screen = try show("""
        state query = ""
        TokenField("Find", text: $query, tokens: \(list(1))).id("t").onRemove { emit("remove", id) }
        """)
        screen.focus(on: "t")
        press(screen, "backspace", "backspace", "backspace", "backspace")
        XCTAssertEqual(events, ["remove 1", "remove 1"])
    }

    func testBackspaceSelectsTheLastTokenBeforeRemovingIt() throws {
        let screen = try open(Self.plain)
        screen.focus(on: "t")
        type(screen, "a")
        press(screen, "backspace")
        XCTAssertEqual(events, ["change a", "change "])
        XCTAssertEqual(selected(screen), [])
        press(screen, "backspace")
        XCTAssertEqual(selected(screen), ["P3"])
        type(screen, "b")
        XCTAssertEqual(selected(screen), [])
        press(screen, "backspace", "backspace", "backspace")
        XCTAssertEqual(events, ["change a", "change ", "change b", "change ", "remove 3"])
    }

    func testSelectedTextIsDeletedBeforeAToken() throws {
        let screen = try open(Self.plain, query: "abc")
        screen.focus(on: "t")
        press(screen, "home", "left")
        XCTAssertEqual(selected(screen), ["P3"])
        press(screen, "a", modifiers: 16)
        XCTAssertEqual(selected(screen), [])
        press(screen, "backspace")
        XCTAssertEqual(events, ["change "])
        XCTAssertEqual(tokens(screen).count, 3)
    }

    func testArrowsMoveThroughTheTokensAndBackToTheText() throws {
        let screen = try open(Self.plain, query: "abc")
        screen.focus(on: "t")
        press(screen, "home", "left", "left", "left", "left")
        XCTAssertEqual(selected(screen), ["P1"])
        press(screen, "right", "right")
        XCTAssertEqual(selected(screen), ["P3"])
        press(screen, "right")
        XCTAssertEqual(selected(screen), [])
        type(screen, "d")
        XCTAssertEqual(query(screen), "query abcd")
        press(screen, "home")
        press(screen, "left", modifiers: 1)
        press(screen, "backspace", modifiers: 16)
        XCTAssertEqual(selected(screen), [])
    }

    func testArrowsFollowTheTextOfARightToLeftField() throws {
        let screen = try open(Self.plain, query: "ab", rightToLeft: true)
        screen.focus(on: "t")
        press(screen, "home", "right")
        XCTAssertEqual(selected(screen), [])
        type(screen, "-")
        XCTAssertEqual(query(screen), "query a-b")
    }

    func testArrowsKeepTheirDirectionThroughARightToLeftField() throws {
        let typed = try open(Self.plain, query: "ab", rightToLeft: true)
        typed.focus(on: "t")
        press(typed, "home", "left")
        XCTAssertEqual(selected(typed), [])
        press(typed, "backspace", "right")
        XCTAssertEqual(selected(typed), ["P2"])
        press(typed, "left")
        XCTAssertEqual(selected(typed), ["P3"])
        press(typed, "left")
        XCTAssertEqual(selected(typed), [])
        let empty = try open(Self.plain, rightToLeft: true)
        empty.focus(on: "t")
        press(empty, "right", "right")
        XCTAssertEqual(selected(empty), ["P2"])
    }

    func testADisabledOrBusyFieldKeepsItsTokens() throws {
        for state in [".disabled(true)", ".busy(true)"] {
            let screen = try open(Self.plain + state)
            click(screen, clear(screen, 0))
            click(screen, body(screen, 1))
            XCTAssertEqual(events, [], state)
            XCTAssertEqual(selected(screen), [], state)
            XCTAssertFalse(screen.editing, state)
            XCTAssertEqual(tokens(screen).map(\.enabled), [false, false, false], state)
        }
    }

    func testAScreenThatDeclinesFocusSelectsNoToken() throws {
        let window = try show("VStack(spacing: 0) { TextField(\"Outer\").id(\"outer\"); Media(\"screen:child\").frame(width: 300, height: 100).takesFocus(false) }")
        let child = try open(Self.plain)
        window.embedded = { $0 == "screen:child" ? child : nil }
        window.frame(size, scale: 1, time: 0)
        XCTAssertTrue(window.focus(on: "outer"))
        let point = body(window, 1)
        click(window, point)
        XCTAssertFalse(child.editing)
        XCTAssertEqual(selected(window), [])
        XCTAssertEqual(window.accessNodes().filter(\.focused).map(\.label), ["Outer"])
    }

    func testAFieldThatDeclinesFocusStillLosesTokensThroughTheirGlyphs() throws {
        let screen = try open(Self.plain + ".takesFocus(false)")
        click(screen, body(screen, 1))
        XCTAssertFalse(screen.editing)
        XCTAssertEqual(selected(screen), [])
        click(screen, clear(screen, 1))
        XCTAssertEqual(events, ["remove 2"])
        XCTAssertFalse(screen.editing)
    }

    func testATokenAddedByTheScreenClearsTheTypedQuery() throws {
        let screen = try open(Self.plain)
        screen.focus(on: "t")
        type(screen, "ann")
        screen.send("add", [.int(9)])
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(events, ["change ann", "change "])
        XCTAssertEqual(try field(screen).value, "")
        press(screen, "escape")
        screen.show(["query": .string("bob")])
        screen.frame(size, scale: 1, time: 0)
        screen.send("add", [.int(10)])
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(query(screen), "query ")
    }

    func testATokenAddedWithANewQueryKeepsIt() throws {
        let screen = try open(Self.plain, query: "start")
        XCTAssertEqual(query(screen), "query start")
        screen.focus(on: "t")
        screen.send("replace", [.int(9), .string("next")])
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(try field(screen).value, "next")
        press(screen, "escape")
        events = []
        screen.send("replace", [.int(10), .string("last")])
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(events, [])
        XCTAssertEqual(query(screen), "query last")
    }

    func testAQueryRewrittenWhileTypingSurvivesTheTokenItAdds() throws {
        let screen = try show("""
        state people = []
        state query = ""
        on read() { emit("query", query) }
        TokenField("Find", text: $query, tokens: people).id("t").onChange {
            if newValue == "ann,bo" {
                people = people + [["id": 1, "title": "ann"]]
                query = "bo"
            } else if newValue == "eve," {
                people = people + [["id": 2, "title": "eve"]]
            }
        }
        """)
        screen.focus(on: "t")
        type(screen, "ann,bo")
        XCTAssertEqual(tokens(screen).map(\.label), ["ann"])
        XCTAssertEqual(query(screen), "query bo")
        press(screen, "a", modifiers: 16)
        type(screen, "eve,")
        XCTAssertEqual(tokens(screen).map(\.label), ["ann", "eve"])
        XCTAssertEqual(query(screen), "query ")
    }

    func testAnEarlierRewriteDoesNotKeepTheQueryOfALaterToken() throws {
        let screen = try show("""
        state people = []
        state query = ""
        on read() { emit("query", query) }
        TokenField("Find", text: $query, tokens: people).id("t").onChange {
            if newValue == "a" {
                query = "A"
            } else if newValue == "A," {
                people = [["id": 1, "title": "A"]]
            }
        }
        """)
        screen.focus(on: "t")
        screen.type("a")
        screen.type(",")
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(tokens(screen).map(\.label), ["A"])
        XCTAssertEqual(query(screen), "query ")
    }

    func testAnAddedTokenScrollsTheFieldTowardsItsEnd() throws {
        let screen = try open(Self.plain, people: 40, named: false)
        XCTAssertEqual(frame(screen, 14).minY, 56)
        screen.send("add", [.int(41)])
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(frame(screen, 0), .zero)
        XCTAssertEqual(frame(screen, 14).minY, 4)
        screen.focus(on: "t")
        screen.scroll(CGPoint(x: 100, y: 50), dx: 0, dy: 300, precise: false)
        screen.send("add", [.int(42)])
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(try field(screen).frame.maxY, 104)
    }

    func testAQuerySetByAnAppearingViewSurvivesTheTokenAddedWithIt() throws {
        let screen = try show("""
        state people = []
        state query = "old"
        state shown = false
        on add() { shown = true; people = [["id": 1, "title": "Ann"]] }
        on read() { emit("query", query) }
        VStack {
            TokenField("Find", text: $query, tokens: people)
            if shown { Text("Added").onAppear { query = "next" } }
        }
        """)
        screen.send("add")
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(tokens(screen).map(\.label), ["Ann"])
        XCTAssertEqual(query(screen), "query next")
    }

    func testATokenAddedByTypingClearsTheQueryAfterTheFieldLosesFocus() throws {
        let screen = try show("""
        state people = []
        state query = ""
        on read() { emit("query", query) }
        VStack {
            TokenField("Find", text: $query, tokens: people).id("t").onChange {
                if newValue == "ann," { people = [["id": 1, "title": "ann"]] }
            }
            TextField("Other")
        }
        """)
        screen.focus(on: "t")
        screen.type("ann,")
        screen.key("tab", modifiers: 0)
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(screen.accessNodes().filter(\.focused).map(\.label), ["Other"])
        XCTAssertEqual(tokens(screen).map(\.label), ["ann"])
        XCTAssertEqual(query(screen), "query ")
    }

    func testTokensWithTheSameIdAreSelectedOneByOne() throws {
        let screen = try show("""
        state people = [["id": 1, "title": "Ann"], ["title": "Bo"]]
        state query = ""
        on rename() { people = [["id": 1, "title": "Eve"], ["title": "Bo"]] }
        TokenField("Find", text: $query, tokens: people).id("t").onRemove { emit("remove", id) }
        """)
        screen.focus(on: "t")
        press(screen, "left")
        XCTAssertEqual(selected(screen), ["Bo"])
        press(screen, "left")
        XCTAssertEqual(selected(screen), ["Ann"])
        press(screen, "right")
        screen.send("rename")
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(selected(screen), ["Bo"])
        press(screen, "right")
        XCTAssertEqual(selected(screen), [])
        XCTAssertEqual(events, [])
    }

    func testAQueryTheScreenCorrectedIsClearedByALaterToken() throws {
        let screen = try show("""
        state people = []
        state query = "ab"
        on add() { people = [["id": 1, "title": "Ann"]] }
        on read() { emit("query", query) }
        TokenField("Find", text: $query, tokens: people).id("t").onChange {
            if newValue == "abc" { query = "ab" }
        }
        """)
        screen.focus(on: "t")
        type(screen, "c")
        XCTAssertEqual(query(screen), "query ab")
        screen.send("add")
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(tokens(screen).map(\.label), ["Ann"])
        XCTAssertEqual(query(screen), "query ")
    }

    func testATokenAddedToAHiddenAlternativeKeepsTheQuery() throws {
        let screen = try show("""
        state people = [["id": 1, "title": "Ann"]]
        state query = "bo"
        on add(id) { people = people + [["id": id, "title": "Added"]] }
        on read() { emit("query", query) }
        ViewThatFits {
            TokenField("Find", text: $query, tokens: people).frame(width: 500)
            TextField("Plain", text: $query).frame(width: 200)
        }
        """)
        screen.send("add", [.int(2)])
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(tokens(screen).count, 0)
        XCTAssertEqual(query(screen), "query bo")
    }

    func testAnOverflowingFieldScrollsUnderTheWheelAndReturnsToTheText() throws {
        let screen = try open(Self.plain, people: 40)
        XCTAssertEqual(tokens(screen).last?.frame, .zero)
        screen.scroll(CGPoint(x: 100, y: 50), dx: 0, dy: -30, precise: false)
        screen.frame(size, scale: 1, time: 0)
        let index = try XCTUnwrap(tokens(screen).firstIndex { $0.frame != .zero })
        XCTAssertGreaterThan(index, 0)
        click(screen, body(screen, index))
        XCTAssertEqual(selected(screen), ["P\(index + 1)"])
        for _ in index..<39 { press(screen, "right") }
        XCTAssertEqual(selected(screen), ["P40"])
        XCTAssertEqual(frame(screen, 39).maxY, 104)
        type(screen, "a")
        XCTAssertEqual(tokens(screen).first?.frame, .zero)
        XCTAssertEqual(try field(screen).frame.maxY, 104)
    }

    func testABusyFieldDoesNotScroll() throws {
        let screen = try open(Self.plain + ".busy(true)", people: 40)
        let before = tokens(screen).map(\.frame)
        XCTAssertEqual(before.last, .zero)
        screen.scroll(CGPoint(x: 100, y: 50), dx: 0, dy: -30, precise: false)
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(tokens(screen).map(\.frame), before)
    }

    func testAnOverflowingFieldScrollsBeforeTheRowAroundIt() throws {
        let screen = try show("""
        state people = \(list(40, named: false))
        state query = ""
        ScrollView(axis: .horizontal) {
            TokenField("Find", text: $query, tokens: people).frame(width: 300)
            TextField("Beside").frame(width: 300)
        }
        """)
        let first = try XCTUnwrap(tokens(screen).first).frame, over = CGPoint(x: first.midX, y: first.midY)
        for _ in 0..<5 {
            screen.scroll(over, dx: 0, dy: -60, precise: false)
            screen.frame(size, scale: 1, time: 0)
        }
        let last = try XCTUnwrap(tokens(screen).last).frame
        XCTAssertEqual(tokens(screen).first?.frame, .zero)
        XCTAssertEqual(last.minX - first.minX, 156)
        XCTAssertEqual(last.minY - first.minY, 78)
    }

    func testTheWheelReachesAnOverflowingFieldUnlessAViewAboveTakesIt() throws {
        let input = "TokenField(\"Find\", text: $query, tokens: people).id(\"t\")", cover = "Rect().frame(width: 300, height: 200)"
        let cases: [(source: String, scrolls: Bool, events: [String])] = [
            ("ZStack { \(input)\n\(cover) }", true, []),
            ("ZStack { \(input)\nScrollView { Rect().frame(width: 300, height: 600) } }", false, []),
            ("ZStack { \(input)\n\(cover).onScroll { emit(\"wheel\") } }", false, ["wheel"]),
            ("ZStack { \(input)\n\(cover).onScroll { emit(\"wheel\") }.busy(true) }", true, []),
            ("ZStack { \(input)\n\(cover).swallowsScroll() }", false, []),
            ("ZStack { \(input)\n\(cover).swallowsScroll().busy(true) }", true, []),
            ("ZStack { \(input)\n\(cover) }.swallowsScroll()", true, []),
            ("ZStack { \(input) }.onScroll { emit(\"wheel\") }", true, []),
            ("ScrollView { VStack(spacing: 0) { \(input)\nRect().frame(width: 300, height: 600) } }", true, []),
        ]
        for (source, scrolls, expected) in cases {
            events = []
            let screen = try show("state people = \(list(40, named: false))\nstate query = \"\"\n\(source)"), overflowing = try element(screen, "t")
            let frame = try field(screen).frame, first = try XCTUnwrap(tokens(screen).first).frame
            XCTAssertEqual(frame, .zero, source)
            screen.scroll(CGPoint(x: first.midX, y: first.midY), dx: 0, dy: -10, precise: true)
            XCTAssertEqual(overflowing.scrollOffset.y, scrolls ? 10 : 0, source)
            XCTAssertEqual(events, expected, source)
        }
    }

    func testAHorizontalOrBrokenWheelLeavesTheTokensInPlace() throws {
        let screen = try show("""
        state people = \(list(40, named: false))
        state query = ""
        ScrollView(axis: .horizontal) {
            TokenField("Find", text: $query, tokens: people).id("t").frame(width: 300)
            Rect().frame(width: 300, height: 100)
        }.id("row")
        """)
        let field = try element(screen, "t"), row = try element(screen, "row"), over = CGPoint(x: 100, y: 100)
        screen.scroll(over, dx: 0, dy: -10, precise: true)
        XCTAssertEqual(field.scrollOffset.y, 10)
        screen.scroll(over, dx: 0, dy: .nan, precise: true)
        screen.scroll(over, dx: -40, dy: -1, precise: false)
        XCTAssertEqual(field.scrollOffset.y, 10)
        XCTAssertGreaterThan(row.scrollOffset.x, 0)
    }

    func testTheBarOfAnOverflowingFieldCanBeDragged() throws {
        let screen = try open(Self.plain, people: 40, named: false), element = try element(screen, "t")
        XCTAssertTrue(screen.focus(on: "t"))
        let knob = try XCTUnwrap(ScrollBar.Track(element)).knob
        screen.down(CGPoint(x: knob.midX, y: knob.midY), button: 0, clicks: 1, modifiers: 0)
        XCTAssertTrue(screen.bar.shown === element)
        screen.move(CGPoint(x: knob.midX, y: 190), held: true)
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(element.scrollOffset.y, 52, accuracy: 0.01)
        screen.up(CGPoint(x: knob.midX, y: 190), button: 0, clicks: 1, modifiers: 0)
        screen.frame(size, scale: 1, time: 0)
        XCTAssertNil(screen.bar.shown)
        XCTAssertTrue(screen.editing)
        XCTAssertEqual(selected(screen), [])
        XCTAssertEqual(events, [])
    }

    func testADisabledFieldHasNoBar() throws {
        let screen = try open(Self.plain + ".disabled(true)", people: 40, named: false), element = try element(screen, "t")
        XCTAssertGreaterThan(element.maxScrollOffset, 0)
        XCTAssertNil(ScrollBar.Track(element))
        screen.move(CGPoint(x: 295, y: 50), held: false)
        XCTAssertNil(screen.bar.shown)
    }

    func testAnOverflowingFieldGlidesToItsEndAndKeepsTheViewAroundIt() throws {
        let screen = try show("""
        state people = \(list(40, named: false))
        state query = ""
        on liveScroll(phase, y, id, t) { emit("live", phase) }
        ScrollView { VStack(spacing: 0) {
            TokenField("Find", text: $query, tokens: people).id("t")
            Rect().frame(width: 300, height: 600)
        } }.id("outer")
        """)
        let outer = try element(screen, "outer"), element = try element(screen, "t"), over = CGPoint(x: 100, y: 50)
        XCTAssertTrue(screen.scroll(over, dx: 0, dy: -10, precise: true))
        XCTAssertEqual(element.scrollOffset.y, 10)
        XCTAssertTrue(screen.glide(over, dx: 0, dy: -20))
        XCTAssertEqual(element.scrollOffset.y, 30)
        XCTAssertFalse(screen.glide(over, dx: 0, dy: -40))
        XCTAssertEqual(element.scrollOffset.y, 52)
        XCTAssertFalse(screen.glide(over, dx: 0, dy: -40))
        XCTAssertTrue(screen.scroll(over, dx: 0, dy: -40, precise: true))
        XCTAssertEqual(outer.scrollOffset.y, 0)
        XCTAssertEqual(events, [])
    }

    func testAFocusedFieldStaysWhereTheWheelLeavesIt() throws {
        let screen = try open(Self.plain, people: 40, named: false), element = try element(screen, "t")
        click(screen, CGPoint(x: 2, y: 50))
        XCTAssertTrue(screen.editing)
        XCTAssertEqual(element.scrollOffset.y, 52)
        screen.scroll(CGPoint(x: 100, y: 50), dx: 0, dy: 30, precise: false)
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(element.scrollOffset.y, 22)
    }

    func testATrackpadGestureStaysWithTheViewItBeganOver() throws {
        let screen = try show("""
        state people = \(list(40, named: false))
        state query = ""
        VStack(spacing: 0) {
            TokenField("Find", text: $query, tokens: people).id("t")
            Rect().frame(width: 300, height: 90).onScroll { emit("wheel", phase) }
        }
        """)
        let element = try element(screen, "t"), tokens = CGPoint(x: 100, y: 50), view = CGPoint(x: 100, y: 150)
        func scroll(_ points: CGPoint...) { for p in points { screen.scroll(p, dx: 0, dy: -10, precise: true) } }
        scroll(tokens, view, tokens)
        _ = screen.lift()
        XCTAssertEqual(events, [])
        XCTAssertEqual(element.scrollOffset.y, 20)
        scroll(view, tokens)
        _ = screen.lift()
        XCTAssertEqual(events, ["wheel began", "wheel changed", "wheel ended"])
        XCTAssertEqual(element.scrollOffset.y, 20)
    }

    func testScreenReadersFindTheTextInItsRow() throws {
        XCTAssertEqual(try field(open(Self.plain, people: 8, named: false)).frame, CGRect(x: 49, y: 30, width: 246, height: 22))
        let screen = try open(Self.plain, people: 40)
        for action in [Access.Action.reveal, .focus] {
            screen.scroll(CGPoint(x: 100, y: 50), dx: 0, dy: 300, precise: false)
            screen.frame(size, scale: 1, time: 0)
            XCTAssertEqual(try field(screen).frame, .zero)
            screen.perform(try field(screen), action, value: .nan, text: "")
            screen.frame(size, scale: 1, time: 0)
            XCTAssertEqual(try field(screen).frame.maxY, 104)
        }
    }

    func testScreenReadersReachTokensBeforeTheText() throws {
        let screen = try open(Self.plain, query: "abc")
        let nodes = screen.accessNodes()
        XCTAssertEqual(nodes.map(\.label), ["P1", "P2", "P3", "Find"])
        XCTAssertEqual(nodes.map(\.role), [.button, .button, .button, .field])
        XCTAssertEqual(Set(nodes.map(\.part)).count, 4)
        let first = try XCTUnwrap(nodes.first), second = try XCTUnwrap(nodes.dropFirst().first), third = try XCTUnwrap(nodes.dropFirst(2).first)
        screen.perform(second, .press, value: .nan, text: "")
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(selected(screen), ["P2"])
        press(screen, "backspace", "right")
        XCTAssertEqual(events, ["remove 2"])
        XCTAssertEqual(tokens(screen).map(\.part), [first.part, third.part])
        screen.perform(second, .press, value: .nan, text: "")
        XCTAssertEqual(selected(screen), [])
        screen.perform(third, .press, value: .nan, text: "")
        XCTAssertEqual(selected(screen), ["P3"])
    }

    func testScreenReadersRevealTokensOutsideTheVisibleRows() throws {
        let screen = try open(Self.plain, people: 40)
        let last = try XCTUnwrap(tokens(screen).last)
        XCTAssertEqual(last.frame, .zero)
        screen.perform(last, .reveal, value: .nan, text: "")
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(tokens(screen).last?.frame.maxY, 104)
    }

    func testScreenReadersDoNotScrollToARemovedToken() throws {
        let screen = try open(Self.plain, people: 40, named: false), field = try element(screen, "t"), removed = tokens(screen)[1]
        XCTAssertEqual(tokens(screen)[28].frame, .zero)
        click(screen, clear(screen, 1))
        XCTAssertEqual(events, ["remove 2"])
        screen.perform(removed, .reveal, value: .nan, text: "")
        XCTAssertEqual(field.scrollOffset.y, 0)
    }

    func testAPressedTokenOfAnEmbeddedScreenTakesTheKeyboard() throws {
        let window = try show("VStack(spacing: 0) { TextField(\"Outer\").id(\"outer\"); Media(\"screen:child\").frame(width: 300, height: 100) }")
        let child = try open(Self.plain)
        window.embedded = { $0 == "screen:child" ? child : nil }
        window.frame(size, scale: 1, time: 0)
        XCTAssertTrue(window.focus(on: "outer"))
        let token = try XCTUnwrap(tokens(window).first)
        window.described[Screen.Described(id: token.id, part: token.part)] = token
        window.perform(token.id, part: token.part, action: Access.Action.press.rawValue, value: .nan, text: "")
        press(window, "backspace")
        XCTAssertEqual(events, ["remove 1"])
    }

    func testTheSoftKeyboardErasesTokens() throws {
        let screen = try open(Self.plain)
        var session: UInt64?
        screen.onFieldSync = { field, _ in session = field?.editor.sessionID }
        screen.focus(on: "t")
        let id = try XCTUnwrap(session)
        XCTAssertTrue(screen.imePerformAction(101, session: id))
        XCTAssertTrue(screen.imePerformAction(101, session: id))
        XCTAssertEqual(events, ["remove 3"])
        screen.frame(size, scale: 1, time: 0)
        _ = screen.imeDeleteSurrounding(before: 2, after: 0, codePoints: false, session: id)
        _ = screen.imeDeleteSurrounding(before: 1, after: 1, codePoints: false, session: id)
        XCTAssertEqual(selected(screen), [])
        XCTAssertTrue(screen.imeDeleteSurrounding(before: 1, after: 0, codePoints: false, session: id))
        XCTAssertTrue(screen.imePerformAction(103, session: id))
        XCTAssertEqual(selected(screen), ["P1"])
        XCTAssertTrue(screen.imePerformAction(104, session: id))
        XCTAssertTrue(screen.imeDeleteSurrounding(before: 1, after: 0, codePoints: true, session: id))
        XCTAssertEqual(events, ["remove 3", "remove 2"])
    }

    func testUnusualTokensStayWithinTheField() throws {
        let screen = try open("TokenField(\"Find\", text: $query, tokens: [\"One\", [\"name\": \"Two\\nlines\"], [\"id\": \"x\", \"title\": 5], 7]).frame(width: 20)")
        XCTAssertEqual(tokens(screen).map(\.label), ["One", "Two lines", "5", "7"])
        XCTAssertTrue(tokens(screen).allSatisfy { $0.frame.maxX <= 20 })
        click(screen, CGPoint(x: frame(screen, 0).minX + 1, y: frame(screen, 0).midY))
        press(screen, "backspace")
        XCTAssertEqual(events, ["remove 0"])
    }
}
