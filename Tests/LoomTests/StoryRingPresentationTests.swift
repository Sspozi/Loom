import Foundation
import LoomCore
import LoomCoreAnimation
import LoomGeometry
import XCTest

final class StoryRingPresentationTests: XCTestCase {
    func testLoadingAndUpload() {
        var ring = LoomStoryRing(.null, defaults: LoomStoryRingColors<UInt32> { $0 }, seen: nil) { _ in nil }
        ring.loading = true
        let loading = ring.progressMask(diameter: 60)
        XCTAssertEqual(loading.mask.replicas, LoomStoryRingMotion.copies)
        XCTAssertEqual(loading.mask.end, LoomStoryRingMotion.dashLength)
        XCTAssertEqual(loading.rotation, LoomStoryRingMotion.sweep)
        XCTAssertEqual(loading.trim, LoomStoryRingMotion.trim)
        let previous = ring
        ring.upload = 0.25
        XCTAssertFalse(ring.animatesUpload(from: previous, animated: true, reduceMotion: false))
        let upload = ring.progressMask(diameter: 60)
        XCTAssertEqual(upload.mask.end, 0.25)
        XCTAssertNil(upload.mask.replicas)
        XCTAssertEqual(upload.rotation, LoomStoryRingMotion.spin)
        XCTAssertNil(upload.trim)
        XCTAssertFalse(ring.animatesUpload(from: ring, animated: true, reduceMotion: false))
        let old = ring
        ring.upload = 0.75
        XCTAssertTrue(ring.animatesUpload(from: old, animated: true, reduceMotion: false))
        XCTAssertFalse(ring.animatesUpload(from: old, animated: true, reduceMotion: true))
        XCTAssertFalse(ring.animatesUpload(from: old, animated: false, reduceMotion: false))
    }

    func testFade() {
        let show = StoryRingFade(shows: true, animated: true)
        XCTAssertEqual(show.ringTarget, 0)
        XCTAssertEqual(show.overlayTarget, 1)
        XCTAssertEqual(show.progress, .show)
        let hide = StoryRingFade(shows: false, animated: true)
        XCTAssertEqual(hide.ringTarget, 1)
        XCTAssertEqual(hide.overlayTarget, 0)
        XCTAssertEqual(hide.progress, .fadeOut)
        XCTAssertEqual(hide.track(from: 1, to: 0), LoomScalarTrack(.opacity, .tween(1, 0), duration: StoryRingFade.duration, curve: .easeOut))
        XCTAssertNil(hide.track(from: 0, to: 0))
        XCTAssertEqual(StoryRingFade(shows: false, animated: false).progress, .remove)
        XCTAssertEqual(StoryRingFade.curve.duration, StoryRingFade.duration)
    }

    private let bounds = LoomRect(x: 0, y: 0, width: 64, height: 64)

    func testOverlayLimits() {
        func rejected(_ scale: CGFloat, rect: LoomRect, width: Double = 2, colors: [Int] = [1, 2], x: CGFloat = 0) -> Bool {
            let layer = LoomStrokeLayer(bounds: bounds, stroke: .init(rect: rect, width: width), end: 1)
            let paint = LoomLinearGradient(start: LoomPoint.zero, end: LoomPoint(x: x, y: 1), colors: colors)
            return StoryRingOverlay.unsupported(layer, bounds: bounds, scale: scale, paint: paint) != nil
        }
        XCTAssertFalse(rejected(16, rect: bounds, width: 64))
        XCTAssertFalse(rejected(0.5 / 64, rect: bounds, width: 0))
        XCTAssertTrue(rejected(0.49 / 64, rect: bounds))
        XCTAssertTrue(rejected(1024.5 / 64, rect: bounds))
        XCTAssertTrue(rejected(1, rect: bounds.offsetBy(dx: 1, dy: 0)))
        XCTAssertTrue(rejected(1, rect: bounds.insetBy(dx: 0, dy: 1)))
        XCTAssertTrue(rejected(1, rect: bounds, width: 65))
        XCTAssertTrue(rejected(1, rect: bounds, colors: [1]))
        XCTAssertTrue(rejected(1, rect: bounds, x: 1))
    }

    func testOverlayRetargetAndReset() {
        func mask(_ end: Double, copies: LoomReplication? = nil) -> LoomStrokeLayer {
            LoomStrokeLayer(bounds: bounds, stroke: .init(rect: bounds, width: 2), end: end, replicas: copies)
        }
        var overlay = StoryRingOverlay()
        overlay.apply(mask(0), at: 1, animated: true, failed: false)
        overlay.apply(mask(1), at: 2, animated: true, failed: false)
        XCTAssertEqual(overlay.end(at: 2.15, default: 1), 0.5, accuracy: 0.00001)
        overlay.apply(mask(0), at: 2.15, animated: true, failed: false)
        XCTAssertEqual(overlay.end(at: 2.15, default: 0), 0.5, accuracy: 0.00001)
        overlay.apply(mask(1), at: 2.2, animated: true, failed: true)
        XCTAssertEqual(overlay.elapsed(at: 2.2), 0)
        XCTAssertEqual(overlay.end(at: 2.2, default: 1), 1)
        overlay.apply(mask(0, copies: LoomStoryRingMotion.copies), at: 3, animated: true, failed: false)
        XCTAssertEqual(overlay.elapsed(at: 3), 0)
        XCTAssertEqual(overlay.end(at: 3, default: 0), 0)
        overlay.reset()
        XCTAssertNil(overlay.model)
        XCTAssertEqual(overlay.elapsed(at: 5), 5)
        XCTAssertEqual(overlay.end(at: 5, default: 0.4), 0.4)
    }
}
