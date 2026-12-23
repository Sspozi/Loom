import CLoomHost
import Foundation
@testable import LoomDesktop
import XCTest

final class SpecksTests: XCTestCase {
    private let ink = Ink(0.2, 0.4, 0.6, 0.8)
    private let bounds = Area(left: 10, top: 20, right: 110, bottom: 60)

    private func numbers(_ speck: LoomSpeck) -> [Float] { [speck.x, speck.y, speck.w, speck.h] }

    private func canvas(_ t: Affine = Affine(), alpha: Double = 1, scale: Double = 1, clips: [RoundedClip] = []) -> Canvas {
        Canvas(t: t, alpha: alpha, scale: scale, clips: clips)
    }

    func testABatchHoldsWhatSingleFillsWouldPaint() {
        let clip = RoundedClip(rect: CGRect(x: 0, y: 0, width: 400, height: 300), radii: Radii(12))
        for clips in [[], [clip]] {
            let canvas = canvas(Affine(a: 1.3, d: 1.1, tx: 7.25, ty: -3.4), alpha: 0.7, scale: 1.5, clips: clips)
            var specks = Specks(canvas, ink, within: bounds), expected: [([Float], UInt32)] = []
            for i in 0..<200 {
                let x = 10 + Double(i * 37 % 98) + 0.123 * Double(i % 7), y = 20 + Double(i * 53 % 38) + 0.377 * Double(i % 5), alpha = Double(i % 11) / 10
                specks.add(x: x, y: y, side: 10.0 / 9, alpha)
                let area = canvas.t.area(CGRect(x: x, y: y, width: 10.0 / 9, height: 10.0 / 9)), color = ink.faded(alpha).faded(0.7)
                guard color.a > 0 else { continue }
                let shown = clips.isEmpty ? area : canvas.points(canvas.pixels(area))
                expected.append(([Float(shown.left), Float(shown.top), Float(shown.width), Float(shown.height)], color.packed))
            }
            XCTAssertEqual(specks.batch.map(numbers), expected.map(\.0))
            XCTAssertEqual(specks.batch.map(\.color), expected.map(\.1))
        }
    }

    func testSpecksStayInsideTheirBounds() {
        var specks = Specks(canvas(), ink, within: bounds)
        for (x, y) in [(9.9, 30), (109.5, 30), (50, 19.9), (50, 59.5), (.nan, 30)] { specks.add(x: x, y: y, side: 1, 1) }
        specks.add(x: 50, y: 30, side: 0, 1)
        XCTAssertTrue(specks.batch.isEmpty)
        specks.add(x: 10, y: 20, side: 1, 1)
        specks.add(x: 109, y: 59, side: 1, 1)
        XCTAssertEqual(specks.batch.map(numbers), [[10, 20, 1, 1], [109, 59, 1, 1]])
    }

    func testTurnedAndMirroredSpecksAreNotBatched() {
        for (canvas, isBatched) in [(canvas(), true), (canvas(.rotation(0.1)), false), (canvas(.scale(-1, 1)), false)] {
            var specks = Specks(canvas, ink, within: bounds)
            specks.add(x: 50, y: 30, side: 1, 1)
            XCTAssertEqual(specks.batch.count, isBatched ? 1 : 0)
        }
    }

    func testOnlySpecksAtARoundCornerAreCutOneByOne() {
        let rect = CGRect(x: 0, y: 0, width: 112, height: 62)
        for (radius, places) in [(12.0, [(50.0, 30.0, true), (10, 30, true), (50, 58, true), (10, 58, false), (105, 55, false)]), (0, [(10, 58, true), (105, 55, true)])] {
            let clip = RoundedClip(rect: rect, radii: Radii(radius))
            for (x, y, isBatched) in places {
                var specks = Specks(canvas(clips: [clip]), ink, within: bounds)
                specks.add(x: x, y: y, side: 1, 1)
                XCTAssertEqual(specks.batch.count, isBatched ? 1 : 0, "\(radius) \(x) \(y)")
                XCTAssertEqual(clip.reaches(CGRect(x: x, y: y, width: 1, height: 1)), !isBatched)
            }
        }
    }
}
