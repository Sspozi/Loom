import Foundation
import LoomCore
import LoomGeometry
@testable import LoomUI
import XCTest

final class EffectStylePlanTests: XCTestCase {
    func testShadowPlanDefaultsAndExplicitOverrides() {
        XCTAssertNil(LoomShadowPlan(.null, pathDataEmpty: true))

        let defaults = LoomShadowPlan(.record([:]), pathDataEmpty: true)
        XCTAssertEqual(defaults, LoomShadowPlan(
            .record(["radius": .double(6), "opacity": .double(0.18), "x": .double(0), "y": .double(2)]),
            pathDataEmpty: true
        ))
        XCTAssertEqual(defaults?.radius, 6)
        XCTAssertEqual(defaults?.opacity, 0.18)
        XCTAssertEqual(defaults?.offset, CGSize(width: 0, height: 2))
        XCTAssertEqual(defaults?.usesPath, true)

        let noPath = LoomShadowPlan(.record(["radius": .double(12), "x": .double(-2), "path": .bool(false)]), pathDataEmpty: true)
        XCTAssertEqual(noPath?.offset, CGSize(width: -2, height: 4))
        XCTAssertEqual(noPath?.usesPath, false)

        let withVector = LoomShadowPlan(.record(["radius": .double(9)]), pathDataEmpty: false)
        XCTAssertEqual(withVector?.usesPath, false)
    }

    func testPathOutlineSpecFiltersInvalidWidthsAndCapsAtEight() {
        XCTAssertNil(LoomPathOutlineSpec([:]))
        XCTAssertNil(LoomPathOutlineSpec(["outline": .list([.double(0), .double(-2), .double(.nan)])]))

        let single = LoomPathOutlineSpec(["outline": .double(3), "cap": .string("round"), "join": .string("bevel")])
        XCTAssertEqual(single, LoomPathOutlineSpec(["outline": .list([.double(3)]), "cap": .string("round"), "join": .string("bevel")]))
        XCTAssertEqual(single?.widths, [3])
        XCTAssertEqual(single?.cap, .round)
        XCTAssertEqual(single?.join, .bevel)

        let many = LoomPathOutlineSpec(["outline": .list((1 ... 12).map { .double(Double($0)) })])
        XCTAssertEqual(many?.widths, [1, 2, 3, 4, 5, 6, 7, 8])
        XCTAssertEqual(many?.cap, .butt)
        XCTAssertEqual(many?.join, .miter)
    }

    func testShimmerCornerPlanHandlesDrawnContinuousAndLeafCutout() {
        let drawn = LoomShimmerCornerPlan(uniformRadius: 20, size: CGSize(width: 24, height: 16), cutout: false, continuous: false, allCornersMasked: true, leaf: false)
        XCTAssertEqual(drawn.corner, 8)
        XCTAssertEqual(drawn.drawnRadius, 8)
        XCTAssertEqual(drawn.layerRadius, 0)

        let continuous = LoomShimmerCornerPlan(uniformRadius: 6, size: CGSize(width: 40, height: 40), cutout: false, continuous: true, allCornersMasked: true, leaf: false)
        XCTAssertEqual(continuous.drawnRadius, 0)
        XCTAssertEqual(continuous.layerRadius, 6)

        let leafCutout = LoomShimmerCornerPlan(uniformRadius: 10, size: CGSize(width: 40, height: 40), cutout: true, continuous: false, allCornersMasked: true, leaf: true)
        XCTAssertEqual(leafCutout.corner, 10)
        XCTAssertEqual(leafCutout.drawnRadius, -1)
        XCTAssertEqual(leafCutout.layerRadius, 0)

        let nonLeafCutout = LoomShimmerCornerPlan(uniformRadius: 10, size: CGSize(width: 40, height: 40), cutout: true, continuous: false, allCornersMasked: true, leaf: false)
        XCTAssertEqual(nonLeafCutout.drawnRadius, 0)
        XCTAssertEqual(nonLeafCutout.layerRadius, 0)
    }

    func testWallpaperPatternStyleResolvesDarkInvertBlendAndExplicitSize() {
        let lightTwo = LoomWallpaperPatternStyle(["patternSize": .list([.double(120), .double(240)])], colorCount: 2, intensityValue: 40, isDark: false)
        XCTAssertEqual(lightTwo.explicitSize, CGSize(width: 120, height: 240))
        XCTAssertFalse(lightTwo.invert)
        XCTAssertTrue(lightTwo.blend)
        XCTAssertTrue(lightTwo.tiled)
        XCTAssertEqual(lightTwo.opacity, 0.4, accuracy: 1e-6)
        XCTAssertTrue(lightTwo.fromBottom)

        let darkTwo = LoomWallpaperPatternStyle([:], colorCount: 2, intensityValue: 40, isDark: true)
        XCTAssertNil(darkTwo.explicitSize)
        XCTAssertTrue(darkTwo.invert)
        XCTAssertFalse(darkTwo.blend)
        XCTAssertEqual(darkTwo.opacity, 1)

        let singleColor = LoomWallpaperPatternStyle(["invert": .bool(false)], colorCount: 1, intensityValue: -25, isDark: false)
        XCTAssertTrue(singleColor.invert)
        XCTAssertFalse(singleColor.blend)
        XCTAssertFalse(singleColor.tiled)
        XCTAssertEqual(singleColor.opacity, 1)
        XCTAssertTrue(singleColor.fromBottom)

        let zeroColors = LoomWallpaperPatternStyle([:], colorCount: 0, intensityValue: 50, isDark: false)
        XCTAssertFalse(zeroColors.blend)
        XCTAssertFalse(zeroColors.fromBottom)
        XCTAssertEqual(zeroColors.opacity, 1)
    }

    func testMaskStyleResolvesPrecedenceAndMissingImageFallback() {
        XCTAssertEqual(LoomMaskStyle.resolve(.null, width: 100) { _ in true }, .none)
        XCTAssertEqual(LoomMaskStyle.resolve(.string("content"), width: 100) { _ in true }, .passthrough)
        XCTAssertEqual(LoomMaskStyle.resolve(LoomRasterSpace.group, width: 100) { _ in true }, .passthrough)
        XCTAssertEqual(LoomMaskStyle.resolve(LoomRasterSpace.thumb, width: 100) { _ in true }, .passthrough)
        XCTAssertEqual(LoomMaskStyle.resolve(.string("shimmer"), width: 100) { _ in true }, .shimmer)
        XCTAssertEqual(LoomMaskStyle.resolve(.string("circle"), width: 100) { _ in true }, .circle)
        XCTAssertEqual(LoomMaskStyle.resolve(.string("capsule"), width: 100) { _ in true }, .capsule)
        XCTAssertEqual(LoomMaskStyle.resolve(.string("unknown"), width: 100) { _ in true }, .none)

        if case .pending = LoomMaskStyle.resolve(.string("pending"), width: 100, hasImage: { _ in false }) {
        } else {
            XCTFail("Expected pending sweep")
        }

        let pathMask = LoomMaskStyle.resolve(.record([
            "path": .string("M0,0 L10,10"),
            "stroke": .double(3),
            "cap": .string("square"),
            "join": .string("round"),
            "fillRule": .string("evenOdd"),
        ]), width: 100) { _ in false }
        XCTAssertEqual(pathMask, .path(data: "M0,0 L10,10", outline: nil, strokeWidth: 3, cap: .square, join: .round, evenOdd: true))

        let outlinedMask = LoomMaskStyle.resolve(.record([
            "path": .string("M0,0 L10,10"),
            "outline": .double(4),
            "stroke": .double(9),
        ]), width: 100) { _ in false }
        XCTAssertEqual(
            outlinedMask,
            .path(data: "M0,0 L10,10", outline: LoomPathOutlineSpec(["outline": .double(4)]), strokeWidth: 0, cap: .butt, join: .miter, evenOdd: false)
        )

        XCTAssertEqual(
            LoomMaskStyle.resolve(.record(["image": .string("bubble"), "value": .string("circle")]), width: 100) { $0 == "bubble" },
            .image(name: "bubble")
        )
        XCTAssertEqual(
            LoomMaskStyle.resolve(.record(["image": .string("missing"), "value": .string("circle")]), width: 100) { _ in false },
            .circle
        )
    }
}
