@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class ScrubTests: XCTestCase {
    private let size = CGSize(width: 216, height: 60)
    private var events: [String] = []

    private func open(_ slider: String, state: String = "", below: String = "") throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile("""
        state position = 0
        state off = false
        state shown = true
        \(state)
        VStack(alignment: .leading, spacing: 0) {
            if shown { \(slider).frame(width: 216, height: 40)
                .onScrub { emit("scrub", phase, value) }
                .onChange { emit("change", newValue) }
                .disabled(off) }
            \(below)
        }
        """), title: "", size: size, state: [:])
        screen.emitted = { name, args in
            self.events.append(((name == "scrub" ? [] : [name]) + args.map { $0 == .null ? "null" : $0.text }).joined(separator: " "))
            return true
        }
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    private func at(_ x: Double, _ y: Double = 20) -> CGPoint { CGPoint(x: 8 + x, y: y) }

    private func take() -> [String] {
        defer { events = [] }
        return events
    }

    func testABarThatIsNotLiveChangesTheValueOnRelease() throws {
        let screen = try open("Slider(position, min: 0, max: 100, lineWidth: 3).linear([\"live\": false])")
        screen.down(at(50), button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(take(), ["hover 25", "start null", "move null"])
        screen.move(at(100), held: true)
        screen.move(at(150, 300), held: true)
        XCTAssertEqual(take(), ["hover 50", "move 50", "hover 75", "move 75"])
        screen.up(at(150, 300), button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(take(), ["end null", "change 75", "move null"])
    }

    func testALiveBarChangesTheValueWhileItIsDragged() throws {
        let screen = try open("Slider(position, min: 0, max: 100, lineWidth: 3).linear([:])")
        screen.down(at(50), button: 0, clicks: 1, modifiers: 0)
        screen.move(at(100), held: true)
        screen.up(at(100), button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(take(), ["hover 25", "start null", "hover 50", "change 50", "end null", "change 50", "move null"])
    }

    func testControlWidthOptionChangesScrubValuesWithoutChangingProgress() throws {
        for useControlWidth in [false, true] {
            for live in [false, true] {
                let option = useControlWidth ? ", \"scrubUsesControlWidth\": true" : ""
                let screen = try open("Slider(position, min: 0, max: 100, lineWidth: 3).linear([\"live\": \(live)\(option)])")
                var samples: [[Value]] = []
                screen.emitted = { name, args in
                    samples.append(name == "scrub" ? args : [.string(name)] + args)
                    return true
                }

                let start = at(46)
                screen.move(start, held: false)
                XCTAssertEqual(samples, [[.string("hover"), .double(useControlWidth ? 25 : 23)]])
                screen.down(start, button: 0, clicks: 1, modifiers: 0)
                samples.removeAll()

                let point = at(47.25)
                let progress = 47.25 / 200.0
                let preview = (useControlWidth ? 55.25 / 216 : progress) * 100
                screen.move(point, held: true)
                XCTAssertEqual(samples, [
                    [.string("hover"), .double(preview)],
                    live ? [.string("change"), .double(progress * 100)] : [.string("move"), .double(preview)],
                ])
                XCTAssertEqual(screen.painter.scrub?.fraction, live ? nil : progress)
                samples.removeAll()

                screen.up(point, button: 0, clicks: 1, modifiers: 0)
                XCTAssertEqual(samples, [[.string("end"), .null], [.string("change"), .double(progress * 100)], [.string("move"), .null]])
            }
        }
    }

    func testATrackSliderWithoutLinearOptionsEndsBeforeItsLastChange() throws {
        let screen = try open("Slider(position, min: 0, max: 100, lineWidth: 3)")
        screen.down(at(46), button: 0, clicks: 1, modifiers: 0)
        screen.up(at(46), button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(take(), ["hover 25", "start null", "end null", "change 25"])
    }

    func testAScrubberStartsBeforeAndEndsAfterItsChanges() throws {
        let screen = try open("Slider(position, min: 0, max: 100, knob: 16)")
        screen.down(at(50), button: 0, clicks: 1, modifiers: 0)
        screen.move(at(100), held: true)
        screen.up(at(100), button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(take(), ["hover 25", "start null", "change 25", "change 50", "change 50", "end null"])
    }

    func testHoverFollowsThePointerAndLeavesOnce() throws {
        let screen = try open("Slider(position, min: 0, max: 100, lineWidth: 3)", below: "Rect().frame(width: 216, height: 20)")
        screen.move(at(46), held: false)
        screen.move(at(46, 30), held: false)
        screen.move(at(100), held: false)
        screen.move(at(100, 50), held: false)
        screen.move(at(90, 50), held: false)
        XCTAssertEqual(take(), ["hover 25", "hover 50", "hover null"])
        screen.move(at(46), held: false)
        screen.exit()
        XCTAssertEqual(take(), ["hover 25", "hover null"])
    }

    func testABarDisabledDuringADragOnlyEnds() throws {
        for slider in ["lineWidth: 3).linear([\"live\": false])", "knob: 16)"] {
            let screen = try open("Slider(position, min: 0, max: 100, " + slider)
            screen.down(at(50), button: 0, clicks: 1, modifiers: 0)
            screen.show(["off": .bool(true)])
            screen.frame(size, scale: 1, time: 1)
            _ = take()
            screen.up(at(100), button: 0, clicks: 1, modifiers: 0)
            XCTAssertEqual(take(), ["end null"], slider)
        }
    }

    func testABarRemovedDuringADragReportsNothing() throws {
        let screen = try open("Slider(position, min: 0, max: 100, lineWidth: 3)")
        screen.down(at(50), button: 0, clicks: 1, modifiers: 0)
        screen.show(["shown": .bool(false)])
        screen.frame(size, scale: 1, time: 1)
        _ = take()
        screen.up(at(100), button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(take(), [])
    }
}
