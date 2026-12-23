@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class KeyboardFocusTests: XCTestCase {
    private let size = CGSize(width: 200, height: 100)
    private var events: [String] = []

    private func make(_ source: String, _ size: CGSize) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        screen.clock.uptime = { 0 }
        screen.emitted = { name, args in
            self.events.append(([name] + args.map(\.text)).joined(separator: " "))
            return true
        }
        return screen
    }

    private func open(_ source: String, _ size: CGSize? = nil) throws -> Screen {
        let screen = try make(source, size ?? self.size)
        screen.frame(size ?? self.size, scale: 1, time: 0)
        return screen
    }

    private func press(_ screen: Screen, _ keys: String...) -> [String] {
        events = []
        for key in keys {
            let parts = key.split(separator: "+").map(String.init)
            let modifiers: UInt32 = parts.count > 1 ? 1 : 0
            if screen.editing || !screen.takes(parts[parts.count - 1], modifiers: modifiers) { screen.key(parts[parts.count - 1], modifiers: modifiers) }
            screen.frame(size, scale: 1, time: 0)
        }
        return events
    }

    private func focusedID(_ screen: Screen) -> String? { screen.focused?.style.id }

    func testTabVisitsControlsAndFieldsInDocumentOrder() throws {
        let screen = try open("""
        state on = false
        VStack(spacing: 0) {
            Button("One") { }.id("button")
            Text("Plain").id("plain")
            TextField("Name").id("field")
            HStack { Text("Row").onTap { }.id("inner") }.onTap { }.id("row")
            Text("Off").onTap { }.disabled(true).id("off")
            Text("Skipped").onTap { }.focusable(false).id("skipped")
            Text("Hidden").onTap { }.hidden(true).id("hidden")
            Toggle(isOn: $on).id("toggle")
        }
        """)
        var visited: [String?] = []
        for _ in 0..<5 {
            _ = press(screen, "tab")
            visited.append(screen.editing ? "field" : focusedID(screen))
        }
        XCTAssertEqual(visited, ["button", "field", "row", "toggle", "button"])
        _ = press(screen, "shift+tab")
        XCTAssertEqual(focusedID(screen), "toggle")
        _ = press(screen, "shift+tab", "shift+tab")
        XCTAssertTrue(screen.editing)
        XCTAssertNil(screen.focused)
    }

    func testSpaceAndReturnActivateTheFocusedControl() throws {
        let screen = try open("""
        state on = false
        VStack(spacing: 0) {
            Button("Save") { emit("save") }
            Toggle(isOn: $on).onChange { emit("switch", newValue) }
            Rect().frame(width: 40, height: 20).onTap { emit("tap", x, y, count(modifiers)) }
        }
        on key(name) { emit("key", name) }
        """)
        XCTAssertEqual(press(screen, "space"), ["key space"])
        XCTAssertEqual(press(screen, "tab", "space", "enter"), ["save", "save"])
        XCTAssertEqual(press(screen, "tab", "space", "space"), ["switch true", "switch false"])
        XCTAssertEqual(press(screen, "tab", "enter"), ["tap 20 10 0"])
        XCTAssertEqual(press(screen, "escape"), [])
        XCTAssertNil(screen.focused)
        XCTAssertEqual(press(screen, "escape", "enter"), ["key escape", "key return"])
    }

    func testBusyAndDisabledControlsIgnoreTheKeyboard() throws {
        for modifier in ["busy", "disabled"] {
            let screen = try open("""
            state off = false
            Button("Save") { emit("save") }.\(modifier)(off)
            """)
            XCTAssertEqual(press(screen, "tab", "space"), ["save"])
            screen.change(0) { $0.set("off", .bool(true)) }
            screen.frame(size, scale: 1, time: 0)
            XCTAssertEqual(press(screen, "space", "enter"), [], modifier)
        }
    }

    func testArrowsMoveTheFocusedSlider() throws {
        let screen = try open("""
        state volume = 50
        state size = 1
        VStack(spacing: 0) {
            Slider(value: $volume, min: 0, max: 100).onChange { emit("volume", newValue) }
            StepSlider(value: size, steps: ["S", "M", "L"]).onChange { size = newValue; emit("size", newValue) }
        }
        on key(name) { emit("key", name) }
        """)
        XCTAssertEqual(press(screen, "tab", "right", "left", "left", "up"), ["volume 55", "volume 50", "volume 45", "key up"])
        XCTAssertEqual(press(screen, "tab", "right", "right", "left"), ["size 2", "size 1"])
    }

    func testTheFocusRingFollowsTheControlAndStaysInItsScrollView() throws {
        let screen = try open("""
        ScrollView { VStack(spacing: 0) {
            Rect().frame(width: 100, height: 40).cornerRadius(6).onTap { }.id("first")
            Rect().frame(width: 100, height: 400)
            Rect().frame(width: 100, height: 40).onTap { }.id("last")
        } }.frame(width: 200, height: 100)
        """)
        XCTAssertNil(screen.focusRing)
        _ = press(screen, "tab")
        let first = try XCTUnwrap(screen.focusRing)
        XCTAssertEqual(first.frame.height, 46)
        XCTAssertEqual(first.frame.width, 106)
        XCTAssertEqual(first.radius, 9)
        _ = press(screen, "tab")
        XCTAssertEqual(focusedID(screen), "last")
        XCTAssertEqual(try XCTUnwrap(screen.focusRing).frame.maxY, 103)
        screen.scroll(CGPoint(x: 50, y: 50), dx: 0, dy: 300, precise: false)
        XCTAssertNil(screen.focusRing)
        XCTAssertEqual(focusedID(screen), "last")
    }

    func testAClickAndARemovedControlEndTheFocus() throws {
        let screen = try open("""
        state shown = true
        VStack(spacing: 0) {
            Rect().frame(width: 200, height: 50).onTap { }
            if shown { Rect().frame(width: 200, height: 50).onTap { }.id("gone") }
        }
        """)
        _ = press(screen, "tab")
        XCTAssertNotNil(screen.focused)
        screen.down(CGPoint(x: 100, y: 25), button: 0, clicks: 1, modifiers: 0)
        screen.up(CGPoint(x: 100, y: 25), button: 0, clicks: 1, modifiers: 0)
        XCTAssertNil(screen.focused)
        _ = press(screen, "tab", "tab")
        XCTAssertEqual(focusedID(screen), "gone")
        screen.change(0) { $0.set("shown", .bool(false)) }
        screen.frame(size, scale: 1, time: 0)
        XCTAssertNil(screen.focused)
    }

    func testTabStaysOnTheSelectedPage() throws {
        let screen = try open("""
        state page = 0
        Pager(selection: $page) {
            Rect().fillWidth().fillHeight().onTap { }.id("first")
            Rect().fillWidth().fillHeight().onTap { }.id("second")
        }.frame(width: 200, height: 100)
        """)
        _ = press(screen, "tab", "tab")
        XCTAssertEqual(focusedID(screen), "first")
        screen.change(0) { $0.set("page", .int(1)) }
        screen.frame(size, scale: 1, time: 1)
        XCTAssertNil(screen.focused)
        _ = press(screen, "tab")
        XCTAssertEqual(focusedID(screen), "second")
    }

    func testSpaceScrollsAPageWithoutAFocusedControl() throws {
        let screen = try open("""
        ScrollView { VStack(spacing: 0) { Rect().frame(width: 100, height: 40).id("top"); Rect().frame(width: 100, height: 600) } }.frame(width: 200, height: 100)
        """)
        func offset() -> CGFloat {
            var found: CGFloat = -1
            screen.change(0) { runtime in
                if runtime.root.kind == .scroll { found = runtime.root.scrollOffset.y }
                runtime.root.forEachDescendant { if $0.kind == .scroll { found = $0.scrollOffset.y } }
            }
            return found
        }
        _ = press(screen, "space")
        XCTAssertEqual(offset(), 90)
        _ = press(screen, "shift+space")
        XCTAssertEqual(offset(), 0)
    }

    func testAScreenReaderSeesTheFocusedControl() throws {
        let screen = try open("VStack { Button(\"One\") { }; Button(\"Two\") { } }")
        _ = press(screen, "tab", "tab")
        XCTAssertEqual(screen.accessNodes().filter(\.focused).map(\.label), ["Two"])
    }

    func testAScreenReaderHearsTheSelectedSegment() throws {
        let screen = try open("""
        state tab = 1
        Segments(titles: ["All", "Missed", "Outgoing"], selected: tab).frame(width: 200, height: 40)
        """)
        func heard() -> [String] { screen.accessNodes().filter(\.focused).map(\.label) }
        XCTAssertEqual(heard(), [])
        _ = press(screen, "tab")
        XCTAssertEqual(heard(), ["Missed"])
        screen.change(0) { $0.set("tab", .int(-1)) }
        screen.frame(size, scale: 1, time: 1)
        XCTAssertEqual(heard(), ["All"])
    }

    func testAnInputMethodMovesBetweenFieldsInsideATappableView() throws {
        let screen = try open("""
        VStack(spacing: 0) {
            Button("Before") { }
            VStack(spacing: 0) { TextField("First").id("first"); TextField("Second").id("second") }.onTap { }
        }
        """)
        XCTAssertTrue(screen.hasMultipleFields)
        var session: UInt64 = 0, id: String?
        screen.onFieldSync = { field, _ in (session, id) = (field?.editor.sessionID ?? 0, field?.element?.style.id) }
        XCTAssertTrue(screen.focus(on: "first"))
        for (action, expected) in [(UInt32(5), "second"), (5, "first"), (7, "second")] {
            XCTAssertTrue(screen.imePerformAction(action, session: session))
            XCTAssertEqual(id, expected)
        }
    }

    func testGlassControlsTakeTheSameKeys() throws {
        let supported = GlassSetting.supported
        GlassSetting.requested = .gpui
        GlassSetting.supported = { true }
        defer {
            GlassSetting.requested = nil
            GlassSetting.supported = supported
        }
        let size = CGSize(width: 400, height: 300)
        let screen = try Screen(document: LoomCompiler.compile("""
        state on = false
        state step = 0
        state tab = 1
        VStack(spacing: 10) {
            Toggle(isOn: $on).onChange { emit("switch", newValue) }.id("toggle")
            StepSlider(value: step, steps: ["S", "M", "L"]).frame(width: 200).onChange { step = newValue; emit("step", newValue) }.id("step")
            Segments(titles: ["One", "Two", "Three"], binding: $tab, glassSize: "xl").onTap { emit("tab", tab) }.id("tabs")
            ZStack {}.frame(width: 80, height: 40).glass(radius: 20, interactive: true).onTap { emit("glass") }.id("glass")
        }.frame(width: 400, height: 300)
        """), title: "", size: size, state: [:])
        var sent = 0
        screen.painter.glass.send = { _ in
            sent += 1
            return true
        }
        screen.painter.glassLabels.rasterize = { text, _, _, _ in GlassLabel(advance: Double(text.count) * 7) }
        screen.emitted = { name, args in
            self.events.append(([name] + args.map(\.text)).joined(separator: " "))
            return true
        }
        var time = 0.0
        func press(_ keys: String...) -> [String] {
            events = []
            for key in keys {
                if !screen.takes(key, modifiers: 0) { screen.key(key, modifiers: 0) }
                time += 1
                screen.frame(size, scale: 1, time: time)
            }
            return events
        }
        screen.frame(size, scale: 1, time: 0)
        XCTAssertGreaterThan(sent, 0)
        XCTAssertEqual(press("tab", "space", "enter"), ["switch true", "switch false"])
        XCTAssertEqual(press("tab", "right", "right", "left"), ["step 1", "step 2", "step 1"])
        XCTAssertEqual(press("tab", "space", "right"), [])
        let tabs = try XCTUnwrap(screen.focused)
        XCTAssertNotNil(screen.painter.glassControl(tabs))
        XCTAssertEqual(screen.accessNodes().filter(\.focused).map(\.label), ["Two"])
        let ring = try XCTUnwrap(screen.focusRing).frame, control = screen.window(tabs).bounds(CGRect(origin: .zero, size: tabs.frame.size))
        XCTAssertEqual(ring, control.insetBy(dx: -3, dy: -3))
        XCTAssertEqual(press("tab", "space"), ["glass"])
        XCTAssertNil(screen.pressingGlass)
        XCTAssertTrue(screen.painter.swells.isEmpty)
        let segment = CGPoint(x: control.midX, y: control.midY)
        screen.down(segment, button: 0, clicks: 1, modifiers: 0)
        XCTAssertNotNil(screen.segmenting)
        XCTAssertNil(screen.focused)
        screen.up(segment, button: 0, clicks: 1, modifiers: 0)
    }

    private func run(_ source: String, _ keys: String...) throws -> Screen {
        let screen = try make(source, size)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["key.loom"] + keys.flatMap { ["--key", $0] } + ["--shot", file.path])))
        return screen
    }

    private let menuRows = """
    VStack(spacing: 0) {
        ZStack { Button("One") { emit("press") }.frame(width: 80, height: 40).id("one") }.frame(width: 200, height: 40).onMenu { emit("row", x, y, rootX, rootY) }
        Button("Two") { emit("press") }.frame(width: 200, height: 60).id("two").onMenu { emit("two", x, y, rootX, rootY) }
    }
    """

    func testTheMenuKeyOpensTheMenuAtTheFocusedControl() throws {
        #if os(macOS)
        let keys = ["menu"]
        #else
        let keys = ["menu", "shift-f10"]
        #endif
        for key in keys {
            events = []
            let screen = try run(menuRows, key, "tab", key, "tab", key)
            XCTAssertEqual(events, ["row 100 20 100 20", "two 100 30 100 70"], key)
            XCTAssertEqual(focusedID(screen), "two")
        }
    }

    private let nameField = "state name = \"one two\"\nVStack { TextField(\"Name\", text: $name).id(\"name\").frame(width: 180, height: 30) }"

    func testTheMenuKeyOpensTheEditMenuAndKeepsTheSelection() throws {
        let screen = try run(nameField, "tab", "home", "shift+right", "shift+right", "menu")
        XCTAssertEqual(screen.painter.field?.edit.selected, "on")
        XCTAssertEqual(screen.openMenu?.enabled, [.cut, .copy, .paste, .delete, .selectAll])
    }

    private func menuKey(_ screen: Screen, held: Bool = false) throws {
        Desktop.screen = screen
        key(0, UInt32(try XCTUnwrap(Screen.keys.firstIndex(of: "menu"))), held ? 32 : 0)
    }

    func testTheMenuKeyOpensNothingWhileHeldOrWithoutAMenu() throws {
        let screen = try open(menuRows)
        try menuKey(screen)
        _ = press(screen, "tab")
        try menuKey(screen, held: true)
        XCTAssertEqual(events, [])
        try menuKey(screen)
        XCTAssertEqual(events, ["row 100 20 100 20"])
        let off = try open("ZStack { Button(\"One\") { }.frame(width: 80, height: 40) }.frame(width: 200, height: 100).disabled(true).onMenu { emit(\"off\") }")
        _ = press(off, "tab")
        try menuKey(off)
        XCTAssertEqual(events, [])
    }

    func testTheEditMenuOpensUnderTheCaretInAnEmbeddedScreenToo() throws {
        prepareDesktopText()
        let size = CGSize(width: 400, height: 600)
        let window = try open("VStack(spacing: 0) { Rect().frame(width: 400, height: 20); Media(\"screen:child\").fillWidth().fillHeight() }", size)
        let child = try open(nameField, size)
        window.embedded = { $0 == "screen:child" ? child : nil }
        window.frame(size, scale: 1, time: 0)
        XCTAssertTrue(child.focus(on: "name"))
        child.key("home", modifiers: 0)
        for _ in 0..<3 { child.key("right", modifiers: 0) }
        try menuKey(window)
        XCTAssertNil(window.openMenu)
        let menu = try XCTUnwrap(child.openMenu), session = try XCTUnwrap(child.painter.field?.session)
        let caret = try XCTUnwrap(child.caret(session, 3..<3))
        XCTAssertGreaterThan(caret.minX, 130)
        XCTAssertEqual(menu.frame.minX, caret.minX, accuracy: 0.01)
        XCTAssertEqual(menu.frame.minY, caret.maxY - 20, accuracy: 0.01)
        child.key("down", modifiers: 0)
        let selected = try XCTUnwrap(child.openMenu?.selected)
        try menuKey(window)
        XCTAssertEqual(child.openMenu?.selected, selected)
    }

    func testTabMovesBetweenControlsAndATimePicker() throws {
        let screen = try open("""
        VStack(spacing: 0) {
            Button("One") { }.id("button")
            TimePicker(time: ["hours": 9, "minutes": 5]).frame(width: 120, height: 30).id("time").onChange { emit("time", newValue.hours) }
        }
        """)
        _ = press(screen, "tab")
        XCTAssertEqual(focusedID(screen), "button")
        _ = press(screen, "tab")
        XCTAssertNil(screen.focused)
        XCTAssertTrue(screen.editing)
        events = []
        screen.type("1")
        XCTAssertEqual(events, ["time 1"])
        _ = press(screen, "escape")
        XCTAssertFalse(screen.editing)
        XCTAssertNil(screen.focusRing)
    }
}
