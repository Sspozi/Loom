import Foundation
@testable import LoomTools
import XCTest

final class PreviewSheetLayoutTests: XCTestCase {
    private typealias Pixels = PreviewSheetLayout.Pixels

    private func layout(_ count: Int, _ width: Int = 400, _ height: Int = 300) throws -> PreviewSheetLayout {
        try XCTUnwrap(PreviewSheetLayout(Array(repeating: Pixels(width: width, height: height), count: count)))
    }

    func testTheGridHasUpToThreeColumnsAndFourTilesMakeASquare() throws {
        XCTAssertNil(PreviewSheetLayout([]))
        for (count, columns, rows) in [(1, 1, 1), (2, 2, 1), (3, 3, 1), (4, 2, 2), (5, 3, 2), (6, 3, 2), (7, 3, 3), (12, 3, 4)] {
            let sheet = try layout(count)
            XCTAssertEqual(sheet.width, columns * 416 + 16, "\(count)")
            XCTAssertEqual(sheet.height, rows * 350 + 12, "\(count)")
        }
    }

    func testCellsStayWideEnoughForTheLabelAndBelowTheirLimits() throws {
        let small = try layout(1, 50, 40)
        XCTAssertEqual([small.width, small.height], [322, 102])
        XCTAssertEqual(small.label(0), CGRect(x: 16, y: 71, width: 290, height: 18))
        XCTAssertEqual(small.picture(0), CGRect(x: 136, y: 22, width: 50, height: 40))
        let large = try layout(1, 1040, 3040)
        XCTAssertEqual([large.width, large.height], [552, 822])
        XCTAssertEqual(large.picture(0), CGRect(x: 146, y: 22, width: 260, height: 760))
    }

    func testTilesOfOneSheetNeverOverlapAndStayInside() throws {
        let tiles = [(800, 600), (120, 1900), (520, 760), (2048, 90), (300, 300)].map { Pixels(width: $0.0, height: $0.1) }
        let sheet = try XCTUnwrap(PreviewSheetLayout(tiles))
        let bounds = CGRect(x: 0, y: 0, width: sheet.width, height: sheet.height)
        let frames = tiles.indices.flatMap { [sheet.label($0), sheet.picture($0)] }
        for (index, frame) in frames.enumerated() {
            XCTAssertTrue(bounds.contains(frame), "\(index)")
            for other in frames[..<index] { XCTAssertFalse(frame.intersects(other), "\(index)") }
        }
        XCTAssertEqual(sheet.label(3).minX, sheet.label(0).minX)
        XCTAssertLessThan(sheet.label(3).maxY, sheet.picture(0).minY)
    }

    func testThePixelBudgetCountsEarlierTiles() {
        let half = Pixels(width: 4000, height: 2000)
        XCTAssertTrue(PreviewSheetLayout.fits(CGSize(width: 2000, height: 1000), scale: 2, after: [half]))
        XCTAssertFalse(PreviewSheetLayout.fits(CGSize(width: 2001, height: 1000), scale: 2, after: [half]))
        XCTAssertFalse(PreviewSheetLayout.fits(CGSize(width: 1, height: 1), scale: 1, after: [half, half]))
        XCTAssertFalse(PreviewSheetLayout.fits(CGSize(width: 0, height: 10), scale: 1, after: []))
        XCTAssertFalse(PreviewSheetLayout.fits(CGSize(width: CGFloat.infinity, height: 10), scale: 1, after: []))
    }
}
