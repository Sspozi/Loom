import LoomCompiler
import LoomCore
@testable import LoomUI
import XCTest

final class ControlTimelinesTests: XCTestCase {
    private final class Control: LoomKeyframedControl {
        var widths: [Double?] = []
        var events: [String] = []
        var onEvent: () -> Void = {}

        func apply(_ values: [String: Double]) { widths.append(values["width"]) }

        func handle(event name: String, arguments: [Value]) {
            events.append(name + arguments.map(\.text).joined())
            onEvent()
        }
    }

    private final class SilentControl: LoomKeyframedControl {
        var widths: [Double?] = []
        func apply(_ values: [String: Double]) { widths.append(values["width"]) }
    }

    private final class Host: LoomControlTimelineHost {
        static let layerStart = 40.0
        var controlTimelines: [ObjectIdentifier: LoomControlTimeline] = [:]
        var controlTimelineStop: (() -> Void)?
        var reducesControlMotion = false
        var now = 100.0
        var rates: [Double] = []
        var frame: ((Double) -> Void)?

        var animationLocalTime: Double { animationLocalTime(at: now) }
        func animationLocalTime(at hostTime: Double) -> Double { hostTime - Host.layerStart }

        func loomFrames(maxFps: Double, _ tick: @escaping (Double) -> Void) -> () -> Void {
            rates.append(maxFps)
            frame = tick
            return { [weak self] in self?.frame = nil }
        }

        func advance(_ seconds: Double) {
            now += seconds
            frame?(seconds)
        }
    }

    private let host = Host()
    private var runtime: LoomRuntime!

    private func element(_ keyframes: String) throws -> Element {
        runtime = LoomRuntime(document: try LoomCompiler.compile("state goal = 100\nstate runs = true\nVStack { Rect().keyframes(\(keyframes)) }"))
        return try element()
    }

    private func element() throws -> Element {
        _ = runtime.flush()
        var last: Element?
        runtime.root.forEachDescendant { last = $0 }
        return try XCTUnwrap(last)
    }

    private func set(_ name: String, _ value: Value) throws -> Element {
        runtime.set(name, value)
        return try element()
    }

    private func sync(_ control: LoomKeyframedControl, _ element: Element, id: AnyObject? = nil) {
        host.syncControlTimeline(control, element, id: ObjectIdentifier(id ?? element))
    }

    func testOnlyParametersAndEventsAskForFrames() throws {
        let control = Control()
        sync(control, try element("opacity: [0, 1], duration: 1"))
        XCTAssertTrue(host.controlTimelines.isEmpty)
        XCTAssertEqual(host.rates, [])
        sync(control, try element(#"events: [["at": 0.5, "name": "spin", "args": [7]]], duration: 1"#))
        XCTAssertEqual(host.rates, [0])
        host.advance(0.4)
        XCTAssertEqual(control.events, [])
        host.advance(0.2)
        host.advance(0.2)
        XCTAssertEqual(control.events, ["spin7"])
        XCTAssertEqual(control.widths, [])
    }

    func testAControlFollowsItsParametersOnEveryFrameUntilTheyEnd() throws {
        let control = SilentControl()
        sync(control, try element(#"params: ["width": [0, 100]], events: [["at": 0, "name": "start"]], duration: 1, curve: "linear""#))
        XCTAssertEqual(control.widths, [0])
        for _ in 0 ..< 3 { host.advance(0.25) }
        XCTAssertEqual(control.widths, [0, 25, 50, 75])
        XCTAssertNotNil(host.controlTimelineStop)
        host.advance(0.25)
        XCTAssertEqual(control.widths.last, 100)
        XCTAssertNil(host.controlTimelineStop)
        XCTAssertNil(host.frame)
        XCTAssertEqual(host.rates, [0])
    }

    func testOneClockRunsFromTheFirstControlToTheLast() throws {
        let short = Control(), long = Control()
        sync(short, try element(#"params: ["width": [0, 10]], duration: 1"#), id: short)
        sync(long, try element(#"params: ["width": [0, 10]], duration: 2"#), id: long)
        XCTAssertEqual(host.rates, [0])
        host.advance(1.5)
        XCTAssertEqual(short.widths, [0, 10])
        XCTAssertNotNil(host.frame)
        host.advance(-1)
        XCTAssertEqual(short.widths, [0, 10])
        host.advance(2)
        XCTAssertNil(host.frame)
        XCTAssertEqual(long.widths.last, 10)
        sync(short, try element(#"params: ["width": [10, 0]], duration: 1"#), id: short)
        XCTAssertEqual(host.rates, [0, 0])
        XCTAssertNotNil(host.frame)
    }

    func testATimelineStartsNowOrAtItsTimeAndAfterItsDelay() throws {
        for (start, width) in [("", 0.0), (", since: 98", 40), (", since: 98, delay: 1", 20), (", since: 99.5, delay: 0.5", 0)] {
            let control = Control()
            sync(control, try element(#"params: ["width": [0, 100]], duration: 5, curve: "linear""# + start), id: control)
            XCTAssertEqual(control.widths, [width], start)
        }
        let late = Control()
        sync(late, try element(#"params: ["width": [0, 100]], duration: 1, delay: 1, curve: "linear""#), id: late)
        host.advance(0.5)
        XCTAssertEqual(late.widths, [0])
        host.advance(1)
        XCTAssertEqual(late.widths, [0, 50])
    }

    func testTheSameKeyframesKeepRunningAndOthersStartAgain() throws {
        let control = Control()
        let element = try element(#"params: ["width": [0, goal]], duration: 1, curve: "linear""#)
        sync(control, element)
        host.advance(0.5)
        sync(control, element)
        XCTAssertEqual(control.widths, [0, 50])
        host.advance(0.25)
        XCTAssertEqual(control.widths, [0, 50, 75])
        sync(control, try set("goal", .int(200)))
        XCTAssertEqual(control.widths, [0, 50, 75, 0])
        host.advance(0.5)
        XCTAssertEqual(control.widths.last, 100)
        XCTAssertEqual(host.rates, [0])
    }

    func testARecreatedControlGetsTheCurrentValuesAtOnce() throws {
        let first = Control(), second = Control(), third = Control()
        let element = try element(#"params: ["width": [0, 100]], events: [["at": 0.2, "name": "spin"]], duration: 1, curve: "linear""#)
        sync(first, element)
        host.advance(0.5)
        sync(second, element)
        XCTAssertEqual(second.widths, [50])
        host.advance(0.5)
        XCTAssertEqual(first.widths, [0, 50])
        XCTAssertEqual(second.widths, [50, 100])
        XCTAssertNil(host.frame)
        host.now += 5
        sync(third, element)
        XCTAssertEqual(third.widths, [100])
        XCTAssertEqual([first.events, second.events, third.events], [["spin"], [], []])
        XCTAssertEqual(host.rates, [0])
        XCTAssertNil(host.controlTimelineStop)
    }

    func testRemovedKeyframesStopTheClock() throws {
        let control = Control(), other = Control()
        let element = try element(#"params: runs ? ["width": [0, 100]] : nil, duration: 1"#)
        sync(control, element)
        sync(other, element, id: other)
        _ = try set("runs", .bool(false))
        sync(control, element)
        XCTAssertNotNil(host.frame)
        sync(other, element, id: other)
        XCTAssertNil(host.frame)
        XCTAssertNil(host.controlTimelineStop)
        XCTAssertTrue(host.controlTimelines.isEmpty)
        XCTAssertEqual(control.widths, [0])
    }

    func testAReleasedControlIsForgottenWithTheNextFrame() throws {
        sync(Control(), try element(#"params: ["width": [0, 100]], duration: 1"#))
        XCTAssertEqual(host.controlTimelines.count, 1)
        XCTAssertNotNil(host.frame)
        host.advance(0.1)
        XCTAssertTrue(host.controlTimelines.isEmpty)
        XCTAssertNil(host.frame)
        XCTAssertNil(host.controlTimelineStop)
    }

    func testReducedMotionShowsTheLastValuesWithoutFramesAndEvents() throws {
        host.reducesControlMotion = true
        let control = Control()
        sync(control, try element(#"params: ["width": [0, 60, 30]], events: [["at": 0, "name": "spin"]], duration: 1"#))
        XCTAssertEqual(control.widths, [30])
        XCTAssertEqual(control.events, [])
        XCTAssertEqual(host.rates, [])
        XCTAssertNil(host.controlTimelineStop)
    }

    func testAControlMayStartItsNextTimelineFromAnEvent() throws {
        let control = Control()
        let element = try element(#"params: ["width": [0, goal]], events: [["at": 0.5, "name": "to", "args": [goal]]], duration: 1, curve: "linear""#)
        control.onEvent = { [weak control, unowned self] in
            guard let control, control.events == ["to100"], let next = try? set("goal", .int(300)) else { return }
            sync(control, next)
        }
        sync(control, element)
        host.advance(0.5)
        XCTAssertEqual(control.widths, [0, 50, 0])
        host.advance(0.5)
        XCTAssertEqual(control.widths.last, 150)
        XCTAssertEqual(control.events, ["to100", "to300"])
        XCTAssertEqual(host.rates, [0])
        host.advance(0.5)
        XCTAssertNil(host.frame)
    }

    func testASampleOfTheParametersNeedsNoControl() throws {
        let moving = try XCTUnwrap(try element(#"params: ["width": [0, 100]], duration: 2, delay: 1, curve: "linear""#).style.keyframes)
        XCTAssertEqual(moving.controlParameters(after: 0.5), ["width": 25])
        XCTAssertEqual(moving.controlParameters(after: 9), ["width": 100])
        let events = try XCTUnwrap(try element(#"events: [["at": 0.5, "name": "spin"]], duration: 1"#).style.keyframes)
        XCTAssertNil(events.controlParameters(after: 0.5))
    }
}
