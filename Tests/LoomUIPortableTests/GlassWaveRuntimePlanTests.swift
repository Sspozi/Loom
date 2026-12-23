import XCTest
import LoomGeometry
@testable import LoomUI

final class GlassWaveRuntimePlanTests: XCTestCase {
    func testMaskAndAnimationDecisions() {
        XCTAssertEqual(LoomGlassWaveRuntimePlan.sourceName, "loom.glassWave.displacement")
        XCTAssertEqual(LoomGlassWaveRuntimePlan.colorDuration, 0.3)
        XCTAssertEqual([0.01, 1, 0, -1].map(LoomGlassWaveRuntimePlan.step), [0.01, 0.05, 1 / 60, 1 / 60])
        XCTAssertTrue(LoomGlassWaveRuntimePlan.shouldFadePalette(hadPalette: true, visible: true, reducesMotion: false, hasDriver: true, hadShown: true))
        XCTAssertFalse(LoomGlassWaveRuntimePlan.shouldFadePalette(hadPalette: true, visible: true, reducesMotion: true, hasDriver: true, hadShown: true))
        XCTAssertFalse(LoomGlassWaveRuntimePlan.shouldAnimateWave(isFlat: true, reducesMotion: false, discSettled: false, specAnimated: true, appActive: true))
        XCTAssertTrue(LoomGlassWaveRuntimePlan.shouldAnimateWave(isFlat: false, reducesMotion: false, discSettled: false, specAnimated: false, appActive: false))
        XCTAssertFalse(LoomGlassWaveRuntimePlan.shouldAnimateWave(isFlat: false, reducesMotion: false, discSettled: true, specAnimated: true, appActive: true))
        XCTAssertTrue(LoomGlassWaveRuntimePlan.shouldAnimateWave(isFlat: false, reducesMotion: false, discSettled: nil, specAnimated: true, appActive: true))
        XCTAssertFalse(LoomGlassWaveRuntimePlan.shouldAnimateWave(isFlat: false, reducesMotion: false, discSettled: nil, specAnimated: true, appActive: false))
    }
}
