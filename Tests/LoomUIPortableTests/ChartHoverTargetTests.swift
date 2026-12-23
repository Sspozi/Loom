import Foundation
@testable import LoomCore
@testable import LoomUI
import XCTest

final class ChartHoverTargetTests: XCTestCase {
    private let left = Element(node: 0, kind: .chart, scope: .empty)
    private let right = Element(node: 1, kind: .chart, scope: .empty)
    private var searches = 0

    private func move(to x: CGFloat?, _ hovered: inout Element?, hasCharts: Bool = true) -> [String] {
        var log: [String] = []
        hovered = ChartHoverTarget.follow(x.map { CGPoint(x: $0, y: 5) }, from: hovered, hasCharts: hasCharts, hit: { point in
            searches += 1
            switch point.x {
            case 0 ..< 100: return (left, point)
            case 100 ..< 200: return (right, CGPoint(x: point.x - 100, y: point.y))
            default: return nil
            }
        }, hover: { chart, point in
            log.append((chart === left ? "left " : "right ") + (point.map { "\(Int($0.x)),\(Int($0.y))" } ?? "ends"))
        })
        return log
    }

    func testTheChartUnderThePointerFollowsItAndTheOneBeforeItIsToldFirst() {
        var hovered: Element?
        XCTAssertEqual(move(to: 10, &hovered), ["left 10,5"])
        XCTAssertEqual(move(to: 10, &hovered), ["left 10,5"])
        XCTAssertEqual(move(to: 20, &hovered), ["left 20,5"])
        XCTAssertTrue(hovered === left)
        XCTAssertEqual(move(to: 130, &hovered), ["left ends", "right 30,5"])
        XCTAssertTrue(hovered === right)
    }

    func testHoverEndsOnceBesideTheChartsAndOutsideTheView() {
        for outside in [CGFloat(250), nil] {
            var hovered: Element?
            _ = move(to: 130, &hovered)
            XCTAssertEqual(move(to: outside, &hovered), ["right ends"])
            XCTAssertNil(hovered)
            XCTAssertEqual(move(to: outside, &hovered), [])
        }
    }

    func testAChartKeepsHoverUntilItIsToldEvenWhenNoChartIsLeft() {
        var hovered: Element? = left
        XCTAssertEqual(move(to: 250, &hovered, hasCharts: false), ["left ends"])
        XCTAssertNil(hovered)
        XCTAssertEqual(searches, 1)
        XCTAssertEqual(move(to: 10, &hovered, hasCharts: false), [])
        XCTAssertNil(hovered)
        XCTAssertEqual(searches, 1)
        XCTAssertEqual(move(to: nil, &hovered), [])
        XCTAssertEqual(searches, 1)
    }
}
