@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class PaintTests: XCTestCase {
    private let size = CGSize(width: 200, height: 200)

    private func open(_ source: String, _ state: [String: Value] = [:], rightToLeft: Bool = false) throws -> Screen {
        try Screen(document: try LoomCompiler.compile(source), title: "", size: size, state: state, rightToLeft: rightToLeft)
    }

    private func painted(_ screen: Screen, at time: Double = 0) -> [String] {
        var log: [String] = []
        screen.draw { name, canvas, rect in
            let corner = canvas.place.apply(rect.origin), width = Double(rect.width) * canvas.place.magnitude
            log.append("\(name) at \(Int(corner.x.rounded())) \(Int(corner.y.rounded())) width \(Int(width.rounded())) alpha \(canvas.alpha)")
            return true
        }
        screen.frame(size, scale: 1, time: time)
        return log
    }

    private func click(_ screen: Screen, _ x: Double, _ y: Double) -> [String] {
        var events: [String] = []
        screen.emitted = { name, _ in events.append(name); return true }
        let point = CGPoint(x: x, y: y)
        screen.down(point, button: 0, clicks: 1, modifiers: 0)
        screen.up(point, button: 0, clicks: 1, modifiers: 0)
        return events
    }

    func testAChangeIsPaintedLikeAFreshScreen() throws {
        let source = """
        state change = ""
        ZStack {
            Media("back").frame(width: 40, height: 40).zIndex(change == "raised" ? 1 : 0)
            VStack {
                Media("front").frame(width: 40, height: 40)
                    .opacity(change == "faded" ? 0.5 : 1).hidden(change == "hidden")
                    .offset(x: change == "moved" ? 10 : 0).scale(change == "grown" ? 2 : 1).rotation(change == "turned" ? 90 : 0)
            }.padding(leading: change == "padded" ? 30 : 0)
            if change == "added" { Media("extra").frame(width: 20, height: 20) }
        }.hidden(change == "empty")
        """
        for rightToLeft in [false, true] {
            let screen = try open(source, rightToLeft: rightToLeft), plain = painted(screen)
            XCTAssertEqual(plain.count, 2)
            var seen: Set = [plain], time = 0.0
            for change in ["raised", "faded", "hidden", "moved", "grown", "turned", "padded", "added", "empty"] {
                let fresh = painted(try open(source, ["change": .string(change)], rightToLeft: rightToLeft))
                XCTAssertTrue(seen.insert(fresh).inserted, change)
                for (state, expected) in [(change, fresh), ("", plain)] {
                    time += 1
                    screen.show(["change": .string(state)])
                    XCTAssertEqual(painted(screen, at: time), expected, change)
                    XCTAssertEqual(painted(screen, at: time + 0.5), expected, change)
                }
            }
        }
    }

    func testADirectionalImageIsMirroredOnlyRightToLeft() throws {
        let source = "ZStack { Media(\"arrow\").frame(width: 40, height: 40).flipsForRightToLeft() }"
        XCTAssertEqual(painted(try open(source)), ["arrow at 80 80 width 40 alpha 1.0"])
        XCTAssertEqual(painted(try open(source, rightToLeft: true)), ["arrow at 120 80 width 40 alpha 1.0"])
    }

    func testAPaddedImageTurnsAroundThePointInsideItsPadding() throws {
        let cases: [(modifier: String, rightToLeft: Bool, expected: String)] = [
            ("rotation(180)", false, "arrow at 140 120 width 40 alpha 1.0"),
            ("scale(0.5)", false, "arrow at 110 90 width 20 alpha 1.0"),
            ("anchor(.leading).scale(0.5)", false, "arrow at 100 90 width 20 alpha 1.0"),
            ("anchor(.leading).scale(0.5)", true, "arrow at 80 90 width 20 alpha 1.0"),
            ("flipsForRightToLeft()", true, "arrow at 100 80 width 40 alpha 1.0"),
        ]
        for (modifier, rightToLeft, expected) in cases {
            let screen = try open("ZStack { Media(\"arrow\").padding(leading: 40).frame(width: 80, height: 40).\(modifier) }", rightToLeft: rightToLeft)
            XCTAssertEqual(painted(screen), [expected], modifier)
        }
    }

    func testAPaddedImageTakesTheClickWhereItIsDrawn() throws {
        let screen = try open("ZStack { Media(\"arrow\").padding(leading: 40).frame(width: 80, height: 40).scale(0.5).onTap { emit(\"tap\") } }")
        XCTAssertEqual(painted(screen), ["arrow at 110 90 width 20 alpha 1.0"])
        XCTAssertEqual(click(screen, 125, 100), ["tap"])
        XCTAssertEqual(click(screen, 135, 100), [])
        XCTAssertEqual(click(screen, 85, 100), [])
    }

    func testTheTopmostShownElementTakesTheClick() throws {
        let source = """
        state change = ""
        ZStack {
            Rect().frame(width: 100, height: 100).zIndex(change == "raised" ? 1 : 0).onTap { emit("back") }
            Rect().frame(width: 100, height: 100).hidden(change == "hidden").offset(x: change == "moved" ? 90 : 0).scale(change == "shrunk" ? 0.1 : 1).onTap { emit("front") }
        }
        """
        let screen = try open(source)
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(click(screen, 55, 60), ["front"])
        for (index, change) in ["raised", "hidden", "moved", "shrunk"].enumerated() {
            screen.show(["change": .string(change)])
            screen.frame(size, scale: 1, time: Double(index) * 2 + 1)
            XCTAssertEqual(click(screen, 55, 60), ["back"], change)
            screen.show(["change": .string("")])
            screen.frame(size, scale: 1, time: Double(index) * 2 + 2)
            XCTAssertEqual(click(screen, 55, 60), ["front"], change)
        }
        let mirrored = try open(source, ["change": .string("moved")], rightToLeft: true)
        mirrored.frame(size, scale: 1, time: 0)
        XCTAssertEqual(click(mirrored, 55, 60), ["front"])
        XCTAssertEqual(click(mirrored, 100, 60), ["back"])
        XCTAssertEqual(click(mirrored, 160, 60), [])
    }

    func testARaisedViewInABlockCoversLaterSiblings() throws {
        let loop = "for item in [1] key item {"
        for (opening, closing) in [("if shown {", "}"), (loop, "}"), ("if shown { \(loop)", "} }"), (loop, "}.onMove { emit(\"move\") }")] {
            let screen = try open("""
            state shown = true
            ZStack {
                \(opening) Media("menu").frame(width: 40, height: 40).zIndex(1).onTap { emit("menu") } \(closing)
                Media("row").frame(width: 40, height: 40).onTap { emit("row") }
            }
            """)
            let block = opening + closing
            XCTAssertEqual(painted(screen), ["row at 80 80 width 40 alpha 1.0", "menu at 80 80 width 40 alpha 1.0"], block)
            XCTAssertEqual(click(screen, 100, 100), ["menu"], block)
        }
    }

    func testARaisedRowCoversLaterRowsOfItsLoop() throws {
        let screen = try open("""
        ZStack {
            for name in ["first", "second"] key name { Media(name).frame(width: 40, height: 40).zIndex(name == "first" ? 1 : 0) }
        }
        """)
        XCTAssertEqual(painted(screen), ["second at 80 80 width 40 alpha 1.0", "first at 80 80 width 40 alpha 1.0"])
    }

    func testScrollingMovesPaintAndClicksTogether() throws {
        for horizontal in [false, true] {
            let axis = horizontal ? "horizontal" : "vertical"
            let stack = horizontal ? "HStack" : "VStack"
            let width = horizontal ? 150 : 200, height = horizontal ? 200 : 150
            func drawn(_ name: String, _ offset: Int) -> String {
                "\(name) at \(horizontal ? offset : 0) \(horizontal ? 0 : offset) width \(width) alpha 1.0"
            }
            for surface in ["", ".shadow()", #".pathData("M0 0 L200 0 L200 200 Z")"#] {
                let scenario = "\(axis) \(surface)"
                let screen = try open("""
                ScrollView(.\(axis)) {
                    \(stack)(spacing: 0) {
                        Media("a").frame(width: \(width), height: \(height)).onTap { emit("a") }
                        Media("b").frame(width: \(width), height: \(height)).onTap { emit("b") }
                        Media("c").frame(width: \(width), height: \(height)).onTap { emit("c") }
                    }
                }\(surface)
                """)
                XCTAssertEqual(painted(screen), [drawn("a", 0), drawn("b", 150)], scenario)
                XCTAssertEqual(click(screen, 10, 10), ["a"], scenario)
                screen.scroll(CGPoint(x: 10, y: 10), dx: horizontal ? -160 : 0, dy: horizontal ? 0 : -160, precise: true)
                XCTAssertEqual(painted(screen, at: 1), [drawn("a", -160), drawn("b", -10), drawn("c", 140)], scenario)
                XCTAssertEqual(click(screen, 10, 10), ["b"], scenario)
                XCTAssertEqual(click(screen, horizontal ? 145 : 10, horizontal ? 10 : 145), ["c"], scenario)
            }
        }
    }

    private func label(_ source: String) throws -> (LoomRuntime, Element, Typesetter, Painter) {
        let runtime = LoomRuntime(document: try LoomCompiler.compile(source))
        _ = runtime.flush()
        var found: Element?
        runtime.root.forEachDescendant { if $0.style.id == "label" { found = $0 } }
        let type = try Typesetter(palette: Palette(file: nil, name: "Day"), images: Images(icons: nil, media: nil))
        return (runtime, try XCTUnwrap(found), type, Painter(type: type, images: type.images, document: runtime.document))
    }

    func testARevealedSpoilerIsNotKept() throws {
        let (_, label, type, painter) = try label("VStack { Text(spans: [[\"text\": \"open \"], [\"text\": \"secret\", \"spoiler\": true]]).id(\"label\") }")
        func shown() -> [Double] { painter.look(label).text(label, type, width: 100).content.marks.map(\.shown) }
        XCTAssertEqual(shown(), [0])
        type.spoilers.reveal(label)
        type.spoilers.time += 60
        XCTAssertEqual(shown(), [1])
    }

    func testTextFollowsItsContainerAndTheTheme() throws {
        let (runtime, label, type, painter) = try label("""
        state loud = false
        VStack { HStack { Text("Hi").id("label") } }.font(size: loud ? 30 : 12).color(loud ? .red : .accent)
        """)
        func text() -> Look.Text { painter.look(label).text(label, type, width: 100) }
        let first = text(), red = type.palette.colors["red"]
        XCTAssertTrue(first === text())
        XCTAssertFalse(first === painter.look(label).text(label, type, width: 50))
        XCTAssertEqual(first.content.spans.map(\.face.size), [12])
        XCTAssertEqual(first.content.tint, type.palette.colors["accent"])
        runtime.set("loud", .bool(true))
        _ = runtime.flush()
        XCTAssertEqual(text().content.spans.map(\.face.size), [30])
        XCTAssertEqual(text().content.tint, red)
        type.palette = try Palette(file: nil, name: "Night")
        XCTAssertNotEqual(type.palette.colors["red"], red)
        XCTAssertEqual(text().content.tint, type.palette.colors["red"])
    }

    func testDashedBorderUsesCustomSurfaceAndDrawsAboveChildren() throws {
        let (_, _, _, painter) = try label("""
        HStack { Text("Tile").id("label") }
            .frame(width: 60, height: 40)
            .cornerRadius(16)
            .border("#000000", 1.5, dash: [6, 4])
        """)
        let runtime = LoomRuntime(document: try LoomCompiler.compile("""
        ZStack {
            VStack(spacing: 0) {
                Rect().fill("#3388ff").fillWidth().fillHeight()
            }.frame(width: 120, height: 50).cornerRadius(10).clip().border("#ff0000", 4)
            HStack { Text("Tile") }.frame(width: 60, height: 40).cornerRadius(16).border("#000000", 1.5, dash: [6, 4])
        }
        """))
        _ = runtime.flush()
        var bordered: [Element] = []
        runtime.root.forEachDescendant { if $0.style.borderWidth > 0 { bordered.append($0) } }
        XCTAssertEqual(bordered.count, 2)
        if case .plain = painter.look(bordered[0]).surface {
            XCTAssertFalse(bordered[0].children.isEmpty)
        } else {
            XCTFail("Expected plain surface for solid clipped card border")
        }
        if case .custom = painter.look(bordered[1]).surface {
        } else {
            XCTFail("Expected custom surface for dashed border")
        }
    }
}
