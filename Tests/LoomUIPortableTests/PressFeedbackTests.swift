import Foundation
import LoomCompiler
import LoomCore
import LoomGeometry
@testable import LoomUI
import XCTest

final class PressFeedbackTests: XCTestCase {
    private final class Layer {
        let name: String
        init(_ name: String) { self.name = name }
    }

    private final class SceneNode {}

    private struct Fade: Equatable {
        let layer: String
        let opacity: Float
        let duration: Double
    }

    private var runtimes: [LoomRuntime] = []

    override func tearDown() { runtimes = [] }

    private func views(_ source: String, undrawn: Set<String> = []) throws -> [String: Element] {
        let runtime = LoomRuntime(document: try LoomCompiler.compile(source))
        runtimes.append(runtime)
        var views: [String: Element] = [:]
        runtime.root.forEachDescendant { e in
            guard !e.style.id.isEmpty else { return }
            views[e.style.id] = e
            if undrawn.contains(e.style.id) { e.renderObject = SceneNode() } else { e.renderObject = Layer(e.style.id) }
        }
        return views
    }

    private func view(_ modifiers: String = "", drawn: Bool = true) throws -> Element {
        let views = try views("ZStack { Rect()\(modifiers).id(\"view\") }", undrawn: drawn ? [] : ["view"])
        return try XCTUnwrap(views["view"])
    }

    private func answer(to e: Element, pressed: Bool = true, recolored: Bool = false, byDefault: Bool = false, allowsScaling: Bool = true, host: String? = nil) -> String {
        switch LoomPressFeedback.answer(to: e, pressed: pressed, recolored: recolored, hasDefaultFeedback: byDefault, allowsScaling: allowsScaling, host: host.map(Layer.init)) {
        case .none: return "nothing"
        case let .scaleHost(layer): return "host \(layer.name)"
        case let .scale(layer): return "scale \(layer.name)"
        case .dim: return "dim"
        }
    }

    private func fades(_ e: Element, pressed: Bool) -> [Fade] {
        var fades: [Fade] = []
        LoomPressFeedback.dim(e, pressed: pressed) { (layer: Layer, opacity: Float, duration: Double) in
            fades.append(Fade(layer: layer.name, opacity: opacity, duration: duration))
        }
        return fades
    }

    func testTogglesAndSlidersDoNotAnswerAPress() throws {
        let views = try views("""
        state on = false
        state level = 0.5
        VStack {
            Toggle(on).id("toggle")
            Slider(level).id("slider")
            StepSlider(value: level, steps: ["a", "b"]).id("step slider")
            Button("Send") {}.id("button")
            Rect().onTap {}.id("rect")
        }
        """)
        XCTAssertEqual(views.filter { LoomPressFeedback.applies(to: $0.value) }.keys.sorted(), ["button", "rect", "step slider"])
    }

    func testAPressOrHoverColourRedrawsTheBackground() throws {
        let plain = try view()
        XCTAssertFalse(LoomPressFeedback.recolors(plain, byDefault: false))
        XCTAssertTrue(LoomPressFeedback.recolors(plain, byDefault: true))
        for modifier in [".pressColor(.accent)", ".hoverColor(.highlight)"] {
            var asked = false
            func byDefault() -> Bool {
                asked = true
                return false
            }
            XCTAssertTrue(LoomPressFeedback.recolors(try view(modifier), byDefault: byDefault()), modifier)
            XCTAssertFalse(asked, modifier)
        }
    }

    func testGlassAnswersBeforeScalingAndDimming() throws {
        let views = try views("""
        ZStack {
            ZStack { Rect().pressScale(0.9).id("in glass") }.glass(radius: 8, interactive: true).pressScale(0.9).id("glass")
            ZStack { ZStack {}.glass(radius: 8, interactive: true, ancestorPress: true) }.pressScale(0.9).id("around follower")
            ZStack { Rect().pressScale(0.9).id("in still glass") }.glass(radius: 8).id("still glass")
        }
        """)
        let answers = views.mapValues { [answer(to: $0), answer(to: $0, pressed: false), answer(to: $0, host: "window")] }
        XCTAssertEqual(answers, [
            "glass": ["nothing", "nothing", "nothing"], "in glass": ["nothing", "nothing", "nothing"], "around follower": ["nothing", "nothing", "nothing"],
            "in still glass": ["scale in still glass", "scale in still glass", "host window"], "still glass": ["dim", "dim", "dim"]
        ])
    }

    func testAScaledViewMovesTheHostOrItsOwnLayer() throws {
        let scaled = try view(".pressScale(0.9)"), undrawn = try view(".pressScale(0.9)", drawn: false)
        XCTAssertEqual(answer(to: scaled), "scale view")
        XCTAssertEqual(answer(to: scaled, recolored: true, byDefault: true), "scale view")
        XCTAssertEqual(answer(to: scaled, host: "window"), "host window")
        XCTAssertEqual(answer(to: undrawn, host: "window"), "host window")
        XCTAssertEqual(answer(to: undrawn), "dim")
        XCTAssertEqual(answer(to: try view(), host: "window"), "dim")
    }

    func testScalingThatIsSwitchedOffStillReleases() throws {
        let scaled = try view(".pressScale(0.9)"), plain = try view()
        XCTAssertEqual(answer(to: scaled, allowsScaling: false), "nothing")
        XCTAssertEqual(answer(to: scaled, allowsScaling: false, host: "window"), "nothing")
        XCTAssertEqual(answer(to: scaled, pressed: false, allowsScaling: false), "scale view")
        XCTAssertEqual(answer(to: scaled, pressed: false, allowsScaling: false, host: "window"), "host window")
        XCTAssertEqual(answer(to: plain, allowsScaling: false), "dim")
        for pressed in [true, false] {
            XCTAssertEqual(LoomPressFeedback.scaling(of: plain, pressed: pressed, allowed: false), .none)
            XCTAssertEqual(LoomPressFeedback.scaling(of: scaled, pressed: pressed, allowed: true), .animated)
            XCTAssertEqual(LoomPressFeedback.scaling(of: scaled, pressed: pressed, allowed: false), pressed ? .switchedOff : .animated)
        }
    }

    func testAViewDimsOnlyWithoutOtherFeedback() throws {
        let plain = try view()
        XCTAssertEqual(answer(to: plain), "dim")
        XCTAssertEqual(answer(to: plain, pressed: false), "dim")
        XCTAssertEqual(answer(to: plain, recolored: true), "nothing")
        XCTAssertEqual(answer(to: plain, byDefault: true), "nothing")
        for (modifier, expected) in [".ripple(.track)": "nothing", ".pressOpacity(1)": "nothing", ".pressOpacity(0.99)": "dim"] {
            XCTAssertEqual(answer(to: try view(modifier)), expected, modifier)
        }
    }

    func testAPressDimsTheViewOrTheFirstDrawnViewsInside() throws {
        let source = """
        ZStack {
            ZStack {
                Rect().opacity(0.5).pressOpacity(0.1).id("half")
                ZStack { Rect().id("inside") }.opacity(0.8).id("group")
                ZStack { ZStack { Rect().id("deep") }.id("inner") }.id("outer")
                if true { Rect().id("branch") }
            }.opacity(0.9).pressOpacity(0.3).id("view")
            Rect().id("beside")
        }
        """
        let all = try views(source), some = try views(source, undrawn: ["view", "outer", "inner"])
        let drawn = try XCTUnwrap(all["view"]), undrawn = try XCTUnwrap(some["view"])
        XCTAssertEqual(fades(drawn, pressed: true), [Fade(layer: "view", opacity: 0.9 * 0.3, duration: 0.05)])
        XCTAssertEqual(fades(drawn, pressed: false), [Fade(layer: "view", opacity: 0.9, duration: 0.2)])
        let inside: [(layer: String, opacity: Float)] = [("half", 0.5), ("group", 0.8), ("deep", 1), ("branch", 1)]
        XCTAssertEqual(fades(undrawn, pressed: true), inside.map { Fade(layer: $0.layer, opacity: $0.opacity * 0.6, duration: 0.05) })
        XCTAssertEqual(fades(undrawn, pressed: false), inside.map { Fade(layer: $0.layer, opacity: $0.opacity, duration: 0.2) })
    }

    func testAScaleStartsOnlyOnAChange() throws {
        let press = try XCTUnwrap(LoomPressScale(0.9, pressed: true, isDown: false))
        XCTAssertEqual([press.from, press.to], [1, 0.9])
        let release = try XCTUnwrap(LoomPressScale(0.9, pressed: false, isDown: true))
        XCTAssertEqual([release.from, release.to], [0.9, 1])
        XCTAssertNil(LoomPressScale(0.9, pressed: true, isDown: true))
        XCTAssertNil(LoomPressScale(0.9, pressed: false, isDown: false))
    }

    func testTheHostScalesAroundTheWholePixelNearItsCentre() throws {
        let press = try XCTUnwrap(LoomPressScale(1.5, pressed: true, isDown: false)), size = CGSize(width: 31, height: 28)
        let cases: [(anchor: CGPoint, scale: CGFloat, still: CGPoint)] = [
            (.zero, 1, CGPoint(x: 15, y: 14)), (CGPoint(x: 0.5, y: 0.5), 1, CGPoint(x: -0.5, y: 0)),
            (CGPoint(x: 1, y: 0), 1, CGPoint(x: -16, y: 14)), (.zero, 2, CGPoint(x: 15.5, y: 14))
        ]
        for (anchor, scale, still) in cases {
            let transforms = press.transforms(size: size, anchor: anchor, backingScale: scale)
            XCTAssertEqual(transforms.from, .identity)
            XCTAssertEqual(transforms.to, LoomTransform3D(affine: LoomTransform(a: 1.5, b: 0, c: 0, d: 1.5, tx: -still.x / 2, ty: -still.y / 2)))
        }
        let release = try XCTUnwrap(LoomPressScale(1.5, pressed: false, isDown: true)).transforms(size: size, anchor: .zero, backingScale: 1)
        XCTAssertEqual(release.from, press.transforms(size: size, anchor: .zero, backingScale: 1).to)
        XCTAssertEqual(release.to, .identity)
    }
}
