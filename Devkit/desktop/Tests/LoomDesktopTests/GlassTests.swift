@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class GlassTests: XCTestCase {
    private var time = 0.0
    private var programs: [[UInt8]] = []

    override func setUp() {
        time = 0
        programs = []
        GlassSetting.requested = .gpui
        GlassSetting.supported = { true }
        GlassClock.override = { [unowned self] in time }
    }

    override func tearDown() {
        GlassSetting.requested = nil
        GlassSetting.supported = { true }
        GlassClock.override = nil
    }

    private func screen(_ source: String, size: CGSize = CGSize(width: 400, height: 300)) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        screen.painter.glass.keyWindow = { true }
        screen.painter.glass.send = { [unowned self] in
            programs.append($0)
            return true
        }
        screen.painter.glassLabels.rasterize = { text, scale, at, _ in
            let width = text.count * 7
            return GlassLabel(x: Int(Double(at.x) * scale), y: Int(Double(at.y) * scale) - 10, width: width, height: 12, advance: Double(width) / scale,
                              coverage: [UInt8](repeating: 255, count: width * 12))
        }
        draw(screen, size)
        return screen
    }

    private func draw(_ screen: Screen, _ size: CGSize = CGSize(width: 400, height: 300)) {
        screen.frame(size, scale: 1, time: time)
    }

    private func bounds(_ program: [UInt8]) -> CGRect {
        func float(_ at: Int) -> Double {
            Double(Float(bitPattern: (0..<4).reduce(UInt32(0)) { $0 | UInt32(program[at + $1]) << UInt32($1 * 8) }))
        }
        return CGRect(x: float(4), y: float(8), width: float(12), height: float(16))
    }

    private func word(_ program: [UInt8], _ at: Int) -> UInt32 {
        (0..<4).reduce(UInt32(0)) { $0 | UInt32(program[at + $1]) << UInt32($1 * 8) }
    }

    private func box(_ x: Int, _ y: Int, _ w: Int = 60, _ h: Int = 40, _ modifier: String = ".glass(radius: 10)") -> String {
        "ZStack {}.frame(width: \(w), height: \(h))\(modifier).offset(x: \(x), y: \(y))"
    }

    private func page(_ body: String) -> String {
        "ZStack(alignment: .topLeading) {\n\(body)\n}.frame(width: 400, height: 300)"
    }

    func testGlassOptionAndSettingChooseTheBackend() throws {
        XCTAssertEqual(try Options(["screen.loom", "--glass", "flat"]).glass, .flat)
        XCTAssertNil(try Options(["screen.loom"]).glass)
        XCTAssertThrowsError(try Options(["screen.loom", "--glass", "metal"]))
        GlassSetting.requested = .flat
        XCTAssertEqual(GlassSetting.active, .flat)
        XCTAssertEqual(GlassSetting.summary, "glass: flat")
        GlassSetting.requested = .gpui
        GlassSetting.supported = { false }
        XCTAssertEqual(GlassSetting.active, .flat)
        XCTAssertEqual(GlassSetting.summary, "glass: flat, this renderer has no effects for gpui")
    }

    func testMouseStepsKeepTheButtonBetweenThem() throws {
        let options = try Options(["screen.loom", "--mouse-down", "1,2", "--mouse-drag", "3,4", "--mouse-up", "5,6"])
        let kinds = options.steps.compactMap { step -> UInt32? in
            if case let .mouse(kind, _, _) = step { return kind }
            return nil
        }
        XCTAssertEqual(kinds, [1, 3, 2])
    }

    func testModifiersBecomeTheLook() throws {
        let palette = try Palette(file: nil, name: "Day")
        func look(_ modifier: String) throws -> GlassLook? {
            let screen = try screen("Rect().frame(width: 40, height: 40)\(modifier)")
            return GlassLook.of(screen.hit(CGPoint(x: 200, y: 150)) { $0.kind == .rect }!.element, palette, keyWindow: true, pressed: true)
        }
        let plain = try XCTUnwrap(look(".glass()"))
        XCTAssertEqual([plain.radius, plain.dark ? 1 : 0, plain.clear ? 1 : 0, plain.interacting ? 1 : 0], [16, 0, 0, 0])
        XCTAssertNil(plain.tint)
        let full = try XCTUnwrap(look(#".glass(radius: 7, style: "clear", appearance: "dark", tint: [1, 0, 0, 1], tintAlpha: 0.5, clip: true, interactive: true)"#))
        XCTAssertEqual(full.radius, 7)
        XCTAssertTrue(full.dark && full.clear && full.clip && full.interacting)
        XCTAssertEqual(full.tint, [1, 0, 0, 0.5])
        XCTAssertNil(try look(""))
    }

    func testGlassPaintsInDocumentOrderAndAGroupIsOneProgramAtItsContainer() throws {
        _ = try screen(page("""
        \(box(10, 10))
        ZStack(alignment: .topLeading) {
            \(box(150, 100))
            \(box(215, 100))
        }.frame(width: 400, height: 300).glassGroup(spacing: 12)
        \(box(20, 240))
        """))
        XCTAssertEqual(programs.count, 3)
        let areas = programs.map(bounds)
        XCTAssertLessThan(areas[0].midY, 100)
        XCTAssertTrue(areas[1].contains(CGPoint(x: 180, y: 120)) && areas[1].contains(CGPoint(x: 245, y: 120)))
        XCTAssertGreaterThan(areas[2].midY, 200)
        XCTAssertTrue(programs.allSatisfy { word($0, 0) == GlassProgram.magic })
    }

    private func passes(spacing: Int, _ body: String) throws -> [CGRect] {
        programs = []
        _ = try screen("""
        ZStack(alignment: .topLeading) {
            \(body)
        }.frame(width: 400, height: 300).glassGroup(spacing: \(spacing))
        """)
        return programs.map(bounds)
    }

    func testGlassOnGlassInAGroupWithoutSpacingStaysAboveItInItsOwnPass() throws {
        let pile = """
        \(box(10, 10, 150, 100))
        \(box(130, 90))
        \(box(240, 190, 150, 100))
        """
        XCTAssertEqual(try passes(spacing: 4, pile).count, 1)
        let areas = try passes(spacing: 0, pile)
        XCTAssertEqual(areas.count, 2)
        XCTAssertTrue(areas[0].contains(CGPoint(x: 30, y: 30)) && areas[0].contains(CGPoint(x: 370, y: 270)))
        XCTAssertTrue(areas[1].contains(CGPoint(x: 160, y: 110)))
        XCTAssertFalse(areas[1].contains(CGPoint(x: 30, y: 30)) || areas[1].contains(CGPoint(x: 370, y: 270)))
    }

    func testAPassWithoutSpacingHoldsOnlyClearGlassOfOneLook() throws {
        XCTAssertEqual(try passes(spacing: 0, box(20, 20) + "\n" + box(200, 20)).count, 1)
        XCTAssertEqual(try passes(spacing: 0, box(20, 20) + "\n" + box(200, 20, 60, 40, ".glass(radius: 10, tint: [1, 0, 0, 1])")).count, 2)
        XCTAssertEqual(try passes(spacing: 0, box(20, 20) + "\n" + box(200, 20, 120, 90)).count, 2)
        let rect = "Rect().fill(\"#FF0000\").frame(width: 100, height: 60).offset(x: 180, y: 10)"
        XCTAssertEqual(try passes(spacing: 0, [box(20, 20), rect, box(200, 20)].joined(separator: "\n")).count, 2)
        XCTAssertEqual(try passes(spacing: 0, [box(20, 20), box(200, 20), rect].joined(separator: "\n")).count, 1)
    }

    func testStillGlassIsBuiltOnceAndAsksForNoFrame() throws {
        let screen = try screen(page(box(100, 80, 200, 120)))
        XCTAssertEqual(screen.painter.glass.builds, 1)
        XCTAssertNil(screen.painter.wake)
        time = 1
        draw(screen)
        time = 2
        draw(screen)
        XCTAssertEqual(screen.painter.glass.builds, 1)
        XCTAssertEqual(screen.painter.glass.paints, 3)
        XCTAssertEqual(programs[0], programs[2])
        XCTAssertNil(screen.painter.wake)
    }

    func testScrollingMovesGlassAndRebuildsIt() throws {
        let screen = try screen("""
        ScrollView {
            VStack(spacing: 0) {
                ZStack {}.frame(width: 100, height: 60).glass().margin(top: 100)
                Rect().frame(width: 10, height: 900)
            }
        }.frame(width: 400, height: 300)
        """)
        let before = bounds(programs[0])
        screen.scroll(CGPoint(x: 200, y: 150), dx: 0, dy: -40, precise: true)
        draw(screen)
        XCTAssertEqual(screen.painter.glass.builds, 2)
        XCTAssertEqual(bounds(programs.last!).minY, before.minY - 40, accuracy: 2)
    }

    func testFlatSettingOtherTransformsAndOffscreenDrawNoEffect() throws {
        GlassSetting.requested = .flat
        _ = try screen(page(box(100, 80)))
        XCTAssertTrue(programs.isEmpty)
        GlassSetting.requested = .gpui
        _ = try screen(page(box(100, 80, 60, 40, ".glass().rotation(20)")))
        XCTAssertTrue(programs.isEmpty)
        _ = try screen(page(box(900, 900)))
        XCTAssertTrue(programs.isEmpty)
    }

    func testARendererWithoutEffectsOrARefusedProgramDrawsTheFlatPanel() throws {
        let source = page("""
        \(box(10, 10))
        ZStack(alignment: .topLeading) {
            \(box(150, 100))
            \(box(215, 100))
        }.frame(width: 400, height: 300).glassGroup(spacing: 12)
        """)
        var effects = false
        GlassSetting.supported = { effects }
        let screen = try screen(source)
        XCTAssertTrue(programs.isEmpty)
        XCTAssertEqual(screen.painter.flatPanels, 3)
        effects = true
        draw(screen)
        XCTAssertEqual(programs.count, 2)
        XCTAssertEqual(screen.painter.flatPanels, 0)
        screen.painter.glass.send = { _ in false }
        draw(screen)
        XCTAssertEqual(screen.painter.flatPanels, 3)
    }

    func testAChangedAnswerFromTheRendererLaysTheSegmentsOutAgain() throws {
        var effects = true
        GlassSetting.supported = { effects }
        let screen = try screen("""
        VStack { Segments(titles: ["One", "Two"], selected: 0, glassSize: "xl") }.frame(width: 400, height: 50)
        """, size: CGSize(width: 400, height: 50))
        let size = CGSize(width: 400, height: 50)
        func width() throws -> CGFloat { try XCTUnwrap(screen.hit(CGPoint(x: 200, y: 25)) { $0.kind == .segments }?.element).frame.width }
        let glass = try width()
        effects = false
        draw(screen, size)
        let flat = try width()
        XCTAssertNotEqual(glass, flat)
        effects = true
        draw(screen, size)
        XCTAssertEqual(try width(), glass)
    }

    func testInteractiveGlassWithAPressScaleOnlySwells() throws {
        let plain = try screen(page(box(100, 80, 100, 50, ".glass(interactive: true)")))
        let scaled = try screen(page(box(100, 80, 100, 50, ".glass(interactive: true).pressScale(0.5).onTap { emit(\"tap\") }")))
        var widths: [[CGFloat]] = []
        for screen in [plain, scaled] {
            time = 0
            programs = []
            screen.down(CGPoint(x: 150, y: 105), button: 0, clicks: 1, modifiers: 0)
            widths.append([0.05, 0.15, 0.4, 2].map {
                time = $0
                draw(screen)
                return bounds(programs.last!).width
            })
            XCTAssertNil(screen.painter.presses.target)
        }
        XCTAssertEqual(widths[0], widths[1])
    }

    func testAPressScaledViewScalesItsGlassAndKeepsIt() throws {
        let screen = try screen(page(box(100, 80, 100, 50, ".glass().pressScale(0.5).onTap { emit(\"tap\") }")))
        let rest = bounds(programs[0])
        screen.down(CGPoint(x: 150, y: 105), button: 0, clicks: 1, modifiers: 0)
        time = 1
        draw(screen)
        XCTAssertEqual(screen.painter.flatPanels, 0)
        XCTAssertLessThan(bounds(programs.last!).width, rest.width)
        XCTAssertEqual(bounds(programs.last!).midX, rest.midX, accuracy: 2)
    }

    func testAPressWhoseReleaseIsLostLetsGoOfTheGlassControls() throws {
        let (screen, taps, centres) = try segments()
        let size = CGSize(width: 400, height: 50)
        for lost in 0..<2 {
            screen.down(CGPoint(x: centres[1], y: 18), button: 0, clicks: 1, modifiers: 0)
            screen.move(CGPoint(x: centres[2], y: 18), held: true)
            if lost == 0 {
                screen.move(CGPoint(x: centres[2], y: 18), held: false)
            } else {
                screen.down(CGPoint(x: 5, y: 45), button: 0, clicks: 1, modifiers: 0)
            }
            XCTAssertNil(screen.segmenting)
            screen.up(CGPoint(x: centres[2], y: 18), button: 0, clicks: 1, modifiers: 0)
            time += 5
            draw(screen, size)
            draw(screen, size)
            XCTAssertNil(screen.painter.wake)
        }
        XCTAssertEqual(taps(), [])
    }

    func testAnotherButtonDoesNotReleaseAGlassSegment() throws {
        let (screen, taps, centres) = try segments()
        screen.down(CGPoint(x: centres[1], y: 18), button: 0, clicks: 1, modifiers: 0)
        screen.up(CGPoint(x: centres[1], y: 18), button: 1, clicks: 1, modifiers: 0)
        XCTAssertEqual(taps(), [])
        screen.up(CGPoint(x: centres[1], y: 18), button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(taps(), ["1"])
    }

    func testPathGlassKeepsAFlatPanelAloneAndInAGroup() throws {
        let path = "M30 0 L60 60 L0 60 Z"
        let source = page("""
        Rect("\(path)").frame(width: 60, height: 60).glass().offset(x: 20, y: 20)
        ZStack(alignment: .topLeading) {
            Rect("\(path)").frame(width: 60, height: 60).glass().offset(x: 150, y: 100)
            \(box(208, 120))
        }.frame(width: 400, height: 300).glassGroup(spacing: 10)
        """)
        var effects = false
        GlassSetting.supported = { effects }
        let screen = try screen(source)
        XCTAssertEqual(screen.painter.flatPanels, 3)
        effects = true
        draw(screen)
        XCTAssertEqual(screen.painter.flatPanels, 0)
        screen.painter.glass.send = { _ in false }
        draw(screen)
        XCTAssertEqual(screen.painter.flatPanels, 3)
    }

    func testHoveringGlassSegmentsReachesTheControlAndThenRests() throws {
        let (screen, taps, centres) = try segments()
        let size = CGSize(width: 400, height: 50)
        let element = try XCTUnwrap(screen.hit(CGPoint(x: 200, y: 18)) { $0.kind == .segments }?.element)
        let control = try XCTUnwrap(screen.painter.glassControl(element))
        screen.move(CGPoint(x: centres[2], y: 18), held: false)
        XCTAssertFalse(control.hover(control.origin.applying(.init(translationX: control.model.layout.pillFrames[2].midX, y: 10))))
        screen.move(CGPoint(x: 5, y: 45), held: false)
        XCTAssertTrue(control.hover(control.origin.applying(.init(translationX: control.model.layout.pillFrames[0].midX, y: 10))))
        screen.move(CGPoint(x: 5, y: 45), held: false)
        time = 5
        draw(screen, size)
        draw(screen, size)
        XCTAssertNil(screen.painter.wake)
        XCTAssertEqual(taps(), [])
    }

    func testAScreenReaderPressPicksAGlassSegment() throws {
        let (screen, taps, _) = try segments()
        let element = try XCTUnwrap(screen.hit(CGPoint(x: 200, y: 18)) { $0.kind == .segments }?.element)
        let node = try XCTUnwrap(screen.accessNodes().first { $0.role == .radioButton && $0.label == "Three" })
        XCTAssertEqual(node.element === element, true)
        screen.perform(node, .press, value: .nan, text: "")
        XCTAssertEqual(taps(), ["2"])
    }

    func testPathAndPathGroupsBecomePrograms() throws {
        let path = "M30 0 L60 60 L0 60 Z"
        _ = try screen(page("Rect(\"\(path)\").frame(width: 60, height: 60).glass().offset(x: 50, y: 50)"))
        _ = try screen(page("""
        ZStack(alignment: .topLeading) {
            Rect("\(path)").frame(width: 60, height: 60).glass().offset(x: 50, y: 50)
            \(box(108, 70))
        }.frame(width: 400, height: 300).glassGroup(spacing: 10)
        """))
        XCTAssertEqual(programs.count, 2)
        XCTAssertGreaterThan(programs[1].count, programs[0].count)
    }

    private func grouped(_ content: String) throws -> [CGRect] {
        programs = []
        _ = try screen(page("""
        ZStack(alignment: .topLeading) {
            \(box(150, 100))
            \(content)
        }.frame(width: 400, height: 300).glassGroup(spacing: 12)
        """))
        return programs.map(bounds)
    }

    func testGlassInsideAChangedViewStaysOutOfTheGroup() throws {
        let holder = "ZStack(alignment: .topLeading) { \(box(215, 100)) }.frame(width: 400, height: 300)"
        XCTAssertEqual(try grouped(holder).count, 1)
        XCTAssertEqual(try grouped(holder + ".offset(x: 2)").count, 1)
        for change in ["clip()", "opacity(0.5)", "border(\"#FF0000\", width: 1)", "background(\"#FF0000\")", "hoverColor(\"#FF0000\")", "shadow(4)"] {
            XCTAssertEqual(try grouped("\(holder).\(change)").count, 2, change)
        }
        XCTAssertEqual(try grouped("ScrollView { \(box(215, 100)) }.frame(width: 400, height: 300)").count, 2)
    }

    func testChangedGlassStaysOutOfTheGroup() throws {
        XCTAssertEqual(try grouped(box(215, 100)).count, 1)
        for glass in [".glass(radius: 10, clip: true)", ".glass(radius: 10).border(\"#FF0000\", width: 1)", ".glass(radius: 10).shadow(4)", ".glass(radius: 10).pressColor(\"#FF0000\")"] {
            XCTAssertEqual(try grouped(box(215, 100, 60, 40, glass)).count, 2, glass)
        }
    }

    func testGlassOnAnInteractiveGlassIsDrawnAboveIt() throws {
        func card(_ glass: String) -> String {
            "ZStack(alignment: .topLeading) { \(box(10, 10, 30, 20)) }.frame(width: 100, height: 80)\(glass).offset(x: 215, y: 100)"
        }
        XCTAssertEqual(try grouped(card(".glass(radius: 10)")).count, 1)
        let areas = try grouped(card(".glass(radius: 10, interactive: true)"))
        XCTAssertEqual(areas.count, 2)
        XCTAssertTrue(areas[0].contains(CGPoint(x: 180, y: 120)))
        XCTAssertLessThan(try XCTUnwrap(areas.last).width, areas[0].width)
    }

    func testCoverageFillsTheInsideOfAnOutline() throws {
        let square: [[(x: Double, y: Double)]] = [[(1, 1), (3, 1), (3, 3), (1, 3)]]
        let coverage = try XCTUnwrap(GlassPath.coverage(square, rect: CGRect(x: 0, y: 0, width: 4, height: 4), scale: 1, width: 4, height: 4))
        XCTAssertEqual(coverage, [0, 0, 0, 0, 0, 255, 255, 0, 0, 255, 255, 0, 0, 0, 0, 0])
    }

    func testInteractivePressSwellsThenSettles() throws {
        let screen = try screen(page(box(100, 80, 100, 50, ".glass(interactive: true)")))
        let rest = bounds(programs[0])
        screen.down(CGPoint(x: 150, y: 105), button: 0, clicks: 1, modifiers: 0)
        time = 0.1
        draw(screen)
        XCTAssertNotNil(screen.painter.wake)
        XCTAssertGreaterThanOrEqual(bounds(programs.last!).width, rest.width)
        XCTAssertNotEqual(programs.last!, programs[0])
        time = 3
        draw(screen)
        XCTAssertNil(screen.painter.wake)
        screen.up(CGPoint(x: 150, y: 105), button: 0, clicks: 1, modifiers: 0)
        time = 3.05
        draw(screen)
        XCTAssertNotNil(screen.painter.wake)
        time = 8
        draw(screen)
        draw(screen)
        XCTAssertNil(screen.painter.wake)
        XCTAssertTrue(screen.painter.swells.isEmpty)
        XCTAssertEqual(bounds(programs.last!), rest)
    }

    private func paint(_ screen: Screen, at next: Double, _ size: CGSize = CGSize(width: 400, height: 300)) -> [CGRect] {
        time = next
        programs = []
        draw(screen, size)
        return programs.map(bounds)
    }

    private func animating(_ grouped: Bool) throws -> [CGRect] {
        time = 0
        let screen = try screen("""
        state on = false
        ZStack(alignment: .topLeading) {
            ZStack {}.frame(width: on ? 160 : 60, height: 40).glass(radius: 10).offset(x: on ? 100 : 20, y: 40).animation(duration: 1, curve: "linear")
        }.frame(width: 400, height: 300)\(grouped ? ".glassGroup(spacing: 4)" : "")
        """)
        let start = paint(screen, at: 1)
        screen.runtime.set("on", .bool(true))
        _ = paint(screen, at: 2)
        let middle = paint(screen, at: 2.5), end = paint(screen, at: 4)
        XCTAssertEqual([start.count, middle.count, end.count], [1, 1, 1])
        return [start[0], middle[0], end[0]]
    }

    private func still(_ width: Int, _ x: Int) throws -> CGRect {
        time = 0
        let screen = try screen(page("ZStack {}.frame(width: \(width), height: 40).glass(radius: 10).offset(x: \(x), y: 40)"))
        return paint(screen, at: 1)[0]
    }

    func testAnAnimatedFrameMovesItsGlass() throws {
        let frames = try animating(false)
        XCTAssertEqual(frames, [try still(60, 20), try still(110, 60), try still(160, 100)])
    }

    func testAGroupMemberAnimatesAsTheDrawingDoes() throws {
        XCTAssertEqual(try animating(true), try animating(false))
    }

    func testAFadingGroupMemberLeavesTheGroupUntilItIsOpaque() throws {
        let screen = try screen("""
        state on = false
        ZStack(alignment: .topLeading) {
            \(box(20, 20))
            ZStack {}.frame(width: 60, height: 40).glass(radius: 10).opacity(on ? 0.2 : 1).offset(x: 90, y: 20).animation(duration: 1, curve: "linear")
        }.frame(width: 400, height: 300).glassGroup(spacing: 4)
        """)
        XCTAssertEqual(paint(screen, at: 1).count, 1)
        screen.runtime.set("on", .bool(true))
        _ = paint(screen, at: 2)
        XCTAssertEqual(paint(screen, at: 2.5).count, 2)
    }

    private func swipeList(_ grouped: Bool) throws -> (Screen, CGRect, CGRect) {
        time = 0
        let screen = try screen("""
        VStack(spacing: 0) {
            ZStack {
                ZStack {}.frame(width: 80, height: 30).glass(radius: 8)
            }.frame(width: 400, height: 50)\(grouped ? ".glassGroup(spacing: 4)" : "").id("row").reveal(trailing: [["id": "pin", "title": "Pin"]]) { emit("swipe", action) }
            Spacer()
        }
        """)
        screen.clock.uptime = { [unowned self] in time }
        let rest = paint(screen, at: 1)
        XCTAssertEqual(rest.count, 1)
        for step in 1...10 {
            time = 1 + Double(step) * 0.05
            _ = screen.scroll(CGPoint(x: 200, y: 25), dx: -6, dy: 0, precise: true)
        }
        let swiped = paint(screen, at: 1.6)
        XCTAssertEqual(swiped.count, 1)
        return (screen, rest[0], try XCTUnwrap(swiped.first))
    }

    func testGlassInASwipedRowFollowsTheSwipe() throws {
        let lift = Screen.reportsLift
        Screen.reportsLift = true
        defer { Screen.reportsLift = lift }
        let (_, rest, swiped) = try swipeList(false)
        XCTAssertLessThan(swiped.minX, rest.minX - 20)
        XCTAssertEqual(swiped.minY, rest.minY)
        let grouped = try swipeList(true)
        XCTAssertEqual([grouped.1, grouped.2], [rest, swiped])
    }

    private func reorderList(_ grouped: Bool, _ content: String = "ZStack {}.frame(width: 80, height: 30).glass(radius: 8)", hold: Bool = false) throws -> Screen {
        time = 0
        let screen = try screen("""
        state rows = ["a", "b", "c"]
        state tab = 0
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                for row in rows key row {
                    ZStack { \(content) }.frame(width: 400, height: 50).id(row)
                }.onMove\(hold ? "(hold: true)" : "") { emit("move", from, to) }
            }.frame(width: 400, height: 150).clip()\(grouped ? ".glassGroup(spacing: 4)" : "")
            Spacer()
        }.frame(width: 400, height: 300)
        """)
        screen.clock.uptime = { [unowned self] in time }
        draw(screen)
        return screen
    }

    func testGlassInALiftedRowIsDrawnLastWhereTheRowIs() throws {
        for grouped in [false, true] {
            let screen = try reorderList(grouped)
            let rest = paint(screen, at: 1)
            screen.down(CGPoint(x: 30, y: 75), button: 0, clicks: 1, modifiers: 0)
            screen.move(CGPoint(x: 30, y: 180), held: true)
            XCTAssertEqual(screen.reorder?.drag.phase, .dragging)
            let lifted = paint(screen, at: 2)
            if !grouped { XCTAssertEqual(try XCTUnwrap(lifted.last).minY, rest[1].minY + 105, accuracy: 1) }
            XCTAssertEqual(try XCTUnwrap(lifted.last).midY, 180, accuracy: 3, "grouped \(grouped)")
            XCTAssertEqual(lifted.count, grouped ? 2 : 3)
        }
    }

    func testARowThatLiftsOrSwipesTakesOverTheGlassPress() throws {
        let interactive = "ZStack {}.frame(width: 80, height: 30).glass(radius: 8, interactive: true)"
        let screen = try reorderList(false, interactive)
        screen.down(CGPoint(x: 200, y: 25), button: 0, clicks: 1, modifiers: 0)
        let held = try XCTUnwrap(screen.painter.swells.values.first)
        XCTAssertTrue(held.press.pressed)
        screen.move(CGPoint(x: 200, y: 120), held: true)
        XCTAssertEqual(screen.reorder?.drag.phase, .dragging)
        XCTAssertFalse(held.press.pressed)

        let lift = Screen.reportsLift
        Screen.reportsLift = true
        defer { Screen.reportsLift = lift }
        let (swiping, _, _) = try swipeList(false)
        _ = swiping.lift()
        let (other, row) = try segmentRow(".reveal(trailing: [[\"id\": \"pin\", \"title\": \"Pin\"]]) { emit(\"swipe\", action) }")
        other.down(CGPoint(x: row[0], y: 25), button: 0, clicks: 1, modifiers: 0)
        other.move(CGPoint(x: row[1], y: 25), held: true)
        for step in 1...10 {
            time = 1 + Double(step) * 0.05
            _ = other.scroll(CGPoint(x: 200, y: 45), dx: -6, dy: 0, precise: true)
        }
        other.up(CGPoint(x: row[1], y: 25), button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(picked, [])
    }

    private var picked: [String] = []

    private func segmentRow(_ modifier: String) throws -> (Screen, [CGFloat]) {
        time = 0
        picked = []
        let screen = try screen("""
        state pick = 0
        VStack(spacing: 0) {
            ZStack {
                Segments(titles: ["One", "Two"], binding: $pick, glassSize: "xl").onTap { emit("pick", pick) }
            }.frame(width: 400, height: 50).id("row")\(modifier)
            Spacer()
        }
        """)
        screen.clock.uptime = { [unowned self] in time }
        screen.emitted = { [unowned self] name, _ in
            picked.append(name)
            return true
        }
        draw(screen)
        let element = try XCTUnwrap(screen.hit(CGPoint(x: 200, y: 25)) { $0.kind == .segments }?.element)
        let origin = screen.window(element).apply(.zero)
        return (screen, screen.segmentFrames(of: element).map { origin.x + $0.midX })
    }

    func testAHeldGlassSegmentDoesNotLiftItsRow() throws {
        time = 0
        let screen = try reorderList(false, #"Segments(titles: ["One", "Two"], binding: $tab, glassSize: "xl")"#, hold: true)
        screen.down(CGPoint(x: 200, y: 25), button: 0, clicks: 1, modifiers: 0)
        XCTAssertNil(screen.reorder)
        screen.up(CGPoint(x: 200, y: 25), button: 0, clicks: 1, modifiers: 0)
        XCTAssertNil(screen.reorder)
    }

    func testGlassBehindChangingTextIsNotRebuilt() throws {
        let screen = try screen("""
        state n = 128
        ZStack { Text("\\(n)").counter().frame(width: 100, height: 40).glass(radius: 10) }
        """)
        _ = paint(screen, at: 1)
        let builds = screen.painter.glass.builds
        screen.runtime.set("n", .int(129))
        XCTAssertEqual(paint(screen, at: 2).count, 1)
        XCTAssertEqual(paint(screen, at: 2.2).count, 1)
        XCTAssertGreaterThan(screen.painter.contentSteps, 0)
        XCTAssertEqual(screen.painter.glass.builds, builds)
    }

    private func segments() throws -> (Screen, () -> [String], [CGFloat]) {
        let screen = try screen("""
        state tab = 0
        VStack {
            Segments(titles: ["One", "Two", "Three"], binding: $tab, glassSize: "xl").onTap { emit("tap", tab) }
            Rect().frame(width: 10, height: 10).onTap { tab = 2 }
        }.frame(width: 400, height: 50)
        """, size: CGSize(width: 400, height: 50))
        var seen: [String] = []
        screen.emitted = { _, args in
            seen.append(args.map(\.text).joined())
            return true
        }
        let element = try XCTUnwrap(screen.hit(CGPoint(x: 200, y: 18)) { $0.kind == .segments }?.element)
        let control = try XCTUnwrap(screen.painter.glassControl(element))
        let left = screen.window(element).apply(control.origin).x
        return (screen, { seen }, control.model.layout.pillFrames.map { left + $0.midX })
    }

    func testGlassSegmentsPickOnReleaseAndFollowADrag() throws {
        let (screen, taps, centres) = try segments()
        screen.down(CGPoint(x: centres[1], y: 18), button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(taps(), [])
        screen.up(CGPoint(x: centres[1], y: 18), button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(taps(), ["1"])
        time = 2
        draw(screen, CGSize(width: 400, height: 50))
        screen.down(CGPoint(x: centres[1], y: 18), button: 0, clicks: 1, modifiers: 0)
        for step in 1...6 {
            time += 0.05
            screen.move(CGPoint(x: centres[1] + (centres[2] - centres[1]) * CGFloat(step) / 6, y: 18), held: true)
            draw(screen, CGSize(width: 400, height: 50))
        }
        XCTAssertNotNil(screen.painter.wake)
        screen.up(CGPoint(x: centres[2], y: 18), button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(taps(), ["1", "2"])
        time = 10
        draw(screen, CGSize(width: 400, height: 50))
        draw(screen, CGSize(width: 400, height: 50))
        XCTAssertNil(screen.painter.wake)
        let builds = screen.painter.glass.builds
        time = 11
        draw(screen, CGSize(width: 400, height: 50))
        XCTAssertEqual(screen.painter.glass.builds, builds)
    }

    func testABindingChangeMovesTheGlassSelection() throws {
        let (screen, _, _) = try segments()
        time = 1
        screen.change(0) { $0.set("tab", .int(2)) }
        draw(screen, CGSize(width: 400, height: 50))
        XCTAssertNotNil(screen.painter.wake)
        let element = try XCTUnwrap(screen.hit(CGPoint(x: 200, y: 18)) { $0.kind == .segments }?.element)
        XCTAssertEqual(screen.painter.glassControl(element)?.model.selected, 2)
    }

    func testGlassSegmentsShowTheSegmentTheDocumentPicksOnRelease() throws {
        try pickThird(action: "tab = newValue == 2 ? 1 : newValue", times: 2, shows: 1)
    }

    func testGlassSegmentsGoBackWhenTheDocumentRefusesAPick() throws {
        try pickThird(action: "tab = newValue == 2 ? tab : newValue", times: 1, shows: 0)
    }

    func testGlassSegmentsShowASelectionMadeWhileThePointerIsDown() throws {
        let (screen, _, _) = try segments()
        let size = CGSize(width: 400, height: 50)
        let element = try XCTUnwrap(screen.hit(CGPoint(x: 200, y: 18)) { $0.kind == .segments }?.element)
        let control = try XCTUnwrap(screen.painter.glassControl(element))
        control.press(CGPoint(x: control.origin.x + control.model.layout.pillFrames[1].midX, y: 18))
        time = 1
        screen.change(0) { $0.set("tab", .int(2)) }
        draw(screen, size)
        control.cancel()
        for moment in [1.1, 3] {
            time = moment
            draw(screen, size)
        }
        XCTAssertEqual(control.model.state(at: time).rect, control.model.layout.pillFrames[2])
    }

    private func pickThird(action: String, times: Int, shows expected: Int) throws {
        let size = CGSize(width: 400, height: 50)
        let screen = try screen("""
        state tab = 0
        Segments(titles: ["One", "Two", "Three"], selected: tab, glassSize: "xl").onChange { \(action) }.frame(width: 400, height: 50)
        """, size: size)
        let element = try XCTUnwrap(screen.hit(CGPoint(x: 200, y: 25)) { $0.kind == .segments }?.element)
        let control = try XCTUnwrap(screen.painter.glassControl(element))
        let third = CGPoint(x: screen.window(element).apply(control.origin).x + control.model.layout.pillFrames[2].midX, y: 25)
        for pick in 1...times {
            screen.down(third, button: 0, clicks: 1, modifiers: 0)
            time += 1
            draw(screen, size)
            screen.up(third, button: 0, clicks: 1, modifiers: 0)
            for pause in [0.01, 2] {
                time += pause
                draw(screen, size)
            }
            XCTAssertEqual(screen.runtime.value(of: "tab")?.asInt, expected, "pick \(pick)")
            XCTAssertEqual(control.model.selected, expected, "pick \(pick)")
            XCTAssertEqual(control.model.state(at: time).rect, control.model.layout.pillFrames[expected], "pick \(pick)")
        }
    }

    func testToggleLiftsALensWhileHeldAndDragSwitchesIt() throws {
        let screen = try screen("""
        state on = false
        Toggle(isOn: $on).frame(width: 44, height: 24).onTap { emit("tap", on) }
        """, size: CGSize(width: 44, height: 24))
        let size = CGSize(width: 44, height: 24)
        XCTAssertTrue(programs.isEmpty)
        screen.down(CGPoint(x: 10, y: 12), button: 0, clicks: 1, modifiers: 0)
        time = 0.3
        draw(screen, size)
        XCTAssertEqual(programs.count, 1)
        screen.move(CGPoint(x: 30, y: 12), held: true)
        screen.up(CGPoint(x: 30, y: 12), button: 0, clicks: 1, modifiers: 0)
        time = 5
        draw(screen, size)
        draw(screen, size)
        XCTAssertNil(screen.painter.wake)
        XCTAssertTrue(screen.painter.lenses.isEmpty)
        var seen = ""
        screen.emitted = {
            seen = $1.map(\.text).joined()
            return true
        }
        screen.down(CGPoint(x: 30, y: 12), button: 0, clicks: 1, modifiers: 0)
        screen.up(CGPoint(x: 30, y: 12), button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(seen, "false")
    }

    func testAHeldStepSliderMovesItsLensWithThePointer() throws {
        let size = CGSize(width: 400, height: 70)
        let screen = try screen("""
        state step = 0
        StepSlider(value: step, steps: ["1h", "1d", "1w", "Never"]).padding(h: 14, v: 12).fillWidth().onChange { step = newValue }
        """, size: size)
        func lens() throws -> CGRect { bounds(try XCTUnwrap(programs.last)) }
        XCTAssertTrue(programs.isEmpty)
        screen.down(CGPoint(x: 200, y: 47), button: 0, clicks: 1, modifiers: 0)
        time = 0.5
        draw(screen, size)
        XCTAssertEqual(try lens().midX, 200, accuracy: 2)
        XCTAssertGreaterThanOrEqual(try lens().width, LoomStepSliderGeometry.liftedThumbSize.width)
        screen.move(CGPoint(x: 300, y: 47), held: true)
        draw(screen, size)
        XCTAssertEqual(try lens().midX, 300, accuracy: 2)
        screen.up(CGPoint(x: 300, y: 47), button: 0, clicks: 1, modifiers: 0)
        time = 5
        draw(screen, size)
        draw(screen, size)
        XCTAssertTrue(screen.painter.lenses.isEmpty)
    }

    func testAPressAroundADraggedGlassToggleEnds() throws {
        let size = CGSize(width: 44, height: 24)
        let screen = try screen("""
        state on = false
        VStack { Toggle(isOn: $on).frame(width: 44, height: 24).onChange { emit("on", newValue) } }.onPress { emit("press", pressed) }
        """, size: size)
        var events: [String] = []
        screen.emitted = { name, args in
            events.append(([name] + args.map(\.text)).joined(separator: " "))
            return true
        }
        screen.down(CGPoint(x: 10, y: 12), button: 0, clicks: 1, modifiers: 0)
        screen.move(CGPoint(x: 30, y: 12), held: true)
        screen.up(CGPoint(x: 30, y: 12), button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(events, ["press true", "press false", "on true"])
    }
}
