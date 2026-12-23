import XCTest
@testable import LoomUI

final class GlassLayerLayoutTests: XCTestCase {
    func testClampedRadiusAndSizeDetermineWhetherLayoutChanges() throws {
        var layout = LoomGlassLayerLayout()
        let size = CGSize(width: 80, height: 40)
        let first = try XCTUnwrap(layout.update(size: size, radius: 25, animated: true, includesBackdrop: false))
        XCTAssertEqual(first.frame, CGRect(x: 0, y: 0, width: 80, height: 40))
        XCTAssertEqual(first.radius, 20)
        XCTAssertNil(first.animationStartRadius)
        XCTAssertNil(first.backdrop)
        XCTAssertNil(layout.update(size: size, radius: 100, animated: true, includesBackdrop: false))

        let changed = try XCTUnwrap(layout.update(size: size, radius: -4, animated: true, includesBackdrop: false))
        XCTAssertEqual(changed.radius, 0)
        XCTAssertEqual(changed.animationStartRadius, 20)
        XCTAssertNil(layout.update(size: size, radius: 0, animated: true, includesBackdrop: false))
        let resized = try XCTUnwrap(layout.update(size: CGSize(width: 90, height: 40), radius: 0, animated: false, includesBackdrop: false))
        XCTAssertEqual(resized.frame, CGRect(x: 0, y: 0, width: 90, height: 40))
        XCTAssertEqual(resized.radius, 0)
        XCTAssertNil(resized.animationStartRadius)
    }

    func testZeroSizeIsLaidOutOnceAndDoesNotStartAnimation() throws {
        var layout = LoomGlassLayerLayout()
        let zero = try XCTUnwrap(layout.update(size: .zero, radius: 8, animated: true, includesBackdrop: false))
        XCTAssertEqual(zero.frame, .zero)
        XCTAssertEqual(zero.radius, 0)
        XCTAssertNil(zero.animationStartRadius)
        XCTAssertNil(layout.update(size: .zero, radius: 8, animated: true, includesBackdrop: false))

        let visible = try XCTUnwrap(layout.update(size: CGSize(width: 80, height: 40), radius: 8, animated: true, includesBackdrop: false))
        XCTAssertEqual(visible.radius, 8)
        XCTAssertNil(visible.animationStartRadius)
        let hidden = try XCTUnwrap(layout.update(size: .zero, radius: 8, animated: true, includesBackdrop: false))
        XCTAssertEqual(hidden.frame, .zero)
        XCTAssertEqual(hidden.animationStartRadius, 8)
    }

    func testBackdropUsesOrderedParametersAndPreviousSizeOnlyForAnimation() throws {
        var layout = LoomGlassLayerLayout()
        let first = try XCTUnwrap(layout.update(size: CGSize(width: 100, height: 40), radius: 12, animated: true, includesBackdrop: true))
        let initial = try parameters(first)
        XCTAssertEqual(initial.map(\.name), ["inputBleedAmount", "inputBleedHeight", "inputInnerRefractionAmount", "inputInnerRefractionHeight"])
        XCTAssertEqual(initial.map(\.value), [14, 14, -20, 10])
        XCTAssertEqual(initial.map(\.start), [nil, nil, nil, nil])

        let next = try XCTUnwrap(layout.update(size: CGSize(width: 100, height: 80), radius: 16, animated: true, includesBackdrop: true))
        let animated = try parameters(next)
        XCTAssertEqual(animated.map(\.name), initial.map(\.name))
        XCTAssertEqual(animated.map(\.value), [28, 28, -40, 20])
        XCTAssertEqual(animated.map(\.start), [14, 14, -20, 10])
        XCTAssertEqual(next.animationStartRadius, 12)

        let staticUpdate = try XCTUnwrap(layout.update(size: CGSize(width: 100, height: 20), radius: 8, animated: false, includesBackdrop: true))
        let immediate = try parameters(staticUpdate)
        XCTAssertEqual(immediate.map(\.value), [7, 7, -10, 5])
        XCTAssertEqual(immediate.map(\.start), [nil, nil, nil, nil])
    }

    func testBackdropSkipsAnimationsForUnchangedAndSaturatedInputs() throws {
        var layout = LoomGlassLayerLayout()
        _ = layout.update(size: CGSize(width: 200, height: 120), radius: 16, animated: false, includesBackdrop: true)
        let longer = try XCTUnwrap(layout.update(size: CGSize(width: 220, height: 120), radius: 20, animated: true, includesBackdrop: true))
        XCTAssertEqual(longer.animationStartRadius, 16)
        XCTAssertEqual(try parameters(longer).map(\.start), [nil, nil, nil, nil])

        let taller = try XCTUnwrap(layout.update(size: CGSize(width: 220, height: 140), radius: 20, animated: true, includesBackdrop: true))
        let parameters = try parameters(taller)
        XCTAssertEqual(parameters.map(\.value), [49, 49, -60, 20])
        XCTAssertEqual(parameters.map(\.start), [42, 42, nil, nil])
    }

    func testRetargetUsesLastModelValuesAndNewTemplateStartsWithoutAnimation() throws {
        var layout = LoomGlassLayerLayout()
        _ = layout.update(size: CGSize(width: 100, height: 40), radius: 12, animated: false, includesBackdrop: true)
        _ = layout.update(size: CGSize(width: 100, height: 80), radius: 16, animated: true, includesBackdrop: true)
        let size = CGSize(width: 100, height: 20)
        let retargeted = try XCTUnwrap(layout.update(size: size, radius: 8, animated: true, includesBackdrop: true))
        XCTAssertEqual(retargeted.animationStartRadius, 16)
        XCTAssertEqual(try parameters(retargeted).map(\.start), [28, 28, -40, 20])

        layout = LoomGlassLayerLayout()
        let first = try XCTUnwrap(layout.update(size: size, radius: 8, animated: true, includesBackdrop: true))
        XCTAssertNil(first.animationStartRadius)
        XCTAssertEqual(try parameters(first).map(\.start), [nil, nil, nil, nil])
    }

    private func parameters(_ update: LoomGlassLayerLayout.Update) throws -> [(name: String, value: CGFloat, start: CGFloat?)] {
        let backdrop = try XCTUnwrap(update.backdrop)
        var parameters: [(String, CGFloat, CGFloat?)] = []
        backdrop.forEachParameter { parameters.append(($0, $1, $2)) }
        return parameters
    }
}
