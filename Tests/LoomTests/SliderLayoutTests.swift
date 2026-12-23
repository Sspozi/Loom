import LoomCompiler
import LoomCore
import XCTest

final class SliderLayoutTests: XCTestCase {
    func testAPlainSliderHasAKnobAsTallAsTheView() {
        let size = CGSize(width: 200, height: 22)
        let half = LoomSliderLayout(.plain, in: size, fraction: 0.5)
        XCTAssertEqual(half.track, CGRect(x: 0, y: 9, width: 200, height: 4))
        XCTAssertEqual(half.fill, CGRect(x: 0, y: 9, width: 100, height: 4))
        XCTAssertEqual(half.knob, CGRect(x: 89, y: 0, width: 22, height: 22))
        XCTAssertNil(half.tick)
        XCTAssertEqual([0, 0.05, 0.95, 1].map { LoomSliderLayout(.plain, in: size, fraction: $0).knob?.minX }, [0, 0, 178, 178])
    }

    func testAProgressBarIsAsTallAsTheViewAndHasNoKnob() {
        let bar = LoomSliderLayout(.bar, in: CGSize(width: 200, height: 6), fraction: 0.25)
        XCTAssertEqual(bar.track, CGRect(x: 0, y: 0, width: 200, height: 6))
        XCTAssertEqual(bar.fill, CGRect(x: 0, y: 0, width: 50, height: 6))
        XCTAssertNil(bar.knob)
    }

    func testALineEndsOnAPixel() {
        let size = CGSize(width: 100, height: 20)
        for (scale, y, width) in [(0, 8, 33), (1, 8, 33), (2, 8.5, 33.5), (3, 8 + 1.0 / 3, 33 + 1.0 / 3)] as [(CGFloat, CGFloat, CGFloat)] {
            let line = LoomSliderLayout(.line(3), in: size, fraction: 0.335, scale: scale)
            XCTAssertEqual(line.track, CGRect(x: 0, y: y, width: 100, height: 3), "\(scale)")
            XCTAssertEqual(line.fill, CGRect(x: 0, y: y, width: width, height: 3), "\(scale)")
            XCTAssertEqual(line.knob, CGRect(x: width - 10, y: 0, width: 20, height: 20), "\(scale)")
        }
    }

    func testASmallKnobMovesBetweenTheEndsOfItsTrack() {
        let size = CGSize(width: 200, height: 24)
        let layouts = [0.25, 0.5, 0.75].map { LoomSliderLayout(.knob(17), in: size, fraction: $0, origin: 0.5) } + [LoomSliderLayout(.knob(17), in: size, fraction: 0.5)]
        XCTAssertEqual(layouts.map(\.fill.minX), [54.25, 100, 100, 8.5])
        XCTAssertEqual(layouts.map(\.fill.width), [45.75, 0, 45.75, 91.5])
        XCTAssertEqual(layouts.map(\.tick), [CGRect(x: 98, y: 6, width: 4, height: 12), layouts[0].tick, layouts[0].tick, nil])
        XCTAssertEqual(layouts[0].track, CGRect(x: 8.5, y: 11, width: 183, height: 2))
        XCTAssertEqual(layouts[0].knob, CGRect(x: 45.75, y: 3, width: 17, height: 17))
        XCTAssertEqual(LoomSliderLayout(.knob(30), in: CGSize(width: 20, height: 20), fraction: 1).track.width, 1)
    }

    func testThePointerFindsTheValueUnderIt() {
        for fraction in [0, 0.3, 0.5, 1] as [CGFloat] {
            let small = LoomSliderLayout(.knob(16), in: CGSize(width: 216, height: 20), fraction: fraction)
            XCTAssertEqual(LoomSliderLayout.fraction(atX: small.knob?.midX ?? 0, width: 216, knob: 16), fraction, accuracy: 1e-9)
            XCTAssertEqual(LoomSliderLayout.fraction(atX: LoomSliderLayout(.plain, in: small.track.size, fraction: fraction).fill.maxX, width: 200), fraction, accuracy: 1e-9)
        }
        XCTAssertEqual([-5, 205].map { LoomSliderLayout.fraction(atX: $0, width: 200) }, [0, 1])
        XCTAssertEqual([0, 0.5, 3].map { LoomSliderLayout.fraction(atX: $0, width: 0) }, [0, 0.5, 1])
    }

    func testAValueNeedsARange() {
        XCTAssertEqual(LoomSliderLayout.fraction(of: 30, from: -10, to: 90), 0.4)
        XCTAssertEqual([-20, 100].map { LoomSliderLayout.fraction(of: $0, from: -10, to: 90) }, [0, 1])
        XCTAssertEqual([(5, 5), (9, 1)].map { LoomSliderLayout.fraction(of: 5, from: $0.0, to: $0.1) }, [0, 0])
    }

    func testTheFormFollowsTheSlider() throws {
        let runtime = LoomRuntime(document: try LoomCompiler.compile("VStack { Slider(0.5); Slider(0.5, knob: 17); Slider(0.5, lineWidth: 3); Slider(0.5, lineWidth: 3, knob: 17); Slider(0.5, lineWidth: -2) }"))
        var forms: [LoomSliderLayout.Form] = []
        runtime.root.forEachDescendant { if $0.kind == .slider { forms.append(LoomSliderLayout.Form($0.style)) } }
        XCTAssertEqual(forms, [.plain, .knob(17), .line(3), .line(3), .line(0)])
    }
}
