import Foundation
import LoomCore
import XCTest

final class SpoilerDustRecipeTests: XCTestCase {
    func testOnlyDustThatReactsToThePointerHasAFinger() {
        XCTAssertTrue(SpoilerDustRecipe.text.hasFinger)
        XCTAssertTrue(SpoilerDustRecipe.movingMedia.hasFinger)
        XCTAssertFalse(SpoilerDustRecipe.stationaryMedia.hasFinger)
        XCTAssertEqual(SpoilerDustRecipe.text.behaviors.count, 2)
        XCTAssertEqual(SpoilerDustRecipe.movingMedia.behaviors.count, 5)
        XCTAssertEqual(SpoilerDustRecipe.stationaryMedia.behaviors.count, 2)
    }

    func testMediaDustTwinklesOncePerSecondOfItsLife() {
        func twinkle(_ recipe: SpoilerDustRecipe) -> [Double]? {
            for case let .life("color.alpha", values, _, additive) in recipe.behaviors where additive { return values }
            return nil
        }
        XCTAssertEqual(twinkle(.text), [0, 0, 1, 0, -1])
        XCTAssertEqual(twinkle(.stationaryMedia)?.count, 40)
        XCTAssertEqual(twinkle(.movingMedia), twinkle(.stationaryMedia))
    }

    func testOnlyMovingDustLeavesTheMedia() {
        let bounds = CGRect(x: 5, y: 0, width: 100, height: 50)
        let moving = MediaDustLayout(bounds, moving: true)
        XCTAssertEqual(moving.frame, CGRect(x: -15, y: -20, width: 140, height: 90))
        XCTAssertEqual(moving.center, CGPoint(x: 70, y: 45))
        XCTAssertEqual(moving.density, 0.02)
        let still = MediaDustLayout(bounds, moving: false)
        XCTAssertEqual(still.frame, bounds)
        XCTAssertEqual(still.density, 0.016)
    }

    func testHolesAreCutAgainOnlyWhenTheyChange() {
        var holes = MediaDustHoles()
        let size = CGSize(width: 140, height: 90)
        let asked = [MediaDustHoles.Hole(CGRect(x: 10, y: 10, width: 40, height: 20), radius: 50), .init(CGRect(x: 0, y: 0, width: 0, height: 9), radius: 1)]
        XCTAssertEqual(holes.cut(asked, in: size), [.init(CGRect(x: 30, y: 30, width: 40, height: 20), radius: 10)])
        XCTAssertNil(holes.cut(asked, in: size))
        XCTAssertNotNil(holes.cut(asked, in: CGSize(width: 141, height: 90)))
        XCTAssertEqual(holes.cut([], in: CGSize(width: 141, height: 90)), [])
        holes.invalidate()
        XCTAssertEqual(holes.cut([], in: CGSize(width: 141, height: 90)), [])
    }

    func testAPendingBandStartsBeforeAndEndsAfterItsHost() {
        let host = CGRect(x: 10, y: 4, width: 100, height: 20)
        let track = LoomPendingSweep(band: 40).track(over: host)
        XCTAssertEqual(track.travel, 140)
        XCTAssertEqual(track.bounds, CGRect(x: 0, y: 0, width: 380, height: 20))
        XCTAssertEqual(track.position, CGPoint(x: -10, y: 14))
        for (stop, expected) in zip(track.stops, [170.0, 190, 210]) { XCTAssertEqual(stop * 380, expected, accuracy: 1e-9) }
        let left = track.position.x - track.bounds.width / 2
        XCTAssertLessThanOrEqual(left + track.travel, host.minX)
        XCTAssertGreaterThanOrEqual(left + track.bounds.width, host.maxX)
        XCTAssertEqual(LoomPendingSweep(band: 0).track(over: host).travel, 101)
    }
}
