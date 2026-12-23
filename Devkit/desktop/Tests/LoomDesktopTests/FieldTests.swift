@testable import LoomDesktop
import CLoomHost
import LoomCompiler
import LoomCore
import XCTest

final class FieldTests: XCTestCase {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { CGSize(width: 40, height: 16) }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    private func open(_ source: String) throws -> (LoomLayoutSession, Field) {
        let session = LoomLayoutSession(document: try LoomCompiler.compile(source), measurer: Measurer())
        var found: Element?
        session.layout(in: CGSize(width: 300, height: 100)).forEachDescendant { if Field.takes($0) { found = $0 } }
        return (session, Field(try XCTUnwrap(found), session: 1, since: 0))
    }

    private func type(_ text: String, into field: Field, _ session: LoomLayoutSession) {
        _ = field.editor.commitText(text, newCursorPosition: 1, session: 1)
        if let saved = field.unsaved(), let element = field.element { session.runtime.writeBinding(element, .string(saved)) }
        _ = session.layout(in: CGSize(width: 300, height: 100))
        _ = field.sync()
    }

    func testUnboundFieldKeepsTypedText() throws {
        let (session, field) = try open("""
        VStack { TextField("Name") }
        """)
        type("ab", into: field, session)
        XCTAssertEqual(field.edit.text, "ab")
    }

    private func nameScreen() throws -> Screen {
        let document = try LoomCompiler.compile(#"VStack { TextField("Name").id("name") }"#)
        let size = CGSize(width: 300, height: 100)
        let screen = try Screen(document: document, title: "", size: size, state: [:])
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    func testLinesPastedIntoAOneLineFieldKeepASpaceBetweenThem() throws {
        prepareDesktopText()
        for (limit, expected) in [("", "one two three"), (".lineLimit(4)", "one\ntwo\n\nthree\n")] {
            let document = try LoomCompiler.compile("VStack { TextField(\"Name\").id(\"name\")\(limit) }"), size = CGSize(width: 300, height: 200)
            let screen = try Screen(document: document, title: "", size: size, state: [:])
            screen.frame(size, scale: 1, time: 0)
            XCTAssertTrue(screen.focus(on: "name"))
            screen.frame(size, scale: 1, time: 0)
            screen.paste("one\r\ntwo\n\nthree\n")
            XCTAssertEqual(screen.painter.field?.edit.text, expected)
            let field = try XCTUnwrap(screen.painter.field)
            field.edit.select(0..<field.edit.text.utf16.count)
            screen.edit(4, session: field.session, range: nil, text: "one\r\ntwo\n\nthree\n", selected: nil)
            XCTAssertEqual(field.edit.text, expected)
        }
    }

    func testExternalReplacementBringsTheCaretBackIntoView() throws {
        let image = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: image) }
        let captured = loom_host_capture(image.path, 96, 96, 1, { _, _, _, _ in },
                                         { _, _, _, _, _, _ in }, { _, _, _, _, _ in }, { _, _, _ in }, { _ in false })
        guard captured else { return XCTFail("Could not initialize the desktop text system") }
        let document = try LoomCompiler.compile(#"""
        state text = ""
        VStack { TextField("Message", text: $text).id("message").frame(width: 120, height: 32) }
        """#)
        let size = CGSize(width: 200, height: 100)
        let screen = try Screen(document: document, title: "", size: size, state: [:])
        screen.frame(size, scale: 1, time: 0)
        var synced: Field?
        screen.onFieldSync = { field, _ in synced = field }
        XCTAssertTrue(screen.focus(on: "message"))
        screen.type(String(repeating: "a long message ", count: 12))
        let field = try XCTUnwrap(synced)
        XCTAssertGreaterThan(field.shift, 0)
        screen.change(0) { $0.set("text", .string("")) }
        screen.frame(size, scale: 1, time: 1)
        XCTAssertEqual(field.edit.text, "")
        XCTAssertEqual(field.shift, 0)
    }

    func testHostReplacementUsesTheNewUTF16Caret() throws {
        let screen = try nameScreen()
        XCTAssertTrue(screen.focus(on: "name"))
        screen.setText("name", "\u{e9}X", caret: 1)
        screen.setText("name", "e\u{301}X", caret: 2)
        screen.type("!")
        XCTAssertEqual(Array(screen.text("name").utf16), Array("e\u{301}!X".utf16))
    }

    func testEquivalentReplacementReachesTheHostOnce() throws {
        let screen = try nameScreen()
        screen.setText("name", "e\u{301}")
        var changes: [[UInt16]] = []
        screen.typed = { _, text, _ in changes.append(Array(text.utf16)) }
        for _ in 0..<2 {
            XCTAssertTrue(screen.focus(on: "name", selectAll: true))
            screen.type("\u{e9}")
        }
        XCTAssertEqual(Array(screen.text("name").utf16), [0xe9])
        XCTAssertEqual(changes, [[0xe9]])
    }

    func testFieldEmptiedByItsDocumentShowsItsStart() throws {
        prepareDesktopText()
        let document = try LoomCompiler.compile("""
        state text = ""
        on clear() { text = "" }
        VStack { TextField("Message", text: $text).frame(width: 120, height: 32).id("name") }
        """)
        let size = CGSize(width: 300, height: 100)
        let screen = try Screen(document: document, title: "", size: size, state: [:])
        var focused: Field?
        screen.onFieldSync = { field, _ in focused = field }
        screen.frame(size, scale: 1, time: 0)
        XCTAssertTrue(screen.focus(on: "name"))
        screen.type(String(repeating: "long message ", count: 12))
        screen.frame(size, scale: 1, time: 0.1)
        let field = try XCTUnwrap(focused)
        XCTAssertGreaterThan(field.shift, 0)
        XCTAssertTrue(screen.send("clear"))
        screen.frame(size, scale: 1, time: 0.2)
        XCTAssertEqual(field.edit.text, "")
        XCTAssertEqual(field.shift, 0)
    }

    func testHostReplacementInvalidatesTheColumnAtTheSameOffset() throws {
        let screen = try nameScreen()
        var focused: Field?
        screen.onFieldSync = { field, _ in focused = field }
        XCTAssertTrue(screen.focus(on: "name"))
        let field = try XCTUnwrap(focused)
        screen.setText("name", "\u{e9}ab", caret: 3)
        field.place(FieldSpot(offset: 3, line: 0, column: 24))
        XCTAssertNotNil(field.spot)
        screen.setText("name", "e\u{301}ab", caret: 3)
        XCTAssertEqual(field.edit.caret, 3)
        XCTAssertNil(field.spot)
    }

    func testTheKeyboardActionHandsASecretFieldToTheHost() throws {
        let document = try LoomCompiler.compile(#"VStack { TextField("Password").secretField("password") }"#)
        let size = CGSize(width: 300, height: 100)
        let screen = try Screen(document: document, title: "", size: size, state: [:])
        screen.frame(size, scale: 1, time: 0)
        var focused: Field?
        var submitted: [String] = []
        screen.onFieldSync = { field, _ in focused = field }
        screen.submitted = { submitted.append("\($0) \($1)") }
        XCTAssertTrue(screen.focus(on: "password"))
        screen.type("hunter")
        let session = try XCTUnwrap(focused).session
        XCTAssertTrue(screen.imePerformAction(4, session: UInt64(session)))
        XCTAssertEqual(submitted, ["password hunter"])
    }

    func testFieldRejectsTextItsAllowPatternDoesNotMatch() throws {
        let (session, field) = try open("""
        state amount = ""
        VStack { TextField("Amount", text: $amount).allow("[0-9.,]") }
        """)
        type("12", into: field, session)
        field.edit.select(0..<2)
        type("abc", into: field, session)
        field.edit.replace(with: "abc")
        field.edit.mark(with: "abc")
        field.edit.unmark()
        XCTAssertEqual(field.edit.text, "12")
        XCTAssertEqual(field.edit.selection, 0..<2)
    }

    func testAnUnfinishedDraftReachesTheBindingOnlyWithoutAnAllowPattern() throws {
        let cases = [("", ["12x", "12xy"]), (".allow(\"[0-9]\")", []), (".allow(\"[a-z]\")", ["12xy"])]
        for (modifier, expected) in cases {
            let size = CGSize(width: 300, height: 100)
            let screen = try Screen(document: LoomCompiler.compile("""
            state amount = "12"
            VStack { TextField("Amount", text: $amount).id("amount")\(modifier).onChange { emit("changed", amount) } }
            """), title: "", size: size, state: [:])
            var session: UInt64?, changes: [String] = []
            screen.onFieldSync = { field, _ in session = field?.editor.sessionID }
            screen.emitted = { _, args in changes.append(args.map(\.text).joined()); return true }
            screen.frame(size, scale: 1, time: 0)
            XCTAssertTrue(screen.focus(on: "amount"))
            let id = UInt32(try XCTUnwrap(session))
            for draft in ["x", "xy"] { screen.edit(1, session: id, range: nil, text: draft, selected: nil) }
            XCTAssertEqual(changes, modifier.isEmpty ? ["12x", "12xy"] : [], modifier)
            screen.edit(2, session: id, range: nil, text: "", selected: nil)
            XCTAssertEqual(changes, expected, modifier)
        }
    }

    func testBoundFieldShowsAValueRestoredByItsAction() throws {
        let (session, field) = try open("""
        state code = ""
        VStack { TextField("Code", text: $code).onChange { if code == "1234" { code = "123" } } }
        """)
        type("123", into: field, session)
        type("4", into: field, session)
        XCTAssertEqual(field.edit.text, "123")
    }

    func testACompositionOutlivesFramesInAFieldThatFormatsItsText() throws {
        let document = try LoomCompiler.compile("""
        state name = ""
        VStack { TextField("Name", text: $name).id("name").onChange { name = replace(newValue, " ", "") } }
        """)
        let size = CGSize(width: 300, height: 100)
        let screen = try Screen(document: document, title: "", size: size, state: [:])
        var focused: Field?
        screen.onFieldSync = { field, _ in focused = field }
        screen.frame(size, scale: 1, time: 0)
        XCTAssertTrue(screen.focus(on: "name"))
        let field = try XCTUnwrap(focused)
        for (frame, draft) in ["ni", "ni h", "ni hao"].enumerated() {
            screen.edit(1, session: field.session, range: nil, text: draft, selected: nil)
            screen.frame(size, scale: 1, time: Double(frame))
            XCTAssertEqual(field.edit.text, draft)
            XCTAssertEqual(field.edit.marked, 0..<draft.count)
        }
        screen.edit(0, session: field.session, range: nil, text: "你 好", selected: nil)
        XCTAssertEqual(field.edit.text, "你好")
        XCTAssertNil(field.edit.marked)
    }

    func testFocusSkipsFieldsInsideHiddenContainers() throws {
        let document = try LoomCompiler.compile("""
        state hidden = true
        VStack {
            TextField("First").id("first")
            VStack { TextField("Middle").id("middle") }.hidden(hidden)
            TextField("Last").id("last")
        }
        """)
        let size = CGSize(width: 300, height: 200)
        let screen = try Screen(document: document, title: "", size: size, state: [:])
        screen.frame(size, scale: 1, time: 0)
        XCTAssertFalse(screen.focus(on: "middle"))
        XCTAssertTrue(screen.focus(on: "first"))
        screen.key("tab", modifiers: 0)
        XCTAssertEqual(screen.accessNodes().first(where: \.focused)?.label, "Last")
        XCTAssertTrue(screen.focus(on: "last"))
        screen.key("tab", modifiers: 1)
        XCTAssertEqual(screen.accessNodes().first(where: \.focused)?.label, "First")

        screen.change(0) { $0.set("hidden", .bool(false)) }
        screen.frame(size, scale: 1, time: 1)
        XCTAssertTrue(screen.focus(on: "middle"))
        screen.change(0) { $0.set("hidden", .bool(true)) }
        screen.frame(size, scale: 1, time: 2)
        XCTAssertFalse(screen.editing)
    }

    func testTabSkipsOptedOutFieldsWithoutBlockingExplicitFocus() throws {
        let document = try LoomCompiler.compile("""
        state include = false
        VStack {
            TextField("First").id("first")
            TextField("Middle").id("middle").focusable(false)
            VStack { TextField("Last").id("last") }.focusable(include)
        }
        """)
        let size = CGSize(width: 300, height: 200)
        let screen = try Screen(document: document, title: "", size: size, state: [:])
        screen.frame(size, scale: 1, time: 0)
        XCTAssertFalse(screen.hasMultipleFields)
        XCTAssertTrue(screen.focus(on: "last"))
        screen.key("tab", modifiers: 1)
        XCTAssertEqual(screen.accessNodes().first(where: \.focused)?.label, "First")
        screen.key("tab", modifiers: 0)
        XCTAssertEqual(screen.accessNodes().first(where: \.focused)?.label, "First")

        screen.change(0) { $0.set("include", .bool(true)) }
        screen.frame(size, scale: 1, time: 1)
        XCTAssertTrue(screen.hasMultipleFields)
        screen.key("tab", modifiers: 0)
        XCTAssertEqual(screen.accessNodes().first(where: \.focused)?.label, "Last")
        screen.key("tab", modifiers: 1)
        XCTAssertEqual(screen.accessNodes().first(where: \.focused)?.label, "First")
        XCTAssertTrue(screen.focus(on: "middle"))
        screen.frame(size, scale: 1, time: 2)
        XCTAssertEqual(screen.accessNodes().first(where: \.focused)?.label, "Middle")
    }

    func testFocusOnlyVisitsTheSelectedPagerPage() throws {
        let document = try LoomCompiler.compile("""
        state page = 0
        on check() { emit("current", focusedField) }
        Pager(selection: $page) {
            VStack { TextField("First").id("first") }
            VStack { TextField("Second").id("second") }
        }
        """)
        let size = CGSize(width: 300, height: 200)
        let screen = try Screen(document: document, title: "", size: size, state: [:])
        var current: String?
        screen.emitted = { _, args in
            current = args.first?.text
            return true
        }
        screen.frame(size, scale: 1, time: 0)
        XCTAssertFalse(screen.hasMultipleFields)
        XCTAssertFalse(screen.focus(on: "second"))
        XCTAssertTrue(screen.focus(on: "first"))
        screen.key("tab", modifiers: 0)
        screen.send("check")
        XCTAssertEqual(current, "first")
        screen.key("tab", modifiers: 1)
        screen.send("check")
        XCTAssertEqual(current, "first")

        screen.change(0) { $0.set("page", .int(1)) }
        screen.frame(size, scale: 1, time: 1)
        XCTAssertFalse(screen.editing)
        screen.send("check")
        XCTAssertEqual(current, "")
        XCTAssertFalse(screen.focus(on: "first"))
        XCTAssertTrue(screen.focus(on: "second"))
        screen.key("tab", modifiers: 1)
        screen.send("check")
        XCTAssertEqual(current, "second")
    }

    func testFocusLeavesAnInactiveAlternative() throws {
        let document = try LoomCompiler.compile("""
        ViewThatFits {
            VStack { TextField("Wide").id("wide") }.frame(minWidth: 500)
            TextField("Narrow").id("narrow")
        }
        """)
        let size = CGSize(width: 300, height: 100)
        let screen = try Screen(document: document, title: "", size: size, state: [:])
        screen.frame(size, scale: 1, time: 0)
        XCTAssertFalse(screen.focus(on: "wide"))
        XCTAssertTrue(screen.focus(on: "narrow"))
        screen.frame(CGSize(width: 600, height: 100), scale: 1, time: 1)
        XCTAssertFalse(screen.editing)
        XCTAssertTrue(screen.focus(on: "wide"))
    }

    func testAPressOnTheTitleBarKeepsTheFieldFocused() throws {
        let document = try LoomCompiler.compile("""
        VStack { TextField("Name").id("name") }
        """)
        let size = CGSize(width: 200, height: 100), titleBar = CGPoint(x: 100, y: -10)
        let screen = try Screen(document: document, title: "", size: size, state: [:])
        screen.frame(size, scale: 1, time: 0)
        XCTAssertTrue(screen.focus(on: "name"))
        screen.down(titleBar, button: 0, clicks: 1, modifiers: 0)
        screen.up(titleBar, button: 0, clicks: 1, modifiers: 0)
        XCTAssertTrue(screen.editing)
        screen.down(CGPoint(x: 100, y: 90), button: 0, clicks: 1, modifiers: 0)
        XCTAssertFalse(screen.editing)
    }

    func testAPressBesideAFieldFocusesIt() throws {
        let document = try LoomCompiler.compile("""
        VStack(spacing: 0) {
            HStack(spacing: 0) { Rect().frame(width: 50, height: 40); TextField("Name").id("name").frame(width: 150, height: 40) }
            HStack(spacing: 0) { Rect().frame(width: 50, height: 40); TextField("Off").id("off").disabled(true).frame(width: 150, height: 40) }
            Rect().frame(width: 200, height: 40).onTap { emit("tap") }
        }
        """)
        let size = CGSize(width: 200, height: 120)
        let screen = try Screen(document: document, title: "", size: size, state: [:])
        screen.frame(size, scale: 1, time: 0)
        func click(_ y: CGFloat) {
            screen.down(CGPoint(x: 20, y: y), button: 0, clicks: 1, modifiers: 0)
            screen.up(CGPoint(x: 20, y: y), button: 0, clicks: 1, modifiers: 0)
        }
        click(20)
        XCTAssertEqual(screen.painter.field?.element?.style.id, "name")
        let field = screen.painter.field
        click(20)
        XCTAssertTrue(screen.painter.field === field)
        click(60)
        XCTAssertNil(screen.painter.field)
        click(20)
        click(100)
        XCTAssertNil(screen.painter.field)
    }

    func testAPressAroundAnEmbeddedScreenEndsItsEditing() throws {
        let size = CGSize(width: 200, height: 100)
        let window = try Screen(document: LoomCompiler.compile("Media(\"screen:child\").padding(20).frame(width: 200, height: 100)"), title: "", size: size, state: [:])
        let child = try Screen(document: LoomCompiler.compile("VStack { TextField(\"Name\").id(\"name\") }"), title: "", size: size, state: [:])
        window.embedded = { $0 == "screen:child" ? child : nil }
        window.frame(size, scale: 1, time: 0)
        XCTAssertTrue(child.focus(on: "name"))
        window.down(CGPoint(x: 5, y: 5), button: 0, clicks: 1, modifiers: 0)
        XCTAssertFalse(child.editing)
    }

    func testFocusedFieldTracksTheNearestIdAndClearsOnBlur() throws {
        let document = try LoomCompiler.compile("""
        state query = ""
        state locked = false
        state shown = true
        on check() { emit("current", focusedField) }
        VStack {
            SearchField("Search", text: $query).id("search").disabled(locked)
                .onFocus { emit("focus", focused, focusedField) }
            if shown { VStack { TextField("Name") }.id("group") }
            TextField("Password").secretField("password")
            Text("[" + focusedField + "]")
        }
        """)
        let size = CGSize(width: 300, height: 200)
        let screen = try Screen(document: document, title: "", size: size, state: [:])
        var events: [[String]] = []
        screen.emitted = { _, args in
            events.append(args.map(\.text))
            return true
        }
        screen.frame(size, scale: 1, time: 0)
        XCTAssertTrue(screen.focus(on: "search"))
        XCTAssertTrue(screen.focus(on: "search"))
        screen.frame(size, scale: 1, time: 0.1)
        XCTAssertEqual(screen.accessNodes().last?.label, "[search]")
        screen.key("tab", modifiers: 0)
        screen.send("check")
        screen.key("tab", modifiers: 0)
        XCTAssertTrue(screen.editing)
        screen.send("check")
        screen.key("tab", modifiers: 1)
        screen.send("check")
        screen.key("escape", modifiers: 0)
        screen.send("check")
        XCTAssertEqual(events, [["true", "search"], ["false", ""], ["group"], [""], ["group"], [""]])
        events.removeAll()
        XCTAssertTrue(screen.focus(on: "search"))
        screen.change(0) { $0.set("locked", .bool(true)) }
        screen.frame(size, scale: 1, time: 1)
        screen.key("tab", modifiers: 0)
        screen.send("check")
        screen.change(0) { $0.set("shown", .bool(false)) }
        screen.frame(size, scale: 1, time: 2)
        screen.frame(size, scale: 1, time: 3)
        XCTAssertEqual(screen.accessNodes().last?.label, "[]")
        screen.send("check")
        XCTAssertEqual(events, [["true", "search"], ["false", ""], ["group"], [""]])
    }

    private func startTextSystem() throws {
        let image = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: image) }
        let captured = loom_host_capture(image.path, 96, 96, 1, { _, _, _, _ in },
                                         { _, _, _, _, _, _ in }, { _, _, _, _, _ in }, { _, _, _ in }, { _ in false })
        guard captured else { throw Failure("Could not initialize the desktop text system") }
    }

    private func noteScreen(_ note: String, _ options: String = "") throws -> (Screen, Field) {
        try startTextSystem()
        let document = try LoomCompiler.compile("""
        state note = "\(note)"
        VStack { TextField("Note", text: $note)\(options).id("note").fillWidth() }
        """)
        let size = CGSize(width: 300, height: 400)
        let screen = try Screen(document: document, title: "", size: size, state: [:])
        var focused: Field?
        screen.onFieldSync = { field, _ in focused = field }
        screen.frame(size, scale: 1, time: 0)
        XCTAssertTrue(screen.focus(on: "note"))
        return (screen, try XCTUnwrap(focused))
    }

    private func point(_ screen: Screen, _ field: Field, on letter: Int, _ part: CGFloat = 0.5) throws -> CGPoint {
        let left = try XCTUnwrap(screen.caret(field.session, letter..<letter)), right = try XCTUnwrap(screen.caret(field.session, letter + 1..<letter + 1))
        return CGPoint(x: left.minX + (right.minX - left.minX) * part, y: left.midY)
    }

    func testTheCaretStaysInViewAfterTrailingSpaces() throws {
        try startTextSystem()
        for (kind, text, rightToLeft) in [("TextField", "a line that is longer than its field     ", false), ("SearchField", "one     ", true)] {
            let document = try LoomCompiler.compile("state note = \"\"\nVStack { \(kind)(\"Note\", text: $note).id(\"note\").frame(width: 160) }")
            let size = CGSize(width: 200, height: 40)
            let screen = try Screen(document: document, title: "", size: size, state: [:], rightToLeft: rightToLeft)
            var focused: Field?
            screen.onFieldSync = { field, _ in focused = field }
            screen.frame(size, scale: 1, time: 0)
            XCTAssertTrue(screen.focus(on: "note"))
            screen.type(text)
            let field = try XCTUnwrap(focused), layout = FieldLayout(try XCTUnwrap(field.element), screen.type, field: field, texts: screen.painter.texts)
            XCTAssertEqual(field.edit.caret, text.count)
            XCTAssertGreaterThan(layout.caret(field.edit.caret).minX, layout.caret(field.edit.caret - 1).minX)
            XCTAssertLessThanOrEqual(layout.caret(field.edit.caret).maxX, layout.area.maxX, kind)
        }
    }

    func testTheCaretStaysInViewWhenTheFieldChangesItsSize() throws {
        try startTextSystem()
        for lines in [1, 3] {
            let document = try LoomCompiler.compile("""
            state note = "a line that is longer than its field"
            HStack(alignment: .top) {
                TextField("Note", text: $note).lineLimit(\(lines)).id("note").frame(height: 40).fillWidth()
                if count(note) > 40 { Rect().frame(width: 60, height: 40) }
            }
            """)
            let screen = try Screen(document: document, title: "", size: CGSize(width: 200, height: 40), state: [:])
            var focused: Field?
            screen.onFieldSync = { field, _ in focused = field }
            screen.frame(CGSize(width: 200, height: 40), scale: 1, time: 0)
            XCTAssertTrue(screen.focus(on: "note"))
            let field = try XCTUnwrap(focused), element = try XCTUnwrap(field.element)
            func check(_ step: String, width: CGFloat) {
                screen.frame(CGSize(width: width, height: 40), scale: 1, time: 0)
                let layout = FieldLayout(element, screen.type, field: field, texts: screen.painter.texts), caret = layout.caret(field.edit.caret)
                XCTAssertTrue(layout.area.insetBy(dx: -1, dy: 0).contains(caret), "\(step): \(caret) in \(layout.area)")
            }
            check("focus", width: 200)
            screen.type("12345")
            check("a button beside the field", width: 200)
            check("a narrow window", width: 150)
            screen.key("home", modifiers: 0)
            check("the first letter", width: 100)
            screen.key("end", modifiers: 0)
            check("a wide window", width: 600)
            XCTAssertEqual(field.shift, 0)
            XCTAssertEqual(field.scroll, 0)
        }
    }

    func testTheCaretStaysInViewWhenTheFieldChangesItsLook() throws {
        try startTextSystem()
        let size = CGSize(width: 120, height: 40)
        for (options, rightToLeft) in [(".secure(!changed)", false), (".padding(leading: changed ? 60 : 8)", false), (".padding(leading: changed ? 60 : 8)", true), (".font(changed ? 24 : 13)", false)] {
            let document = try LoomCompiler.compile("""
            state note = "correct horse battery staple"
            state changed = false
            on change { changed = true }
            VStack { TextField("Note", text: $note)\(options).id("note").frame(width: 120, height: 40) }
            """)
            let screen = try Screen(document: document, title: "", size: size, state: [:], rightToLeft: rightToLeft)
            var focused: Field?
            screen.onFieldSync = { field, _ in focused = field }
            screen.frame(size, scale: 1, time: 0)
            XCTAssertTrue(screen.focus(on: "note"))
            screen.key("end", modifiers: 0)
            screen.frame(size, scale: 1, time: 0)
            let field = try XCTUnwrap(focused)
            func layout() throws -> FieldLayout { FieldLayout(try XCTUnwrap(field.element), screen.type, field: field, texts: screen.painter.texts) }
            let before = try layout().sizes
            screen.send("change")
            screen.frame(size, scale: 1, time: 0)
            let after = try layout(), caret = after.caret(field.edit.caret)
            XCTAssertNotEqual(after.sizes, before, options)
            XCTAssertTrue(after.area.insetBy(dx: -1, dy: 0).contains(CGPoint(x: caret.midX, y: caret.midY)), "\(options): \(caret) in \(after.area)")
        }
    }

    func testAScrolledFieldStaysWhereItIs() throws {
        let (screen, field) = try noteScreen((1...12).map(String.init).joined(separator: "\\n"), ".lineLimit(3).frame(height: 60)")
        let size = CGSize(width: 300, height: 400)
        screen.key("end", modifiers: 2)
        screen.frame(size, scale: 1, time: 0)
        let bottom = field.scroll, caret = try XCTUnwrap(screen.caret(field.session, field.edit.selection))
        screen.scroll(CGPoint(x: caret.midX, y: caret.midY), dx: 0, dy: 40, precise: true)
        XCTAssertEqual(field.scroll, bottom - 40)
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(field.scroll, bottom - 40)
    }

    func testARightToLeftFieldStartsAtTheRight() throws {
        try startTextSystem()
        for (options, start) in [("", 10.0), (".lineLimit(3)", 10), (".padding(leading: 30)", 30), (".padding(trailing: 30)", 10)] {
            let document = try LoomCompiler.compile("state note = \"one\"\nVStack { TextField(\"Note\", text: $note)\(options).background(.surface).id(\"note\").frame(width: 160) }")
            let size = CGSize(width: 200, height: 40)
            let screen = try Screen(document: document, title: "", size: size, state: [:], rightToLeft: true)
            var focused: Field?
            screen.onFieldSync = { field, _ in focused = field }
            screen.frame(size, scale: 1, time: 0)
            XCTAssertTrue(screen.focus(on: "note"))
            let field = try XCTUnwrap(focused), element = try XCTUnwrap(field.element)
            func caret() -> CGRect { FieldLayout(element, screen.type, field: field, texts: screen.painter.texts).caret(field.edit.caret) }
            XCTAssertEqual(caret().maxX, 160 - start, accuracy: 1, options)
            screen.key("home", modifiers: 0)
            XCTAssertGreaterThan(caret().minX, 80, options)
            screen.down(CGPoint(x: 20 + caret().minX, y: 20), button: 0, clicks: 1, modifiers: 0)
            XCTAssertEqual(field.edit.caret, 0, options)
            field.edit.select(0..<3)
            screen.key("backspace", modifiers: 0)
            XCTAssertEqual(caret().maxX, 160 - start, accuracy: 1, options)
        }
    }

    func testAParagraphStartsAtTheEdgeOfItsLanguageAndTheArrowsFollowIt() throws {
        try startTextSystem()
        let document = try LoomCompiler.compile("state note = \"\"\nVStack { TextField(\"Note\", text: $note).lineLimit(4).background(.surface).id(\"note\").frame(width: 160) }")
        let size = CGSize(width: 200, height: 120), screen = try Screen(document: document, title: "", size: size, state: [:])
        screen.frame(size, scale: 1, time: 0)
        XCTAssertTrue(screen.focus(on: "note"))
        screen.type("שלום\nabc\nמה")
        screen.frame(size, scale: 1, time: 0.1)
        let field = try XCTUnwrap(screen.painter.field), element = try XCTUnwrap(field.element)
        func layout() -> FieldLayout { FieldLayout(element, screen.type, field: field, texts: screen.painter.texts) }
        func x(_ offset: Int) -> CGFloat { layout().caret(offset).minX }
        XCTAssertEqual(x(0), 149, accuracy: 1.5)
        XCTAssertLessThan(x(4), x(1))
        XCTAssertEqual(x(5), 10, accuracy: 1.5)
        XCTAssertEqual(x(9), 149, accuracy: 1.5)
        XCTAssertEqual(field.edit.caret, 11)
        screen.key("left", modifiers: 0)
        XCTAssertEqual(field.edit.caret, 11)
        screen.key("right", modifiers: 0)
        XCTAssertEqual(field.edit.caret, 10)
        screen.key("right", modifiers: 1)
        XCTAssertEqual(field.edit.selection, 9..<10)
        let selected = try XCTUnwrap(layout().rects(9..<10).first)
        XCTAssertEqual(selected.minX, x(10), accuracy: 0.6)
        XCTAssertEqual(selected.maxX, 151, accuracy: 1.5)
        field.edit.place(6)
        screen.key("left", modifiers: 0)
        XCTAssertEqual(field.edit.caret, 5)
    }

    func testDraggingAfterADoubleClickSelectsWholeWords() throws {
        let (screen, field) = try noteScreen("one two three four")
        let start = try point(screen, field, on: 5)
        for (letter, selected, caret) in [(5, "two", 7), (9, "two three", 13), (6, "two", 7), (1, "one two", 0), (17, "two three four", 18)] {
            let end = try point(screen, field, on: letter)
            screen.down(start, button: 0, clicks: 1, modifiers: 0)
            screen.up(start, button: 0, clicks: 1, modifiers: 0)
            screen.down(start, button: 0, clicks: 2, modifiers: 0)
            screen.move(CGPoint(x: 299, y: end.y), held: true)
            screen.move(end, held: true)
            XCTAssertEqual(field.edit.selected, selected)
            XCTAssertEqual(field.edit.caret, caret)
            screen.up(end, button: 0, clicks: 2, modifiers: 0)
            screen.move(start, held: false)
            XCTAssertEqual(field.edit.selected, selected)
        }
    }

    func testADoubleClickSelectsTheWordUnderThePointerInBothDirections() throws {
        for words in [["one", "two"], ["שלום", "עולם"], ["שלום", "abc", "עולם"], ["one", "שלום", "two"]] {
            let (screen, field) = try noteScreen(words.joined(separator: " "))
            let e = try XCTUnwrap(field.element), origin = screen.window(e).bounds(CGRect(origin: .zero, size: e.frame.size)).origin
            var letter = 0
            for word in words {
                for _ in word {
                    let rect = try XCTUnwrap(FieldLayout(e, screen.type, field: field, texts: screen.painter.texts).rects(letter..<letter + 1).first)
                    for part in [0.1, 0.4, 0.6, 0.9] {
                        let p = CGPoint(x: origin.x + rect.minX + rect.width * part, y: origin.y + rect.midY)
                        screen.down(p, button: 0, clicks: 2, modifiers: 0)
                        screen.up(p, button: 0, clicks: 2, modifiers: 0)
                        XCTAssertEqual(field.edit.selected, word, "letter \(letter) at \(part)")
                    }
                    letter += 1
                }
                letter += 1
            }
        }
    }

    func testUndoTakesBackTypingAndDeletingInOneStep() throws {
        let (screen, field) = try noteScreen("", ".lineLimit(4)")
        func type(_ text: String) { for letter in text { screen.edit(0, session: field.session, range: nil, text: String(letter), selected: nil) } }
        func press(_ keys: String...) { for key in keys { screen.key(key, modifiers: 0) } }
        func undo() -> String {
            screen.key("z", modifiers: 16)
            return field.edit.text
        }
        type("hello")
        press("enter")
        type("you")
        XCTAssertEqual(undo(), "")
        screen.key("z", modifiers: 17)
        XCTAssertEqual(field.edit.text, "hello\nyou")
        type("ng")
        press("left", "right")
        type("er")
        screen.edit(4, session: field.session, range: nil, text: "!!", selected: nil)
        type("ok")
        press("backspace", "backspace", "backspace")
        XCTAssertEqual(field.edit.text, "hello\nyounger!")
        for text in ["hello\nyounger!!ok", "hello\nyounger!!", "hello\nyounger", "hello\nyoung", "hello\nyou", ""] { XCTAssertEqual(undo(), text) }
        type(String(repeating: "a", count: 300))
        XCTAssertEqual(undo(), "")
        type("a")
        screen.key("enter", modifiers: 1)
        type("b")
        XCTAssertEqual(field.edit.text, "a\nb")
        XCTAssertEqual(undo(), "")
        type("abcd")
        screen.key("home", modifiers: 0)
        press("delete", "delete")
        XCTAssertEqual(field.edit.text, "cd")
        XCTAssertEqual(undo(), "abcd")
        screen.key("a", modifiers: 16)
        type("xy")
        XCTAssertEqual(undo(), "abcd")
        XCTAssertEqual(field.edit.selected, "abcd")
    }

    func testATripleClickSelectsTheParagraph() throws {
        let (screen, field) = try noteScreen("one two\\nthree four\\nfive six", ".lineLimit(5)")
        let start = try point(screen, field, on: 10)
        for clicks in 1...3 {
            screen.down(start, button: 0, clicks: clicks, modifiers: 0)
            if clicks < 3 { screen.up(start, button: 0, clicks: clicks, modifiers: 0) }
        }
        XCTAssertEqual(field.edit.selected, "three four\n")
        screen.move(try point(screen, field, on: 21), held: true)
        XCTAssertEqual(field.edit.selected, "three four\nfive six")
        screen.move(try point(screen, field, on: 2), held: true)
        XCTAssertEqual(field.edit.selected, "one two\nthree four\n")
        XCTAssertEqual(field.edit.caret, 0)
    }

    func testATripleClickSelectsAllOfOneLineAndOfAPassword() throws {
        for (note, options) in [("one two three", ""), ("one\\ntwo", ""), ("one two three", ".secure()"), ("one\\ntwo", ".secure().lineLimit(5)")] {
            let (screen, field) = try noteScreen(note, options)
            let start = try point(screen, field, on: 1)
            for clicks in 1...3 { screen.down(start, button: 0, clicks: clicks, modifiers: 0) }
            XCTAssertEqual(field.edit.selection, 0..<field.edit.length, options)
        }
    }

    func testAFieldKeepsScrollingWhileThePointerRestsOutsideIt() throws {
        let size = CGSize(width: 300, height: 400)
        for (note, options, offset) in [((1...40).map(String.init).joined(separator: "\\n"), ".lineLimit(4)", CGPoint(x: 0, y: 20)),
                                        (String(repeating: "long line ", count: 40), "", CGPoint(x: 12, y: 0))] {
            let (screen, field) = try noteScreen(note, options)
            screen.clock.uptime = { 0 }
            screen.key("home", modifiers: 16)
            screen.frame(size, scale: 1, time: 0)
            let e = try XCTUnwrap(field.element), frame = screen.window(e).bounds(CGRect(origin: .zero, size: e.frame.size))
            let start = try point(screen, field, on: 1)
            let outside = CGPoint(x: offset.x > 0 ? frame.maxX + offset.x : start.x, y: offset.y > 0 ? frame.maxY + offset.y : start.y)
            func scrolled() -> Double { field.scroll + field.shift }
            func caret() -> CGRect { FieldLayout(e, screen.type, field: field, texts: screen.painter.texts).caret(field.edit.caret) }
            let box = CGRect(origin: .zero, size: e.frame.size)
            screen.down(start, button: 0, clicks: 1, modifiers: 0)
            screen.move(outside, held: true)
            var last = scrolled(), selected = field.edit.selection.count
            XCTAssertGreaterThan(last, 0)
            for step in 1...4 {
                screen.frame(size, scale: 1, time: Double(step) * 0.06)
                XCTAssertGreaterThan(scrolled(), last, options)
                XCTAssertGreaterThan(field.edit.selection.count, selected, options)
                (last, selected) = (scrolled(), field.edit.selection.count)
            }
            screen.move(start, held: true)
            last = scrolled()
            screen.frame(size, scale: 1, time: 0.4)
            XCTAssertEqual(scrolled(), last, options)
            screen.move(CGPoint(x: offset.x > 0 ? frame.maxX - 12 : start.x, y: offset.y > 0 ? frame.maxY - 2 : start.y), held: true)
            XCTAssertTrue(box.contains(caret()), options)
            last = scrolled()
            screen.frame(size, scale: 1, time: 0.5)
            XCTAssertEqual(scrolled(), last, options)
            screen.key("home", modifiers: 16)
            screen.move(CGPoint(x: outside.x + offset.x * 8, y: outside.y + offset.y * 8), held: true)
            XCTAssertTrue(box.intersects(caret()), options)
            last = scrolled()
            screen.frame(size, scale: 1, time: 0.56)
            XCTAssertGreaterThan(scrolled(), last, options)
            XCTAssertLessThan(scrolled(), last + 50, options)
            screen.up(outside, button: 0, clicks: 1, modifiers: 0)
            last = scrolled()
            screen.frame(size, scale: 1, time: 0.7)
            XCTAssertEqual(scrolled(), last, options)
        }
    }

    func testDraggingPastTheEdgeReachesTheEndOfALineOfTwoDirections() throws {
        for (note, from, to) in [("שלום abc", 286, -12), ("abc שלום", 11, 312)] {
            for options in ["", ".lineLimit(4)"] {
                let (screen, field) = try noteScreen(note, options)
                let caret = try XCTUnwrap(screen.caret(field.session, 0..<0))
                screen.down(CGPoint(x: CGFloat(from), y: caret.midY), button: 0, clicks: 1, modifiers: 0)
                XCTAssertEqual(field.edit.caret, 0, note + options)
                screen.move(CGPoint(x: CGFloat(to), y: caret.midY), held: true)
                XCTAssertEqual(field.edit.selected, note, options)
                screen.up(CGPoint(x: CGFloat(to), y: caret.midY), button: 0, clicks: 1, modifiers: 0)
            }
        }
    }

    func testDraggingIntoTrailingSpacesInARightToLeftFieldSelectsTheCaretRange() throws {
        let (screen, field) = try noteScreen("שלום   ", ".lineLimit(4)")
        let start = try XCTUnwrap(screen.caret(field.session, 3..<3))
        let end = try XCTUnwrap(screen.caret(field.session, 5..<5))
        let from = CGPoint(x: start.minX, y: start.midY)
        let to = CGPoint(x: end.minX, y: end.midY)
        XCTAssertEqual(screen.index(field.session, to), 5)
        screen.down(from, button: 0, clicks: 1, modifiers: 0)
        screen.move(to, held: true)
        XCTAssertEqual(field.edit.selection, 3..<5)
        screen.up(to, button: 0, clicks: 1, modifiers: 0)
    }

    func testARightToLeftFieldScrollsTowardThePointerAndStopsAtItsStart() throws {
        let size = CGSize(width: 300, height: 400)
        for note in [String(repeating: "שלום עולם ", count: 30), String(repeating: "שלום abc עולם 123 def ", count: 14), String(repeating: "שלום abc ", count: 34) + "def"] {
            let (screen, field) = try noteScreen(note)
            screen.clock.uptime = { 0 }
            var time = 0.0
            func path(_ key: String, _ x: CGFloat) throws -> [Double] {
                screen.key(key, modifiers: 16)
                screen.frame(size, scale: 1, time: time)
                let caret = try XCTUnwrap(screen.caret(field.session, field.edit.caret..<field.edit.caret))
                screen.down(CGPoint(x: min(max(caret.midX, 14), 286), y: caret.midY), button: 0, clicks: 1, modifiers: 0)
                screen.move(CGPoint(x: x, y: caret.midY), held: true)
                var path = [field.shift]
                for _ in 0..<200 {
                    time += 0.06
                    screen.frame(size, scale: 1, time: time)
                    path.append(field.shift)
                }
                screen.up(CGPoint(x: x, y: caret.midY), button: 0, clicks: 1, modifiers: 0)
                return path
            }
            let left = try path("home", -12), start = try XCTUnwrap(left.first)
            XCTAssertGreaterThan(start, 1000)
            XCTAssertEqual(left, left.sorted(by: >))
            XCTAssertEqual(left.last, 0)
            XCTAssertEqual(field.edit.selection.upperBound, field.edit.length)
            let right = try path("end", 312)
            XCTAssertEqual(right, right.sorted())
            XCTAssertEqual(try XCTUnwrap(right.last), start, accuracy: 30)
            XCTAssertEqual(field.edit.selection.lowerBound, 0)
            XCTAssertEqual(Set(try path("home", 312)).count, 1)
            XCTAssertLessThan(field.edit.selection.upperBound, 3)
        }
    }

    func testAPasswordDoesNotShowItsWords() throws {
        let (screen, field) = try noteScreen("correct horse", ".secure()")
        let bullet = try point(screen, field, on: 3)
        for clicks in 1...2 { screen.down(bullet, button: 0, clicks: clicks, modifiers: 0) }
        XCTAssertEqual(field.edit.selected, "correct horse")
        screen.up(bullet, button: 0, clicks: 2, modifiers: 0)
        screen.key("end", modifiers: 0)
        screen.key("left", modifiers: 18)
        XCTAssertEqual(field.edit.caret, 0)
        screen.key("right", modifiers: 18)
        XCTAssertEqual(field.edit.caret, 13)
        screen.key("backspace", modifiers: 18)
        XCTAssertEqual(field.edit.text, "")
    }

    func testARightClickOnEitherHalfOfASelectedLetterKeepsTheSelection() throws {
        let (screen, field) = try noteScreen("one two")
        for (letter, part, kept) in [(0, 0.25, true), (2, 0.25, true), (2, 0.75, true), (3, 0.25, false), (6, 0.75, false)] {
            field.edit.select(0..<3)
            screen.down(try point(screen, field, on: letter, part), button: 1, clicks: 1, modifiers: 0)
            XCTAssertEqual(field.edit.selected, kept ? "one" : "")
            XCTAssertEqual(screen.openMenu?.enabled.contains(.copy), kept)
            screen.key("escape", modifiers: 0)
        }
    }

    func testWrappedFieldEdgesUseOriginalTextOffsets() throws {
        try startTextSystem()
        let typesetter = try Typesetter(palette: Palette(file: nil, name: "Day"), images: Images(icons: nil, media: nil))
        for secure in [false, true] {
            let (session, field) = try open("""
            VStack { TextField("Message").secure(\(secure)).lineLimit(5).frame(width: 96) }
            """)
            let element = try XCTUnwrap(field.element)
            let text = String(repeating: secure ? "👩‍👧a" : "éé", count: 48)
            type(text, into: field, session)
            let layout = FieldLayout(element, typesetter, field: field, texts: FieldTexts())
            let block = layout.block
            guard block.lines > 1 else { return XCTFail("Expected wrapped text") }
            let stride = (secure ? "•" : "é").utf8.count
            let firstEnd = text.prefix(block.end(0) / stride).utf16.count
            let lastStart = text.prefix(block.start(block.lines - 1) / stride).utf16.count
            XCTAssertEqual(layout.edge(0, end: true).offset, firstEnd)
            XCTAssertEqual(layout.edge(text.utf16.count, end: false).offset, lastStart)
        }
    }
}
