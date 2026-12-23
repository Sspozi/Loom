@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class TimePickerTests: XCTestCase {
    private let size = CGSize(width: 200, height: 60)
    private var reported: [String] = []
    private var last = Value.null

    private func open(_ time: String, modifiers: String = "", keeps: Bool = true) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile("""
        state time = \(time)
        state on = false
        VStack(spacing: 0, alignment: .leading) {
            TimePicker(time: time).frame(width: 120, height: 30)\(modifiers).onChange { emit("time", newValue); \(keeps ? "time = newValue" : "") }
            TextField("Name").frame(width: 120, height: 30).id("name")
        }
        """), title: "", size: size, state: [:])
        reported = []
        screen.emitted = { [unowned self] _, args in
            last = args.first ?? .null
            reported.append(["hours", "minutes", "seconds"].compactMap { last.fields?[$0]?.asInt }.map(String.init).joined(separator: ":"))
            return true
        }
        draw(screen)
        return screen
    }

    private func draw(_ screen: Screen) { screen.frame(size, scale: 1, time: 0) }

    private func picker(_ screen: Screen) throws -> Element { try XCTUnwrap(screen.hit(CGPoint(x: 119, y: 29)) { $0.kind == .timePicker }?.element) }

    private func typesetter() throws -> Typesetter { Typesetter(palette: try Palette(file: nil, name: "Day"), images: try Images(icons: nil, media: nil)) }

    private func layout(_ screen: Screen) throws -> TimeLayout { try TimeLayout(picker(screen), typesetter()) }

    private func nodes(_ screen: Screen) -> [Access.Node] { screen.accessNodes().filter { $0.element.kind == .timePicker } }

    private func perform(_ screen: Screen, _ label: String, _ action: Access.Action, value: Double = .nan) throws {
        let node = try XCTUnwrap(nodes(screen).first { $0.label == label })
        screen.perform(node, action, value: value, text: "")
        draw(screen)
    }

    private func click(_ screen: Screen, _ point: CGPoint) {
        screen.down(point, button: 0, clicks: 1, modifiers: 0)
        screen.up(point, button: 0, clicks: 1, modifiers: 0)
        draw(screen)
    }

    private func click(_ screen: Screen, field: Int) throws {
        let frame = try layout(screen).fields[field].frame
        click(screen, CGPoint(x: frame.midX, y: frame.midY))
    }

    private func type(_ screen: Screen, _ digits: String) {
        for digit in digits { screen.type(String(digit)) }
        draw(screen)
    }

    private func shot(_ body: String) throws -> Data {
        let screen = try Screen(document: LoomCompiler.compile("ZStack { \(body) }.frame(width: 100, height: 40)"), title: "", size: CGSize(width: 100, height: 40), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["time.loom", "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    func testAClippedPickerIsDrawnOnlyInItsFrame() throws {
        let picker = "TimePicker(time: [\"hours\": 12, \"minutes\": 34]).frame(width: 30, height: 30)", cover = "Rect().background(\"red\").frame(width: 30, height: 30)"
        let covered = try shot(cover)
        XCTAssertNotEqual(try shot(picker + " " + cover), covered)
        XCTAssertEqual(try shot(picker + ".clip() " + cover), covered)
        XCTAssertNotEqual(try shot("TimePicker(time: [\"hours\": 12, \"minutes\": 34]).frame(width: 90, height: 30)"), try shot("TimePicker(time: [\"hours\": 12, \"minutes\": 35]).frame(width: 90, height: 30)"))
    }

    func testFieldsAndColonsKeepTheirDistances() throws {
        let short = try layout(open("[\"hours\": 9, \"minutes\": 5]"))
        XCTAssertEqual(short.fields.count, 2)
        XCTAssertEqual(short.colons.count, 1)
        XCTAssertEqual(short.fields[1].frame.maxX, 90)
        XCTAssertEqual(short.fields[1].frame.minY, ((30 - short.fields[1].frame.height) / 2).rounded())
        XCTAssertEqual(short.colons[0].frame.maxX, short.fields[1].frame.minX - 2)
        XCTAssertEqual(short.fields[0].frame.maxX, short.colons[0].frame.minX - 3)

        let long = try layout(open("[\"hours\": 1, \"minutes\": 2, \"seconds\": 3]"))
        XCTAssertEqual(long.fields.count, 3)
        XCTAssertEqual(long.fields[1].frame.minX, ((120 - long.fields[1].frame.width) / 2).rounded())
        XCTAssertEqual(long.colons[1].frame.minX, long.fields[1].frame.maxX + 3)
        XCTAssertEqual(long.fields[2].frame.minX, long.colons[1].frame.maxX + 2)
    }

    func testDigitsReplaceThenAppendAndMoveOn() throws {
        let screen = try open("[\"hours\": 9, \"minutes\": 5]")
        try click(screen, field: 0)
        type(screen, "17")
        type(screen, "39")
        type(screen, "29")
        XCTAssertEqual(reported, ["1:5", "17:5", "17:3", "17:39", "2:39", "23:39"])
        type(screen, "68")
        XCTAssertEqual(reported.suffix(2), ["23:6", "23:59"])
        XCTAssertEqual(last, ["hours": 23, "minutes": 59, "seconds": .null])
    }

    func testADigitAfterZeroFillsTheField() throws {
        let screen = try open("[\"hours\": 9, \"minutes\": 5]")
        try click(screen, field: 0)
        type(screen, "047")
        XCTAssertEqual(reported, ["0:5", "4:5", "4:7"])
    }

    func testTabAndArrowsWrapAroundTheFields() throws {
        let screen = try open("[\"hours\": 11, \"minutes\": 12, \"seconds\": 13]")
        try click(screen, field: 1)
        for (key, modifiers) in [("tab", 0), ("tab", 0), ("tab", 1), ("right", 0), ("left", 0), ("left", 0)] as [(String, UInt32)] {
            screen.key(key, modifiers: modifiers)
            type(screen, "0")
        }
        XCTAssertEqual(reported, ["11:12:0", "0:12:0", "0:12:0", "0:12:0", "0:12:0", "0:0:0"])
    }

    func testOtherKeysAndTextLeaveTheTimeAlone() throws {
        let screen = try open("[\"hours\": 9, \"minutes\": 5]")
        try click(screen, field: 0)
        for key in ["backspace", "delete", "up", "down", "home", "enter", "a", "x"] { screen.key(key, modifiers: 0) }
        for text in ["", "a", "-", "½", "12:30", String(repeating: "7", count: 100_000)] { screen.type(text) }
        screen.edit(0, session: .max, range: nil, text: "1", selected: nil)
        XCTAssertEqual(reported, [])
        type(screen, "٤")
        XCTAssertEqual(reported, ["4:5"])
    }

    func testADigitStartsAgainAfterTheDocumentChangesTheField() throws {
        let screen = try open("[\"hours\": 9, \"minutes\": 5, \"seconds\": 7]", keeps: false)
        try click(screen, field: 0)
        type(screen, "1")
        type(screen, "2")
        XCTAssertEqual(reported, ["1:5:7", "2:5:7"])
        try click(screen, field: 2)
        screen.show(["time": ["hours": 9, "minutes": 5]])
        draw(screen)
        type(screen, "3")
        XCTAssertEqual(reported.last, "9:3")
    }

    func testEscapeAndClicksElsewhereEndEditing() throws {
        let screen = try open("[\"hours\": 9, \"minutes\": 5]")
        click(screen, CGPoint(x: 4, y: 15))
        XCTAssertFalse(screen.editing)
        try click(screen, field: 0)
        click(screen, CGPoint(x: 4, y: 15))
        XCTAssertTrue(screen.editing)
        screen.key("escape", modifiers: 0)
        XCTAssertFalse(screen.editing)
        try click(screen, field: 0)
        click(screen, CGPoint(x: 190, y: 50))
        XCTAssertFalse(screen.editing)
        type(screen, "1")
        XCTAssertEqual(reported, [])
    }

    func testFocusMovesBetweenAPickerAndATextField() throws {
        let screen = try open("[\"hours\": 9, \"minutes\": 5]")
        try click(screen, field: 0)
        click(screen, CGPoint(x: 60, y: 45))
        type(screen, "1")
        try click(screen, field: 1)
        type(screen, "2")
        XCTAssertEqual(screen.text("name"), "1")
        XCTAssertEqual(reported, ["9:2"])
    }

    func testTabReachesThePicker() throws {
        let screen = try open("[\"hours\": 9, \"minutes\": 5]")
        click(screen, CGPoint(x: 60, y: 45))
        screen.key("tab", modifiers: 1)
        type(screen, "1")
        screen.key("escape", modifiers: 0)
        screen.key("tab", modifiers: 0)
        type(screen, "2")
        XCTAssertEqual(reported, ["1:5", "2:5"])
        XCTAssertEqual(screen.text("name"), "")
        for modifiers in [".disabled(true)", ".hidden(true)"] {
            let screen = try open("[\"hours\": 9, \"minutes\": 5]", modifiers: modifiers)
            click(screen, CGPoint(x: 60, y: modifiers == ".hidden(true)" ? 15 : 45))
            screen.key("tab", modifiers: 0)
            type(screen, "3")
            XCTAssertEqual(screen.text("name"), "3", modifiers)
            XCTAssertEqual(reported, [], modifiers)
        }
    }

    func testTabScrollsThePickerIntoView() throws {
        let screen = try Screen(document: LoomCompiler.compile("""
        ScrollView {
            VStack(spacing: 0, alignment: .leading) {
                TextField("Name").frame(width: 120, height: 30)
                Rect().frame(width: 120, height: 300)
                TimePicker(time: ["hours": 9, "minutes": 5]).frame(width: 120, height: 30)
            }
        }
        """), title: "", size: size, state: [:])
        draw(screen)
        click(screen, CGPoint(x: 60, y: 15))
        screen.key("tab", modifiers: 0)
        draw(screen)
        XCTAssertEqual(try XCTUnwrap(nodes(screen).first).frame.maxY, 60, accuracy: 0.001)
    }

    func testAPickerThatTakesNoFocusLeavesTheKeyboardToTheOuterField() throws {
        let size = CGSize(width: 200, height: 80)
        for (modifier, kept) in [(".takesFocus(false)", true), ("", false)] {
            let window = try Screen(document: LoomCompiler.compile("""
            VStack(spacing: 0) {
                TextField("Search").fillWidth().frame(height: 40).id("search")
                Media("screen:child").fillWidth().frame(height: 40)\(modifier)
            }
            """), title: "", size: size, state: [:])
            let child = try Screen(document: LoomCompiler.compile("TimePicker(time: [\"hours\": 9, \"minutes\": 5]).frame(width: 200, height: 40)"), title: "", size: size, state: [:])
            window.embedded = { $0 == "screen:child" ? child : nil }
            window.frame(size, scale: 1, time: 0)
            let hours = try layout(child).fields[0].frame
            for point in [CGPoint(x: 100, y: 20), CGPoint(x: hours.midX, y: hours.midY + 40)] {
                window.down(point, button: 0, clicks: 1, modifiers: 0)
                window.up(point, button: 0, clicks: 1, modifiers: 0)
            }
            XCTAssertEqual(child.editing, !kept, modifier)
            window.type("7")
            XCTAssertEqual(window.text("search"), kept ? "7" : "", modifier)
        }
    }

    func testFocusedFieldNamesThePicker() throws {
        let screen = try Screen(document: LoomCompiler.compile("""
        on check() { emit("current", focusedField) }
        VStack(spacing: 0, alignment: .leading) {
            VStack { TimePicker(time: ["hours": 9, "minutes": 5]).frame(width: 120, height: 30) }.id("alarm")
            TextField("Name").frame(width: 120, height: 30).id("name")
        }
        """), title: "", size: size, state: [:])
        var names: [String] = []
        screen.emitted = { _, args in names.append(args.map(\.text).joined()); return true }
        draw(screen)
        try click(screen, field: 0)
        screen.send("check")
        click(screen, CGPoint(x: 60, y: 45))
        screen.send("check")
        try click(screen, field: 1)
        screen.send("check")
        screen.key("escape", modifiers: 0)
        screen.send("check")
        XCTAssertEqual(names, ["alarm", "name", "alarm", ""])
    }

    func testADisabledPickerKeepsItsClicks() throws {
        prepareDesktopText()
        for (disabled, x, expected) in [(true, 80, 0), (true, 150, 1), (false, 80, 0)] as [(Bool, CGFloat, Int)] {
            let screen = try Screen(document: LoomCompiler.compile("""
            HStack(spacing: 0) {
                TimePicker(time: ["hours": 9, "minutes": 5]).disabled(\(disabled)).frame(width: 120, height: 30)
                Rect().frame(width: 60, height: 30)
            }.onTap { emit("row") }
            """), title: "", size: CGSize(width: 180, height: 30), state: [:])
            var taps = 0
            screen.emitted = { _, _ in taps += 1; return true }
            screen.frame(CGSize(width: 180, height: 30), scale: 1, time: 0)
            screen.down(CGPoint(x: x, y: 15), button: 0, clicks: 1, modifiers: 0)
            screen.up(CGPoint(x: x, y: 15), button: 0, clicks: 1, modifiers: 0)
            XCTAssertEqual(taps, expected, "\(disabled) \(x)")
            XCTAssertEqual(screen.editing, !disabled, "\(disabled) \(x)")
        }
    }

    func testABusyPickerOnlyMovesWithTab() throws {
        let screen = try open("[\"hours\": 9, \"minutes\": 5]", modifiers: ".busy(on)")
        func typed(after key: String) -> String? {
            screen.show(["on": .bool(true)])
            draw(screen)
            screen.key(key, modifiers: 0)
            screen.show(["on": .bool(false)])
            draw(screen)
            type(screen, "0")
            return reported.last
        }
        try click(screen, field: 0)
        XCTAssertEqual(typed(after: "right"), "0:5")
        XCTAssertEqual(typed(after: "tab"), "0:0")
        screen.show(["on": .bool(true)])
        draw(screen)
        screen.key("escape", modifiers: 0)
        XCTAssertFalse(screen.editing)
    }

    func testScreenReaderEditsBeforeAFrameAddUp() throws {
        let screen = try open("[\"hours\": 23, \"minutes\": 0]"), fields = nodes(screen)
        screen.perform(fields[1], .increment, value: .nan, text: "")
        screen.perform(fields[2], .decrement, value: .nan, text: "")
        XCTAssertEqual(reported, ["0:0", "0:59"])
        let refused = try open("[\"hours\": 5, \"minutes\": 0]", keeps: false), node = nodes(refused)[1]
        for _ in 0..<2 {
            refused.perform(node, .increment, value: .nan, text: "")
            draw(refused)
        }
        XCTAssertEqual(reported, ["6:0", "6:0"])
    }

    func testAPickerThatStopsTakingInputLosesTheKeyboard() throws {
        for modifiers in [".disabled(on)", ".hidden(on)"] {
            let screen = try open("[\"hours\": 9, \"minutes\": 5]", modifiers: modifiers)
            try click(screen, field: 0)
            XCTAssertTrue(screen.editing, modifiers)
            screen.show(["on": .bool(true)])
            draw(screen)
            XCTAssertFalse(screen.editing, modifiers)
            type(screen, "1")
            XCTAssertEqual(reported, [], modifiers)
        }
        let busy = try open("[\"hours\": 9, \"minutes\": 5]", modifiers: ".busy(on)")
        try click(busy, field: 0)
        busy.show(["on": .bool(true)])
        draw(busy)
        type(busy, "1")
        XCTAssertEqual(reported, [])
        busy.show(["on": .bool(false)])
        draw(busy)
        type(busy, "1")
        XCTAssertEqual(reported, ["1:5"])
    }

    func testBadTimesAreShownAndEdited() throws {
        for (time, count, edited) in [("nil", 2, "1:0"), ("\"noon\"", 2, "1:0"), ("[\"hours\": 0.0 / 0.0, \"minutes\": 1.0 / 0.0, \"seconds\": 0.0 / 0.0]", 2, "1:0"),
                                      ("[\"hours\": 4000000000000000000, \"minutes\": -4000000000000000000, \"seconds\": 99]", 3, "1:-4000000000000000000:99")] {
            let screen = try open(time), layout = try layout(screen)
            XCTAssertEqual(layout.fields.count, count, time)
            XCTAssertTrue(layout.fields.allSatisfy { $0.frame.minX.isFinite && $0.frame.width < 300 }, time)
            click(screen, CGPoint(x: layout.fields[1].frame.midX, y: 15))
            screen.key("left", modifiers: 0)
            type(screen, "1")
            XCTAssertEqual(reported, [edited], time)
        }
    }

    func testAScreenReaderGetsThePickerAndEveryField() throws {
        let screen = try open("[\"hours\": 9, \"minutes\": 5, \"seconds\": 7]", modifiers: ".accessibilityLabel(\"Alarm\")")
        let nodes = nodes(screen), fields = Array(nodes.dropFirst())
        XCTAssertEqual(nodes.map(\.label), ["Alarm", "Hours", "Minutes", "Seconds"])
        XCTAssertEqual(nodes.map(\.value), ["09:05:07", "9", "5", "7"])
        XCTAssertEqual(nodes.map(\.role), [.group, .slider, .slider, .slider])
        XCTAssertEqual(nodes.map(\.part), [0, 1, 2, 3])
        XCTAssertEqual(nodes[0].frame, CGRect(x: 0, y: 0, width: 120, height: 30))
        XCTAssertEqual(fields.map(\.frame), try layout(screen).fields.map(\.frame))
        XCTAssertEqual(fields.compactMap { $0.range?.value }, [9, 5, 7])
        XCTAssertEqual(fields.compactMap { $0.range?.low }, [0, 0, 0])
        XCTAssertEqual(fields.compactMap { $0.range?.high }, [23, 59, 59])
        XCTAssertTrue(fields.allSatisfy { $0.enabled && $0.allowed == [.focus, .adjust, .edit, .reveal] })
        XCTAssertEqual(nodes[0].allowed, .reveal)
    }

    func testFieldNamesComeFromTheHostsStrings() throws {
        let screen = try open("[\"hours\": 9, \"minutes\": 5]")
        XCTAssertEqual(nodes(screen).map(\.label), ["Time", "Hours", "Minutes"])
        let access = Access(screen: screen, type: try typesetter(), field: nil, timeEntry: nil, texts: FieldTexts(), strings: ["VoiceOver.Common.Time": "Zeit", "VoiceOver.Common.Hours": "Stunden"],
                            place: { _ in Affine() }, embedded: { _ in nil })
        XCTAssertEqual(access.nodes(try picker(screen)).map(\.label), ["Zeit", "Stunden", "Minutes"])
    }

    func testAScreenReaderStepsAFieldAroundItsEnds() throws {
        let screen = try open("[\"hours\": 22, \"minutes\": 1]")
        for _ in 0..<2 { try perform(screen, "Hours", .increment) }
        try perform(screen, "Hours", .decrement)
        for _ in 0..<2 { try perform(screen, "Minutes", .decrement) }
        try perform(screen, "Minutes", .increment)
        XCTAssertEqual(reported, ["23:1", "0:1", "23:1", "23:0", "23:59", "23:0"])
        XCTAssertEqual(last, ["hours": 23, "minutes": 0, "seconds": .null])
        XCTAssertFalse(screen.editing)
    }

    func testAScreenReaderSetsAFieldWithinItsRange() throws {
        let screen = try open("[\"hours\": 9, \"minutes\": 5]")
        for value in [12, 12, .nan, .infinity, 1e300, -4] { try perform(screen, "Hours", .edit, value: value) }
        try perform(screen, "Time", .increment)
        try perform(screen, "Time", .edit, value: 3)
        XCTAssertEqual(reported, ["12:5", "23:5", "0:5"])
    }

    func testAScreenReaderFocusesAFieldForTyping() throws {
        let screen = try open("[\"hours\": 9, \"minutes\": 5]")
        try perform(screen, "Minutes", .focus)
        XCTAssertEqual(nodes(screen).map(\.focused), [false, false, true])
        type(screen, "4")
        try perform(screen, "Minutes", .increment)
        type(screen, "3")
        XCTAssertEqual(reported, ["9:4", "9:5", "9:3"])
        try perform(screen, "Hours", .focus)
        XCTAssertEqual(nodes(screen).map(\.focused), [false, true, false])
        type(screen, "1")
        let minutes = try XCTUnwrap(nodes(screen).last)
        screen.type("8")
        screen.perform(minutes, .increment, value: .nan, text: "")
        XCTAssertEqual(reported.suffix(3), ["1:3", "18:3", "18:4"])
    }

    func testAPickerThatStopsTakingInputRefusesAScreenReader() throws {
        for modifiers in [".disabled(on)", ".busy(on)", ".hidden(on)"] {
            let screen = try open("[\"hours\": 9, \"minutes\": 5]", modifiers: modifiers), before = nodes(screen)
            screen.show(["on": .bool(true)])
            draw(screen)
            for node in before + nodes(screen) {
                for action in [Access.Action.focus, .increment, .decrement, .edit] { screen.perform(node, action, value: 3, text: "3") }
            }
            draw(screen)
            XCTAssertEqual(reported, [], modifiers)
            XCTAssertFalse(screen.editing, modifiers)
        }
        let disabled = try open("[\"hours\": 9, \"minutes\": 5]", modifiers: ".disabled(true)")
        XCTAssertTrue(nodes(disabled).allSatisfy { !$0.enabled && $0.allowed == .reveal })
    }

    func testARemovedSecondsFieldRefusesAScreenReader() throws {
        let screen = try open("[\"hours\": 9, \"minutes\": 5, \"seconds\": 7]")
        let seconds = try XCTUnwrap(nodes(screen).last)
        screen.show(["time": ["hours": 9, "minutes": 5]])
        draw(screen)
        for action in [Access.Action.focus, .increment, .edit] { screen.perform(seconds, action, value: 3, text: "") }
        XCTAssertEqual(reported, [])
        XCTAssertFalse(screen.editing)
    }

    func testAPickerInAnEmbeddedScreenGetsTheKeys() throws {
        let child = try open("[\"hours\": 9, \"minutes\": 5]")
        let window = try Screen(document: LoomCompiler.compile("Media(\"screen:child\").fillWidth().fillHeight()"), title: "", size: size, state: [:])
        window.embedded = { $0 == "screen:child" ? child : nil }
        draw(window)
        let field = try layout(child).fields[0].frame
        click(window, CGPoint(x: field.midX, y: field.midY))
        window.type("1")
        window.key("tab", modifiers: 0)
        window.type("2")
        XCTAssertEqual(reported, ["1:5", "1:2"])
        window.key("escape", modifiers: 0)
        XCTAssertFalse(window.editing)
    }
}
