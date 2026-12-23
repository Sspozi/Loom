@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class PinnedHeaderTests: XCTestCase {
    private let size = CGSize(width: 200, height: 200)
    private var events: [String] = []

    private static func list(_ modifiers: String = ".sticky()", header: String = ".onTap { emit(\"header\", row.id) }", tail: String = "", row: String = "") -> String {
        """
        state rows = []
        ScrollView {
            List(spacing: 0) {
                for row in rows key row.id {
                    if row.head { ZStack { Image("head-\\(row.id)").fillWidth().fillHeight() }.fillWidth().frame(height: 30)\(header)\(modifiers).id("head-\\(row.id)") }
                    else { ZStack { Image("row-\\(row.id)").fillWidth().fillHeight() }.fillWidth().frame(height: 40).onTap { emit("row", row.id) }\(row).id("row-\\(row.id)") }
                }
                \(tail)
            }
        }.fillWidth().fillHeight()
        """
    }

    private static func rows(_ sections: Int = 6, _ count: Int = 5) -> [String: Value] {
        ["rows": .list((0..<sections).flatMap { section in (0...count).map { .record(["id": .int(section * 100 + $0), "head": .bool($0 == 0)]) } })]
    }

    private func open(_ source: String, _ state: [String: Value] = PinnedHeaderTests.rows()) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: state)
        screen.emitted = { name, values in
            self.events.append(([name] + values.map(\.text)).joined(separator: " "))
            return true
        }
        events = []
        _ = paint(screen)
        return screen
    }

    private func paint(_ screen: Screen, at offset: CGFloat = 0, time: Double = 0) -> [(name: String, y: Int)] {
        screen.change(0) { $0.root.scrollOffset.y = offset }
        var drawn: [(name: String, y: Int)] = []
        screen.draw { name, canvas, rect in
            drawn.append((name, Int(canvas.t.bounds(rect).minY.rounded())))
            return true
        }
        screen.frame(size, scale: 1, time: time)
        return drawn
    }

    private func click(_ screen: Screen, _ y: Double, x: Double = 50, button: UInt32 = 0) {
        screen.down(CGPoint(x: x, y: y), button: button, clicks: 1, modifiers: 0)
        screen.up(CGPoint(x: x, y: y), button: button, clicks: 1, modifiers: 0)
    }

    func testTheHeaderIsDrawnOnceOverTheRowsAndIsPushedOff() throws {
        let screen = try open(Self.list())
        for (offset, name, y) in [(0, "row-104", nil), (100, "head-0", 0), (199, "head-0", 0), (210, "head-0", -10), (229, "head-0", -29), (240, "head-100", 0)] as [(Int, String, Int?)] {
            let drawn = paint(screen, at: CGFloat(offset))
            if let y {
                XCTAssertEqual(drawn.last?.name, name, "\(offset)")
                XCTAssertEqual(drawn.last?.y, y, "\(offset)")
            }
            XCTAssertEqual(Set(drawn.map(\.name)).count, drawn.count, "\(offset)")
        }
        XCTAssertEqual(paint(screen).first { $0.name == "head-0" }?.y, 0)
    }

    func testClicksReachTheHeaderAndNotTheRowsUnderIt() throws {
        let screen = try open(Self.list())
        _ = paint(screen, at: 100)
        click(screen, 10)
        click(screen, 35)
        XCTAssertEqual(events, ["header 0", "row 3"])
        events = []
        _ = paint(screen, at: 215)
        click(screen, 10)
        click(screen, 20)
        XCTAssertEqual(events, ["header 0", "header 100"])
        let plain = try open(Self.list(header: ""))
        _ = paint(plain, at: 100)
        click(plain, 10)
        XCTAssertEqual(events, [])
        click(plain, 35)
        XCTAssertEqual(events, ["row 3"])
    }

    func testHoverReachesTheHeaderAndNotTheRowsUnderIt() throws {
        let screen = try open(Self.list(header: ".onHover { emit(\"header\", row.id, hovering) }", row: ".onHover { emit(\"over\", row.id, hovering) }"))
        _ = paint(screen, at: 100)
        events = []
        screen.move(CGPoint(x: 50, y: 10), held: false)
        XCTAssertEqual(events, ["header 0 true"])
        screen.move(CGPoint(x: 50, y: 35), held: false)
        XCTAssertEqual(Set(events.dropFirst()), ["header 0 false", "over 3 true"])
    }

    func testAClickBesideTheLabelOfAClearHeaderReachesTheRow() throws {
        let screen = try open("""
        state rows = []
        ScrollView {
            List(spacing: 0) {
                for row in rows key row.id {
                    if row.head { HStack(spacing: 0) { Rect().fill(.red).frame(width: 60, height: 30); Spacer() }.fillWidth().sticky() }
                    else { Rect().fillWidth().frame(height: 40).onTap { emit("row", row.id) } }
                }
            }
        }.fillWidth().fillHeight()
        """)
        _ = paint(screen, at: 100)
        click(screen, 5)
        XCTAssertEqual(events, [])
        click(screen, 5, x: 150)
        XCTAssertEqual(events, ["row 2"])
    }

    func testAClickBesideTheTextOfAWideHeaderReachesTheRow() throws {
        prepareDesktopText()
        let screen = try open("""
        state rows = []
        ScrollView {
            List(spacing: 0) {
                for row in rows key row.id {
                    if row.head { Text("Head").fillWidth().frame(height: 30).sticky() }
                    else { Rect().fillWidth().frame(height: 40).onTap { emit("row", row.id) } }
                }
            }
        }.fillWidth().fillHeight()
        """)
        _ = paint(screen, at: 100)
        click(screen, 15, x: 5)
        XCTAssertEqual(events, [])
        click(screen, 15, x: 150)
        XCTAssertEqual(events, ["row 3"])
    }

    func testAnInvisibleHeaderLetsClicksThrough() throws {
        let screen = try open(Self.list(header: ".opacity(0)"))
        _ = paint(screen, at: 100)
        click(screen, 5)
        XCTAssertEqual(events, ["row 2"])
    }

    func testConsecutiveLoopsKeepTheTopmostHeaderInteractive() throws {
        let screen = try open("""
        state rows = []
        ScrollView {
            List(spacing: 0) {
                for row in rows key row.id {
                    if row.head { Image("one").fillWidth().frame(height: 40).background(.card).sticky("fixed").onTap { emit("first") }.id("first") }
                    else { Rect().fillWidth().frame(height: 40) }
                }
                for row in rows key row.id {
                    if row.head { Image("two").fillWidth().frame(height: 40).background(.card).sticky().onTap { emit("second") }.id("second") }
                    else { Rect().fillWidth().frame(height: 40) }
                }
            }
        }.fillWidth().fillHeight()
        """, Self.rows(1, 8))
        for offset in [359, 360, 361, 390, 360, 359] {
            let drawn = paint(screen, at: CGFloat(offset))
            let top = offset <= 360 ? "one" : "two"
            XCTAssertEqual(drawn.last?.name, top)
            XCTAssertEqual(drawn.last?.y, 0)
            XCTAssertEqual(drawn.filter { $0.name == "one" }.count, 1)
            XCTAssertEqual(drawn.filter { $0.name == "two" }.count, 1)
            events = []
            click(screen, 10)
            XCTAssertEqual(events, [offset <= 360 ? "first" : "second"])
        }
    }

    func testTooltipFollowsThePinnedHeaderAndThenTheRow() throws {
        let screen = try open(Self.list(header: ".tooltip(\"Title\")", row: ".tooltip(\"Body\")"))
        _ = paint(screen, at: 100)
        screen.move(CGPoint(x: 50, y: 10), held: false)
        _ = paint(screen, at: 100, time: 1.1)
        XCTAssertEqual(screen.tooltip?.text, "Title")
        XCTAssertEqual(screen.tooltip?.at, CGPoint(x: 50, y: 10))
        screen.move(CGPoint(x: 50, y: 35), held: false)
        XCTAssertEqual(screen.tooltip?.text, "Body")
    }

    func testOnlyTheVisibleEdgeOfAnEmptyHeaderBlocksRows() throws {
        for (decoration, blocksEdge) in [(".border(.red, width: 2)", true), (".border(.red, top: 2)", true), (".border(.clear, width: 2)", false), (".hoverColor(.clear)", false)] {
            let screen = try open("""
            state rows = []
            ScrollView {
                List(spacing: 0) {
                    for row in rows key row.id {
                        if row.head { ZStack {}.fillWidth().frame(height: 30).background(.clear)\(decoration).sticky() }
                        else { Rect().fillWidth().frame(height: 40).onTap { emit("row", row.id) } }
                    }
                }
            }.fillWidth().fillHeight()
            """)
            _ = paint(screen, at: 90)
            click(screen, 1)
            XCTAssertEqual(events, blocksEdge ? [] : ["row 2"], decoration)
            events = []
            click(screen, 10)
            XCTAssertEqual(events, ["row 2"], decoration)
        }
    }

    func testAFixedHeaderStaysOverWhatFollowsInItsList() throws {
        let tail = "ZStack { Image(\"tail\").fillWidth().fillHeight() }.fillWidth().frame(height: 900).onTap { emit(\"tail\") }"
        let screen = try open(Self.list(".sticky(\"fixed\")", tail: tail), Self.rows(1))
        let drawn = paint(screen, at: 400)
        XCTAssertEqual(drawn.map(\.name).suffix(2), ["tail", "head-0"])
        XCTAssertEqual(drawn.last?.y, 0)
        click(screen, 10)
        click(screen, 35)
        XCTAssertEqual(events, ["header 0", "tail"])
    }

    func testAHeaderStaysOverRaisedRows() throws {
        let screen = try open(Self.list(row: ".zIndex(row.id % 3)"))
        for (offset, name, y) in [(100, "head-0", 0), (210, "head-0", -10), (240, "head-100", 0)] {
            let drawn = paint(screen, at: CGFloat(offset))
            XCTAssertEqual(drawn.last?.name, name, "\(offset)")
            XCTAssertEqual(drawn.last?.y, y, "\(offset)")
            XCTAssertEqual(Set(drawn.map(\.name)).count, drawn.count, "\(offset)")
        }
        click(screen, 10)
        click(screen, 35)
        XCTAssertEqual(events, ["header 100", "row 101"])
    }

    func testAHeaderStaysOverRowsThatBendAtTheBottom() throws {
        let screen = try open(Self.list() + ".bendsBottom()")
        for (offset, name, y) in [(100, "head-0", 0), (210, "head-0", -10), (240, "head-100", 0)] {
            let drawn = paint(screen, at: CGFloat(offset))
            XCTAssertEqual(drawn.last?.name, name, "\(offset)")
            XCTAssertEqual(drawn.last?.y, y, "\(offset)")
        }
        click(screen, 10)
        XCTAssertEqual(events, ["header 100"])
    }

    func testAPinnedHeaderTiltsTowardThePointer() throws {
        let screen = try open(Self.list(header: ".pointerTransform(parallaxX: 40, raw: true)"))
        _ = paint(screen, at: 100)
        screen.move(CGPoint(x: 150, y: 15), held: false)
        for frame in 1...300 { _ = paint(screen, at: 100, time: Double(frame) / 60) }
        let painter = screen.painter, header = try XCTUnwrap(screen.runtime.lazyForEaches.first?.pinnedHeader?.row.layoutChildren.first)
        XCTAssertEqual(try XCTUnwrap(painter.tilts.tilt(header, painter.palette, painter.type.generation)).matrix?.tx ?? 0, 20, accuracy: 1e-6)
    }

    func testAClickBeforeTheNextFrameUsesTheNewOffset() throws {
        let screen = try open(Self.list())
        _ = paint(screen, at: 100)
        screen.change(0) { $0.root.scrollOffset.y = 120 }
        click(screen, 10)
        XCTAssertEqual(events, ["header 0"])
    }

    func testAPressInTheHeaderGetsLocalPoints() throws {
        let screen = try open(Self.list(header: ".onTap { emit(\"at\", x, y) }.onMenu { emit(\"menu\", row.id) }"))
        _ = paint(screen, at: 100)
        click(screen, 12)
        click(screen, 12, button: 1)
        XCTAssertEqual(events, ["at 50 12", "menu 0"])
    }

    func testAccessibilityReportsThePinnedFrame() throws {
        let screen = try open(Self.list(header: ".onTap { emit(\"header\", row.id) }.accessibilityLabel(\"Section\")"))
        _ = paint(screen, at: 100)
        let node = try XCTUnwrap(screen.accessNodes().first { $0.element.style.id == "head-0" })
        XCTAssertEqual(node.frame, CGRect(x: 0, y: 0, width: 200, height: 30))
        screen.perform(node, .press, value: 0, text: "")
        XCTAssertEqual(events, ["header 0"])
    }

    func testAJumpUpdatesThePinnedButtonAndItsAction() throws {
        let header = ".onTap { emit(\"header\", row.id) }.accessibilityLabel(\"Section \\(row.id)\")"
        let screen = try open(Self.list(header: header).replacingOccurrences(of: "height: 30", with: "height: 40"), Self.rows(40, 20))
        screen.move(CGPoint(x: 50, y: 10), held: false, modifiers: 0)
        for (step, section) in [0, 22, 1, 31, 0].enumerated() {
            let offset = CGFloat(section * 840 + 300)
            let drawn = paint(screen, at: offset, time: Double(step + 1))
            let id = section * 100
            XCTAssertEqual(drawn.filter { $0.name == "head-\(id)" }.count, 1)
            let buttons = screen.accessNodes().filter { $0.label.hasPrefix("Section ") && $0.frame.minY == 0 }
            XCTAssertEqual(buttons.count, 1)
            let button = try XCTUnwrap(buttons.first)
            XCTAssertEqual(button.role, .button)
            XCTAssertEqual(button.label, "Section \(id)")
            XCTAssertEqual(button.frame, CGRect(x: 0, y: 0, width: 200, height: 40))
            XCTAssertTrue(button.allowed.contains(.press))
            screen.perform(button, .press, value: 0, text: "")
            click(screen, 10)
            XCTAssertEqual(events, ["header \(id)", "header \(id)"])
            events = []
        }
    }

    func testAJumpShowsAFarHeaderInTheFirstFrame() throws {
        let screen = try open(Self.list(), Self.rows(4, 900))
        for (offset, name) in [(20_000, "head-0"), (50_000, "head-100"), (20_400, "head-0")] {
            let last = try XCTUnwrap(paint(screen, at: CGFloat(offset)).last)
            XCTAssertEqual(last.name, name)
            XCTAssertEqual(last.y, 0)
        }
    }

    func testAFixedHeaderCoversTheNextOne() throws {
        let screen = try open(Self.list(".sticky(\"fixed\")"))
        let drawn = paint(screen, at: 210)
        XCTAssertEqual(drawn.last?.name, "head-0")
        XCTAssertEqual(drawn.last?.y, 0)
        XCTAssertEqual(paint(screen, at: 231).last?.name, "head-100")
    }

    func testADragOnThePinnedHeaderDoesNotMoveTheRowUnderIt() throws {
        let screen = try open("""
        state rows = []
        ScrollView {
            List(spacing: 0) {
                for row in rows key row.id { Rect().fillWidth().frame(height: row.head ? 30 : 40).sticky(row.head).id(row.id) }.onMove { emit("move", from, to) }
            }
        }.fillWidth().fillHeight()
        """)
        _ = paint(screen, at: 100)
        screen.down(CGPoint(x: 50, y: 10), button: 0, clicks: 1, modifiers: 0)
        screen.move(CGPoint(x: 50, y: 90), held: true)
        XCTAssertNil(screen.painter.reorder)
        screen.up(CGPoint(x: 50, y: 90), button: 0, clicks: 1, modifiers: 0)
        screen.down(CGPoint(x: 50, y: 50), button: 0, clicks: 1, modifiers: 0)
        screen.move(CGPoint(x: 50, y: 90), held: true)
        XCTAssertNotNil(screen.painter.reorder)
    }

    func testOnlyListsWithStickyRowsCanPin() throws {
        let screen = try open("""
        state rows = []
        ScrollView {
            VStack(spacing: 0) {
                List { for row in rows key row.id { Rect().frame(height: 40).sticky(row.head) } }.id("sticky")
                List { for row in rows key row.id { Rect().frame(height: 40) } }.id("ordinary")
            }
        }.fillWidth().fillHeight()
        """)
        let loops = screen.runtime.lazyForEaches
        XCTAssertEqual(loops.count, 2)
        for loop in loops {
            let list = try XCTUnwrap(loop.layoutParent)
            XCTAssertEqual(screen.painter.headers.mayPin(in: list), list.style.id == "sticky")
        }
    }

    func testAViewportWithoutHeadersIsDrawnInOrder() throws {
        let screen = try open(Self.list(""))
        let names = paint(screen, at: 100).map(\.name)
        XCTAssertFalse(names.contains("head-0"))
        XCTAssertEqual(names, names.sorted { Int($0.split(separator: "-")[1])! < Int($1.split(separator: "-")[1])! })
    }
}
