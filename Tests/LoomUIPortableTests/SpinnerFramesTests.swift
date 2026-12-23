import LoomCore
import LoomGeometry
@testable import LoomUI
import XCTest

final class SpinnerFramesTests: XCTestCase {
    private func key(_ color: UInt64 = 1, scale: CGFloat = 2) -> LoomSpinnerKey { LoomSpinnerKey(color: color, width: 18, height: 18, scale: scale) }

    func testFramesAreDrawnOncePerKeyInPhaseOrder() {
        var cache = LoomSpinnerFrames<String>(), drawn = 0
        func draw(_ phase: Int) -> String? {
            drawn += 1
            return "\(phase)"
        }
        XCTAssertEqual(cache.frames(key(), draw: draw), (0 ..< 12).map(String.init))
        XCTAssertEqual(cache.frames(key(), draw: draw)?.count, 12)
        XCTAssertEqual(drawn, 12)
        _ = cache.frames(key(scale: 1), draw: draw)
        XCTAssertEqual(drawn, 24)
        cache.removeAll()
        _ = cache.frames(key(), draw: draw)
        XCTAssertEqual(drawn, 36)
    }

    func testAFailedFrameKeepsNothing() {
        var cache = LoomSpinnerFrames<Int>()
        XCTAssertNil(cache.frames(key()) { $0 < 5 ? $0 : nil })
        XCTAssertEqual(cache.frames(key()) { $0 + 1 }?.first, 1)
    }

    func testTheSeventeenthKeyEmptiesTheCache() {
        var cache = LoomSpinnerFrames<Int>()
        for color in 0 ..< 16 { _ = cache.frames(key(UInt64(color))) { _ in color } }
        XCTAssertEqual(cache.frames(key(0)) { _ in -1 }?.first, 0)
        _ = cache.frames(key(16)) { _ in 16 }
        XCTAssertEqual(cache.frames(key(16)) { _ in -1 }?.first, 16)
        XCTAssertEqual(cache.frames(key(0)) { _ in -1 }?.first, -1)
    }

    func testASpinnerKeepsItsPhaseWhileItsElementIsKnown() {
        var phases = LoomSpinnerPhases<Int>()
        XCTAssertEqual(phases.start(of: 1, now: 5), 5)
        XCTAssertEqual(phases.start(of: 1, now: 9), 5)
        for id in 2 ... 65 { _ = phases.start(of: id, now: Double(id)) }
        XCTAssertEqual(phases.start(of: 1, now: 9), 5)
        XCTAssertEqual(phases.start(of: 66, now: 66), 66)
        XCTAssertEqual(phases.start(of: 1, now: 9), 9)
    }

    func testARunningSpinnerRestartsOnlyForANewLook() {
        var run = LoomSpinnerRun()
        XCTAssertTrue(run.restarts(key(), isRunning: true))
        XCTAssertFalse(run.restarts(key(), isRunning: true))
        XCTAssertTrue(run.restarts(key(), isRunning: false))
        XCTAssertTrue(run.restarts(key(2), isRunning: true))
        run.stop()
        XCTAssertTrue(run.restarts(key(2), isRunning: true))
    }

    func testACycleShowsEveryFrameForOneStep() {
        let cycle = LoomSpinnerCycle(frames: 12)
        XCTAssertEqual(cycle.duration, 0.48, accuracy: 0.000001)
        XCTAssertEqual(cycle.keyTimes.count, 13)
        XCTAssertEqual([cycle.keyTimes.first, cycle.keyTimes.last], [0, 1])
        XCTAssertEqual(cycle.keyTimes[3], 0.25)
    }

    func testFinsFadeBehindTheBrightestOneButNeverVanish() {
        XCTAssertEqual(SpinnerDrawing.frameAlpha(fin: 0, phase: 0), 1)
        XCTAssertEqual(SpinnerDrawing.frameAlpha(fin: 11, phase: 0), 0.85, accuracy: 0.00001)
        XCTAssertEqual(SpinnerDrawing.frameAlpha(fin: 1, phase: 1), 1)
        for fin in 0 ..< 12 { XCTAssertGreaterThanOrEqual(SpinnerDrawing.frameAlpha(fin: fin, phase: 0), 0.15) }
    }

    func testASearchFieldPrefersThemeImagesAndTintsTheMagnifier() {
        func icons(tint: String? = nil, gray: String? = nil, images: [String: String] = [:], recolors: Bool = true) -> [String] {
            let icons = LoomSearchFieldIcons(tint: tint, gray: gray, placeholder: "placeholder", themeImage: { images[$0] },
                                             recolor: { recolors ? "\($0) in \($1)" : nil },
                                             glyph: { "\($0 == .clear ? "cross" : "magnifier") in \($1)" })
            return [icons.search, icons.clear]
        }
        let theme = ["icon.searchField": "lens", "icon.searchClear": "x"]
        XCTAssertEqual(icons(), ["magnifier in placeholder", "cross in placeholder"])
        XCTAssertEqual(icons(gray: "gray"), ["magnifier in gray", "cross in gray"])
        XCTAssertEqual(icons(tint: "blue", gray: "gray"), ["magnifier in blue", "cross in gray"])
        XCTAssertEqual(icons(gray: "gray", images: theme), ["lens", "x"])
        XCTAssertEqual(icons(tint: "blue", images: theme), ["lens in blue", "x"])
        XCTAssertEqual(icons(tint: "blue", images: theme, recolors: false), ["magnifier in blue", "x"])
    }

    func testSearchImagesAreMeasuredInPoints() {
        XCTAssertEqual(LoomSearchFieldGeometry.imageSize(width: 40, height: 30, scale: 2), CGSize(width: 20, height: 15))
        XCTAssertEqual(LoomSearchFieldGeometry.imageSize(width: 40, height: 30, scale: 0.5), CGSize(width: 40, height: 30))
    }
}
