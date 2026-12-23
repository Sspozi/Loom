import LoomCore
import LoomGeometry
import XCTest

final class SnapshotCompositionTests: XCTestCase {
    private final class View {
        let name: String
        let owner: View?

        init(_ name: String, in owner: View? = nil) {
            self.name = name
            self.owner = owner
        }
    }

    func testNativeControlsDrawOnceAboveTheirOwnLayerInRegistrationOrder() {
        let raised = View("raised"), media = View("media"), scroll = View("scroll")
        let field = View("field", in: media), base = View("base")
        let mediaFrame = CGRect(x: 12.5, y: 33, width: 120, height: 45)
        let scrollFrame = CGRect(x: 75, y: 42, width: 52, height: 80)
        var plan = LoomSnapshotComposition(raised: raised)
        plan.addMedia(media, container: mediaFrame, document: CGRect(x: -3, y: -70.25, width: 120, height: 1000))
        plan.addScroll(scroll, origin: CGPoint(x: 21, y: -61.5), clip: scrollFrame)
        var order: [String] = [], origins: [CGPoint] = [], clips: [CGRect?] = []
        plan.render(controls: [field, View("top", in: scroll), base, View("button", in: raised), field, View("last", in: media), base],
                    belongsTo: { $0.owner === $1 },
                    drawLayer: { view, origin, clip in
                        order.append(view.name)
                        origins.append(origin)
                        clips.append(clip)
                    }, drawControl: { order.append($0.name) })
        XCTAssertEqual(order, ["base", "raised", "button", "media", "field", "last", "scroll", "top"])
        XCTAssertEqual(origins, [.zero, CGPoint(x: 9.5, y: -37.25), CGPoint(x: 21, y: -61.5)])
        XCTAssertEqual(clips, [nil, mediaFrame, scrollFrame])
    }

    func testLayersStillDrawWithoutNativeControls() {
        let plan = LoomSnapshotComposition(raised: View("raised"))
        var layers: [String] = []
        plan.render(controls: [View](), belongsTo: { $0.owner === $1 },
                    drawLayer: { layer, _, _ in layers.append(layer.name) }, drawControl: { _ in XCTFail() })
        XCTAssertEqual(layers, ["raised"])
    }

    func testLargeControlKeepsOnlyTheVisiblePixelsAndAnInterpolationBorder() throws {
        let bounds = CGRect(x: 11.25, y: -33.5, width: 1024, height: 100000)
        let visible = CGRect(x: 32.25, y: 999.5, width: 100, height: 40)
        let capture = try XCTUnwrap(LoomSnapshotCapture(bounds: bounds, visible: visible, scale: 2, alpha: 0.53,
                                                        hostFlipped: true, spaceFlipped: true, viewFlipped: true,
                                                        convert: { $0.offsetBy(dx: -10.25, dy: -990.5) }))
        XCTAssertEqual([capture.width, capture.height], [202, 82])
        XCTAssertEqual(capture.source, visible.insetBy(dx: -0.5, dy: -0.5))
        XCTAssertEqual(capture.clip, CGRect(x: 22, y: 9, width: 100, height: 40))
        XCTAssertEqual(capture.frame, capture.clip.insetBy(dx: -0.5, dy: -0.5))
        XCTAssertEqual(capture.alpha, 0.53)
    }

    func testFractionalBoundsUseTheOriginalBitmapGrid() throws {
        let bounds = CGRect(x: -1.5, y: 2.25, width: 10.25, height: 5.75)
        let visible = CGRect(x: 1, y: 4, width: 3.5, height: 1.5)
        let capture = try XCTUnwrap(LoomSnapshotCapture(bounds: bounds, visible: visible, scale: 2, alpha: 1,
                                                        hostFlipped: true, spaceFlipped: true, viewFlipped: true, convert: { $0 }))
        XCTAssertEqual([capture.width, capture.height], [10, 6])
        XCTAssertEqual(capture.source.minX, bounds.minX + 4 * bounds.width / 21, accuracy: 1e-10)
        XCTAssertEqual(capture.source.minY, bounds.minY + 2 * bounds.height / 12, accuracy: 1e-10)
        XCTAssertEqual(capture.source.width, 10 * bounds.width / 21, accuracy: 1e-10)
        XCTAssertEqual(capture.source.height, 6 * bounds.height / 12, accuracy: 1e-10)
        XCTAssertEqual(capture.clip, visible)
    }

    func testReflectedSourceDoesNotMoveTheDestinationOrClip() throws {
        let bounds = CGRect(x: 5, y: 10, width: 100, height: 60)
        let visible = CGRect(x: 25, y: 20, width: 15, height: 5)
        let placement = visible.insetBy(dx: -1, dy: -1)
        for (host, space, view, flip, sourceY) in [
            (true, true, true, true, 19), (true, true, false, false, 54),
            (false, false, true, false, 19), (false, false, false, true, 54),
            (true, false, true, false, 54), (true, false, false, true, 19)
        ] {
            let capture = try XCTUnwrap(LoomSnapshotCapture(bounds: bounds, visible: visible, scale: 1, alpha: 1,
                                                            hostFlipped: host, spaceFlipped: space, viewFlipped: view, convert: { $0 }))
            XCTAssertEqual(capture.flipped, flip)
            XCTAssertEqual(capture.source.origin.y, CGFloat(sourceY))
            XCTAssertEqual(capture.frame, placement)
            XCTAssertEqual(capture.clip, visible)
        }
    }

    func testResamplingKeepsTheOriginalImageOnlyWithinTheBitmapBudget() throws {
        let visible = CGRect(x: 0, y: 0, width: 10, height: 10)
        func capture(height: CGFloat) -> LoomSnapshotCapture? {
            LoomSnapshotCapture(bounds: CGRect(x: 0, y: 0, width: 120, height: height), visible: visible, scale: 2, alpha: 1,
                                hostFlipped: true, spaceFlipped: true, viewFlipped: true,
                                convert: { CGRect(x: 0, y: 0, width: $0.width / 2, height: $0.height / 2) })
        }
        let small = try XCTUnwrap(capture(height: 60))
        XCTAssertEqual([small.width, small.height], [240, 120])
        let large = try XCTUnwrap(capture(height: 100000))
        XCTAssertEqual([large.width, large.height], [21, 21])
        XCTAssertEqual(large.clip.size, CGSize(width: 5, height: 5))
        let bounds = CGRect(x: 0, y: 0, width: 70.25, height: 55.375)
        let fractional = try XCTUnwrap(LoomSnapshotCapture(bounds: bounds, visible: visible, scale: 1.5, alpha: 1,
                                                           hostFlipped: true, spaceFlipped: true, viewFlipped: true, convert: { $0 }))
        XCTAssertEqual(fractional.source, bounds)
        XCTAssertEqual([fractional.width, fractional.height], [106, 84])
    }

    func testInterpolationBorderDoesNotExcludeAnOtherwiseValidCapture() throws {
        let bounds = CGRect(x: 0, y: 0, width: 10000, height: 5000)
        for size in [CGSize(width: 8192, height: 10), CGSize(width: 4096, height: 4096)] {
            let visible = CGRect(origin: CGPoint(x: 100, y: 100), size: size)
            let capture = try XCTUnwrap(LoomSnapshotCapture(bounds: bounds, visible: visible, scale: 1, alpha: 1,
                                                            hostFlipped: true, spaceFlipped: true, viewFlipped: true, convert: { $0 }))
            XCTAssertEqual(capture.source, visible)
            XCTAssertEqual([capture.width, capture.height], [Int(size.width), Int(size.height)])
        }
    }

    func testEmptyInvalidAndOverBudgetCapturesAreRejected() {
        let bounds = CGRect(x: 0, y: 0, width: 5000, height: 5000)
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        func capture(_ visible: CGRect, scale: CGFloat = 1, alpha: CGFloat = 1, convert: (CGRect) -> CGRect = { $0 }) -> LoomSnapshotCapture? {
            LoomSnapshotCapture(bounds: bounds, visible: visible, scale: scale, alpha: alpha,
                                hostFlipped: true, spaceFlipped: true, viewFlipped: true, convert: convert)
        }
        XCTAssertNil(capture(.zero))
        XCTAssertNil(capture(.null))
        XCTAssertNil(capture(bounds.offsetBy(dx: 5000, dy: 0)))
        XCTAssertNil(capture(bounds))
        XCTAssertNil(capture(CGRect(x: 0, y: 0, width: 5000, height: 1), scale: 2))
        XCTAssertNil(capture(unit, scale: .leastNonzeroMagnitude))
        XCTAssertNil(capture(unit, scale: .greatestFiniteMagnitude))
        XCTAssertNil(capture(unit, convert: { $0 == unit ? .null : $0 }))
        XCTAssertNil(capture(unit, convert: { $0 == unit || $0 == bounds ? $0 : .zero }))
        XCTAssertNil(capture(unit, convert: { $0.offsetBy(dx: 1e300, dy: 0) }))
        for bad in [CGFloat.nan, .infinity, 0, -1] {
            XCTAssertNil(capture(unit, scale: bad))
            XCTAssertNil(capture(unit, alpha: bad))
            XCTAssertNil(capture(CGRect(x: 0, y: 0, width: bad, height: 1)))
        }
    }
}
