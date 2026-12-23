import Foundation
@testable import LoomUI
import XCTest
import LoomGeometry

final class InterfaceScaleModelTests: XCTestCase {
    func testPercentIsClampedAndBadBackingFallsBackToOne() {
        for (percent, factor) in [(-100, 0.5), (10, 0.5), (100, 1), (125, 1.25), (200, 2), (500, 2)] as [(Int, CGFloat)] {
            XCTAssertEqual(LoomInterfaceScale(percent: percent, backing: 2).factor, factor)
        }
        for backing in [0, -1, CGFloat.nan, CGFloat.infinity] {
            XCTAssertEqual(LoomInterfaceScale(percent: 100, backing: backing).backing, 1)
        }
    }

    func testAutomaticFactorFollowsTheSmallerDisplaySide() {
        let displays: [(CGSize, CGFloat)] = [
            (.zero, 1), (CGSize(width: 1440, height: 900), 1), (CGSize(width: 1584, height: 990), 1.1),
            (CGSize(width: 1800, height: 1125), 1.25), (CGSize(width: 2160, height: 1350), 1.5),
            (CGSize(width: 2520, height: 1575), 1.75), (CGSize(width: 2880, height: 1800), 2),
            (CGSize(width: 5120, height: 900), 1),
        ]
        for (display, factor) in displays {
            XCTAssertEqual(LoomInterfaceScale(percent: 0, backing: 2, display: display).factor, factor)
        }
    }

    func testLengthsSnapToDevicePixels() {
        let scale = LoomInterfaceScale(percent: 125, backing: 2)
        XCTAssertEqual(scale.density, 2.5)
        XCTAssertEqual(scale.pixel, 0.4)
        XCTAssertEqual(scale.points(1), 1.5)
        XCTAssertEqual(scale.viewport(CGSize(width: 100, height: 50)), CGSize(width: 80, height: 40))
        XCTAssertEqual(scale.stroke(0), 0)
        XCTAssertEqual(scale.stroke(-1), 0)
        XCTAssertEqual(scale.stroke(0.5), 0.4)
        XCTAssertEqual(scale.stroke(1), 1.2)
        XCTAssertEqual(LoomInterfaceScale(factor: 1, density: 2).stroke(0.7), 0.7)
    }

    func testOnlyHairlineSlotsThinTheDivider() {
        let scale = LoomInterfaceScale(factor: 2, density: 4)
        let frame = CGRect(x: 1, y: 2, width: 3, height: 4)
        let thin = CGSize(width: 0.5, height: 0.5)
        XCTAssertEqual(scale.divider(frame, slot: thin, vertical: true), CGRect(x: 1, y: 2, width: 0.25, height: 4))
        XCTAssertEqual(scale.divider(frame, slot: thin, vertical: false), CGRect(x: 1, y: 2, width: 3, height: 0.25))
        for slot in [CGSize.zero, CGSize(width: 0.6, height: 0.6)] {
            XCTAssertEqual(scale.divider(frame, slot: slot, vertical: true), frame)
            XCTAssertEqual(scale.divider(frame, slot: slot, vertical: false), frame)
        }
    }

    func testFloorToScreenPixelsRoundsDown() {
        XCTAssertEqual(floorToScreenPixels(2, 1.74), 1.5)
        XCTAssertEqual(floorToScreenPixels(2, -0.1), -0.5)
        XCTAssertEqual(floorToScreenPixels(1, 3.99), 3)
        XCTAssertTrue(floorToScreenPixels(0, 3).isNaN)
    }
}
