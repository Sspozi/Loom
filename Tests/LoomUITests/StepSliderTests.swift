import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class StepSliderTests: XCTestCase {
    private var windows: [NSWindow] = []
    private var savedLens: (() -> Bool)?
    private var savedReduceMotion: (() -> Bool)?

    override func setUp() {
        super.setUp()
        savedLens = LoomControlLens.enabled
        savedReduceMotion = LoomStepSliderMotion.reduceMotion
        LoomStepSliderMotion.reduceMotion = { false }
        LoomControlLens.enabled = { false }
    }

    override func tearDown() {
        if let savedLens { LoomControlLens.enabled = savedLens }
        if let savedReduceMotion { LoomStepSliderMotion.reduceMotion = savedReduceMotion }
        windows.forEach { $0.contentView = nil; $0.close() }
        windows = []
        super.tearDown()
    }

    private struct Hosted {
        let view: LoomView
        let element: Element
        let layer: StepSliderLayer
        var pending: [(TimeInterval, DispatchWorkItem)]
    }

    private func makeView(value: Int = 1, steps: String = "[\"1h\", \"1d\", \"1w\", \"Never\"]", markers: String = "[]", extra: String = "") throws -> (LoomView, Element, StepSliderLayer) {
        let source = """
        state v = \(value)
        state changes = 0
        VStack {
            StepSlider(value: v, steps: \(steps), markers: \(markers)).padding(h: 14, v: 12).fillWidth().onChange { v = newValue; changes = changes + 1 }.id("slider")\(extra)
        }.frame(width: 400)
        """
        return try makeView(source: source)
    }

    private func makeView(source: String) throws -> (LoomView, Element, StepSliderLayer) {
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        let e = try XCTUnwrap(view.element(id: "slider"))
        return (view, e, try XCTUnwrap(e.renderObject as? StepSliderLayer))
    }

    private func mouse(_ type: NSEvent.EventType, _ view: LoomView, _ e: Element, local: CGPoint) -> NSEvent {
        let r = view.rect(of: e)
        let p = view.convert(NSPoint(x: r.minX + local.x, y: r.minY + local.y), to: nil)
        return NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: view.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    func testTitledGeometryMatchesSelectSizeControlModernLayout() throws {
        let (view, e, layer) = try makeView()
        XCTAssertEqual(e.frame.size, CGSize(width: 400, height: 70))
        XCTAssertEqual(layer.bounds.size, CGSize(width: 400, height: 70))
        let g = try XCTUnwrap(layer.geometry)
        XCTAssertEqual(g.minX, 14)
        XCTAssertEqual(g.lineWidth, 372)
        XCTAssertEqual(g.per, 124)
        XCTAssertEqual(layer.accentLine.frame, CGRect(x: 14, y: 46, width: 372, height: 2))
        XCTAssertEqual(layer.squares.map(\.frame), [CGRect(x: 14, y: 42, width: 10, height: 10), CGRect(x: 133, y: 42, width: 10, height: 10), CGRect(x: 257, y: 42, width: 10, height: 10), CGRect(x: 381, y: 42, width: 10, height: 10)])
        XCTAssertEqual(layer.dots.map(\.frame.midX), [19, 138, 262, 386])
        XCTAssertEqual(layer.dots.map(\.frame.midY), [47, 47, 47, 47])
        XCTAssertEqual(layer.thumb.frame, CGRect(x: 122, y: 37, width: 32, height: 20))
        XCTAssertEqual(layer.grayLine.frame, CGRect(x: 138, y: 46, width: 248, height: 2))
        XCTAssertEqual(layer.titleLayers.count, 4)
        let first = layer.titleLayers[0].frame, last = layer.titleLayers[3].frame
        XCTAssertEqual(first.minX, 14)
        XCTAssertEqual(first.maxY, 42 - 15)
        XCTAssertLessThanOrEqual(last.maxX, 386)
        XCTAssertNotNil(layer.titleLayers[1].contents)
        let colors = (accent: view.theme.color(nil, default: "accent"), gray: view.theme.color(nil, default: "secondary"))
        XCTAssertEqual(layer.dots.map { $0.backgroundColor }, [colors.accent, colors.accent, colors.gray, colors.gray])
        XCTAssertEqual(layer.squares.first?.backgroundColor, view.theme.color(nil, default: "card"))
        XCTAssertEqual(layer.thumb.borderColor, view.theme.color(nil, default: "separator"))
    }

    func testTitlesAreDrawnAgainWhenStepsReturnAfterBeingEmpty() throws {
        let (view, _, layer) = try makeView(source: """
        state items = ["1h", "1d"]
        VStack {
            StepSlider(value: 0, steps: items).fillWidth().id("slider")
        }.frame(width: 400)
        """)
        XCTAssertEqual(layer.titleLayers.count, 2)
        view.runtime.set("items", .list([]))
        view.updateNow()
        view.runtime.set("items", .list([.string("1h"), .string("1d")]))
        view.updateNow()
        XCTAssertEqual(layer.titleLayers.count, 2)
        XCTAssertTrue(layer.titleLayers.allSatisfy { $0.contents != nil })
    }

    func testUntitledStepsAreFortyPointsAndMarkersInsetTheLine() throws {
        let (_, e, layer) = try makeView(value: 0, steps: "[[\"label\": \"11\"], [\"label\": \"12\"], [\"label\": \"13\"]]", markers: "[11, 15]")
        XCTAssertEqual(e.frame.height, 40)
        XCTAssertTrue(layer.titleLayers.isEmpty)
        XCTAssertEqual(layer.markerLayers.count, 2)
        let g = try XCTUnwrap(layer.geometry)
        let small = layer.markerLayers[0].frame, large = layer.markerLayers[1].frame
        XCTAssertLessThan(small.width, large.width)
        XCTAssertEqual(small.minX, 14)
        XCTAssertEqual(large.maxX, 400 - 14, accuracy: 0.001)
        XCTAssertEqual(g.minX, 14 + small.width + 20, accuracy: 0.001)
        XCTAssertEqual(g.lineWidth, 400 - 28 - small.width - large.width - 40, accuracy: 0.001)
        XCTAssertEqual(layer.thumb.frame.midY, 20)
        XCTAssertEqual(layer.accentLine.frame.minY, 19)
    }

    private func makeLockable() throws -> (LoomView, Element, StepSliderLayer) {
        try makeView(source: """
        state v = 0
        state locked = false
        VStack {
            StepSlider(value: v, steps: ["A", "B", "C"]).padding(h: 14, v: 12).fillWidth().onChange { v = newValue }.disabled(locked).id("slider")
        }.frame(width: 400)
        """)
    }

    func testDisablingDuringAPressLeavesTheValue() throws {
        let (view, e, layer) = try makeLockable()
        var pending: [DispatchWorkItem] = []
        layer.schedule = { pending.append($1) }
        let g = try XCTUnwrap(layer.geometry)
        let point = CGPoint(x: g.center(2), y: 47)
        view.mouseDown(with: mouse(.leftMouseDown, view, e, local: point))
        XCTAssertTrue(layer.tracking)
        view.runtime.set("locked", .bool(true))
        view.updateNow()
        XCTAssertFalse(layer.tracking)
        view.mouseUp(with: mouse(.leftMouseUp, view, e, local: point))
        for work in pending where !work.isCancelled { work.perform() }
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "v"), .int(0))
        XCTAssertEqual(layer.current, 0)
    }

    func testDisablingBeforeTheDelayedCommitLeavesTheValue() throws {
        let (view, e, layer) = try makeLockable()
        var pending: [DispatchWorkItem] = []
        layer.schedule = { pending.append($1) }
        let g = try XCTUnwrap(layer.geometry)
        let point = CGPoint(x: g.center(2), y: 47)
        view.mouseDown(with: mouse(.leftMouseDown, view, e, local: point))
        view.mouseUp(with: mouse(.leftMouseUp, view, e, local: point))
        XCTAssertEqual(pending.count, 1)
        view.runtime.set("locked", .bool(true))
        view.updateNow()
        for work in pending where !work.isCancelled { work.perform() }
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "v"), .int(0))
        XCTAssertEqual(layer.current, 0)
    }

    func testClickSettlesWithTheOvershootCurveAndCommitsAfterTheDelay() throws {
        let (view, e, layer) = try makeView(value: 1)
        var pending: [(TimeInterval, DispatchWorkItem)] = []
        layer.schedule = { pending.append(($0, $1)) }
        let g = try XCTUnwrap(layer.geometry)
        view.mouseDown(with: mouse(.leftMouseDown, view, e, local: CGPoint(x: g.center(3) - 2, y: 47)))
        XCTAssertTrue(layer.tracking)
        XCTAssertEqual(layer.current, 3)
        let move = try XCTUnwrap(layer.thumb.animation(forKey: "stepSettle") as? CAKeyframeAnimation)
        XCTAssertEqual(move.duration, LoomStepSliderMotion.settle.duration, accuracy: 1e-9)
        let values = try XCTUnwrap(move.values as? [CGFloat])
        XCTAssertEqual(values.first ?? 0, g.center(1), accuracy: 0.001)
        XCTAssertEqual(values.last ?? 0, g.centerX(at: 3 - 2 / g.per), accuracy: 0.001, "a press moves the thumb to the pointer, as SelectSizeControl's dragPosition")
        let gray = try XCTUnwrap(layer.grayLine.animation(forKey: "stepSettle") as? CABasicAnimation)
        XCTAssertEqual(gray.timingFunction.map { String(describing: $0) }, String(describing: CAMediaTimingFunction(controlPoints: 0.5, Float(1 + 0.4 / 3), 1, 1)))
        let dot = try XCTUnwrap(layer.dots[2].animation(forKey: "stepSettle") as? CAKeyframeAnimation)
        XCTAssertEqual(dot.calculationMode, .discrete)
        XCTAssertEqual(dot.keyTimes?.count, 3)
        view.mouseUp(with: mouse(.leftMouseUp, view, e, local: CGPoint(x: g.center(3) - 2, y: 47)))
        XCTAssertFalse(layer.tracking)
        XCTAssertEqual(pending.map(\.0), [LoomStepSliderMotion.applyDelay])
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "v"), .int(1), "nothing is written before the 0.42 s delay")
        XCTAssertEqual(layer.thumb.frame.midX, g.center(3))
        pending.removeFirst().1.perform()
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "v"), .int(3))
        XCTAssertEqual(view.runtime.value(of: "changes"), .int(1))
    }

    func testOnlyAnEffectiveStepSupersedesAPendingClick() throws {
        for clicked in [2, 3] {
            let (view, e, layer) = try makeView()
            var pending: DispatchWorkItem?
            layer.schedule = { pending = $1 }
            let g = try XCTUnwrap(layer.geometry)
            let point = CGPoint(x: g.center(clicked), y: 47)
            view.mouseDown(with: mouse(.leftMouseDown, view, e, local: point))
            view.mouseUp(with: mouse(.leftMouseUp, view, e, local: point))
            let click = try XCTUnwrap(pending)
            XCTAssertEqual(view.step(e, up: true), clicked == 2)
            view.updateNow()
            XCTAssertEqual(layer.current, 3)
            XCTAssertEqual(view.runtime.value(of: "v"), .int(clicked == 2 ? 3 : 1))
            click.perform()
            view.updateNow()
            XCTAssertEqual(view.runtime.value(of: "v"), .int(3))
            XCTAssertEqual(view.runtime.value(of: "changes"), .int(1))
        }
    }

    func testAHostValueDuringTheHoldDoesNotPullTheThumbBack() throws {
        let (view, e, layer) = try makeView(value: 0)
        var pending: [(TimeInterval, DispatchWorkItem)] = []
        layer.schedule = { pending.append(($0, $1)) }
        var clock: CFTimeInterval = 10
        layer.now = { clock }
        let g = try XCTUnwrap(layer.geometry)
        view.mouseDown(with: mouse(.leftMouseDown, view, e, local: CGPoint(x: g.center(2), y: 47)))
        view.mouseUp(with: mouse(.leftMouseUp, view, e, local: CGPoint(x: g.center(2), y: 47)))
        view.runtime.set("v", .int(1))
        view.updateNow()
        XCTAssertEqual(layer.current, 2)
        clock += LoomStepSliderMotion.applyDelay + LoomStepSliderMotion.commitHold + 0.01
        view.runtime.set("v", .int(1))
        view.runtime.set("v", .int(0))
        view.updateNow()
        XCTAssertEqual(layer.current, 0)
        XCTAssertEqual(pending.count, 1)
    }

    func testDragFollowsThePointerWithoutAnimationAndSnapsOnRelease() throws {
        let (view, e, layer) = try makeView(value: 0)
        var pending: [(TimeInterval, DispatchWorkItem)] = []
        layer.schedule = { pending.append(($0, $1)) }
        let g = try XCTUnwrap(layer.geometry)
        view.mouseDown(with: mouse(.leftMouseDown, view, e, local: CGPoint(x: g.center(0), y: 47)))
        XCTAssertTrue(layer.tracking)
        view.mouseDragged(with: mouse(.leftMouseDragged, view, e, local: CGPoint(x: g.center(1) + 30, y: 60)))
        XCTAssertEqual(layer.dragPosition ?? 0, 1 + 30 / g.per, accuracy: 1e-6)
        XCTAssertEqual(layer.current, 1)
        XCTAssertEqual(layer.thumb.frame.midX, g.center(1) + 30, accuracy: 1e-6)
        XCTAssertNil(layer.thumb.animation(forKey: "stepSettle"))
        XCTAssertEqual(layer.grayLine.frame.minX, g.center(1) + 30, accuracy: 1e-6)
        view.mouseDragged(with: mouse(.leftMouseDragged, view, e, local: CGPoint(x: g.center(2) - 20, y: 60)))
        view.mouseUp(with: mouse(.leftMouseUp, view, e, local: CGPoint(x: g.center(2) - 20, y: 60)))
        XCTAssertEqual(layer.current, 2)
        XCTAssertEqual(layer.thumb.frame.midX, g.center(2))
        XCTAssertNotNil(layer.thumb.animation(forKey: "stepSettle"))
        pending.removeFirst().1.perform()
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "v"), .int(2))
    }

    func testAResizeDuringTheSettleKeepsTheThumbOnItsWayToTheStep() throws {
        let (view, _, layer) = try makeView(source: """
        state v = 0
        VStack { StepSlider(value: v, steps: ["A", "B", "C", "D"]).padding(h: 14, v: 12).fillWidth().onChange { v = newValue }.id("slider") }.fillWidth()
        """)
        var clock: CFTimeInterval = 10
        layer.now = { clock }
        layer.schedule = { _, _ in }
        layer.press(at: CGPoint(x: try XCTUnwrap(layer.geometry).center(3), y: 47))
        layer.release { _ in }
        clock += 0.1
        view.setFrameSize(NSSize(width: 300, height: 200))
        view.updateNow()
        let narrow = try XCTUnwrap(layer.geometry)
        XCTAssertEqual(narrow.size.width, 300)
        XCTAssertEqual(layer.thumb.frame.midX, narrow.center(3), accuracy: 0.001)
        let move = try XCTUnwrap(layer.thumb.animation(forKey: "stepSettle") as? CAKeyframeAnimation)
        XCTAssertEqual(move.beginTime, layer.convertTime(10, from: nil), accuracy: 0.001)
        XCTAssertEqual((move.values as? [CGFloat])?.first ?? 0, narrow.center(0), accuracy: 0.001)
        clock += 1
        view.setFrameSize(NSSize(width: 350, height: 200))
        view.updateNow()
        XCTAssertEqual(layer.thumb.frame.midX, try XCTUnwrap(layer.geometry).center(3), accuracy: 0.001)
        XCTAssertNil(layer.thumb.animation(forKey: "stepSettle"))
    }

    func testPressOutsideTheTrackDoesNothing() throws {
        let (view, e, layer) = try makeView(value: 0)
        view.mouseDown(with: mouse(.leftMouseDown, view, e, local: CGPoint(x: 200, y: 8)))
        XCTAssertFalse(layer.tracking)
        view.mouseUp(with: mouse(.leftMouseUp, view, e, local: CGPoint(x: 200, y: 8)))
        XCTAssertNil(layer.pendingSelect)
    }

    func testReleasingAfterTheStepsWentAwayFreesTheThumb() throws {
        let (view, e, layer) = try makeView(source: """
        state v = 0
        state steps = ["A", "B", "C"]
        VStack { StepSlider(value: v, steps: steps).padding(h: 14, v: 12).fillWidth().onChange { v = newValue }.id("slider") }.frame(width: 400)
        """)
        let point = CGPoint(x: try XCTUnwrap(layer.geometry).center(2), y: 47)
        let steps = try XCTUnwrap(view.runtime.value(of: "steps"))
        view.mouseDown(with: mouse(.leftMouseDown, view, e, local: point))
        view.runtime.set("steps", .list([]))
        view.updateNow()
        view.mouseUp(with: mouse(.leftMouseUp, view, e, local: point))
        view.runtime.set("steps", steps)
        view.runtime.set("v", .int(1))
        view.updateNow()
        XCTAssertFalse(layer.tracking)
        XCTAssertEqual(layer.current, 1)
        XCTAssertEqual(layer.thumb.frame.midX, try XCTUnwrap(layer.geometry).center(1), accuracy: 0.001)
    }

    func testReleasingOnTheCurrentStepCommitsNothing() throws {
        let (view, e, layer) = try makeView(value: 1)
        var pending: [(TimeInterval, DispatchWorkItem)] = []
        layer.schedule = { pending.append(($0, $1)) }
        let g = try XCTUnwrap(layer.geometry)
        view.mouseDown(with: mouse(.leftMouseDown, view, e, local: CGPoint(x: g.center(1), y: 47)))
        view.mouseUp(with: mouse(.leftMouseUp, view, e, local: CGPoint(x: g.center(1), y: 47)))
        XCTAssertTrue(pending.isEmpty)
    }

    func testPressLiftsTheGlassLensAndHidesTheThumb() throws {
        try XCTSkipIf(LoomLensRuntime.shared == nil, "no liquid glass lens on this system")
        LoomControlLens.enabled = { true }
        let (view, e, layer) = try makeView(value: 0)
        layer.schedule = { _, _ in }
        let g = try XCTUnwrap(layer.geometry)
        view.mouseDown(with: mouse(.leftMouseDown, view, e, local: CGPoint(x: g.center(2), y: 47)))
        XCTAssertTrue(layer.lifted)
        let lens = try XCTUnwrap(layer.lens)
        XCTAssertEqual(lens.currentProgress, 1)
        XCTAssertEqual(lens.currentFrame, g.liftedRect(around: g.thumbRect(at: 2)))
        XCTAssertEqual(lens.currentFrame?.size, CGSize(width: 46, height: 28))
        XCTAssertEqual(layer.thumb.opacity, 0)
        view.mouseUp(with: mouse(.leftMouseUp, view, e, local: CGPoint(x: g.center(2), y: 47)))
        XCTAssertFalse(layer.lifted)
        XCTAssertEqual(lens.currentProgress, 0)
        XCTAssertEqual(lens.currentFrame, g.thumbRect(at: 2))
        XCTAssertEqual(layer.thumb.opacity, 1)
        XCTAssertNotNil(layer.thumb.animation(forKey: "stepFade"))
    }

    func testReduceMotionNeitherLiftsNorSettles() throws {
        LoomControlLens.enabled = { true }
        LoomStepSliderMotion.reduceMotion = { true }
        let (view, e, layer) = try makeView(value: 0)
        let g = try XCTUnwrap(layer.geometry)
        view.mouseDown(with: mouse(.leftMouseDown, view, e, local: CGPoint(x: g.center(3), y: 47)))
        XCTAssertFalse(layer.lifted)
        XCTAssertNil(layer.thumb.animation(forKey: "stepSettle"))
        XCTAssertEqual(layer.thumb.frame.midX, g.center(3))
    }

    func testVoiceOverSeesASliderThatStepsAtOnce() throws {
        let (view, e, _) = try makeView(value: 1, steps: "[[\"title\": \"1h\", \"label\": \"1 hour\"], [\"title\": \"1d\", \"label\": \"1 day\"], [\"title\": \"1w\", \"label\": \"1 week\"]]")
        XCTAssertEqual(view.accessibilityRole(for: e), .slider)
        let info = view.accessibilityInfo(for: e, prefix: "")
        XCTAssertEqual(info.label, "1 hour \u{2013} 1 week")
        XCTAssertEqual(info.value, .text("1 day"))
        XCTAssertTrue(view.step(e, up: true))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "v"), .int(2))
        XCTAssertEqual(view.accessibilityInfo(for: e, prefix: "").value, .text("1 week"))
        XCTAssertFalse(view.step(e, up: true))
        XCTAssertTrue(view.step(e, up: false))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "v"), .int(1))
    }

    func testAnExplicitAccessibilityLabelWins() throws {
        let (view, e, _) = try makeView(extra: ".accessibility(\"Text size\")")
        XCTAssertEqual(view.accessibilityInfo(for: e, prefix: "").label, "Text size")
    }

    func testArrowKeysStepAFocusedSlider() throws {
        let (view, e, _) = try makeView(value: 1)
        view.focus(e)
        let right = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: view.window!.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 124)!
        view.keyDown(with: right)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "v"), .int(2))
        let left = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: view.window!.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 123)!
        view.keyDown(with: left)
        view.keyDown(with: left)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "v"), .int(0))
    }

    func testThePointerIsAHandOverASteps() throws {
        let (view, e, layer) = try makeView(value: 1)
        let g = try XCTUnwrap(layer.geometry)
        let r = view.rect(of: e)
        XCTAssertEqual(view.elementCursor(at: CGPoint(x: r.minX + g.center(2), y: r.minY + 47)), .pointingHand)
        XCTAssertNil(view.elementCursor(at: CGPoint(x: r.minX + (g.center(1) + g.center(2)) / 2, y: r.minY + 47)))
    }

    func testADisabledSliderIgnoresClicks() throws {
        let (view, e, layer) = try makeView(value: 0, extra: ".disabled(true)")
        let g = try XCTUnwrap(layer.geometry)
        view.mouseDown(with: mouse(.leftMouseDown, view, e, local: CGPoint(x: g.center(2), y: 47)))
        XCTAssertFalse(layer.tracking)
        XCTAssertFalse(view.step(e, up: true))
    }

    func testReuseCancelsAPendingCommit() throws {
        let (view, e, layer) = try makeView(value: 0)
        var pending: [(TimeInterval, DispatchWorkItem)] = []
        layer.schedule = { pending.append(($0, $1)) }
        let g = try XCTUnwrap(layer.geometry)
        view.mouseDown(with: mouse(.leftMouseDown, view, e, local: CGPoint(x: g.center(2), y: 47)))
        view.mouseUp(with: mouse(.leftMouseUp, view, e, local: CGPoint(x: g.center(2), y: 47)))
        layer.reset()
        XCTAssertTrue(pending[0].1.isCancelled)
        XCTAssertNil(layer.lens)
    }

    func testOutOfRangeHostValuesClampToTheSteps() {
        XCTAssertEqual(LoomStepSliderGeometry.index(of: 1e300, count: 4), 3)
        XCTAssertEqual(LoomStepSliderGeometry.index(of: -1e300, count: 4), 0)
        XCTAssertEqual(LoomStepSliderGeometry.index(of: .nan, count: 4), 0)
        XCTAssertEqual(LoomStepSliderGeometry.index(of: .infinity, count: 4), 0)
        XCTAssertEqual(LoomStepSliderGeometry.index(of: 2.4, count: 4), 2)
        XCTAssertEqual(LoomStepSliderGeometry.index(of: 7, count: 0), 0)
    }

    func testCancelTrackingRestoresHostCurrentAndThumbPosition() throws {
        let (_, _, layer) = try makeView(value: 0)
        let geometry = try XCTUnwrap(layer.geometry)
        layer.press(at: CGPoint(x: geometry.center(2), y: 47))
        XCTAssertEqual(layer.current, 2)
        layer.cancelTracking()
        XCTAssertEqual(layer.current, 0)
        XCTAssertEqual(layer.thumb.frame.midX, geometry.center(0), accuracy: 0.5)
    }
}
