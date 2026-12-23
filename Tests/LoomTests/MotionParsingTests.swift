import XCTest
@testable import LoomCore
@testable import LoomCompiler

final class MotionParsingTests: XCTestCase {
    func testTimingParseNamedBezierStringsListsAndRejections() {
        for name in ["linear", "easeIn", "easeOut", "easeInOut", "default"] {
            XCTAssertEqual(LoomTiming.parse(.string(name)), .named(name))
        }
        XCTAssertNil(LoomTiming.parse(.string("Linear")))
        XCTAssertNil(LoomTiming.parse(.string("unknown")))
        XCTAssertNil(LoomTiming.parse(nil))
        XCTAssertNil(LoomTiming.parse(.int(1)))

        XCTAssertEqual(
            LoomTiming.parse(.string("cubic-bezier(0.25, 0.1, 0.25, 1.0)")),
            .bezier(0.25, 0.1, 0.25, 1.0)
        )
        XCTAssertEqual(
            LoomTiming.parse(.string("CubicBezier( -0.5 , 15 , 2.5 , -20 )")),
            .bezier(0, 10, 1, -10)
        )
        XCTAssertEqual(
            LoomTiming.parse(.string("CUBIC-BEZIER(0.2,,0.3,0.4,0.5)")),
            .bezier(0.2, 0.3, 0.4, 0.5)
        )
        XCTAssertNil(LoomTiming.parse(.string("cubic-bezier(0.25, 0.1, 0.25)")))
        XCTAssertNil(LoomTiming.parse(.string("cubic-bezier(0.25, 0.1, 0.25, 1, 2)")))
        XCTAssertNil(LoomTiming.parse(.string("cubic-bezier(0.25, nan, 0.25, 1)")))
        XCTAssertNil(LoomTiming.parse(.string("cubic-bezier(0.25, inf, 0.25, 1)")))
        XCTAssertNil(LoomTiming.parse(.string("cubic-bezier(0.25, 0.1, 0.25, 1")))

        XCTAssertEqual(
            LoomTiming.parse(.list([.double(0.4), .double(-12), .double(1.5), .double(12)])),
            .bezier(0.4, -10, 1, 10)
        )
        XCTAssertEqual(
            LoomTiming.parse(.list([.int(0), .int(1), .int(1), .int(0)])),
            .bezier(0, 1, 1, 0)
        )
        XCTAssertNil(LoomTiming.parse(.list([.double(0), .double(0), .double(1)])))
        XCTAssertNil(LoomTiming.parse(.list([.double(0), .double(.nan), .double(1), .double(1)])))
        XCTAssertNil(LoomTiming.parse(.list([.double(0), .string("x"), .double(1), .double(1)])))
    }

    func testASpringOfAnyMassOrResponseSettles() throws {
        let far = Value.double(1e300), records: [LoomRecord] = [
            ["stiffness": 100, "mass": far], ["stiffness": 0, "mass": .double(.infinity)], ["stiffness": 100, "mass": .double(.nan)],
            ["response": far], ["spring": .double(.infinity), "bounce": .double(.nan)], ["curve": "spring", "bounce": far]
        ]
        for record in records {
            let (duration, curve) = LoomCurve.parse(.record(record))
            guard case let .spring(mass, stiffness, _, _) = try XCTUnwrap(curve).kind else { return XCTFail("\(record)") }
            XCTAssertGreaterThan((stiffness / mass).squareRoot(), 0.0009, "\(record)")
            XCTAssertLessThanOrEqual(duration, 4, "\(record)")
        }
    }

    func testCurveParsePresetsRecordsAndFallbacks() {
        let (listDur, listCurve) = LoomCurve.parse(.list([.double(0.1), .double(0.2), .double(0.3), .double(0.4)]))
        XCTAssertEqual(listDur, 0.25)
        XCTAssertEqual(listCurve, LoomCurve(kind: .bezier(0.1, 0.2, 0.3, 0.4), duration: 0.25, delay: 0))

        let (badListDur, badListCurve) = LoomCurve.parse(.list([.double(0.1)]))
        XCTAssertEqual(badListDur, 0)
        XCTAssertNil(badListCurve)

        let (cubicDur, cubicCurve) = LoomCurve.parse(.string("cubic-bezier(0.2, 0.0, 0.8, 1.0)"))
        XCTAssertEqual(cubicDur, 0.25)
        XCTAssertEqual(cubicCurve, LoomCurve(kind: .bezier(0.2, 0.0, 0.8, 1.0), duration: 0.25, delay: 0))

        let (badCubicDur, badCubicCurve) = LoomCurve.parse(.string("cubic-bad"))
        XCTAssertEqual(badCubicDur, 0)
        XCTAssertNil(badCubicCurve)

        for preset in ["spring", "smooth", "bouncy", "snappy", "interactive"] {
            let (dur, curve) = LoomCurve.parse(.string(preset))
            XCTAssertGreaterThan(dur, 0)
            XCTAssertNotNil(curve)
            XCTAssertEqual(curve?.duration, dur)
        }

        let (easeDur, easeCurve) = LoomCurve.parse(.string("easeOut"))
        XCTAssertEqual(easeDur, 0.25)
        XCTAssertEqual(easeCurve, LoomCurve(kind: .timing("easeOut"), duration: 0.25, delay: 0))

        let (numStrDur, numStrCurve) = LoomCurve.parse(.string("0.4"))
        XCTAssertEqual(numStrDur, 0.4)
        XCTAssertNil(numStrCurve)

        let (springRecDur, springRecCurve) = LoomCurve.parse(.record([
            "spring": .double(0.4),
            "bounce": .double(0.2),
            "delay": .double(0.1),
        ]))
        XCTAssertEqual(springRecCurve, LoomCurve.spring(response: 0.4, bounce: 0.2, delay: 0.1))
        XCTAssertEqual(springRecDur, springRecCurve?.duration)

        let (stiffDur, stiffCurve) = LoomCurve.parse(.record([
            "mass": .double(3),
            "stiffness": .double(1000),
            "damping": .double(500),
            "springDuration": .double(0.5),
            "duration": .double(0.3),
            "delay": .double(-1),
        ]))
        XCTAssertEqual(stiffDur, 0.3)
        XCTAssertEqual(
            stiffCurve,
            LoomCurve(kind: .spring(mass: 3, stiffness: 1000, damping: 500, springDuration: 0.5), duration: 0.3, delay: 0)
        )

        let (badStiffDur, badStiffCurve) = LoomCurve.parse(.record([
            "stiffness": .double(100),
            "springDuration": .double(0),
            "duration": .double(0.3),
        ]))
        XCTAssertEqual(badStiffDur, 0)
        XCTAssertNil(badStiffCurve)

        let (timedDur, timedCurve) = LoomCurve.parse(.record([
            "duration": .double(12),
            "delay": .double(0.2),
            "curve": .string("easeInOut"),
        ]))
        XCTAssertEqual(timedDur, 10)
        XCTAssertEqual(timedCurve, LoomCurve(kind: .timing("easeInOut"), duration: 10, delay: 0.2))

        XCTAssertEqual(LoomCurve.parse(.bool(true)).0, 1.0)
        XCTAssertNil(LoomCurve.parse(.bool(true)).1)
        XCTAssertEqual(LoomCurve.parse(.bool(false)).0, 0)
        XCTAssertEqual(LoomCurve.parse(.null).0, 0)
        XCTAssertEqual(LoomCurve.parse(.double(0.75)).0, 0.75)
    }

    func testAnimationModifierLabelsAndFirstArgumentCompileIntoCurves() throws {
        func animationValue(_ modifier: String) throws -> Value {
            let document = try LoomCompiler.compile("Rect().\(modifier)")
            let prop = try XCTUnwrap(document.nodes.flatMap(\.props).first { $0.key == .animation })
            guard case let .constant(value) = prop.value else { throw XCTSkip("animation was not constant") }
            return value
        }
        let spring = LoomCurve.spring(response: 0.5, bounce: 0)
        let labeled = LoomCurve.parse(try animationValue("animation(duration: 0.4, curve: .spring)"))
        XCTAssertEqual(labeled.0, 0.4)
        guard case let .spring(mass, stiffness, damping, _) = spring.kind else { return XCTFail("expected a spring") }
        XCTAssertEqual(labeled.1, LoomCurve(kind: .spring(mass: mass, stiffness: stiffness, damping: damping, springDuration: spring.duration), duration: 0.4, delay: 0))
        XCTAssertNil(LoomCurve.parse(try animationValue("animation(duration: 0, curve: .spring)")).1)

        let unlabeledCurve = LoomCurve.parse(try animationValue("animation(.spring, delay: 0.1)"))
        XCTAssertEqual(unlabeledCurve.0, spring.duration)
        XCTAssertEqual(unlabeledCurve.1, LoomCurve(kind: spring.kind, duration: spring.duration, delay: 0.1))

        let unlabeledDuration = LoomCurve.parse(try animationValue("animation(0.4, curve: \"easeOut\")"))
        XCTAssertEqual(unlabeledDuration.0, 0.4)
        XCTAssertEqual(unlabeledDuration.1, LoomCurve(kind: .timing("easeOut"), duration: 0.4, delay: 0))

        let delayed = LoomCurve.parse(try animationValue("animation(0.4, delay: 0.1)"))
        XCTAssertEqual(delayed.0, 0.4)
        XCTAssertEqual(delayed.1, LoomCurve(kind: .timing("default"), duration: 0.4, delay: 0.1))
    }

    func testACurveWrittenAsACallKeepsItsNameAndArguments() throws {
        func style(_ modifier: String) throws -> ElementStyle {
            let runtime = LoomRuntime(document: try LoomCompiler.compile("state on = true\nRect().\(modifier)"))
            _ = runtime.flush()
            return runtime.root.style
        }
        func assertSame(_ call: String, _ labels: String, line: UInt = #line) throws {
            let written = try style("animation(\(call))"), expected = try style("animation(\(labels))")
            XCTAssertEqual(written.animationCurve, expected.animationCurve, call, line: line)
            XCTAssertEqual(written.animation, expected.animation, call, line: line)
            XCTAssertEqual(try style("colorAnimation(\(call))").colorCurve, expected.animationCurve, call, line: line)
        }
        try assertSame(".linear(duration: 0.4)", "duration: 0.4, curve: .linear")
        try assertSame(".easeOut(0.4)", "duration: 0.4, curve: .easeOut")
        try assertSame(".bouncy(duration: 0.4)", "duration: 0.4, curve: .bouncy")
        try assertSame(".easeOut(duration: 0.4), delay: 0.1", "duration: 0.4, curve: .easeOut, delay: 0.1")
        try assertSame("on ? .linear(duration: 0.4) : .spring, delay: 0.1", "duration: 0.4, curve: .linear, delay: 0.1")
        try assertSame(".spring(response: 0.4, bounce: 0.2)", "spring: 0.4, bounce: 0.2")
        try assertSame(".spring(response: 0.4, bounce: 0.2), delay: 0.1", "spring: 0.4, bounce: 0.2, delay: 0.1")
        try assertSame("curve: .spring(response: 0.4), delay: 0.1", "spring: 0.4, delay: 0.1")
        try assertSame(".spring(bounce: 0.3)", "spring: 0.5, bounce: 0.3")
    }

    func testASpringGivenByItsResponseTakesPlaybackDurations() throws {
        func style(_ modifier: String) throws -> ElementStyle {
            let runtime = LoomRuntime(document: try LoomCompiler.compile("Rect().\(modifier)"))
            _ = runtime.flush()
            return runtime.root.style
        }
        for name in ["animation", "colorAnimation"] {
            func curve(_ arguments: String) throws -> LoomCurve? {
                let style = try style("\(name)(\(arguments))")
                return name == "animation" ? style.animationCurve : style.colorCurve
            }
            let named = try XCTUnwrap(curve(".spring(bounce: 0.2), duration: 0.2"))
            XCTAssertEqual(named.duration, 0.2, name)
            XCTAssertEqual(try curve(".spring(response: 0.5, bounce: 0.2), duration: 0.2"), named, name)
            XCTAssertEqual(try curve("spring: 0.5, bounce: 0.2, duration: 0.2"), named, name)
            let both = try XCTUnwrap(curve("spring: 0.5, bounce: 0.2, springDuration: 0.4, duration: 0.2, delay: 0.1"))
            XCTAssertEqual(both.duration, 0.2, name)
            XCTAssertEqual(both.delay, 0.1, name)
            guard case let .spring(mass, stiffness, damping, length) = both.kind, case let .spring(m, k, c, _) = named.kind else { return XCTFail(name) }
            XCTAssertEqual([mass, stiffness, damping], [m, k, c], name)
            XCTAssertEqual(length, 0.4, name)
            XCTAssertNil(try curve("spring: 0.5, bounce: 0.2, springDuration: 0.5, duration: 0"), name)
            XCTAssertNil(try curve(".spring(response: 0.5, bounce: 0.2), duration: 0"), name)
            XCTAssertNil(try curve("spring: 0.5, springDuration: 0, duration: 0.2"), name)
            XCTAssertEqual(try curve("spring: 0.5, bounce: 0.2, springDuration: 0.3"), try curve("spring: 0.5, bounce: 0.2"), name)
            XCTAssertNotNil(try curve("spring: 0.5, bounce: 0.2"), name)
        }
        XCTAssertEqual(try style("animation(.spring(response: 0.5, bounce: 0.2), duration: 0.2)").animation, 0.2)
        XCTAssertEqual(try style("animation(spring: 0.5, bounce: 0.2, springDuration: 0.5, duration: 0)").animation, 0)
    }

    func testKeyframesParseTracksAliasesCurvesAndBounds() {
        XCTAssertNil(LoomKeyframes.parse(.int(1)))
        XCTAssertNil(LoomKeyframes.parse(.record(["opacity": .list([.double(1)])])))

        let input: Value = .record([
            "opacity": .list([.double(0), .double(0.5), .double(1)]),
            "dashPhase": .list([.double(0), .double(10)]),
            "color": .list([.string("#ff0000"), .string("#00ff00")]),
            "path": .list([.string("M0 0"), .string("M1 1")]),
            "times": .list([.double(-0.5), .double(0.5), .double(1.5)]),
            "duration": .double(99),
            "repeat": .bool(true),
            "autoreverse": .bool(true),
            "delay": .double(-2),
            "curve": .string("cubic-bezier(0.2, 0.3, 0.4, 0.5)"),
            "curves": .list([.string("easeIn"), .string("bad")]),
            "dashPhaseCurve": .string("easeOut"),
            "colorCurve": .string("easeInOut"),
            "opacityCurve": .list([.double(0.1), .double(0.2), .double(0.3), .double(0.4)]),
            "restart": .int(7),
            "since": .double(12.5),
        ])
        guard let parsed = LoomKeyframes.parse(input) else {
            return XCTFail("expected keyframes")
        }
        XCTAssertEqual(parsed.values["opacity"], [0, 0.5, 1])
        XCTAssertEqual(parsed.values["lineDashPhase"], [0, 10])
        XCTAssertEqual(parsed.colors["foreground"], [.string("#ff0000"), .string("#00ff00")])
        XCTAssertEqual(parsed.lists["path"], [.string("M0 0"), .string("M1 1")])
        XCTAssertEqual(parsed.times, [0, 0.5, 1])
        XCTAssertEqual(parsed.duration, 60)
        XCTAssertEqual(parsed.repeatCount, .infinity)
        XCTAssertTrue(parsed.autoreverse)
        XCTAssertEqual(parsed.delay, 0)
        XCTAssertEqual(parsed.timing, .bezier(0.2, 0.3, 0.4, 0.5))
        XCTAssertEqual(parsed.curve, "bezier")
        XCTAssertEqual(parsed.curves, [.named("easeIn"), .named("linear")])
        XCTAssertEqual(parsed.trackCurves["lineDashPhase"], .named("easeOut"))
        XCTAssertEqual(parsed.trackCurves["foreground"], .named("easeInOut"))
        XCTAssertEqual(parsed.trackCurves["opacity"], .bezier(0.1, 0.2, 0.3, 0.4))
        XCTAssertEqual(parsed.restart, .int(7))
        XCTAssertEqual(parsed.since, 12.5)
        XCTAssertEqual(parsed.trackCount, 4)

        let numericRepeat: Value = .record([
            "scale": .list([.double(1), .double(2)]),
            "repeat": .double(2_000_000),
            "since": .double(-1),
        ])
        let parsedNumeric = LoomKeyframes.parse(numericRepeat)
        XCTAssertEqual(parsedNumeric?.repeatCount, 1_000_000)
        XCTAssertNil(parsedNumeric?.since)
    }
    func testKeyframeFallRejectsExtremeAndNonFiniteValuesWithoutTrapping() {
        let hugeSpan: Value = .record(LoomRecord([
            "fall": .record(LoomRecord([
                "spans": .list([.list([.double(0), .double(1e20)])]),
                "step": .double(0.0001),
            ])),
        ]))
        let hugeResult = LoomKeyframes.parse(hugeSpan)
        XCTAssertEqual(hugeResult?.times?.count, LoomKeyframes.maxFrames)

        let extremeSpan: Value = .record(LoomRecord([
            "fall": .record(LoomRecord([
                "spans": .list([.list([.double(-1e308), .double(1e308)])]),
                "step": .double(0.0001),
            ])),
        ]))
        let extremeResult = LoomKeyframes.parse(extremeSpan)
        XCTAssertEqual(extremeResult?.times?.count, 5)

        let hugeIndex: Value = .record(LoomRecord([
            "fall": .record(LoomRecord([
                "spans": .list([.list([.double(1e20), .double(1e20)])]),
                "tick": .double(0.0001),
                "glyphs": .list([.string("a")]),
            ])),
        ]))
        XCTAssertNotNil(LoomKeyframes.parse(hugeIndex))

        let extremeFirstTick: Value = .record(LoomRecord([
            "fall": .record(LoomRecord([
                "spans": .list([.list([.double(0), .double(1)])]),
                "firstTick": .double(-1e20),
                "glyphs": .list([.string("a")]),
            ])),
        ]))
        XCTAssertNotNil(LoomKeyframes.parse(extremeFirstTick))

        let nanSpan: Value = .record(LoomRecord([
            "fall": .record(LoomRecord([
                "spans": .list([.list([.double(.nan), .double(1)]), .list([.double(0), .double(.infinity)])]),
                "glyphs": .list([.string("a")]),
            ])),
        ]))
        XCTAssertNil(LoomKeyframes.parse(nanSpan))

        let manySpans: Value = .record(LoomRecord([
            "fall": .record(LoomRecord([
                "spans": .list(Array(repeating: .list([.double(0), .double(10)]), count: 10_000)),
                "step": .double(0.01),
            ])),
        ]))
        XCTAssertEqual(LoomKeyframes.parse(manySpans)?.times?.count, LoomKeyframes.maxFrames)
    }

    func testKeyframeCopiesClampAHugeCountWithoutTrapping() {
        let ramp = Value.list([.int(0), .int(1)])
        let copies = LoomKeyframeCopies.parse(.record(["count": .double(1e30), "spacing": ramp, "counts": ramp, "alpha": ramp]))
        XCTAssertEqual(copies?.count, 64)
    }

    func testKeyframeFallGridPreservesFiniteInteriorPoints() {
        XCTAssertEqual(LoomKeyframeFall.grid(0, 1, 0.25), [0, 0.25, 0.5, 0.75, 1])
        XCTAssertEqual(LoomKeyframeFall.grid(0, 1, 0.25, limit: 3), [0, 0.25, 0.5])
        XCTAssertEqual(LoomKeyframeFall.grid(0, 1, 0.25, limit: 1), [0])
        XCTAssertEqual(LoomKeyframeFall.grid(0, 1, 0.25, limit: 0), [])
    }
}
