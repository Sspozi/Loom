@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class HostTests: XCTestCase {
    private let size = CGSize(width: 200, height: 100), point = CGPoint(x: 50, y: 50)

    private func open(_ source: String, rightToLeft: Bool = false) throws -> Screen {
        try Screen(document: try LoomCompiler.compile(source), title: "", size: size, state: [:], rightToLeft: rightToLeft)
    }

    private func click(_ screen: Screen) {
        screen.down(point, button: 0, clicks: 1, modifiers: 0)
        screen.up(point, button: 0, clicks: 1, modifiers: 0)
    }

    func testOnlyTheChosenAlternativeAppearsOnDesktop() throws {
        let screen = try open("""
        ViewThatFits {
            HStack { Text("wide").onAppear { emit("wide") }.onDisappear { emit("hideWide") } }.frame(minWidth: 500)
            Text("narrow").onAppear { emit("narrow") }.onDisappear { emit("hideNarrow") }
        }
        """)
        var events: [String] = []
        screen.emitted = { name, _ in
            events.append(name)
            return true
        }
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(events, ["narrow"])
        let wide = CGSize(width: 600, height: 100)
        screen.frame(wide, scale: 1, time: 1)
        screen.frame(wide, scale: 1, time: 2)
        XCTAssertEqual(events, ["narrow", "hideNarrow", "wide"])
        screen.frame(size, scale: 1, time: 3)
        XCTAssertEqual(events, ["narrow", "hideNarrow", "wide", "hideWide", "narrow"])
    }

    private func geometryWidths(_ screen: Screen, _ frames: () -> Void) -> [Int] {
        screen.clock.uptime = { 0 }
        var widths: [Int] = []
        screen.emitted = { _, args in
            if let width = args.first?.asInt { widths.append(width) }
            return true
        }
        frames()
        return widths
    }

    func testGeometryReturnsToAnEarlierWindowSize() throws {
        let screen = try open("""
        state bounds = nil
        Rect().fillWidth().fillHeight().geometry($bounds).onChange { emit("width", newValue.width) }
        """)
        let widths = geometryWidths(screen) {
            for (frame, width) in [200, 400, 200, 200].enumerated() {
                screen.frame(CGSize(width: width, height: 100), scale: 1, time: Double(frame) / 60)
            }
        }
        XCTAssertEqual(widths, [200, 400, 200])
    }

    func testGeometryAcceptsALaterReturnWithoutResizingTheWindow() throws {
        let screen = try open("""
        state width = 50
        state bounds = nil
        HStack {
            Rect().frame(width: width, height: 10).geometry($bounds).onChange { emit("width", newValue.width) }
            Spacer()
        }
        """)
        let widths = geometryWidths(screen) {
            screen.frame(size, scale: 1, time: 0)
            screen.show(["width": .int(100)])
            screen.frame(size, scale: 1, time: 1)
            screen.show(["width": .int(50)])
            screen.frame(size, scale: 1, time: 2)
        }
        XCTAssertEqual(widths, [50, 100, 50])
    }

    func testGeometryFeedbackDoesNotOscillateDuringLayout() throws {
        let screen = try open("""
        state bounds = nil
        HStack {
            Rect().frame(width: bounds.width == 50 ? 100 : 50, height: 10).geometry($bounds).onChange { emit("width", newValue.width) }
            Spacer()
        }
        """)
        let widths = geometryWidths(screen) {
            screen.frame(size, scale: 1, time: 0)
            for time in [0.1, 0.5, 1, 2] { screen.frame(size, scale: 1, time: time) }
        }
        XCTAssertEqual(widths, [50, 100])
    }

    func testControlClickUsesThePlatformContextMenuGesture() throws {
        let screen = try open("""
        Rect().fillWidth().fillHeight()
            .onTap { emit("tap", contains(modifiers, "ctrl")) }
            .onMenu { emit("menu") }
        """)
        var events: [String] = []
        screen.emitted = { name, args in
            events.append(name + (args.first.map { " " + $0.text } ?? ""))
            return true
        }
        screen.frame(size, scale: 1, time: 0)
        click(screen)
        screen.down(point, button: 0, clicks: 1, modifiers: 2)
        screen.up(point, button: 0, clicks: 1, modifiers: 2)
        screen.down(point, button: 1, clicks: 1, modifiers: 2)
        screen.up(point, button: 1, clicks: 1, modifiers: 2)
        #if os(macOS)
        XCTAssertEqual(events, ["tap false", "menu", "menu"])
        #else
        XCTAssertEqual(events, ["tap false", "tap true", "menu"])
        #endif
    }

    func testSVGClipUsesTheObjectBoxBeforeTheHostTransform() throws {
        let c = try LoomSVG.compile("""
        <svg viewBox="0 0 60 40">
          <defs><clipPath id="middle" clipPathUnits="objectBoundingBox" transform="translate(.25 0)">
            <rect width="50%" height="100%"/>
          </clipPath></defs>
          <rect x="10" y="5" width="40" height="20" clip-path="url(#middle)"/>
          <g clip-path="url(#middle)">
            <rect x="10" y="5" width="10" height="10"/>
            <g transform="translate(30 10)" opacity="0.5"><rect x="10" y="5" width="10" height="10"/></g>
          </g>
          <path d="M10 5 H50" stroke="red" clip-path="url(#middle)"/>
        </svg>
        """).vector.content
        let targets = c.nodes.indices.filter { c.nodes[$0].clip >= 0 }
        XCTAssertEqual(targets.count, 3)
        let host = Affine.scale(2, 3).then(.translation(7, 11))
        for index in targets.prefix(2) {
            let clip = c.clips[Int(c.nodes[index].clip)]
            let placed = try XCTUnwrap(c.placedClip(clip, for: index, at: host))
            XCTAssertEqual(placed.area, CGRect(x: 47, y: 26, width: 40, height: 60))
        }
        let line = try XCTUnwrap(targets.last)
        XCTAssertNil(c.placedClip(c.clips[Int(c.nodes[line].clip)], for: line, at: host))
    }

    func testNestedRectangularClipCanContainAnOuterCutout() throws {
        let c = try LoomSVG.compile("""
        <svg viewBox="0 0 100 100">
          <defs>
            <clipPath id="hex"><path d="M25 0 H75 L100 50 L75 100 H25 L0 50 Z"/></clipPath>
            <clipPath id="full"><rect width="10" height="20"/><rect width="100" height="100"/></clipPath>
          </defs>
          <g clip-path="url(#hex)"><rect width="100" height="100" clip-path="url(#full)"/></g>
        </svg>
        """).vector.content
        let outer = try XCTUnwrap(c.nodes.firstIndex { $0.group && $0.clip >= 0 })
        let inner = try XCTUnwrap(c.nodes.firstIndex { !$0.group && $0.clip >= 0 })
        let clip = c.clips[Int(c.nodes[outer].clip)]
        let placed = try XCTUnwrap(c.placedClip(clip, for: outer, at: Affine()))
        XCTAssertTrue(c.clipContains(placed.area, for: inner, at: Affine()))
        XCTAssertFalse(c.clipContains(placed.area, for: inner, at: .translation(10, 0)))
        XCTAssertFalse(c.clipContains(placed.area, for: outer, at: Affine()))
    }

    func testSVGClipUsesCurveExtremaAndKeepsNonrectangularFills() throws {
        let c = try LoomSVG.compile("""
        <svg viewBox="0 0 100 100">
          <defs><clipPath id="top" clipPathUnits="objectBoundingBox"><rect width="1" height=".5"/></clipPath></defs>
          <path d="M0 100 Q50 0 100 100 Z M200 200" clip-path="url(#top)"/>
          <path d="M0 100 C0 0 100 0 100 100 Z" clip-path="url(#top)"/>
          <path d="M0 0 H100 L0 100 Z"/>
          <rect width="100" height="100"/>
          <path d="M0 1e-15 C0 50 100 50 100 0 Z" clip-path="url(#top)"/>
          <rect x="10" width="40" height="40"/>
          <g clip-path="url(#top)">
            <path transform="matrix(1 1 -1 1 100 0)" d="M0 0 H100 L0 100 Z"/>
          </g>
        </svg>
        """).vector.content
        let clip = try XCTUnwrap(c.clips.first)
        let quad = try XCTUnwrap(c.placedClip(clip, for: 0, at: Affine()))
        let cubic = try XCTUnwrap(c.placedClip(clip, for: 1, at: Affine()))
        XCTAssertEqual(quad.area, CGRect(x: 0, y: 50, width: 100, height: 25))
        XCTAssertEqual(cubic.area, CGRect(x: 0, y: 25, width: 100, height: 37.5))
        let area = CGRect(x: 0, y: 0, width: 100, height: 100)
        XCTAssertFalse(c.coversClip(c.nodes[2], at: Affine(), area: area))
        XCTAssertTrue(c.coversClip(c.nodes[3], at: Affine(), area: area))
        let flat = try XCTUnwrap(c.placedClip(clip, for: 4, at: Affine()))
        XCTAssertEqual(flat.area.height, 18.75, accuracy: 0.0001)
        let scale = 28.0 / 60.0
        let box = CGRect(x: 10 * scale, y: 0, width: 40 * scale, height: 40 * scale)
        XCTAssertTrue(c.coversClip(c.nodes[5], at: .scale(scale, scale), area: box))
        XCTAssertFalse(c.coversClip(c.nodes[5], at: .scale(scale, scale), area: box.offsetBy(dx: 1, dy: 0)))
        let group = try XCTUnwrap(c.nodes.firstIndex { $0.group })
        let rotated = try XCTUnwrap(c.placedClip(clip, for: group, at: Affine()))
        XCTAssertEqual(rotated.area, CGRect(x: 0, y: 0, width: 200, height: 50))
    }

    func testThemeSwitchReusesPlainTextLayoutAndPreservesSpanColors() throws {
        let runtime = LoomRuntime(document: try LoomCompiler.compile("""
        VStack {
            Text("Hello 👋").id("plain")
            Text(spans: [["text": "one", "color": "red"], ["text": "two"]]).id("rich")
        }.font(size: 16).lineHeight(1.25).color(.accent)
        """))
        _ = runtime.flush()
        var plain: Element?, rich: Element?
        runtime.root.forEachDescendant {
            if $0.style.id == "plain" { plain = $0 }
            if $0.style.id == "rich" { rich = $0 }
        }
        let label = try XCTUnwrap(plain), formatted = try XCTUnwrap(rich)
        let type = try Typesetter(palette: Palette(file: nil, name: "Day"), images: Images(icons: nil, media: nil))
        let day = type.content(label)
        let block = type.block(label, content: day, width: 120)
        XCTAssertEqual(day.tint, type.palette.colors["accent"])
        XCTAssertEqual(block.height, 20)

        type.palette = try Palette(file: nil, name: "Night")
        let night = type.content(label)
        XCTAssertEqual(night.tint, type.palette.colors["accent"])
        XCTAssertNotEqual(night.tint, day.tint)
        XCTAssertTrue(block === type.block(label, content: night, width: 120))
        XCTAssertFalse(block === type.block(label, content: night, width: 60))
        let runs = type.content(formatted)
        XCTAssertNil(runs.tint)
        XCTAssertEqual(runs.spans.map(\.ink), [try XCTUnwrap(type.palette.colors["red"]), try XCTUnwrap(night.tint)])
        XCTAssertEqual(runs.lineHeight, 20)
    }

    func testRichTextRunBoundariesPreserveMarkByteOffsets() throws {
        let pieces = ["🎉e", "\u{301}🪁", "中"]
        let spans = Value.list([.record(["text": .string(pieces[0])]),
                                .record(["text": .string(pieces[1]), "link": .string("target")]),
                                .record(["text": .string(pieces[2]), "italic": .bool(true)])])
        let document = try LoomCompiler.compile("state runs = []; VStack { Text(spans: runs) }")
        let runtime = LoomRuntime(document: document, initialState: ["runs": spans])
        _ = runtime.flush()
        var label: Element?
        runtime.root.forEachDescendant { if $0.kind == .text { label = $0 } }
        let type = try Typesetter(palette: Palette(file: nil, name: "Day"), images: Images(icons: nil, media: nil))
        let content = type.content(try XCTUnwrap(label))
        XCTAssertEqual(content.spans.map { Array($0.text.utf8) }, pieces.map { Array($0.utf8) })
        XCTAssertEqual(content.marks.count, 1)
        let mark = try XCTUnwrap(content.marks.first)
        XCTAssertEqual(mark.link, "target")
        XCTAssertEqual(mark.start..<mark.end, 5..<11)
    }

    func testInfiniteProgressUsesTheCurrentFractionAndInset() throws {
        let runtime = LoomRuntime(document: try LoomCompiler.compile("""
        state progress = nil
        VStack {
            InfiniteProgress(progress, lineWidth: 2).id("download")
            InfiniteProgress(nil, lineWidth: 1.5, inset: 3).id("tab")
            InfiniteProgress().id("automatic")
        }
        """))
        _ = runtime.flush()
        var download: Element?, tab: Element?, automatic: Element?
        runtime.root.forEachDescendant {
            if $0.style.id == "download" { download = $0 }
            if $0.style.id == "tab" { tab = $0 }
            if $0.style.id == "automatic" { automatic = $0 }
        }
        let inferred = Painter.progressArc(try XCTUnwrap(automatic), side: 50)
        XCTAssertEqual(inferred.width, 2.25)
        XCTAssertEqual(inferred.radius, 21.375)
        let indicator = try XCTUnwrap(download)
        let browser = Painter.progressArc(try XCTUnwrap(tab), side: 20)
        XCTAssertEqual(browser.radius, 7.75)
        XCTAssertEqual(browser.sweep, 1.6 * .pi, accuracy: 0.0001)
        for value in [0.0, 0.4, 1.0] {
            runtime.set("progress", .double(value))
            _ = runtime.flush()
            let arc = Painter.progressArc(indicator, side: 32)
            XCTAssertEqual(arc.radius, 15)
            XCTAssertEqual(arc.sweep, value * 2 * .pi, accuracy: 0.0001)
        }
        runtime.set("progress", .null)
        _ = runtime.flush()
        XCTAssertEqual(Painter.progressArc(indicator, side: 32).sweep, 1.6 * .pi, accuracy: 0.0001)
    }

    func testSourcesFeedTheirState() throws {
        let screen = try open("""
        import time
        state now = 0 from time.now(1000)
        Rect().fillWidth().fillHeight().onTap { emit("now", now > 0) }
        """)
        var value = ""
        screen.emitted = { value = $0 + " " + ($1.first?.text ?? ""); return true }
        screen.frame(size, scale: 1, time: 0)
        click(screen)
        XCTAssertEqual(value, "now true")
    }

    func testTheDocumentStartsWithTheDirection() throws {
        for rightToLeft in [false, true] {
            let screen = try open("""
            VStack { Rect().onAppear { emit("appeared", env.rtl) }.onChange(of: env.rtl) { emit("changed", env.rtl) } }
            """, rightToLeft: rightToLeft)
            var events: [String] = []
            screen.emitted = { events.append(([$0] + $1.map(\.text)).joined(separator: " ")); return true }
            screen.frame(size, scale: 1, time: 0)
            XCTAssertEqual(events, ["appeared \(rightToLeft)"])
        }
    }

    func testScaledHitAreaUsesTheSpecifiedAnchor() throws {
        for (modifier, rtl, origin) in [
            (".anchor(.topLeading)", false, CGPoint.zero),
            (".anchor(.topLeading)", true, CGPoint(x: 100, y: 0)),
            (".anchor(.topTrailing)", true, CGPoint.zero),
            (".anchor(x: 0.25, y: 1)", false, CGPoint(x: 25, y: 50)),
            (".anchor(x: 0.25, y: 1)", true, CGPoint(x: 25, y: 50)),
            ("", false, CGPoint(x: 50, y: 25)),
        ] {
            let screen = try open("""
            Rect().fill("red").frame(width: 200, height: 100).scale(0.5)\(modifier).id("box")
            """, rightToLeft: rtl)
            screen.frame(size, scale: 1, time: 0)
            let inside = CGPoint(x: origin.x + 10, y: origin.y + 10)
            let hit = try XCTUnwrap(screen.hit(inside) { $0.style.id == "box" })
            XCTAssertEqual(hit.local, CGPoint(x: 20, y: 20))
            XCTAssertNil(screen.hit(CGPoint(x: origin.x + 110, y: inside.y)) { $0.style.id == "box" })
        }
    }

    func testScrollAnchorDoesNotMoveTheScaleOrigin() throws {
        let screen = try open("""
        ScrollView { Rect().frame(width: 200, height: 300) }
            .frame(width: 200, height: 100).scale(0.5).anchor(.bottom).id("scroll")
        """)
        screen.frame(size, scale: 1, time: 0)
        let hit = try XCTUnwrap(screen.hit(CGPoint(x: 60, y: 35)) { $0.style.id == "scroll" })
        XCTAssertEqual(hit.local, CGPoint(x: 20, y: 20))
    }

    func testAnEmbeddedScreenTakesThePress() throws {
        let window = try open("Media(\"screen:child\").fillWidth().fillHeight()"), child = try open("Rect().fillWidth().fillHeight().onTap { emit(\"tap\") }")
        var events: [String] = []
        window.embedded = { $0 == "screen:child" ? child : nil }
        child.emitted = { name, _ in events.append(name); return true }
        window.frame(size, scale: 1, time: 0)
        click(window)
        XCTAssertEqual(events, ["tap"])
    }

    func testDocumentTokensFollowTheirStateAndTheTheme() throws {
        let screen = try open("""
        meta background = "card"
        meta tokens = ["card": "accent"]
        meta tokensState = "t"
        state t = ["card": "#ff0000"]
        Rect().fillWidth().fillHeight().onTap { t = ["card": "text"] }
        """)
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(screen.background, Ink(rgb: 0xff0000))
        click(screen)
        screen.frame(size, scale: 1, time: 1)
        XCTAssertEqual(screen.ink("card"), Ink(rgb: 0x000000))
        screen.repaint(dark: true)
        XCTAssertEqual(screen.ink("card"), Ink(rgb: 0xffffff))
        XCTAssertEqual(screen.background, Ink(rgb: 0xffffff))
    }

    private func focus(_ screen: Screen) throws -> UInt64 {
        var session: UInt64?
        screen.onFieldSync = { field, _ in session = field?.editor.sessionID }
        screen.frame(size, scale: 1, time: 0)
        XCTAssertTrue(screen.focus(on: "input"))
        return try XCTUnwrap(session)
    }

    func testBoundTextChangeRunsOnceAfterEachCommit() throws {
        let screen = try open("""
        state name = ""
        VStack { TextField("Name", text: $name).id("input").onChange { emit("changed", name, newValue) } }
        """)
        var edits: [[String]] = []
        screen.emitted = { _, args in edits.append(args.map(\.text)); return true }
        let session = try focus(screen)
        XCTAssertTrue(screen.imeSetComposingText("に", cursor: 1, session: session))
        XCTAssertTrue(edits.isEmpty)
        XCTAssertTrue(screen.imeCommitText("日", cursor: 1, session: session))
        XCTAssertTrue(screen.imeCommitText("本", cursor: 1, session: session))
        XCTAssertEqual(edits, [["日", "日"], ["日本", "日本"]])
        screen.change(0) { XCTAssertEqual($0.userActions, 2) }
    }

    func testRepeatedInputAfterTheHandlerClearsTheField() throws {
        let screen = try open("""
        state name = ""
        TextField("Name", text: $name).id("input").onChange { emit("edit", name); name = "" }
        """)
        var edits: [String] = []
        screen.emitted = { _, args in edits.append(args.first?.text ?? ""); return true }
        _ = try focus(screen)
        screen.type("a")
        screen.type("a")
        screen.frame(size, scale: 1, time: 1)
        screen.type("a")
        XCTAssertEqual(edits, ["a", "a", "a"])
    }

    func testTheNextKeyStartsFromTheTextThatReturnAndBackspaceLeave() throws {
        let screen = try open("""
        state draft = ""
        TextField("Message", text: $draft).id("input").onTap { emit("send", draft); draft = "" }.onRemove { draft = "bob" }
        """)
        var sent: [String] = []
        screen.emitted = { _, args in sent.append(args.first?.text ?? ""); return true }
        let session = try focus(screen)
        screen.type("hi")
        screen.key("enter", modifiers: 0)
        screen.type("a")
        screen.key("enter", modifiers: 0)
        screen.key("backspace", modifiers: 0)
        screen.edit(0, session: UInt32(session), range: nil, text: "!", selected: nil)
        XCTAssertTrue(screen.imePerformAction(4, session: session))
        XCTAssertTrue(screen.imeCommitText("b", cursor: 1, session: session))
        screen.key("enter", modifiers: 0)
        XCTAssertEqual(sent, ["hi", "a", "bob!", "b"])
    }

    func testBackspaceAtTheStartOfATokenFieldWithoutTokensRunsOnRemove() throws {
        func removals(_ field: String, _ text: String) throws -> Int {
            let screen = try open("""
            state query = "\(text)"
            VStack { \(field).id("input").onRemove { if id == nil { emit("remove") } } }
            """)
            var count = 0
            screen.emitted = { _, _ in count += 1; return true }
            let session = try focus(screen)
            screen.key("home", modifiers: 0)
            screen.key("backspace", modifiers: 0)
            XCTAssertTrue(screen.imePerformAction(101, session: session))
            return count
        }
        XCTAssertEqual(try removals(#"TokenField("Add", text: $query, tokens: [])"#, ""), 2)
        XCTAssertEqual(try removals(#"TokenField("Add", text: $query, tokens: [])"#, "ab"), 2)
        XCTAssertEqual(try removals(#"TokenField("Add", text: $query, tokens: [["id": 1, "title": "Ann"]])"#, ""), 0)
        XCTAssertEqual(try removals(#"TextField("Add", text: $query)"#, ""), 2)
        XCTAssertEqual(try removals(#"TextField("Add", text: $query)"#, "ab"), 0)
    }

    func testTypingInsideATextInCapitalsKeepsTheCaret() throws {
        let screen = try open("""
        state code = "ABCD"
        TextField("Code", text: $code).id("input").onChange { code = upper(newValue) }.onTap { emit("code", code) }
        """)
        var codes: [String] = []
        screen.emitted = { _, args in codes.append(args.first?.text ?? ""); return true }
        _ = try focus(screen)
        screen.key("home", modifiers: 0)
        screen.key("right", modifiers: 0)
        screen.type("x")
        screen.frame(size, scale: 1, time: 1)
        screen.type("y")
        screen.key("enter", modifiers: 0)
        XCTAssertEqual(codes, ["AXYBCD"])
    }

    func testNextCommitUsesTheHandlersReplacementAfterABatch() throws {
        let screen = try open("""
        state name = ""
        TextField("Name", text: $name).id("input").onChange { emit("edit", name); name = "x" }
        """)
        var edits: [String] = []
        screen.emitted = { _, args in edits.append(args.first?.text ?? ""); return true }
        let session = try focus(screen)
        XCTAssertTrue(screen.imeBatch(begin: true, session: session))
        XCTAssertTrue(screen.imeCommitText("日", cursor: 1, session: session))
        XCTAssertTrue(screen.imeCommitText("本", cursor: 1, session: session))
        XCTAssertTrue(edits.isEmpty)
        XCTAssertTrue(screen.imeBatch(begin: false, session: session))
        XCTAssertTrue(screen.imeCommitText("!", cursor: 1, session: session))
        XCTAssertEqual(edits, ["日本", "x!"])
    }

    private func stroke(_ path: String, _ trim: Value, dash: StrokeDash? = nil) throws -> [(VectorVerb, [CGPoint])] {
        let c = try LoomSVG.compile("""
        <svg viewBox="0 0 100 100"><path d="\(path)"/></svg>
        """).vector.content
        let node = try XCTUnwrap(c.nodes.first { !$0.group })
        var commands: [(VectorVerb, [CGPoint])] = []
        c.steps(node, stroke: StrokeTrim(trim), dash: dash) { verb, points in
            commands.append((verb, points.map { CGPoint(x: $0.x, y: $0.y) }))
        }
        return commands
    }

    func testPathStrokeDensePatternRequestsNativeFallback() throws {
        let c = try LoomSVG.compile("""
        <svg viewBox="0 0 1000 100"><path d="M0 0 H1000"/></svg>
        """).vector.content
        let node = try XCTUnwrap(c.nodes.first { !$0.group })
        let dash = try XCTUnwrap(StrokeDash([0.01, 0.01], phase: 0.005, scale: 1))
        let trim = StrokeTrim(start: 0.2, end: 0.8)
        XCTAssertFalse(c.steps(node, stroke: trim, dash: dash) { _, _ in })
        var xs: [Double] = []
        XCTAssertTrue(c.steps(node, stroke: trim) { _, points in xs.append(points[0].x) })
        XCTAssertEqual(xs, [200, 800])
    }

    func testPathStrokePhaseMatchesRepeatedDashIntervals() throws {
        func endpoints(_ pattern: [Double], _ phase: Double) throws -> [CGFloat] {
            let dash = try XCTUnwrap(StrokeDash(pattern, phase: phase, scale: 1))
            return try stroke("M0 0 H12", .null, dash: dash).compactMap { $0.1.last?.x }
        }
        XCTAssertEqual(try endpoints([4, 2], 1), [0, 3, 5, 9, 11, 12])
        XCTAssertEqual(try endpoints([4, 2], 4), [2, 6, 8, 12])
        XCTAssertEqual(try endpoints([4, 2], 5), [1, 5, 7, 11])
        XCTAssertEqual(try endpoints([4, 2], -1), [1, 5, 7, 11])
        XCTAssertEqual(try endpoints([4, 2], 13), [0, 3, 5, 9, 11, 12])
        XCTAssertEqual(try endpoints([6, 0, 4, 8], 7), [0, 3, 11, 12])
        XCTAssertEqual(try endpoints([0, 4], 2), [])
    }

    func testPathStrokePhaseRestartsAtContoursAndPreservesCorners() throws {
        let dash = try XCTUnwrap(StrokeDash([10, 5], phase: 3, scale: 1))
        let parts = try stroke("M0 0 H4 V16 M30 0 H50", .null, dash: dash)
        XCTAssertEqual(parts.map { $0.0 }, [.move, .line, .line, .move, .line, .move, .line, .move, .line])
        XCTAssertEqual(parts.compactMap { $0.1.last }, [
            CGPoint.zero, CGPoint(x: 4, y: 0), CGPoint(x: 4, y: 3), CGPoint(x: 4, y: 8), CGPoint(x: 4, y: 16),
            CGPoint(x: 30, y: 0), CGPoint(x: 37, y: 0), CGPoint(x: 42, y: 0), CGPoint(x: 50, y: 0)
        ])
    }

    func testPathStrokePhaseMeasuresCurveLengthAfterTrimming() throws {
        let dash = try XCTUnwrap(StrokeDash([10], phase: -5, scale: 1))
        let parts = try stroke("M0 0 C0 0 0 0 100 0", .record(["start": .double(0.25), "end": .double(0.6)]), dash: dash)
        XCTAssertEqual(parts.map { $0.0 }, [.move, .cubic, .move, .cubic])
        for (command, x) in zip(parts, [30.0, 40, 50, 60]) {
            XCTAssertEqual(try XCTUnwrap(command.1.last).x, CGFloat(x), accuracy: 0.001)
        }
        XCTAssertNil(StrokeDash([0, 0], phase: 1, scale: 1))
        XCTAssertNil(StrokeDash([5, 5], phase: 20, scale: 1))
        XCTAssertNil(StrokeDash([1], phase: .infinity, scale: 1))
    }

    func testPathStrokeMeasuresOnlyDrawnEdges() throws {
        let path = "M0 0 L0 0 M10 10 H90 V30 M100 100"
        let part = try stroke(path, .record(["start": .double(0.25), "end": .double(0.9)]))
        XCTAssertEqual(part.map { $0.0 }, [.move, .line, .line])
        XCTAssertEqual(part.compactMap { $0.1.last }, [CGPoint(x: 35, y: 10), CGPoint(x: 90, y: 10), CGPoint(x: 90, y: 20)])
        XCTAssertTrue(try stroke(path, .int(0)).isEmpty)
        XCTAssertTrue(try stroke(path, .record(["start": .double(0.6), "value": .double(0.4)])).isEmpty)
        let full = try stroke(path, .record(["start": .int(-1), "end": .int(2)]))
        XCTAssertEqual(full.map { $0.0 }, try stroke(path, .null).map { $0.0 })
    }

    func testPathStrokeInvertsCurveDistance() throws {
        let part = try stroke("M0 0 C0 0 0 0 100 0", .record(["start": .double(0.25), "value": .double(0.75)]))
        XCTAssertEqual(part.map { $0.0 }, [.move, .cubic])
        XCTAssertEqual(try XCTUnwrap(part.first?.1.first).x, 25, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(part.last?.1.last).x, 75, accuracy: 0.001)
        let quad = try stroke("M0 0 Q50 100 100 0", .double(0.5))
        let end = try XCTUnwrap(quad.last?.1.last)
        XCTAssertEqual(end.x, 50, accuracy: 0.001)
        XCTAssertEqual(end.y, 50, accuracy: 0.001)
    }

    func testPathStrokeKeepsContoursSeparateAndIncludesClosingEdges() throws {
        let path = "M0 0 H10 Z M20 0 H40"
        let part = try stroke(path, .record(["start": .double(0.375), "end": .double(0.75)]))
        XCTAssertEqual(part.map { $0.0 }, [.move, .line, .move, .line])
        XCTAssertEqual(part.compactMap { $0.1.last?.x }, [5, 0, 20, 30])
        let first = try stroke(path, .double(0.5))
        XCTAssertEqual(first.map { $0.0 }, [.move, .line, .close])
        let adjacent = "M0 0 H14 V15 H0 Z M30 0 H72"
        let box = try stroke(adjacent, .double(0.58))
        XCTAssertEqual(box.map { $0.0 }, [.move, .line, .line, .line, .close])
        let tail = try stroke(adjacent, .record(["start": .double(0.58)]))
        XCTAssertEqual(tail.map { $0.0 }, [.move, .line])
        XCTAssertEqual(tail.compactMap { $0.1.last?.x }, [30, 72])
    }

    func testBoundCodeChangeSendsOnlyTheEditRecord() throws {
        let screen = try open("""
        state code = ""
        VStack { CodeField(count: 4, code: $code).id("input").onChange { emit("changed", code, newValue.code, newValue.kind) } }
        """)
        var edits: [[String]] = []
        screen.emitted = { _, args in edits.append(args.map(\.text)); return true }
        let session = try focus(screen)
        XCTAssertTrue(screen.imeCommitText("7", cursor: 1, session: session))
        screen.frame(size, scale: 1, time: 1)
        XCTAssertTrue(screen.imeDeleteSurrounding(before: 1, after: 0, codePoints: false, session: session))
        XCTAssertEqual(edits, [["7", "7", "type"], ["", "", "delete"]])
    }

    func testTheSoftKeyboardTypesOnlyDigitsIntoACode() throws {
        let screen = try open("""
        state code = ""
        VStack { CodeField(count: 4, code: $code).id("input").onChange { emit("changed", newValue.code) } }
        """)
        var edits: [String] = []
        screen.emitted = { _, args in edits.append(args.map(\.text).joined()); return true }
        let session = try focus(screen)
        XCTAssertTrue(screen.imeCommitText("a", cursor: 1, session: session))
        XCTAssertTrue(screen.imeCommitText("7", cursor: 1, session: session))
        XCTAssertEqual(edits, ["7"])
        XCTAssertTrue(screen.imeBatch(begin: true, session: session))
        XCTAssertTrue(screen.imeCommitText("8b", cursor: 1, session: session))
        XCTAssertTrue(screen.imeBatch(begin: false, session: session))
        XCTAssertEqual(edits, ["7", "78"])
    }

    func testTheKeyboardActionSubmitsOnlyACompleteCodeOnce() throws {
        let screen = try open("""
        state code = ""
        VStack { CodeField(count: 4, code: $code).id("input").onTap { emit("submit", code) } }
        """)
        var submissions: [String] = []
        screen.emitted = { _, args in submissions.append(args.map(\.text).joined()); return true }
        let session = try focus(screen)
        XCTAssertTrue(screen.imeCommitText("12", cursor: 1, session: session))
        screen.frame(size, scale: 1, time: 1)
        XCTAssertTrue(screen.imePerformAction(4, session: session))
        XCTAssertEqual(submissions, [])
        XCTAssertTrue(screen.imeSetComposingText("34", cursor: 1, session: session))
        XCTAssertTrue(screen.imePerformAction(4, session: session))
        XCTAssertEqual(submissions, ["1234"])
        screen.frame(size, scale: 1, time: 2)
        XCTAssertTrue(screen.imePerformAction(4, session: session))
        XCTAssertEqual(submissions, ["1234", "1234"])
    }

    func testCodePasteReplacesAllCellsAndSubmitsOnce() throws {
        let screen = try open("""
        state code = ""
        VStack {
            CodeField(count: 4, code: $code).id("input")
                .onChange { emit("changed", code, newValue.code, newValue.kind) }
                .onTap { emit("submit", code) }
        }
        """)
        var events: [[String]] = []
        screen.emitted = { events.append([$0] + $1.map(\.text)); return true }
        let session = try focus(screen)
        XCTAssertTrue(screen.imeCommitText("9", cursor: 1, session: session))
        screen.frame(size, scale: 1, time: 1)
        screen.type("1234")
        screen.frame(size, scale: 1, time: 2)
        XCTAssertEqual(events, [["changed", "9", "9", "type"], ["changed", "1234", "1234", "paste"], ["submit", "1234"]])
        for text in ["56-78", "５６-٧٨"] {
            events.removeAll()
            screen.edit(4, session: UInt32(session), range: nil, text: text, selected: nil)
            XCTAssertEqual(events, [["changed", "5678", "5678", "paste"], ["submit", "5678"]])
        }
    }

    func testCodePasteRejectsWrongLengthWithoutChangingSelection() throws {
        let screen = try open("""
        state code = "98"
        VStack {
            CodeField(count: 4, code: $code).id("input")
                .onChange { emit("changed") }.onTap { emit("submit") }
        }
        """)
        var events: [String] = []
        screen.emitted = { name, _ in events.append(name); return true }
        let session = try focus(screen)
        XCTAssertTrue(screen.imeSetSelection(start: 0, end: 1, session: session))
        for text in ["", "abc", "123", "12345", "12⑩34"] { screen.type(text) }
        XCTAssertTrue(events.isEmpty)
        screen.onFieldSync = { field, _ in
            XCTAssertEqual(field?.edit.text, "78")
        }
        XCTAssertTrue(screen.imeCommitText("7", cursor: 1, session: session))
        XCTAssertEqual(events, ["changed"])
    }

    func testAnInputMethodCommitReplacesTheMarkedDigitOfACode() throws {
        for text in ["1", ""] {
            let screen = try open("""
            state code = ""
            VStack { CodeField(count: 4, code: $code).id("input") }
            """)
            let session = UInt32(try focus(screen))
            screen.edit(1, session: session, range: nil, text: "1", selected: nil)
            XCTAssertNotNil(screen.painter.field?.edit.marked)
            screen.edit(0, session: session, range: nil, text: text, selected: nil)
            XCTAssertEqual(screen.painter.field?.edit.text, text)
            XCTAssertNil(screen.painter.field?.edit.marked)
        }
    }

    func testDigitsFillTheFocusedCellOfACode() throws {
        let screen = try open("""
        state code = ""
        VStack {
            CodeField(count: 4, code: $code).id("input")
                .onChange { emit("changed", newValue.code, newValue.kind) }.onTap { emit("submit", code) }
        }
        """)
        var events: [[String]] = []
        screen.emitted = { events.append([$0] + $1.map(\.text)); return true }
        let session = UInt32(try focus(screen))
        func after(_ keys: () -> Void) -> [[String]] {
            events = []
            keys()
            return events
        }
        func type(_ text: String) { screen.edit(0, session: session, range: nil, text: text, selected: nil) }
        XCTAssertEqual(after { type("1"); type("٢") }, [["changed", "1", "type"], ["changed", "12", "type"]])
        XCTAssertEqual(after { screen.key("left", modifiers: 0); type("3") }, [["changed", "13", "type"]])
        XCTAssertEqual(after { type("4"); type("5") }, [["changed", "134", "type"], ["changed", "1345", "type"], ["submit", "1345"]])
        XCTAssertEqual(after { screen.key("left", modifiers: 0); type("6") }, [["changed", "1365", "type"]])
        XCTAssertEqual(after { type("7") }, [["changed", "1367", "type"], ["submit", "1367"]])
        let second = try XCTUnwrap(screen.caret(session, 1..<1))
        for clicks in 1...2 { screen.down(CGPoint(x: second.midX, y: second.midY), button: 0, clicks: clicks, modifiers: 0) }
        screen.move(CGPoint(x: second.midX + 96, y: second.midY), held: true)
        XCTAssertEqual(after { type("8") }, [["changed", "1867", "type"]])
        XCTAssertEqual(after { screen.key("backspace", modifiers: 0); type("9") }, [["changed", "187", "delete"], ["changed", "197", "type"]])
        screen.key("a", modifiers: 16)
        XCTAssertEqual(after { type("x") }, [])
        XCTAssertEqual(after { type("2") }, [["changed", "2", "type"]])
    }

    func testTheFocusedCellOfACodeIsFramed() throws {
        func shot(_ steps: String...) throws -> Data {
            let document = try LoomCompiler.compile("state code = \"123\"\nVStack { CodeField(count: 4, code: $code) }")
            let screen = try Screen(document: document, title: "", size: CGSize(width: 220, height: 40), state: [:])
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
            defer { try? FileManager.default.removeItem(at: file) }
            XCTAssertTrue(try Desktop.run(screen, Options(["code.loom"] + steps + ["--shot", file.path])))
            return try Data(contentsOf: file)
        }
        let cells = try [35, 85, 135, 185].map { try shot("--click", "\($0),20") }
        XCTAssertEqual(Set(cells).count, 4)
        XCTAssertEqual(try shot("--click", "185,20", "--key", "left"), cells[2])
    }

    func testSecretCodePasteKeepsDigitsOutOfTheChangeRecord() throws {
        let screen = try open("""
        VStack {
            CodeField(count: 4).secretField("input")
                .onChange { emit("changed", newValue.kind, newValue.length, newValue.code == nil) }
        }
        """)
        var edits: [[String]] = [], submissions: [String] = []
        screen.emitted = { _, args in edits.append(args.map(\.text)); return true }
        screen.submitted = { _, value in submissions.append(value) }
        let session = try focus(screen)
        screen.edit(4, session: UInt32(session), range: nil, text: "12 34", selected: nil)
        XCTAssertEqual(edits, [["paste", "4", "true"]])
        XCTAssertEqual(submissions, ["1234"])
    }

    func testKnobSliderDragsBetweenKnobCenters() throws {
        let screen = try open("""
        state exposure = 50
        Slider(value: $exposure, min: 0, max: 100, step: 39, knob: 40, origin: 35).frame(width: 200, height: 100)
            .onChange { emit("changed", newValue) }
        """)
        var changes: [Double] = []
        screen.emitted = { _, args in changes.append(contentsOf: args.compactMap(\.asDouble)); return true }
        screen.frame(size, scale: 1, time: 0)
        screen.down(CGPoint(x: 20, y: 50), button: 0, clicks: 1, modifiers: 0)
        screen.move(CGPoint(x: 60, y: 50), held: true)
        screen.up(CGPoint(x: 180, y: 50), button: 0, clicks: 1, modifiers: 0)
        screen.down(point, button: 0, clicks: 2, modifiers: 0)
        screen.up(point, button: 0, clicks: 2, modifiers: 0)
        XCTAssertEqual(changes, [0, 25, 100, 35])
    }

    func testKnobSliderCanReturnToItsUnboundValueBeforeRedraw() throws {
        let screen = try open("""
        Slider(50, min: 0, max: 100, knob: 40).frame(width: 200, height: 100)
            .onChange { emit("changed", newValue) }
        """)
        var changes: [Double] = []
        screen.emitted = { _, args in changes.append(contentsOf: args.compactMap(\.asDouble)); return true }
        screen.frame(size, scale: 1, time: 0)
        screen.down(CGPoint(x: 20, y: 50), button: 0, clicks: 1, modifiers: 0)
        screen.up(CGPoint(x: 100, y: 50), button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(changes, [0, 50])
    }

    func testKnobSliderReportsEachSampleUntilRemoved() throws {
        let screen = try open("""
        state exposure = 50
        state shown = true
        VStack {
            if shown {
                Slider(value: $exposure, min: 0, max: 100, knob: 40).frame(width: 200, height: 100)
                    .onChange { emit("changed", newValue) }
            }
        }
        """)
        var changes: [Double] = []
        screen.emitted = { _, args in changes.append(contentsOf: args.compactMap(\.asDouble)); return true }
        screen.frame(size, scale: 1, time: 0)
        let center = CGPoint(x: 100, y: 50)
        screen.down(center, button: 0, clicks: 1, modifiers: 0)
        screen.up(center, button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(changes, [50, 50])
        screen.down(CGPoint(x: 180, y: 50), button: 0, clicks: 1, modifiers: 0)
        screen.show(["shown": .bool(false)])
        screen.frame(size, scale: 1, time: 1)
        screen.up(CGPoint(x: 20, y: 50), button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(changes, [50, 50, 100])
    }

    func testBoundSliderChangeRunsOncePerStep() throws {
        let screen = try open("""
        state volume = 0
        Slider(value: $volume, min: 0, max: 4, step: 1).frame(width: 200, height: 100)
            .onChange { emit("changed", volume, newValue) }
        """)
        var edits: [[String]] = []
        screen.emitted = { _, args in edits.append(args.map(\.text)); return true }
        screen.frame(size, scale: 1, time: 0)
        let end = CGPoint(x: 150, y: 50)
        let start = CGPoint(x: 8, y: 50)
        screen.down(point, button: 0, clicks: 1, modifiers: 0)
        screen.move(end, held: true)
        screen.move(end, held: true)
        screen.move(start, held: true)
        screen.up(start, button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(edits, [["1", "1"], ["3", "3"], ["0", "0"]])
    }

    func testReleasingTheSecondButtonKeepsTheSliderDrag() throws {
        let screen = try open("""
        state volume = 0
        Slider(value: $volume, min: 0, max: 4, step: 1).frame(width: 200, height: 100)
            .onChange { emit("changed", newValue) }
        """)
        var changes: [String] = []
        screen.emitted = { _, args in changes.append(contentsOf: args.map(\.text)); return true }
        screen.frame(size, scale: 1, time: 0)
        let start = CGPoint(x: 8, y: 50), end = CGPoint(x: 150, y: 50)
        screen.down(start, button: 0, clicks: 1, modifiers: 0)
        screen.down(start, button: 1, clicks: 1, modifiers: 0)
        screen.up(start, button: 1, clicks: 1, modifiers: 0)
        screen.move(end, held: true)
        screen.up(end, button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(changes, ["3"])
    }

    func testTheSecondButtonKeepsASliderDragInAnEmbeddedScreen() throws {
        for second in [CGPoint(x: 100, y: 20), CGPoint(x: 100, y: 70)] {
            let window = try open("VStack(spacing: 0) { Rect().frame(width: 200, height: 40); Media(\"screen:child\").frame(width: 200, height: 60) }")
            let child = try open("""
            state volume = 0
            Slider(value: $volume, min: 0, max: 4, step: 1).frame(width: 200, height: 60)
                .onChange { emit("changed", newValue) }
            """)
            var changes: [String] = []
            child.emitted = { _, args in changes.append(contentsOf: args.map(\.text)); return true }
            window.embedded = { $0 == "screen:child" ? child : nil }
            window.frame(size, scale: 1, time: 0)
            let end = CGPoint(x: 150, y: 70)
            window.down(CGPoint(x: 8, y: 70), button: 0, clicks: 1, modifiers: 0)
            window.down(second, button: 1, clicks: 1, modifiers: 0)
            window.up(second, button: 1, clicks: 1, modifiers: 0)
            window.move(end, held: true)
            window.up(end, button: 0, clicks: 1, modifiers: 0)
            XCTAssertEqual(changes, ["3"])
        }
    }

    func testPaddedVerticalSliderUsesTheKnobCentersAsItsLimits() throws {
        let screen = try open("""
        state volume = 0
        Slider(value: $volume, min: 0, max: 10, step: 1, vertical: true).padding(h: 6, v: 11)
            .frame(width: 30, height: 100).onChange { emit("volume", newValue) }
        """)
        var changes: [Int] = []
        screen.emitted = { _, args in
            if let value = args.first?.asInt { changes.append(value) }
            return true
        }
        screen.frame(CGSize(width: 30, height: 100), scale: 1, time: 0)
        let bottom = CGPoint(x: 15, y: 81), top = CGPoint(x: 15, y: 19)
        screen.down(bottom, button: 0, clicks: 1, modifiers: 0)
        screen.move(CGPoint(x: 15, y: 50), held: true)
        screen.move(top, held: true)
        screen.move(CGPoint(x: 15, y: 2), held: true)
        screen.move(bottom, held: true)
        screen.up(bottom, button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(changes, [5, 10, 0])
    }

    func testVerticalSliderWithoutKnobTravelStillAcceptsInput() throws {
        for height in [8, 16] {
            let screen = try open("""
            state volume = 0
            Slider(value: $volume, min: 0, max: 4, step: 1, vertical: true)
                .frame(width: 30, height: \(height)).onChange { emit("volume", newValue) }
            """)
            var changes: [Int] = []
            screen.emitted = { _, args in
                if let value = args.first?.asInt { changes.append(value) }
                return true
            }
            screen.frame(CGSize(width: 30, height: height), scale: 1, time: 0)
            let point = CGPoint(x: 15, y: CGFloat(height) / 4)
            screen.down(point, button: 0, clicks: 1, modifiers: 0)
            screen.up(point, button: 0, clicks: 1, modifiers: 0)
            XCTAssertEqual(changes, [3])
        }
    }

    func testSliderDragStopsAtTheMaximumBetweenSteps() throws {
        let screen = try open("""
        state volume = 0
        Slider(value: $volume, min: 0, max: 10, step: 6).frame(width: 200, height: 100)
            .onChange { emit("changed", volume, newValue) }
        """)
        var edits: [[String]] = []
        screen.emitted = { _, args in
            edits.append(args.map(\.text))
            return true
        }
        screen.frame(size, scale: 1, time: 0)
        let middle = CGPoint(x: 100, y: 50), end = CGPoint(x: 192, y: 50)
        screen.down(middle, button: 0, clicks: 1, modifiers: 0)
        screen.move(end, held: true)
        screen.move(end, held: true)
        screen.up(end, button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(edits, [["6", "6"], ["10", "10"]])
    }

    func testBoundSegmentChangeRunsOnceBeforeTap() throws {
        let screen = try open("""
        state tab = 1
        Segments(titles: ["A", "B"], binding: $tab).frame(width: 200, height: 100)
            .onChange { emit("changed", tab, newValue) }.onTap { emit("tap") }
        """)
        var events: [String] = []
        screen.emitted = { events.append(([$0] + $1.map(\.text)).joined(separator: " ")); return true }
        screen.frame(size, scale: 1, time: 0)
        click(screen)
        click(screen)
        XCTAssertEqual(events, ["changed 0 0", "tap", "tap"])
    }

    func testBoundToggleTakesBothClicksBeforeRedraw() throws {
        let screen = try open("""
        state enabled = false
        Toggle(isOn: $enabled).frame(width: 200, height: 100).onChange { emit("changed", enabled) }
        """)
        var events: [String] = []
        screen.emitted = { _, args in events.append(args.first?.text ?? ""); return true }
        screen.frame(size, scale: 1, time: 0)
        click(screen)
        click(screen)
        XCTAssertEqual(events, ["true", "false"])
    }

    func testOpeningAnEditMenuOverUndoDoesNotUndoTheEdit() throws {
        let screen = try open("TextField(\"Name\").id(\"input\").frame(width: 240, height: 240)")
        screen.frame(CGSize(width: 240, height: 240), scale: 1, time: 0)
        XCTAssertTrue(screen.focus(on: "input"))
        screen.type("a")
        let point = CGPoint(x: 120, y: 48)
        screen.down(point, button: 1, clicks: 1, modifiers: 0)
        XCTAssertEqual(screen.openMenu?.command(at: point), .undo)
        screen.up(point, button: 1, clicks: 1, modifiers: 0)
        XCTAssertEqual(screen.text("input"), "a")
        XCTAssertNotNil(screen.openMenu)
        screen.down(point, button: 0, clicks: 1, modifiers: 0)
        screen.up(point, button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(screen.text("input"), "")
        XCTAssertNil(screen.openMenu)
    }

    func testArrowsStepThroughTheEnabledEditCommandsAndReturnRunsOne() throws {
        let screen = try open("TextField(\"Name\").id(\"input\").frame(width: 240, height: 240)")
        screen.frame(CGSize(width: 240, height: 240), scale: 1, time: 0)
        XCTAssertTrue(screen.focus(on: "input"))
        screen.type("a")
        screen.down(CGPoint(x: 120, y: 48), button: 1, clicks: 1, modifiers: 0)
        for (key, command) in [("up", EditMenu.Command.selectAll), ("down", .undo), ("down", .paste), ("space", .paste), ("up", .undo)] {
            screen.key(key, modifiers: 0)
            XCTAssertEqual(screen.openMenu?.selected, command)
        }
        screen.key("enter", modifiers: 0)
        XCTAssertNil(screen.openMenu)
        XCTAssertEqual(screen.text("input"), "")
        screen.down(CGPoint(x: 120, y: 48), button: 1, clicks: 1, modifiers: 0)
        XCTAssertNotNil(screen.openMenu)
        screen.key("escape", modifiers: 0)
        XCTAssertNil(screen.openMenu)
        XCTAssertTrue(screen.editing)
    }

    func testTypingWithAnOpenEditMenuSelectsACommandAndLeavesTheTextAlone() throws {
        let size = CGSize(width: 240, height: 240)
        let screen = try open("TextField(\"Name\").id(\"input\").frame(width: 240, height: 240)")
        var session: UInt32 = 0
        screen.onFieldSync = { field, _ in session = field?.session ?? session }
        screen.frame(size, scale: 1, time: 0)
        XCTAssertTrue(screen.focus(on: "input"))
        screen.type("word")
        func type(_ text: String, at time: Double) {
            screen.frame(size, scale: 1, time: time)
            screen.edit(0, session: session, range: nil, text: text, selected: nil)
        }
        func openMenu() {
            let letter = CGPoint(x: screen.caret(session, 1..<1)?.minX ?? 0, y: screen.caret(session, 1..<1)?.midY ?? 0)
            screen.down(CGPoint(x: letter.x - 2, y: letter.y), button: 1, clicks: 1, modifiers: 0)
            screen.up(CGPoint(x: letter.x - 2, y: letter.y), button: 1, clicks: 1, modifiers: 0)
        }
        openMenu()
        for (index, step) in [("p", EditMenu.Command.paste), ("c", .paste), ("se", .selectAll), ("lect a", .selectAll), (" ", .selectAll), (".", .selectAll)].enumerated() {
            type(step.0, at: 1 + Double(index))
            XCTAssertEqual(screen.openMenu?.selected, step.1, step.0)
        }
        screen.key("space", modifiers: 0)
        XCTAssertNotNil(screen.openMenu)
        XCTAssertEqual(screen.text("input"), "word")
        screen.key("enter", modifiers: 0)
        XCTAssertNil(screen.openMenu)
        openMenu()
        type("c", at: 10)
        XCTAssertEqual(screen.openMenu?.selected, .cut)
        type("o", at: 10.0625)
        XCTAssertEqual(screen.openMenu?.selected, .copy)
        screen.key("escape", modifiers: 0)
        type("!", at: 11)
        XCTAssertEqual(screen.text("input"), "!")
    }

    func testAnEditMenuInAnEmbeddedScreenTakesItsOwnPresses() throws {
        let window = try open("VStack { Rect().frame(width: 200, height: 20); Media(\"screen:child\").fillWidth().fillHeight() }")
        let child = try open("state text = \"word\"\nVStack { TextField(\"Name\", binding: $text).frame(width: 180, height: 30) }")
        var selected = 0
        child.onFieldSync = { field, _ in selected = field?.edit.selection.count ?? 0 }
        window.embedded = { $0 == "screen:child" ? child : nil }
        window.frame(CGSize(width: 200, height: 400), scale: 1, time: 0)
        let field = CGPoint(x: 100, y: 210)
        window.down(field, button: 1, clicks: 1, modifiers: 0)
        window.up(field, button: 1, clicks: 1, modifiers: 0)
        let menu = try XCTUnwrap(child.openMenu), row = try XCTUnwrap(menu.rows.first { $0.command == .selectAll }).frame
        XCTAssertNil(window.openMenu)
        let all = CGPoint(x: row.midX, y: row.midY + 20)
        window.down(all, button: 0, clicks: 1, modifiers: 0)
        window.up(all, button: 0, clicks: 1, modifiers: 0)
        XCTAssertNil(child.openMenu)
        window.frame(CGSize(width: 200, height: 400), scale: 1, time: 0.1)
        XCTAssertEqual(selected, 4)
        window.down(field, button: 1, clicks: 1, modifiers: 0)
        window.up(field, button: 1, clicks: 1, modifiers: 0)
        XCTAssertNotNil(child.openMenu)
        window.down(CGPoint(x: 100, y: 5), button: 0, clicks: 1, modifiers: 0)
        XCTAssertNil(child.openMenu)
    }

    func testAnImageTakesItsNaturalSizeOnceDecoded() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let page = folder.appendingPathComponent("page.loom"), media = folder.appendingPathComponent("media.json")
        try """
        state box = ["width": 0]
        VStack {
          Image("photo:sample").geometry($box)
          if box.width > 40 { Text("wide").onAppear { emit("wide", box.width) } }
        }
        """.write(to: page, atomically: true, encoding: .utf8)
        try "{\"photo:sample\": \"sample.png\"}".write(to: media, atomically: true, encoding: .utf8)
        let screen = try Screen(Options([page.path, "--media", media.path]))
        var state: UInt32 = 0, widths: [String] = []
        screen.images.probe = { _ in (state, CGSize(width: 80, height: 60)) }
        screen.emitted = { widths += $1.map(\.text); return true }
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(widths, [])
        state = 1
        screen.frame(size, scale: 1, time: 1)
        XCTAssertEqual(widths, ["80"])
    }

    func testAnEmbeddedScreenPassesTheWheelOnAtTheEndOfItsScroll() throws {
        let window = try open("""
        ScrollView { VStack {
            Media("screen:child").frame(width: 200, height: 60)
            Rect().frame(width: 200, height: 300).onTap { emit("below") }
        } }
        """), child = try open("""
        ScrollView { Rect().frame(width: 200, height: 200).onTap { emit("card") } }
        """)
        var events: [String] = []
        window.embedded = { $0 == "screen:child" ? child : nil }
        window.emitted = { name, _ in events.append(name); return true }
        child.emitted = { name, _ in events.append(name); return true }
        window.frame(size, scale: 1, time: 0)
        let point = CGPoint(x: 50, y: 30)
        for _ in 0..<3 {
            window.scroll(point, dx: 0, dy: -100, precise: false)
            window.down(point, button: 0, clicks: 1, modifiers: 0)
            window.up(point, button: 0, clicks: 1, modifiers: 0)
        }
        XCTAssertEqual(events, ["card", "card", "below"])
    }

    func testTabScrollsTheFocusedFieldIntoView() throws {
        let screen = try open("""
        ScrollView { VStack { TextField("First"); Rect().frame(height: 300); TextField("Last") } }
        """)
        var focused: Element?
        screen.onFieldSync = { field, _ in focused = field?.element }
        func offset() -> CGFloat? {
            var node = focused?.parent
            while let e = node, e.kind != .scroll { node = e.parent }
            return node?.scrollOffset.y
        }
        screen.frame(size, scale: 1, time: 0)
        screen.key("tab", modifiers: 0)
        screen.key("tab", modifiers: 0)
        screen.frame(size, scale: 1, time: 0)
        XCTAssertGreaterThan(try XCTUnwrap(offset()), 200)
        screen.key("tab", modifiers: 1)
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(offset(), 0)
    }

    func testASecretFieldGivesItsTextOnlyToTheHost() throws {
        let screen = try open("""
        VStack { TextField("Password").secretField("password").frame(width: 200, height: 100).onChange { emit("changed", newValue.length) } }
        """)
        var submitted = "", events: [String] = []
        screen.submitted = { submitted = $0 + ":" + $1 }
        screen.emitted = { events.append(([$0] + $1.map(\.text)).joined(separator: " ")); return true }
        screen.frame(size, scale: 1, time: 0)
        XCTAssertTrue(screen.focus(on: "password"))
        screen.setText("password", "secret")
        screen.key("enter", modifiers: 0)
        XCTAssertEqual(submitted, "password:secret")
        XCTAssertFalse(events.joined().contains("secret"))
    }

    func testARightToLeftViewReportsLogicalScrollValues() throws {
        for (modifier, expected) in [("", "-5 3 150 50"), (".flipsForRightToLeft()", "-5 3 150 50"), (".layoutDirection(.leftToRight)", "5 3 50 50")] {
            let screen = try open("Rect().frame(width: 200, height: 100)\(modifier).onScroll { emit(\"scroll\", dx, dy, x, y) }", rightToLeft: true)
            var events: [String] = []
            screen.emitted = { events.append($1.map(\.text).joined(separator: " ")); return true }
            screen.frame(size, scale: 1, time: 0)
            screen.scroll(point, dx: 5, dy: 3, precise: true)
            XCTAssertEqual(events, [expected], modifier)
        }
    }

    func testScrollIndicatorStaysInsideItsTrackAndCanBeHidden() throws {
        let screen = try open("""
        state showKnob = true
        ScrollView {
            Rect().frame(height: 400).fillWidth()
        }.fillWidth().fillHeight().elastic("none").scrollerInsets(top: 20, bottom: 10).scrollIndicators(showKnob)
        """)
        screen.frame(size, scale: 1, time: 0)
        let scroll = try XCTUnwrap(screen.hit(point, { $0.kind == .scroll })?.element)
        let top = try XCTUnwrap(Painter.scrollIndicator(scroll))
        XCTAssertEqual(top.minY, 22)
        XCTAssertEqual(top.height, 24)
        screen.scroll(point, dx: 0, dy: -400, precise: true)
        let bottom = try XCTUnwrap(Painter.scrollIndicator(scroll))
        XCTAssertEqual(bottom.maxY, 88)
        screen.show(["showKnob": .bool(false)])
        screen.frame(size, scale: 1, time: 1)
        let hidden = try XCTUnwrap(screen.hit(point, { $0.kind == .scroll })?.element)
        XCTAssertNil(Painter.scrollIndicator(hidden))
        screen.scroll(point, dx: 0, dy: 400, precise: true)
        XCTAssertEqual(hidden.scrollOffset.y, 0)
    }

    func testAnEmbeddedScreenTakesDroppedFiles() throws {
        let window = try open("""
        VStack { Media("screen:child").fillWidth().fillHeight() }.onDrop { emit("window") }
        """), child = try open("""
        Rect().fillWidth().fillHeight().onDropHover { emit("hover", hovering) }.onDrop { emit("drop", files.count) }
        """), hoverOnly = try open("""
        Rect().fillWidth().fillHeight().onDropHover { emit("hover", hovering) }
        """)
        var events: [String] = []
        let record = { (name: String, arguments: [Value]) -> Bool in
            events.append(([name] + arguments.map(\.text)).joined(separator: " "))
            return true
        }
        window.embedded = { $0 == "screen:child" ? child : nil }
        window.emitted = record
        child.emitted = record
        hoverOnly.emitted = record
        window.frame(size, scale: 1, time: 0)
        window.files = ["a", "b"]
        window.dropFiles(at: point)
        XCTAssertEqual(events, ["hover true", "drop 2", "hover false"])
        events = []
        window.embedded = { $0 == "screen:child" ? hoverOnly : nil }
        window.frame(size, scale: 1, time: 0)
        window.files = ["a"]
        window.dropFiles(at: point)
        XCTAssertEqual(events, ["hover true", "hover false", "window"])
    }

    func testRootFieldKeepsClickFocusAcrossFrames() throws {
        let screen = try open("""
        TextField("Name").id("name").frame(width: 200, height: 100)
        """)
        screen.frame(size, scale: 1, time: 0)
        click(screen)
        XCTAssertTrue(screen.editing)
        screen.frame(size, scale: 1, time: 1)
        screen.type("a")
        screen.frame(size, scale: 1, time: 2)
        screen.type("b")
        XCTAssertEqual(screen.text("name"), "ab")
    }

    func testRootFieldAcceptsTabAndNamedFocusUntilDisabled() throws {
        let screen = try open("""
        state locked = false
        TextField("Name").id("name").disabled(locked)
        """)
        screen.frame(size, scale: 1, time: 0)
        XCTAssertTrue(screen.holds("name"))
        screen.key("tab", modifiers: 0)
        XCTAssertTrue(screen.editing)
        screen.key("escape", modifiers: 0)
        XCTAssertFalse(screen.editing)
        XCTAssertTrue(screen.focus(on: "name"))
        screen.show(["locked": .bool(true)])
        screen.frame(size, scale: 1, time: 1)
        XCTAssertFalse(screen.editing)
        XCTAssertFalse(screen.focus(on: "name"))
        screen.key("tab", modifiers: 0)
        XCTAssertFalse(screen.editing)
    }

    func testATextMakesRoomForEachPictureOnceDecoded() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let page = folder.appendingPathComponent("page.loom"), media = folder.appendingPathComponent("media.json")
        try """
        state box = nil
        HStack {
          Text { Span("#").image("photo:first"); Span("#").image("photo:second") }
            .font(size: 16).geometry($box).onChange { emit("width", newValue.width) }
          Spacer()
        }
        """.write(to: page, atomically: true, encoding: .utf8)
        try "{\"photo:first\": \"first.png\", \"photo:second\": \"second.png\"}".write(to: media, atomically: true, encoding: .utf8)
        let options = try Options([page.path, "--media", media.path, "--wait", "0", "--wait", "0", "--shot", folder.appendingPathComponent("shot.png").path])
        let screen = try Screen(options), pictures = ["photo:first", "photo:second"].compactMap(screen.images.picture)
        var decoded = 0, widths: [String] = []
        screen.images.probe = { (pictures.prefix(decoded).contains($0) ? 1 : 0, CGSize(width: 80, height: 60)) }
        screen.emitted = { widths += $1.map(\.text); return true }
        Desktop.pause = { _ in decoded += 1 }
        defer { Desktop.pause = nil }
        XCTAssertTrue(try Desktop.run(screen, options))
        XCTAssertEqual(widths, ["40", "100", "160"])
    }

    func testAPictureInTextFollowsTheAlignmentOfItsLine() throws {
        let screen = try open("""
        VStack {
            for side in ["start", "center", "end"] {
                Text(spans: [["text": "A longer first line\\n"], ["image": side, "text": "*"]]).textAlign(side).fillWidth()
            }
        }
        """)
        var pictures: [String: CGRect] = [:]
        screen.draw { name, _, rect in pictures[name] = rect; return true }
        let shot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: shot) }
        XCTAssertTrue(try Desktop.run(screen, Options(["pictures.loom", "--shot", shot.path])))
        XCTAssertEqual(try XCTUnwrap(pictures["start"]).minX, 0)
        XCTAssertEqual(try XCTUnwrap(pictures["center"]).midX, size.width / 2, accuracy: 0.5)
        XCTAssertEqual(try XCTUnwrap(pictures["end"]).maxX, size.width, accuracy: 0.01)
    }

    func testFirstLineIndentFollowsTheAvailableWidth() throws {
        let screen = try open("""
        state width = 24
        state bounds = nil
        HStack {
            VStack {
                Text(" ").firstLineIndent(60).geometry($bounds).onChange { emit("width", newValue.width) }
            }.frame(width: width)
            Spacer()
        }
        """)
        let widths = geometryWidths(screen) {
            screen.frame(size, scale: 1, time: 0)
            screen.show(["width": .int(23)])
            screen.frame(size, scale: 1, time: 1)
            screen.show(["width": .int(140)])
            screen.frame(size, scale: 1, time: 2)
        }
        XCTAssertEqual(widths, [23, 22, 60])
    }

    func testAnUnboundedIndentIsRecheckedAtTheWidthLimit() throws {
        let label = "Text(\" \").firstLineIndent(60)"
        let screen = try open(label)
        let engine = LayoutEngine(measurer: screen.type)
        for source in [label, "ZStack { \(label) }"] {
            let runtime = LoomRuntime(document: try LoomCompiler.compile(source))
            let natural = engine.size(runtime.root, CGSize(width: CGFloat.infinity, height: 100))
            let constrained = engine.size(runtime.root, CGSize(width: natural.width, height: 100))
            XCTAssertEqual(natural.width, 60, source)
            XCTAssertEqual(constrained.width, 59, source)
        }
    }

    func testAFirstLineIndentMovesOnlyTheFirstLine() throws {
        let screen = try open("""
        VStack {
            for side in ["start", "center", "end"] {
                Text(spans: [["image": side + "1", "text": "*"], ["text": "\\n"], ["image": side + "2", "text": "*"]])
                    .firstLineIndent(40).textAlign(side).fillWidth()
            }
            HStack { Text(spans: [["image": "fit", "text": "*"]]).firstLineIndent(40); Text(spans: [["image": "next", "text": "*"]]); Spacer() }.spacing(0)
        }
        """)
        var pictures: [String: CGRect] = [:]
        screen.draw { name, canvas, rect in pictures[name] = canvas.t.bounds(rect); return true }
        let shot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: shot) }
        XCTAssertTrue(try Desktop.run(screen, Options(["indent.loom", "--shot", shot.path])))
        XCTAssertEqual(try XCTUnwrap(pictures["start1"]).minX, 40)
        XCTAssertEqual(try XCTUnwrap(pictures["start2"]).minX, 0)
        XCTAssertEqual(try XCTUnwrap(pictures["center1"]).midX, 20 + size.width / 2, accuracy: 0.5)
        XCTAssertEqual(try XCTUnwrap(pictures["center2"]).midX, size.width / 2, accuracy: 0.5)
        XCTAssertEqual(try XCTUnwrap(pictures["end1"]).maxX, size.width, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(pictures["fit"]).minX, 40)
        XCTAssertEqual(try XCTUnwrap(pictures["next"]).minX, try XCTUnwrap(pictures["fit"]).maxX, accuracy: 1)
    }
}
