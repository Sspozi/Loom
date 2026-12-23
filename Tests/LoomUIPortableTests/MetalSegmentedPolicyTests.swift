import XCTest
import LoomCore
@testable import LoomUI

final class MetalSegmentedPolicyTests: XCTestCase {
    func testFrameExposesProgramOffsets() {
        let layout = MetalGlassSegmentedLayout(labels: ["Day"], advances: [23.5], size: .large)
        let state = MetalGlassSegmentedLens.State(rect: layout.pillFrames[0], p: 0.5, lifted: true, selected: 0,
                                                  platter: MetalGlassPress.State(scale: 1.04, glowCenter: .zero, glowSize: 96,
                                                                                glowOpacity: 0.4, bigGlowOpacity: 0.3, active: true),
                                                  animating: false)
        let frame = LoomGlassSegmentedFrame(layout: layout, state: state, dark: false, key: true, origin: .zero)
        XCTAssertEqual(frame.core.layout, layout)
        XCTAssertEqual(frame.core.pillOffset, -0.08)
        XCTAssertEqual(frame.core.labelOffset, -1)
    }

    func testScenesUseSharedControlSceneCache() throws {
        let first = try XCTUnwrap(LoomGlassSegmentedScenes.platter(.large, dark: true, key: false))
        let second = try XCTUnwrap(LoomGlassSegmentedScenes.platter(.large, dark: true, key: false))
        XCTAssertEqual(first, second)
    }

    private func frame(p: Double = 0.5, scale: Double = 1.25, stretch: CGSize = CGSize(width: 1, height: 1), glow: Double = 0,
                       size: CGFloat = 96) -> LoomGlassSegmentedFrame {
        let layout = MetalGlassSegmentedLayout(labels: ["Day", "Week"], advances: [23.5, 34], size: .large)
        var state = MetalGlassSegmentedLens.State(rect: layout.pillFrames[1], p: p, lifted: true, selected: 1,
                                                  platter: MetalGlassPress.State(scale: scale, glowCenter: .zero, glowSize: size,
                                                                                glowOpacity: glow, bigGlowOpacity: 0, active: true),
                                                  animating: false)
        state.lensScale = stretch
        return LoomGlassSegmentedFrame(layout: layout, state: state, dark: false, key: true, origin: CGPoint(x: 30.5, y: 12))
    }

    func testControlIsCentredOnWholePoints() {
        XCTAssertEqual(LoomGlassSegmentedFrame.origin(of: CGSize(width: 101, height: 36), in: CGRect(x: 10.5, y: 4, width: 200, height: 40)),
                       CGPoint(x: 60.5, y: 6))
    }

    func testSignatureFollowsVisibleChangesOnly() {
        func sign(_ frame: LoomGlassSegmentedFrame) -> Int {
            var hasher = Hasher()
            frame.hash(into: &hasher)
            return hasher.finalize()
        }
        XCTAssertEqual(sign(frame()), sign(frame()))
        XCTAssertNotEqual(sign(frame()), sign(frame(p: 0.6)))
        XCTAssertNotEqual(sign(frame()), sign(frame(glow: 0.5)))
        XCTAssertNotEqual(sign(frame(glow: 0.5)), sign(frame(glow: 0.5, size: 90)))
        XCTAssertEqual(sign(frame(glow: 1e-5)), sign(frame(glow: 0, size: 90)))
    }

    func testLabelRasterCoversThePaddedTextOnWholePixels() throws {
        let place = try XCTUnwrap(LoomGlassLabelPlacement("Day", advance: 23.5, origin: CGPoint(x: 10.3, y: 20.75), scale: 2, light: false))
        XCTAssertEqual([place.width, place.height], [57, 40])
        XCTAssertEqual(place.rect, CGRect(x: 8, y: 6.5, width: 28.5, height: 20))
        XCTAssertEqual(place.baseline.x, 4.6, accuracy: 1e-9)
        XCTAssertEqual(place.baseline.y, 11.5, accuracy: 1e-9)
        let moved = LoomGlassLabelPlacement("Day", advance: 23.5, origin: CGPoint(x: 60.3, y: 20.75), scale: 2, light: false)
        XCTAssertEqual(moved?.key, place.key)
        XCTAssertNotEqual(LoomGlassLabelPlacement("Day", advance: 23.5, origin: CGPoint(x: 10.3, y: 20.75), scale: 2, light: true)?.key, place.key)
        XCTAssertNil(LoomGlassLabelPlacement("Day", advance: 5000, origin: .zero, scale: 2, light: false))
    }

    func testSelectionFollowsTheValueButNotItsOwnRelease() {
        var selection = LoomGlassSegmentedSelection(0)
        XCTAssertNil(selection.follow(0, isPressed: false))
        selection.release(1)
        XCTAssertNil(selection.follow(1, isPressed: false))
        XCTAssertEqual(selection.follow(0, isPressed: false)?.index, 0)
        XCTAssertNil(selection.follow(1, isPressed: true))
        XCTAssertEqual(selection.follow(1, isPressed: false)?.index, 1)
        XCTAssertNil(selection.follow(1, isPressed: false))
        var empty = LoomGlassSegmentedSelection(nil)
        XCTAssertEqual(empty.follow(1, isPressed: false)?.animated, false)
        XCTAssertEqual(empty.follow(0, isPressed: false)?.animated, true)
    }

    func testSelectionGoesBackWhenTheDocumentRefusesARelease() {
        var selection = LoomGlassSegmentedSelection(0)
        selection.release(2)
        XCTAssertEqual(selection.follow(0, isPressed: false)?.index, 0)
        XCTAssertNil(selection.follow(0, isPressed: false))
        selection.release(2)
        XCTAssertEqual(selection.follow(1, isPressed: false)?.index, 1)
        selection.release(2)
        XCTAssertNil(selection.follow(2, isPressed: false))
        XCTAssertNil(selection.follow(2, isPressed: false))
    }
}
