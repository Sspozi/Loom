import Foundation
import LoomCore
import XCTest

final class SpoilerDustPlanTests: XCTestCase {
    func testSpeckleInterleavesGrayAndAlphaIntoThirtyTwoBytes() {
        let pixels = SpoilerDustPlan.specklePixels()
        XCTAssertEqual(pixels.count, 32)
        XCTAssertEqual(pixels[0], 255)
        XCTAssertEqual(pixels[1], 73)
        XCTAssertEqual(pixels[2], 254)
        XCTAssertEqual(pixels[3], 230)
        XCTAssertEqual(pixels[30], 255)
        XCTAssertEqual(pixels[31], 74)
    }

    func testWordUpdateInsetsTwoPointsAndClampsBirthRate() {
        let normal = SpoilerDustPlan.wordUpdate(for: CGRect(x: 10, y: 20, width: 104, height: 24))
        XCTAssertEqual(normal.wordRect, CGRect(x: 2, y: 2, width: 100, height: 20))
        XCTAssertEqual(normal.birthRate, 700, accuracy: 0.01)

        let tiny = SpoilerDustPlan.wordUpdate(for: CGRect(x: 0, y: 0, width: 2, height: 2))
        XCTAssertEqual(tiny.wordRect, .zero)
        XCTAssertEqual(tiny.birthRate, 0)

        let huge = SpoilerDustPlan.wordUpdate(for: CGRect(x: 0, y: 0, width: 2000, height: 2000))
        XCTAssertEqual(huge.birthRate, 100000)
    }

    func testAttractorRadiusAndFalloffFollowLongestSide() {
        let wide = SpoilerDustPlan.attractor(for: CGSize(width: 240, height: 80))
        XCTAssertEqual(wide.radius, 240)
        XCTAssertEqual(wide.falloff, -120)

        let tall = SpoilerDustPlan.attractor(for: CGSize(width: 40, height: 150))
        XCTAssertEqual(tall.radius, 150)
        XCTAssertEqual(tall.falloff, -75)
    }

    func testMediaBirthRateHonorsDensityCapAndMaxLimit() {
        XCTAssertEqual(SpoilerDustPlan.mediaBirthRate(size: CGSize(width: 100, height: 50), density: 0.02, cap: nil, lifetime: 8), 100, accuracy: 0.001)
        XCTAssertEqual(SpoilerDustPlan.mediaBirthRate(size: CGSize(width: 100, height: 50), density: 0.02, cap: 400, lifetime: 8), 50, accuracy: 0.001)
        XCTAssertEqual(SpoilerDustPlan.mediaBirthRate(size: CGSize(width: 5000, height: 5000), density: 0.02, cap: nil, lifetime: 8), 100000)
    }

    func testFreezeStepReadsResumeTimeOnlyAfterLayerTimingReset() {
        var speed: Float = 1
        var timeOffset: Double = 0
        var beginTime: Double = 0
        func convertTime(_ mediaTime: Double) -> Double {
            (mediaTime - beginTime) * Double(speed) + timeOffset
        }

        XCTAssertNil(SpoilerDustPlan.freezeStep(frozen: false, currentlyFrozen: false, currentLocalTime: convertTime(10), currentOffset: timeOffset))

        let pause = SpoilerDustPlan.freezeStep(frozen: true, currentlyFrozen: speed == 0, currentLocalTime: convertTime(12.5), currentOffset: timeOffset)
        XCTAssertEqual(pause, .pause(speed: 0, timeOffset: 12.5))
        if case let .pause(nextSpeed, nextOffset)? = pause {
            speed = nextSpeed
            timeOffset = nextOffset
        }
        XCTAssertEqual(convertTime(20.0), 12.5, accuracy: 0.0001)
        XCTAssertNil(SpoilerDustPlan.freezeStep(frozen: true, currentlyFrozen: speed == 0, currentLocalTime: convertTime(20.0), currentOffset: timeOffset))

        var sampledWhileFrozen = false
        let resume = SpoilerDustPlan.freezeStep(
            frozen: false,
            currentlyFrozen: speed == 0,
            currentLocalTime: {
                sampledWhileFrozen = true
                return convertTime(20.0)
            }(),
            currentOffset: timeOffset
        )
        XCTAssertFalse(sampledWhileFrozen)
        XCTAssertEqual(resume, .resetBeforeResume(pausedOffset: 12.5, speed: 1, timeOffset: 0, beginTime: 0))
        if case let .resetBeforeResume(paused, nextSpeed, nextOffset, resetBegin)? = resume {
            speed = nextSpeed
            timeOffset = nextOffset
            beginTime = resetBegin
            beginTime = SpoilerDustPlan.resumedBeginTime(localTimeAfterReset: convertTime(20.0), pausedOffset: paused)
        }
        XCTAssertEqual(beginTime, 7.5, accuracy: 0.0001)
        XCTAssertEqual(convertTime(20.0), 12.5, accuracy: 0.0001)
        XCTAssertEqual(convertTime(21.0), 13.5, accuracy: 0.0001)
    }

    func testShimmerKeyframeStopsMatchExpectedAnimation() {
        XCTAssertEqual(SpoilerDustPlan.shimmerInitialLocations, [0.0, 0.15, 0.3])
        XCTAssertEqual(SpoilerDustPlan.shimmerFromLocations, [-0.6, -0.3, 0.0])
        XCTAssertEqual(SpoilerDustPlan.shimmerToLocations, [1.0, 1.3, 1.6])
    }
}
