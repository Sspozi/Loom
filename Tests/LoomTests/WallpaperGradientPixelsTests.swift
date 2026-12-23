import XCTest
@testable import LoomCore

final class WallpaperGradientPixelsTests: XCTestCase {
    private let colors: [[Float]] = [[0.5, 0.6, 0.5], [1, 0.96, 0.77], [0.2, 0.43, 0.33], [0.98, 0.89, 0.49]]

    func testPhasesWrapAroundTheEightBasePositions() {
        XCTAssertEqual(LoomWallpaperGradient.positions(0), [CGPoint(x: 0.80, y: 0.10), CGPoint(x: 0.35, y: 0.25), CGPoint(x: 0.20, y: 0.90), CGPoint(x: 0.65, y: 0.75)])
        XCTAssertEqual(LoomWallpaperGradient.positions(7), [CGPoint(x: 0.75, y: 0.40), CGPoint(x: 0.60, y: 0.20), CGPoint(x: 0.25, y: 0.60), CGPoint(x: 0.40, y: 0.80)])
        XCTAssertEqual(LoomWallpaperGradient.positions(-1), LoomWallpaperGradient.positions(7))
        XCTAssertEqual(LoomWallpaperGradient.positions(8), LoomWallpaperGradient.positions(0))
    }

    func testImageSizeFitsSixteenPixels() {
        XCTAssertEqual(LoomWallpaperGradient.imageSize(CGSize(width: 240, height: 120)), CGSize(width: 16, height: 8))
        XCTAssertEqual(LoomWallpaperGradient.imageSize(CGSize(width: 100, height: 300)), CGSize(width: 6, height: 16))
        XCTAssertEqual(LoomWallpaperGradient.imageSize(CGSize(width: 10.7, height: 16)), CGSize(width: 10, height: 16))
        XCTAssertEqual(LoomWallpaperGradient.imageSize(.zero), .zero)
    }

    func testOneColorFillsEveryPixelAndLeavesTheRowPaddingEmpty() {
        let bytes = LoomWallpaperGradient.pixels(width: 2, height: 2, rowBytes: 12, colors: [[1, 0.5, 0]], positions: [CGPoint(x: 0.5, y: 0.5)])
        XCTAssertEqual(bytes.count, 24)
        for row in 0 ..< 2 {
            for x in 0 ..< 2 {
                let pixel = Array(bytes[(row * 12 + x * 4) ..< (row * 12 + x * 4 + 4)])
                XCTAssertEqual(Int(pixel[0]), 0)
                XCTAssertEqual(Int(pixel[1]), 127, accuracy: 1)
                XCTAssertEqual(Int(pixel[2]), 255, accuracy: 1)
                XCTAssertEqual(pixel[3], 255)
            }
            XCTAssertEqual(Array(bytes[(row * 12 + 8) ..< (row * 12 + 12)]), [0, 0, 0, 0])
        }
    }

    func testMissingColorsAndComponentsAreBlack() {
        XCTAssertEqual(LoomWallpaperGradient.pixels(width: 1, height: 1, rowBytes: 4, colors: [], positions: []), [0, 0, 0, 255])
        let red = LoomWallpaperGradient.pixels(width: 1, height: 1, rowBytes: 4, colors: [[1]], positions: [CGPoint(x: 0.5, y: 0.5)])
        XCTAssertEqual([red[0], red[1], red[3]], [0, 0, 255])
        XCTAssertEqual(Int(red[2]), 255, accuracy: 1)
    }

    func testFourPointsMatchTheScalarPath() {
        let positions = LoomWallpaperGradient.positions(3)
        let vector = LoomWallpaperGradient.pixels(width: 16, height: 8, rowBytes: 64, colors: colors, positions: positions)
        let far = CGPoint(x: 50, y: 50)
        let scalar = LoomWallpaperGradient.pixels(width: 16, height: 8, rowBytes: 64, colors: colors + [[1, 1, 1]], positions: positions + [far])
        XCTAssertEqual(vector.count, scalar.count)
        for (a, b) in zip(vector, scalar) { XCTAssertEqual(Int(a), Int(b), accuracy: 1) }
    }

    func testVerticalFlipReversesTheRows() {
        let positions = LoomWallpaperGradient.positions(0)
        let plain = LoomWallpaperGradient.pixels(width: 4, height: 3, rowBytes: 16, colors: colors, positions: positions)
        let flipped = LoomWallpaperGradient.pixels(width: 4, height: 3, rowBytes: 16, colors: colors, positions: positions, flipVertical: true)
        XCTAssertNotEqual(plain, flipped)
        for row in 0 ..< 3 { XCTAssertEqual(Array(plain[(row * 16) ..< (row * 16 + 16)]), Array(flipped[((2 - row) * 16) ..< ((2 - row) * 16 + 16)])) }
    }

    func testMorphStepsRiseToTheTargetAndShortMorphsHaveNone() {
        XCTAssertEqual(LoomWallpaperGradient.morphSteps(duration: 0), [])
        XCTAssertEqual(LoomWallpaperGradient.morphSteps(duration: 0.05), [])
        let steps = LoomWallpaperGradient.morphSteps(duration: 0.5)
        XCTAssertEqual(steps.count, 15)
        XCTAssertEqual(steps.first, 0)
        XCTAssertEqual(steps.last, 1)
        XCTAssertEqual(steps, steps.sorted())
        XCTAssertEqual(LoomWallpaperGradient.curve(0), 0)
        XCTAssertEqual(LoomWallpaperGradient.curve(1), 1)
    }

    func testMorphedPositionsInterpolateEachPoint() {
        let start = [CGPoint(x: 0, y: 1)], end = [CGPoint(x: 1, y: 0)]
        XCTAssertEqual(LoomWallpaperGradient.morphedPositions(from: start, to: end, step: 0), start)
        XCTAssertEqual(LoomWallpaperGradient.morphedPositions(from: start, to: end, step: 0.25), [CGPoint(x: 0.25, y: 0.75)])
        XCTAssertEqual(LoomWallpaperGradient.morphedPositions(from: start, to: end, step: 1), end)
    }

    func testTheLinearWallpaperStartsAtTheBottomAndCorrectsTheAngleForTheShape() {
        func check(_ size: CGSize, _ rotation: CGFloat, _ from: CGPoint, _ to: CGPoint, line: UInt = #line) {
            let (a, b) = LoomWallpaperLayout.points(size: size, rotation: rotation)
            for (value, wanted) in [(a.x, from.x), (a.y, from.y), (b.x, to.x), (b.y, to.y)] { XCTAssertEqual(value, wanted, accuracy: 1e-9, line: line) }
        }
        check(CGSize(width: 300, height: 400), 0, CGPoint(x: 0.5, y: 1), CGPoint(x: 0.5, y: 0))
        check(CGSize(width: 300, height: 400), 180, CGPoint(x: 0.5, y: 0), CGPoint(x: 0.5, y: 1))
        check(CGSize(width: 100, height: 100), 45, CGPoint(x: 0.5 - 0.5.squareRoot() / 2, y: 0.5 + 0.5.squareRoot() / 2), CGPoint(x: 0.5 + 0.5.squareRoot() / 2, y: 0.5 - 0.5.squareRoot() / 2))
        check(CGSize(width: 200, height: 100), 90, CGPoint(x: 0.25, y: 0.5), CGPoint(x: 0.75, y: 0.5))
    }

    func testTheCanvasIsTheScreenOrABoundedSize() {
        let screen = CGSize(width: 800, height: 600)
        XCTAssertEqual(LoomWallpaperLayout.canvas("screen", screen: screen), screen)
        XCTAssertEqual(LoomWallpaperLayout.canvas(.list([.int(300), .double(20_000)]), screen: screen), CGSize(width: 300, height: 16384))
        for value in [nil, .null, "view", .list([.int(300)]), .list([.int(0), .int(10)])] as [Value?] {
            XCTAssertNil(LoomWallpaperLayout.canvas(value, screen: screen))
        }
    }

    func testPatternTilesCoverTheWidthOrFillTheFrame() {
        let tiles = LoomWallpaperLayout.tileRects(bounds: CGSize(width: 1000, height: 600), image: CGSize(width: 200, height: 300), tiled: true)
        XCTAssertEqual(tiles, [0, 400, 800].map { CGRect(x: $0, y: 0, width: 400, height: 600) })
        let filled = LoomWallpaperLayout.tileRects(bounds: CGSize(width: 1000, height: 100), image: CGSize(width: 200, height: 300), tiled: false)
        XCTAssertEqual(filled, [CGRect(x: 0, y: -500, width: 1000, height: 1500)])
        XCTAssertEqual(LoomWallpaperLayout.tileRects(bounds: CGSize(width: 10_000, height: 600), image: CGSize(width: 1, height: 600), tiled: true).count, 256)
        XCTAssertEqual(LoomWallpaperLayout.tileRects(bounds: CGSize(width: 100, height: 100), image: .zero, tiled: true), [])
    }
}
