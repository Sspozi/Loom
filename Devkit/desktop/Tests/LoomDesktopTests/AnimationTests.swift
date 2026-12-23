@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class AnimationTests: XCTestCase {
    private final class Stage {
        let painter: Painter
        let session: LoomLayoutSession
        var size = CGSize(width: 200, height: 200)

        init(_ source: String) throws {
            let document = try LoomCompiler.compile(source)
            let palette = try Palette(file: nil, name: "Day"), images = try Images(icons: nil, media: nil)
            let type = Typesetter(palette: palette, images: images)
            painter = Painter(type: type, images: images, document: document)
            session = LoomLayoutSession(document: document, measurer: type, visibleRowsOnly: true)
        }

        func find(_ id: String) -> Element? {
            func find(_ e: Element) -> Element? { e.style.id == id ? e : e.children.lazy.compactMap(find).first }
            return find(session.runtime.root)
        }

        @discardableResult
        func draw(_ time: Double, _ changes: [String: Value] = [:]) -> Double? {
            for (name, value) in changes { session.runtime.set(name, value) }
            let root = session.layout(in: size)
            painter.time = time
            return painter.paint(root, size: size, background: Ink(1, 1, 1))
        }

        @discardableResult
        func paint(_ time: Double, _ changes: [String: Value] = [:]) throws -> (look: Shown, wake: Double?) {
            let wake = draw(time, changes)
            return (painter.shown(try XCTUnwrap(find("box"))).look, wake)
        }
    }

    private func box(_ modifiers: String, state: String = "state on = false") throws -> Stage {
        try Stage("\(state)\nZStack(alignment: .topLeading) { Rect().fill(\"#ff0000\").frame(width: 40, height: 40)\(modifiers).id(\"box\") }.fillWidth().fillHeight()")
    }

    func testAnElementAtRestStillMovesAndIsForgottenOnceItIsGone() throws {
        let stage = try box(".offset(x: on ? 100 : 0).animation(\"linear\", duration: 1).hidden(gone)", state: "state on = false\nstate gone = false")
        for time in 0..<4 { XCTAssertNil(stage.draw(Double(time))) }
        XCTAssertNotNil(stage.draw(4, ["on": true]))
        XCTAssertEqual(try stage.paint(4.5).look.turn.x, 50, accuracy: 0.01)
        for time in 6..<9 { XCTAssertNil(stage.draw(Double(time))) }
        XCTAssertEqual(try stage.paint(9).look.turn.x, 100, accuracy: 0.01)
        stage.draw(10, ["gone": true])
        stage.draw(11, ["on": false])
        XCTAssertNil(stage.draw(12, ["gone": false]))
        XCTAssertEqual(try stage.paint(12).look.turn.x, 0, accuracy: 0.01)
    }

    func testPlayedKeyframesRestUntilTheyRestart() throws {
        let stage = try box(".keyframes(opacity: [1, 0, 1], duration: 1, restart: n)", state: "state n = 0")
        XCTAssertNotNil(stage.draw(0))
        XCTAssertEqual(try stage.paint(0.5).look.opacity, 0, accuracy: 0.01)
        for time in 2..<5 { XCTAssertNil(stage.draw(Double(time))) }
        XCTAssertNotNil(stage.draw(5, ["n": 1]))
        XCTAssertEqual(try stage.paint(5.5).look.opacity, 0, accuracy: 0.01)
        XCTAssertNil(stage.draw(7))
    }

    #if !os(Android)
    func testEffectKeyframesClampAndRespectReducedMotion() throws {
        let stage = try box(#".shadow(radius: 3).keyframes(blur: [-10, 300], shadowOpacity: [0, 3], width: [40, -60], duration: 1, curve: "linear").scrub(by: 0.5)"#)
        let sample = try stage.paint(2)
        XCTAssertEqual(sample.look.blur, 100)
        XCTAssertEqual(sample.look.shadowOpacity, 1)
        XCTAssertEqual(sample.look.frame.width, 0)
        XCTAssertNil(sample.wake)
        stage.painter.reducesMotion = true
        let reduced = try stage.paint(3)
        XCTAssertNil(reduced.look.blur)
        XCTAssertNil(reduced.look.shadowOpacity)
        XCTAssertEqual(reduced.look.frame.width, 40)
        XCTAssertNil(try box(".keyframes(shadowOpacity: [0, 1], duration: 1)").paint(2).wake)
    }

    func testMaskKeyframesFollowSizeShiftsAndInversion() throws {
        let stage = try box(#".keyframes(maskWidth: [-10, 40], maskHeight: [10, 30], maskX: [-8, 4], maskY: [2, 10], maskRadius: [1, 23], maskInvert: true, duration: 1, curve: "linear")"#)
        XCTAssertNotNil(try stage.paint(2).wake)
        let mask = try XCTUnwrap(stage.paint(2.5).look.revealMask)
        XCTAssertEqual(mask.rect, CGRect(x: 8, y: 16, width: 20, height: 20))
        XCTAssertEqual(mask.radius, 10)
        XCTAssertTrue(mask.inverted)
        let ended = try stage.paint(3.1)
        XCTAssertNil(ended.look.revealMask)
        XCTAssertNil(ended.wake)
    }

    func testSizeKeyframesKeepTheLeadingEdgeOrExplicitAnchor() throws {
        for (anchor, dx, dy) in [("", 0.0, 0.0), (".anchor(.bottomTrailing)", 20.0, 10.0), (".anchor(.center)", 10.0, 5.0)] {
            let stage = try Stage("ZStack(alignment: .topLeading) { Rect().frame(width: 80, height: 40)" + anchor + #".keyframes(width: [80, 40], height: [40, 20], duration: 1, curve: "linear").id("box") }.fillWidth().fillHeight()"#)
            let first = try stage.paint(2)
            XCTAssertNotNil(first.wake)
            let middle = try stage.paint(2.5).look.frame
            XCTAssertEqual(middle, CGRect(x: first.look.frame.minX + dx, y: first.look.frame.minY + dy, width: 60, height: 30))
            let end = try stage.paint(3.1)
            XCTAssertNil(end.wake)
            XCTAssertEqual(end.look.frame, first.look.frame)
        }
    }

    func testOnlyConicGradientsScheduleAngleKeyframes() throws {
        let frames = ".keyframes(startAngle: [0, 3], duration: 1)"
        let stage = try box(##".gradient(type: "conic", colors: ["#ffffff", "#000000"])"## + frames)
        XCTAssertNotNil(try stage.paint(2).wake)
        XCTAssertNil(try stage.paint(3.1).wake)
        XCTAssertNil(try box(##".gradient(colors: ["#ffffff", "#000000"])"## + frames).paint(2).wake)
        XCTAssertNil(try box(frames).paint(2).wake)
    }
    #endif

    func testPathGeometryInterpolatesCurveControls() throws {
        let stage = try Stage(##"Path("M0 0 C0 20 60 40 80 40").frame(width: 80, height: 40).keyframes(path: ["M0 0 C0 20 60 40 80 40", "M0 0 C20 0 40 20 80 40"], duration: 1, curve: "linear").id("box")"##)
        _ = try stage.paint(2)
        let middle = try XCTUnwrap(stage.paint(2.5).look.pathFrame)
        XCTAssertEqual(middle.content.points, [0, 0, 10, 10, 50, 30, 80, 40])
        XCTAssertNil(try stage.paint(3.1).look.pathFrame)
    }

    func testPathGeometryUpdatesGlassWithoutRefitting() throws {
        let a = try XCTUnwrap(PathFrame("M0 0 H80 V40 Z"))
        let b = try XCTUnwrap(PathFrame("M0 0 H40 V40 Z"))
        let bounds = CGRect(x: 10, y: 20, width: 160, height: 80)
        let original = try XCTUnwrap(GlassPath(a.content, a.node, into: bounds))
        let changed = try XCTUnwrap(GlassPath(a.content, a.node, into: bounds, frame: b))
        XCTAssertEqual(changed.box, CGRect(x: 10, y: 20, width: 80, height: 80))
        XCTAssertNotEqual(GlassKey(numbers: [], text: [], paths: [original]), GlassKey(numbers: [], text: [], paths: [changed]))
    }

    func testPathGeometrySchedulesOnlyDrawableFrames() throws {
        let frames = ##".keyframes(path: ["M0 0 H100", "M0 0 H50"], duration: 1, curve: "linear")"##
        let stage = try Stage(##"Path("M0 0 H100").frame(width: 100, height: 40).border("#ff0000", 2)"## + frames + #".id("box")"#)
        XCTAssertNotNil(try stage.paint(2).wake)
        XCTAssertNil(try stage.paint(3.1).wake)
        XCTAssertNil(try box(frames).paint(2).wake)
        let invalid = try Stage(##"Path("M0 0 H100").keyframes(path: ["M0 0 H100", ""], duration: 1).id("box")"##)
        XCTAssertNil(try invalid.paint(2).wake)
    }

    func testPathStrokeAloneSchedulesFramesAndStops() throws {
        let stage = try Stage(##"Path("M0 0 H100").frame(width: 100, height: 40).border("#ff0000", 2).keyframes(strokeEnd: [0, 1], lineWidth: [2, 6], duration: 1, curve: "linear").id("box")"##)
        XCTAssertNotNil(try stage.paint(2).wake)
        XCTAssertEqual(try stage.paint(2.5).look.border, 4)
        let ended = try stage.paint(3.1)
        XCTAssertNil(ended.wake)
        XCTAssertEqual(ended.look.border, 2)
        XCTAssertNil(try box(".keyframes(strokeEnd: [0, 1], duration: 1)").paint(2).wake)
    }

    func testSingleColorGradientFramesWakeAndReturnToModel() throws {
        let stage = try box(##".gradient(colors: ["#ffffff"]).keyframes(gradientColors: [["#ff0000"], ["#0000ff"]], duration: 1, curve: "linear")"##)
        let first = try stage.paint(2)
        XCTAssertNotNil(first.wake)
        XCTAssertEqual(first.look.gradientColors, [Ink(1, 0, 0), Ink(1, 0, 0)])
        let ended = try stage.paint(3.1)
        XCTAssertNil(ended.wake)
        XCTAssertNil(ended.look.gradientColors)
    }

    func testMismatchedGradientDoesNotScheduleFrames() throws {
        let stage = try box(##".gradient(colors: ["#ffffff", "#000000"]).keyframes(gradientStops: [[0], [1]], duration: 1)"##)
        XCTAssertNil(try stage.paint(2).wake)
    }

    func testOvershootDoesNotReadTheNextColorSegment() throws {
        let stage = try box(##".keyframes(background: ["#ff0000", "#00ff00", "#0000ff"], duration: 1, curve: cubicBezier(0.25, 2, 0.75, 2)).scrub(by: 0.25)"##)
        XCTAssertEqual(try stage.paint(1).look.fill.ink, Ink(0, 1, 0))
    }

    func testColorKeyframesUseSegmentTimesAndReturnToModel() throws {
        let stage = try box(##".keyframes(background: ["#000000", "#00ff00", "#0000ff"], times: [0, 0.25, 1], duration: 2, curve: "linear")"##)
        let first = try stage.paint(2)
        XCTAssertNotNil(first.wake)
        XCTAssertEqual(first.look.fill.ink, Ink(0, 0, 0))
        XCTAssertEqual(try stage.paint(2.5).look.fill.ink, Ink(0, 1, 0))
        let middle = try XCTUnwrap(stage.paint(3.25).look.fill.ink)
        XCTAssertEqual(middle.g, 0.5, accuracy: 0.001)
        XCTAssertEqual(middle.b, 0.5, accuracy: 0.001)
        let ended = try stage.paint(4.1)
        XCTAssertNil(ended.wake)
        XCTAssertEqual(ended.look.fill.ink, Ink(1, 0, 0))
    }

    func testScrubbedForegroundResolvesCurrentPaletteAndHonorsReducedMotion() throws {
        let stage = try box(##".keyframes(color: ["text", "#0000ff"], duration: 1, curve: "linear").scrub(by: progress)"##, state: "state progress = 0")
        let day = try stage.paint(1)
        XCTAssertNil(day.wake)
        XCTAssertEqual(day.look.fill.ink, stage.painter.palette.ink(.token("text")))
        stage.painter.type.palette = try Palette(file: nil, name: "Night")
        let night = try stage.paint(2)
        XCTAssertNotEqual(day.look.fill.ink, night.look.fill.ink)
        XCTAssertEqual(night.look.fill.ink, stage.painter.palette.ink(.token("text")))
        XCTAssertEqual(try stage.paint(3, ["progress": .double(1)]).look.fill.ink, Ink(0, 0, 1))
        stage.painter.reducesMotion = true
        XCTAssertEqual(try stage.paint(4).look.fill.ink, Ink(1, 0, 0))
    }

    func testForegroundFadesWithoutDarkeningAndDividerKeepsItsOwnGeometry() throws {
        let stage = try box(##".keyframes(foreground: ["clear", "#00ff00"], duration: 1, curve: "linear").scrub(by: 0.5)"##)
        let ink = try XCTUnwrap(stage.paint(1).look.fill.ink)
        XCTAssertEqual(ink.g, 1, accuracy: 0.001)
        XCTAssertEqual(ink.a, 0.5, accuracy: 0.001)
        let divider = try Stage(##"Divider().frame(width: 100).keyframes(foreground: ["#ff0000", "#0000ff"], duration: 1, curve: "linear").scrub(by: 0.5).id("box")"##)
        let line = try divider.paint(1).look
        XCTAssertNil(line.fill.ink)
        XCTAssertEqual(line.dividerInk, Ink(0.5, 0, 0.5))
    }

    func testKeyframesShareATimelineAndReleaseTheModel() throws {
        let stage = try box(#".opacity(0.7).keyframes(opacity: [0, 1, 0], x: [0, 20, 40], y: [0, -6, 0], rotation: [0, 90, 0], scale: [1, 2, 1], times: [0, 0.25, 1], duration: 2, curve: "linear")"#)
        let first = try stage.paint(1)
        XCTAssertNotNil(first.wake)
        XCTAssertEqual(first.look.opacity, 0)
        let middle = try stage.paint(1.5).look
        XCTAssertEqual(middle.turn.x, 20, accuracy: 0.001)
        XCTAssertEqual(middle.turn.y, -6, accuracy: 0.001)
        XCTAssertEqual(middle.turn.angle, 90, accuracy: 0.001)
        XCTAssertEqual(middle.turn.sx, 2, accuracy: 0.001)
        XCTAssertEqual(middle.turn.sy, 2, accuracy: 0.001)
        XCTAssertEqual(middle.opacity, 1, accuracy: 0.001)
        let done = try stage.paint(3)
        XCTAssertNil(done.wake)
        XCTAssertEqual(done.look.opacity, 0.7, accuracy: 0.001)
        XCTAssertEqual(done.look.turn.x, 0)
    }

    func testSizeKeyframesGrowFromTheLeadingEdgeOrAroundTheAnchor() throws {
        let edge = try box(#".keyframes(width: [0, 100], height: [40, 20], duration: 2, curve: "linear")"#)
        edge.draw(0)
        XCTAssertEqual(try edge.paint(1).look.frame, CGRect(x: 0, y: 0, width: 50, height: 30))
        XCTAssertEqual(try edge.paint(3).look.frame, CGRect(x: 0, y: 0, width: 40, height: 40))
        let anchored = try box(#".anchor("bottomTrailing").keyframes(width: [0, 100], duration: 2, curve: "linear")"#)
        anchored.draw(0)
        XCTAssertEqual(try anchored.paint(1).look.frame, CGRect(x: -10, y: 0, width: 50, height: 40))
    }

    func testKeyframesRestartAndRespectReducedMotion() throws {
        let stage = try box(#".keyframes(x: [0, 80], duration: 1, autoreverse: true, repeat: true, restart: on, curve: "linear")"#)
        stage.draw(0)
        XCTAssertEqual(try stage.paint(1.25).look.turn.x, 60, accuracy: 0.001)
        XCTAssertEqual(try stage.paint(1.5, ["on": .bool(true)]).look.turn.x, 0)
        XCTAssertEqual(try stage.paint(2).look.turn.x, 40, accuracy: 0.001)
        stage.painter.reducesMotion = true
        let still = try stage.paint(2.1)
        XCTAssertNil(still.wake)
        XCTAssertEqual(still.look.turn.x, 0)
    }

    func testScrubbedKeyframesStayStillAndFollowInput() throws {
        let stage = try box(#".keyframes(scaleX: [1, 3], scaleY: [1, 5], cornerRadius: [0, 20], duration: 2, curve: "linear").scrub(by: progress)"#, state: "state progress = 0.25")
        let first = try stage.paint(10)
        XCTAssertNil(first.wake)
        XCTAssertEqual(first.look.turn.sx, 1.5, accuracy: 0.001)
        XCTAssertEqual(first.look.turn.sy, 2, accuracy: 0.001)
        XCTAssertEqual(first.look.radii.tl, 5, accuracy: 0.001)
        let next = try stage.paint(20, ["progress": .double(0.75)])
        XCTAssertNil(next.wake)
        XCTAssertEqual(next.look.radii.tl, 15, accuracy: 0.001)
        XCTAssertNotNil(stage.painter.animated(try XCTUnwrap(stage.find("box"))))
    }

    func testKeyframesJoinGlobalAndExplicitClocks() throws {
        let global = try box(#".keyframes(x: [0, 100], duration: 2, repeat: true, phase: "global", curve: "linear")"#)
        XCTAssertEqual(try global.paint(10.5).look.turn.x, 25, accuracy: 0.001)
        let late = try box(#".keyframes(x: [0, 100], duration: 2, since: 10, delay: 0.5, curve: "linear")"#)
        XCTAssertEqual(try late.paint(11.5).look.turn.x, 50, accuracy: 0.001)
        XCTAssertNil(try late.paint(13).wake)
    }

    func testSpeedSetsTheClockOfAView() throws {
        let fast = try box(#".keyframes(x: [0, 100], duration: 2, curve: "linear").speed(2)"#)
        fast.draw(10)
        XCTAssertEqual(try fast.paint(10.5).look.turn.x, 50, accuracy: 0.001)
        XCTAssertNil(try fast.paint(11.1).wake)
        let started = try box(#".keyframes(x: [0, 100], duration: 2, since: 10, curve: "linear").speed(0.5)"#)
        XCTAssertEqual(try started.paint(11).look.turn.x, 25, accuracy: 0.001)
    }

    func testAViewWithoutSpeedStandsStillAndGoesOn() throws {
        let stage = try box(#".keyframes(x: [0, 100], duration: 2, curve: "linear").speed(on ? 0 : 1)"#)
        stage.draw(10)
        XCTAssertNotNil(try stage.paint(10.5).wake)
        for time in [10.5, 14] {
            let still = try stage.paint(time, ["on": .bool(true)])
            XCTAssertNil(still.wake)
            XCTAssertEqual(still.look.turn.x, 25, accuracy: 0.001)
            XCTAssertNotNil(stage.painter.animated(try XCTUnwrap(stage.find("box"))))
        }
        XCTAssertNotNil(try stage.paint(14, ["on": .bool(false)]).wake)
        XCTAssertEqual(try stage.paint(14.5).look.turn.x, 50, accuracy: 0.001)
    }

    func testAContainerSetsTheClockOfItsViews() throws {
        let stage = try Stage("state on = false\n" + #"ZStack(alignment: .topLeading) { Rect().frame(width: 40, height: 40).keyframes(x: [0, 100], duration: 2, curve: "linear").speed(2).id("box") }.speed(on ? 0 : 0.5).fillWidth().fillHeight()"#)
        stage.draw(10)
        XCTAssertEqual(try stage.paint(10.5).look.turn.x, 25, accuracy: 0.001)
        let still = try stage.paint(10.5, ["on": .bool(true)])
        XCTAssertNil(still.wake)
        XCTAssertEqual(try stage.paint(12).look.turn.x, 25, accuracy: 0.001)
    }

    func testTimeOffsetMovesTheClockOfAViewThatStandsStill() throws {
        let stage = try box(#".keyframes(x: [0, 100], duration: 2, curve: "linear").speed(0).timeOffset(moment)"#, state: "state moment = 0.0")
        XCTAssertEqual(try stage.paint(10).look.turn.x, 0)
        XCTAssertEqual(try stage.paint(11, ["moment": .double(1.5)]).look.turn.x, 75, accuracy: 0.001)
        XCTAssertEqual(try stage.paint(12, ["moment": .double(0.5)]).look.turn.x, 25, accuracy: 0.001)
    }

    func testBeginTimeHoldsTheAnimationsOfAView() throws {
        let stage = try box(#".keyframes(x: [0, 100], duration: 2, curve: "linear").beginTime(3)"#)
        XCTAssertNotNil(try stage.paint(10).wake)
        XCTAssertEqual(try stage.paint(12.9).look.turn.x, 0)
        XCTAssertEqual(try stage.paint(14).look.turn.x, 50, accuracy: 0.001)
        let fading = try box(#".opacity(on ? 0 : 1).animation(duration: 1, curve: "linear").speed(0)"#)
        fading.draw(0)
        fading.draw(1, ["on": .bool(true)])
        XCTAssertEqual(try fading.paint(5).look.opacity, 1)
    }

    func testAStoppedTimelineSettlesBackToTheModel() throws {
        let stage = try box(#".offset(x: 10).opacity(0.5).keyframes(x: on ? [] : [0, 100], scale: on ? [] : [1, 3], opacity: on ? [] : [1, 0], duration: 2, repeat: true, curve: "linear", settle: 0.4)"#)
        stage.draw(0)
        XCTAssertEqual(try stage.paint(1).look.turn.x, 50, accuracy: 0.001)
        let first = try stage.paint(1, ["on": .bool(true)])
        XCTAssertNotNil(first.wake)
        XCTAssertEqual(first.look.turn.x, 50, accuracy: 0.001)
        XCTAssertEqual(first.look.turn.sx, 2, accuracy: 0.001)
        let half = try stage.paint(1.2).look
        XCTAssertEqual(half.turn.x, 30, accuracy: 0.001)
        XCTAssertEqual(half.turn.sx, 1.5, accuracy: 0.001)
        XCTAssertEqual(half.turn.sy, 1.5, accuracy: 0.001)
        XCTAssertEqual(half.opacity, 0.5, accuracy: 0.001)
        let done = try stage.paint(1.41)
        XCTAssertNil(done.wake)
        XCTAssertEqual(done.look.turn.x, 10)
        XCTAssertEqual(done.look.turn.sx, 1)
    }

    func testATimelineSnapsBackWithoutSettleWithReducedMotionAndAfterItsEnd() throws {
        let snapping = try box(#".keyframes(x: on ? [] : [0, 100], duration: 2, repeat: true, curve: "linear")"#)
        snapping.draw(0)
        snapping.draw(1)
        let snapped = try snapping.paint(1, ["on": .bool(true)])
        XCTAssertNil(snapped.wake)
        XCTAssertEqual(snapped.look.turn.x, 0)
        let source = #".keyframes(x: on ? [] : [0, 100], duration: 1, curve: "linear", settle: 1)"#
        let ended = try box(source)
        ended.draw(0)
        ended.draw(3)
        XCTAssertNil(try ended.paint(3, ["on": .bool(true)]).wake)
        let calm = try box(source)
        calm.draw(0)
        calm.draw(0.5)
        calm.painter.reducesMotion = true
        let still = try calm.paint(0.5, ["on": .bool(true)])
        XCTAssertNil(still.wake)
        XCTAssertEqual(still.look.turn.x, 0)
    }

    func testANewTimelineCoversTheOneThatSettles() throws {
        let stage = try box(#".keyframes(x: on ? [] : [0, 100], y: on ? [0, 10] : [0, 40], duration: 2, curve: "linear", settle: 1)"#)
        stage.draw(0)
        stage.draw(1)
        try stage.paint(1, ["on": .bool(true)])
        let look = try stage.paint(1.5).look
        XCTAssertEqual(look.turn.x, 25, accuracy: 0.001)
        XCTAssertEqual(look.turn.y, 2.5, accuracy: 0.001)
    }

    func testOpacityMovesBetweenBothStates() throws {
        let stage = try box(".opacity(on ? 1 : 0).animation(duration: 1, curve: \"linear\")")
        XCTAssertEqual(try stage.paint(0).look.opacity, 0)
        XCTAssertNil(try stage.paint(1).wake)
        let first = try stage.paint(2, ["on": .bool(true)])
        XCTAssertEqual(first.look.opacity, 0)
        XCTAssertNotNil(first.wake)
        XCTAssertEqual(try stage.paint(2.25).look.opacity, 0.25, accuracy: 1e-9)
        XCTAssertEqual(try stage.paint(2.75).look.opacity, 0.75, accuracy: 1e-9)
        let last = try stage.paint(3)
        XCTAssertEqual(last.look.opacity, 1)
        XCTAssertNil(last.wake)
    }

    func testABlurMovesBetweenBothRadii() throws {
        let stage = try box(".blur(on ? 0 : 8).animation(duration: 1, curve: \"linear\")")
        XCTAssertNil(try stage.paint(0).look.blur)
        let first = try stage.paint(2, ["on": .bool(true)])
        XCTAssertEqual(first.look.blur, 8)
        XCTAssertNotNil(first.wake)
        XCTAssertEqual(try XCTUnwrap(stage.paint(2.25).look.blur), 6, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(stage.paint(2.75, ["on": .bool(false)]).look.blur), 2, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(stage.paint(3.25).look.blur), 5, accuracy: 1e-9)
        let last = try stage.paint(3.75)
        XCTAssertNil(last.look.blur)
        XCTAssertNil(last.wake)
    }

    func testABlurWithoutAnAnimationJumps() throws {
        let stage = try box(".blur(on ? 0 : 8)")
        try stage.paint(0)
        let changed = try stage.paint(1, ["on": .bool(true)])
        XCTAssertNil(changed.look.blur)
        XCTAssertNil(changed.wake)
    }

    func testAnInterruptedAnimationTurnsBackFromWhatItShows() throws {
        let stage = try box(".offset(x: on ? 100 : 0).animation(duration: 1, curve: \"linear\")")
        try stage.paint(0)
        try stage.paint(1, ["on": .bool(true)])
        XCTAssertEqual(try stage.paint(1.5, ["on": .bool(false)]).look.turn.x, 50, accuracy: 1e-9)
        XCTAssertEqual(try stage.paint(2).look.turn.x, 25, accuracy: 1e-9)
        XCTAssertEqual(try stage.paint(2.5).look.turn.x, 0)
    }

    func testFrameColorCornersAndTransformMoveTogether() throws {
        let stage = try Stage("""
        state on = false
        ZStack(alignment: .topLeading) {
            Rect().fill(on ? "#0000ff" : "#ff0000").frame(width: on ? 80 : 40, height: 40).cornerRadius(on ? 20 : 0)
                .scale(on ? 2 : 1).rotation(on ? 350 : 0).margin(leading: on ? 60 : 0)
                .animation(duration: 1, curve: "linear").id("box")
        }.fillWidth().fillHeight()
        """)
        try stage.paint(0)
        try stage.paint(1, ["on": .bool(true)])
        let look = try stage.paint(1.5).look
        XCTAssertEqual(look.frame, CGRect(x: 30, y: 0, width: 60, height: 40))
        XCTAssertEqual(look.radii, Radii(10))
        XCTAssertEqual(look.turn.sx, 1.5, accuracy: 1e-9)
        XCTAssertEqual(look.turn.angle, -5, accuracy: 1e-9)
        XCTAssertEqual(look.fill.ink, Ink(0.5, 0, 0.5))
    }

    func testDelayAndSpringFollowTheCurve() throws {
        let delayed = try box(".opacity(on ? 1 : 0).animation(duration: 0.5, curve: \"linear\", delay: 0.5)")
        try delayed.paint(0)
        try delayed.paint(1, ["on": .bool(true)])
        let waiting = try delayed.paint(1.5)
        XCTAssertEqual(waiting.look.opacity, 0)
        XCTAssertNotNil(waiting.wake)
        XCTAssertEqual(try delayed.paint(1.75).look.opacity, 0.5, accuracy: 1e-9)
        let spring = try box(".offset(x: on ? 100 : 0).animation(.bouncy)")
        try spring.paint(0)
        try spring.paint(1, ["on": .bool(true)])
        let highest = try (0..<120).map { try spring.paint(1 + Double($0) / 120).look.turn.x }.max()
        XCTAssertGreaterThan(try XCTUnwrap(highest), 101)
    }

    func testAChangeWithoutADurationIsImmediate() throws {
        let stage = try box(".opacity(on ? 1 : 0).animation(duration: slow ? 1 : 0, curve: \"linear\")", state: "state on = false\nstate slow = false")
        try stage.paint(0)
        let immediate = try stage.paint(1, ["on": .bool(true)])
        XCTAssertEqual(immediate.look.opacity, 1)
        XCTAssertNil(immediate.wake)
        XCTAssertEqual(try stage.paint(2, ["on": .bool(false), "slow": .bool(true)]).look.opacity, 1)
        XCTAssertEqual(try stage.paint(2.5).look.opacity, 0.5, accuracy: 1e-9)
    }

    func testAChangeWithoutADurationStopsARunningAnimation() throws {
        let stage = try box(".offset(x: x).animation(duration: slow ? 1 : 0, curve: \"linear\")", state: "state x = 0\nstate slow = true")
        try stage.paint(0)
        try stage.paint(1, ["x": .int(100)])
        let landed = try stage.paint(1.5, ["x": .int(40), "slow": .bool(false)])
        XCTAssertEqual(landed.look.turn.x, 40, accuracy: 1e-9)
        XCTAssertNil(landed.wake)
    }

    func testOnlyColorsUseTheColorAnimation() throws {
        let stage = try Stage("""
        state on = false
        ZStack(alignment: .topLeading) {
            Rect().fill(on ? "#0000ff" : "#ff0000").frame(width: 40, height: 40).opacity(on ? 1 : 0.5).colorAnimation(duration: 1, curve: "linear").id("box")
        }.fillWidth().fillHeight()
        """)
        try stage.paint(0)
        try stage.paint(1, ["on": .bool(true)])
        let look = try stage.paint(1.5).look
        XCTAssertEqual(look.opacity, 1)
        XCTAssertEqual(look.fill.ink, Ink(0.5, 0, 0.5))
    }

    func testThePaddingOfAPictureMovesWithTheAnimation() throws {
        let stage = try Stage("""
        state on = false
        ZStack(alignment: .topLeading) { Image("face").frame(width: 100, height: 60).padding(on ? 20 : 0).animation(duration: 1, curve: "linear") }.fillWidth().fillHeight()
        """)
        var drawn = CGRect.null
        stage.painter.art = { _, canvas, rect in
            drawn = canvas.t.bounds(rect)
            return true
        }
        stage.draw(0)
        XCTAssertNotNil(stage.draw(1, ["on": .bool(true)]))
        XCTAssertEqual(drawn, CGRect(x: 0, y: 0, width: 100, height: 60))
        stage.draw(1.5)
        XCTAssertEqual(drawn, CGRect(x: 10, y: 10, width: 80, height: 40))
        XCTAssertNil(stage.draw(2))
        XCTAssertEqual(drawn, CGRect(x: 20, y: 20, width: 60, height: 20))
    }

    func testAPillChangesItsCornersDuringTheWholeAnimation() throws {
        let stage = try box(".cornerRadius(on ? 8 : 999).animation(duration: 1, curve: \"linear\")")
        try stage.paint(0)
        XCTAssertEqual(try stage.paint(1, ["on": .bool(true)]).look.radii, Radii(20))
        XCTAssertEqual(try stage.paint(1.5).look.radii, Radii(14))
        XCTAssertEqual(try stage.paint(2).look.radii, Radii(8))
    }

    func testNewAndReturningViewsStartInPlace() throws {
        let stage = try box(".opacity(on ? 1 : 0.5).hidden(gone).animation(duration: 1, curve: \"linear\")", state: "state on = false\nstate gone = false")
        try stage.paint(0)
        stage.draw(1, ["gone": .bool(true)])
        XCTAssertEqual(try stage.paint(2, ["gone": .bool(false), "on": .bool(true)]).look.opacity, 1)
    }

    func testResizingTheWindowDoesNotAnimate() throws {
        let stage = try Stage("ZStack { Rect().fillWidth().fillHeight().animation(duration: 1, curve: \"linear\").id(\"box\") }.fillWidth().fillHeight()")
        try stage.paint(0)
        stage.size = CGSize(width: 300, height: 200)
        let resized = try stage.paint(1)
        XCTAssertEqual(resized.look.frame.width, 300)
        XCTAssertNil(resized.wake)
    }

    func testResizingTheWindowStopsARunningAnimation() throws {
        let stage = try Stage("""
        state part = 50
        ZStack(alignment: .leading) {
            Rect().frame(width: "\\(part)%", height: 20).animation(duration: 1, curve: "linear").id("box")
        }.fillWidth().fillHeight()
        """)
        try stage.paint(0)
        try stage.paint(1, ["part": .int(100)])
        stage.size = CGSize(width: 300, height: 200)
        let resized = try stage.paint(1.5)
        XCTAssertEqual(resized.look.frame.width, 300)
        XCTAssertNil(resized.wake)
    }

    func testAFrameThatFollowsThePointerStillFadesTheHoverColor() throws {
        let stage = try box(".offset(x: x).hoverColor(\"#0000ff\").animation(duration: 1, curve: \"linear\")", state: "state x = 0")
        try stage.paint(0)
        stage.painter.hoverColored = stage.find("box")
        stage.painter.followsPointer = true
        let moved = try stage.paint(1, ["x": .int(100)]).look
        XCTAssertEqual(moved.turn.x, 100)
        XCTAssertEqual(moved.fill.ink, Ink(1, 0, 0))
        XCTAssertEqual(try stage.paint(3).look.fill.ink, Ink(0, 0, 1))
    }

    func testARecycledRowStartsWithItsOwnLook() throws {
        let stage = try Stage("""
        ScrollView { List(spacing: 0) { for row in range(400) key row {
            ZStack(alignment: row % 2 == 0 ? .leading : .trailing) {
                Rect().fill(row % 2 == 0 ? "#ff0000" : "#0000ff").frame(width: 20, height: 20).animation(duration: 1, curve: "linear")
            }.frame(height: 20).fillWidth().opacity(row % 3 == 0 ? 0.5 : 1).animation(duration: 1, curve: "linear").id("\\(row)")
        } } }.fillWidth().fillHeight().id("scroll")
        """)
        XCTAssertNil(stage.draw(0))
        let scroll = try XCTUnwrap(stage.find("scroll"))
        var names: [ObjectIdentifier: Set<String>] = [:]
        for frame in 1...20 {
            scroll.scrollOffset.y = CGFloat(frame) * 210
            XCTAssertNil(stage.draw(Double(frame) / 60), "\(frame)")
            scroll.forEachDescendant { if $0.kind == .zstack, !$0.style.id.isEmpty { names[ObjectIdentifier($0), default: []].insert($0.style.id) } }
        }
        XCTAssertTrue(names.values.contains { $0.count > 1 })
    }

    func testRowsMovedTogetherWithTheScrollOffsetStayInPlace() throws {
        let stage = try Stage("""
        state lead = 0
        ScrollView { List { Rect().frame(height: 50 + lead).fillWidth()
            Rect().frame(height: 50).fillWidth().animation(duration: 1, curve: "linear").id("box")
            Rect().frame(height: 900).fillWidth() } }.fillWidth().fillHeight().id("scroll")
        """)
        try stage.paint(0)
        try XCTUnwrap(stage.find("scroll")).scrollOffset.y = 40
        try stage.paint(1)
        try XCTUnwrap(stage.find("scroll")).scrollOffset.y = 70
        let carried = try stage.paint(2, ["lead": .int(30)])
        XCTAssertEqual(carried.look.frame.minY, 80)
        XCTAssertNil(carried.wake)
        XCTAssertEqual(try stage.paint(3, ["lead": .int(0)]).look.frame.minY, 80)
        XCTAssertEqual(try stage.paint(3.5).look.frame.minY, 65)
    }

    private func shot(_ modifiers: String, _ steps: [String]) throws -> Data {
        let source = "state on = false\nRect().fill(on ? \"#0000ff\" : \"#ff0000\").frame(width: on ? 80 : 40, height: 40).opacity(on ? 0.5 : 1)\(modifiers).onTap { on = true }"
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: CGSize(width: 100, height: 100), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["animation.loom"] + steps + ["--shot", file.path])))
        return try Data(contentsOf: file)
    }

    func testAPictureShowsTheOldStateUntilTheAnimationStarts() throws {
        let click = ["--click", "50,50"], animation = ".animation(duration: 1, curve: \"linear\", delay: 60)"
        let old = try shot("", []), new = try shot("", click)
        XCTAssertNotEqual(old, new)
        XCTAssertEqual(try shot(animation, click), old)
        XCTAssertEqual(try shot(animation, click + ["--wait", "62"]), new)
    }
}
