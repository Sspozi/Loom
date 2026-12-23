import Foundation
@testable import LoomUI
import XCTest

final class GPUIMirrorStatePolicyTests: XCTestCase {
    func testBlendBackdropHiddenAndRetrackRules() {
        XCTAssertEqual(GPUIMirrorStatePolicy.blend(for: "softLightBlendMode", softLight: 1, imageSoftLight: 2), 1)
        XCTAssertEqual(GPUIMirrorStatePolicy.blend(for: "CISoftLightBlendMode", softLight: 1, imageSoftLight: 2), 2)
        XCTAssertNil(GPUIMirrorStatePolicy.blend(for: "other", softLight: 1, imageSoftLight: 2))
        XCTAssertNil(GPUIMirrorStatePolicy.blend(for: nil, softLight: 1, imageSoftLight: 2))

        var probed = 0
        XCTAssertEqual(GPUIMirrorStatePolicy.kind(.shape, parent: .material, isSystemMaterial: { probed += 1; return true }()), .shape)
        XCTAssertEqual(GPUIMirrorStatePolicy.kind(.plain, parent: .plain, isSystemMaterial: { probed += 1; return true }()), .plain)
        XCTAssertEqual(probed, 0)
        XCTAssertEqual(GPUIMirrorStatePolicy.kind(.plain, parent: .material, isSystemMaterial: { probed += 1; return true }()), .backdrop)
        XCTAssertEqual(GPUIMirrorStatePolicy.kind(.plain, parent: .material, isSystemMaterial: { probed += 1; return false }()), .plain)
        XCTAssertEqual(probed, 2)

        XCTAssertTrue(GPUIMirrorStatePolicy.isHidden(layerHidden: true, isRoot: false))
        XCTAssertFalse(GPUIMirrorStatePolicy.isHidden(layerHidden: true, isRoot: true))
        XCTAssertTrue(GPUIMirrorStatePolicy.canRetrack(kind: .plain))
        XCTAssertTrue(GPUIMirrorStatePolicy.canRetrack(kind: .shape))
        XCTAssertTrue(GPUIMirrorStatePolicy.canRetrack(kind: .gradient))
        XCTAssertFalse(GPUIMirrorStatePolicy.canRetrack(kind: .material))
    }

    func testClockMathAnimationChangesAndColorCacheTrim() {
        var conversions = 0
        let sample = GPUIMirrorStatePolicy.sampleClock(now: 2) { t in
            conversions += 1
            return 10 + (t - 2) * 0.5
        }
        XCTAssertEqual(sample, GPUIMirrorStatePolicy.ClockSample(value: 10, rate: 0.5))
        XCTAssertEqual(conversions, 2)
        XCTAssertEqual(GPUIMirrorStatePolicy.clockValue(local: sample.value, host: 2, rate: sample.rate, now: 6), 12)

        let transformOnly = GPUIMirrorStatePolicy.animationChanges(boundsChanged: false, cornerRadiusChanged: false, movesTransform: true, animatesTransform: false)
        XCTAssertFalse(transformOnly.redrawn)
        XCTAssertTrue(transformOnly.clearSpill)
        let corner = GPUIMirrorStatePolicy.animationChanges(boundsChanged: false, cornerRadiusChanged: true, movesTransform: false, animatesTransform: false)
        XCTAssertTrue(corner.redrawn)
        XCTAssertTrue(corner.clearSpill)

        XCTAssertFalse(GPUIMirrorStatePolicy.shouldTrimColors(count: 4096))
        XCTAssertTrue(GPUIMirrorStatePolicy.shouldTrimColors(count: 4097))
    }
}
