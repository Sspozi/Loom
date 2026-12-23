import LoomCore
import XCTest
@testable import LoomUI

final class ShaderChainPlanTests: XCTestCase {
    private typealias Plan = LoomShaderChainPlan

    private func plan(_ passes: [LoomShaderPass], width: Int = 100, height: Int = 60, scale: CGFloat = 1) -> [Plan.Draw] {
        Plan(passes, target: .init(width: width, height: height),
             size: CGSize(width: CGFloat(width) / scale, height: CGFloat(height) / scale), scale: scale).draws
    }

    private func blurs(_ draws: [Plan.Draw]) -> [Plan.Blur] {
        draws.compactMap { if case let .blur(blur) = $0.kind { return blur } else { return nil } }
    }

    func testNoPassesDrawNothing() {
        XCTAssertTrue(plan([]).isEmpty)
    }

    func testABlurAtFullSizeEndsInTheTarget() {
        let draws = plan([.init(name: nil, radius: 2, radiusY: 3, args: [], scale: 1, extendsEdges: true, linearLight: true)], scale: 2)
        XCTAssertEqual(draws, [
            .init(kind: .blur(.init(vertical: false, sigma: 4, extendsEdges: true, linearLight: true)), size: .init(width: 100, height: 60), scale: 2, contentScale: 2),
            .init(kind: .blur(.init(vertical: true, sigma: 6, extendsEdges: true, linearLight: true)), size: .init(width: 100, height: 60), intoTarget: true, scale: 2, contentScale: 2)
        ])
    }

    func testAReducedLastPassIsCopiedIntoTheTarget() {
        let draws = plan([.init(name: "tint", radius: 0, args: [], scale: 0.5, scaleY: 0.25)], scale: 2)
        XCTAssertEqual(draws, [
            .init(kind: .shader(0), size: .init(width: 50, height: 15), scale: 1, contentScale: 2),
            .init(kind: .copy, size: .init(width: 100, height: 60), intoTarget: true, scale: 2, contentScale: 2)
        ])
    }

    func testAShaderReadsThePreviousPassAtItsOwnScale() {
        let draws = plan([.init(name: "tint", radius: 0, args: [], scale: 0.5, scaleY: 0.5), .init(name: "tint", radius: 0, args: [], scale: 1)], scale: 2)
        XCTAssertEqual(draws, [
            .init(kind: .shader(0), size: .init(width: 50, height: 30), scale: 1, contentScale: 2),
            .init(kind: .shader(1), size: .init(width: 100, height: 60), intoTarget: true, scale: 2, contentScale: 1)
        ])
    }

    func testABlurWithoutRadiusIsSkippedAndTheResultStillReachesTheTarget() {
        let none = LoomShaderPass(name: nil, radius: 0.004, radiusY: 0, args: [], scale: 1)
        XCTAssertEqual(plan([none]).map(\.kind), [.copy])
        let draws = plan([.init(name: "tint", radius: 0, args: [], scale: 1), none])
        XCTAssertEqual(draws.map(\.kind), [.shader(0), .copy])
        XCTAssertEqual(draws.map(\.intoTarget), [false, true])
    }

    func testAWideBlurHalvesThePictureUntilItsSigmaFits() {
        let draws = plan([.init(name: nil, radius: 100, radiusY: 50, args: [], scale: 1)], width: 400, height: 200)
        XCTAssertEqual(draws.map(\.size), [.init(width: 200, height: 100), .init(width: 100, height: 50), .init(width: 100, height: 50),
                                           .init(width: 100, height: 50), .init(width: 400, height: 200)])
        XCTAssertEqual(draws.map(\.intoTarget), [false, false, false, false, true])
        XCTAssertEqual(blurs(draws).map(\.sigma), [25, 12.5])
    }

    func testHalvingStopsAtTwoPixels() {
        let draws = plan([.init(name: nil, radius: 100, radiusY: 100, args: [], scale: 1)], width: 400, height: 5)
        XCTAssertEqual(draws.first?.size, .init(width: 200, height: 2))
        XCTAssertEqual(draws.filter { $0.kind == .copy }.count, 2)
        XCTAssertEqual(blurs(draws).map(\.sigma), [50, 40])
    }

    func testAReducedBlurShrinksOneAxisPerDirection() {
        let draws = plan([.init(name: nil, radius: 4, radiusY: 4, args: [], scale: 0.5, scaleY: 0.5), .init(name: nil, radius: 4, radiusY: 4, args: [], scale: 1)])
        XCTAssertEqual(draws.map(\.size), [.init(width: 50, height: 60), .init(width: 50, height: 30), .init(width: 50, height: 30),
                                           .init(width: 50, height: 30), .init(width: 100, height: 60)])
        XCTAssertEqual(blurs(draws).map(\.sigma), [4, 4, 2, 2])
    }

    func testOnlyTheHorizontalDirectionCarriesTheRectangle() {
        let draws = plan([.init(name: nil, radius: 2, radiusY: 2, args: [], scale: 1, extendsEdges: true, within: SIMD4(25, 15, 50, 90))])
        XCTAssertEqual(blurs(draws).map(\.within), [SIMD4(0.25, 0.25, 0.75, 1), nil])
        XCTAssertNil(Plan.normalizedWithin(SIMD4(120, 0, 10, 10), size: CGSize(width: 100, height: 60)))
        XCTAssertNil(Plan.normalizedWithin(SIMD4(0, 0, 10, 10), size: .zero))
    }

    func testTheUniformHoldsDirectionTapsRectangleAndLight() {
        let blur = Plan.Blur(vertical: false, sigma: 2, extendsEdges: true, within: SIMD4(0.1, 0.2, 0.3, 0.4), linearLight: true)
        let taps = LoomBlurKernel.taps(sigma: 2)
        let uniform = blur.uniform
        XCTAssertEqual(uniform.count, 140)
        XCTAssertEqual(Array(uniform[0..<4]), [1, 0, Float(taps.count / 2), 1])
        XCTAssertEqual(Array(uniform[4..<(4 + taps.count)]), taps)
        XCTAssertEqual(Array(uniform[132..<137]), [0.1, 0.2, 0.3, 0.4, 1])
        XCTAssertEqual(Array(Plan.Blur(vertical: true, sigma: LoomShaderChainPlan.maxSigma).uniform[0..<4]), [0, 1, 61, 0])
    }
}
