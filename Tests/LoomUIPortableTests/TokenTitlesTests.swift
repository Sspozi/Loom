@testable import LoomUI
import XCTest

final class TokenTitlesTests: XCTestCase {
    private func tokens(_ titles: String...) -> [LoomInputToken] {
        titles.enumerated().map { LoomInputToken(id: Int64($0), title: $1) }
    }

    func testATitleIsDrawnAgainAtAnotherScale() {
        var titles = LoomTokenTitles<Int>()
        XCTAssertNil(titles.raster(of: "A", scale: 2))
        titles.store(1, of: "A", fittingWidth: 20, scale: 2)
        XCTAssertEqual(titles.raster(of: "A", scale: 2), 1)
        XCTAssertNil(titles.raster(of: "A", scale: 1))
        titles.forget("A")
        XCTAssertEqual(titles.count, 0)
        XCTAssertNil(titles.raster(of: "A", scale: 2))
    }

    func testAResizeKeepsOnlyTitlesThatFitAsDrawn() {
        var previous = LoomTokenTitles<Int>()
        previous.store(1, of: "short", fittingWidth: 40, scale: 2)
        previous.store(2, of: "cut", fittingWidth: nil, scale: 2)
        previous.store(3, of: "e\u{301}", fittingWidth: 10, scale: 2)
        func keeps(_ title: String, width: CGFloat = 40, scale: CGFloat = 2, drawnAt drawn: CGFloat = 2) -> Bool {
            var titles = LoomTokenTitles<Int>()
            let kept = titles.keep(title, from: previous, width: width, scale: scale, drawnAt: drawn)
            XCTAssertEqual(titles.count, kept ? 1 : 0)
            return kept
        }
        XCTAssertTrue(keeps("short"))
        XCTAssertFalse(keeps("short", width: 39))
        XCTAssertFalse(keeps("short", scale: 1, drawnAt: 1))
        XCTAssertFalse(keeps("short", drawnAt: 1))
        XCTAssertFalse(keeps("cut", width: 500))
        XCTAssertFalse(keeps("new"))
        XCTAssertTrue(keeps("e\u{301}"))
        XCTAssertFalse(keeps("\u{e9}"))
    }

    func testAKeptTitleIsNotTakenTwice() {
        var previous = LoomTokenTitles<Int>(), titles = LoomTokenTitles<Int>()
        previous.store(1, of: "A", fittingWidth: 10, scale: 2)
        XCTAssertTrue(titles.keep("A", from: previous, width: 40, scale: 2, drawnAt: 2))
        XCTAssertFalse(titles.keep("A", from: previous, width: 40, scale: 2, drawnAt: 2))
        XCTAssertEqual(titles.raster(of: "A", scale: 2), 1)
    }

    func testRemovingTokensKeepsTheSelectedOneAndSharedTitles() throws {
        let all = tokens("A", "B", "A", "C")
        let removal = try XCTUnwrap(LoomTokenRemoval(of: [0, 1, 9], from: all, selected: 3, sharesTitles: true))
        XCTAssertEqual(removal.tokens, [all[2], all[3]])
        XCTAssertEqual(removal.selected, 1)
        XCTAssertEqual(removal.unusedTitles, ["B"])
        XCTAssertEqual(LoomTokenRemoval(of: [0, 1], from: all, selected: 1, sharesTitles: false)?.unusedTitles, ["A", "B"])
        XCTAssertNil(try XCTUnwrap(LoomTokenRemoval(of: [1], from: all, selected: 1, sharesTitles: true)).selected)
        XCTAssertNil(try XCTUnwrap(LoomTokenRemoval(of: [1], from: all, selected: nil, sharesTitles: true)).selected)
        XCTAssertNil(LoomTokenRemoval(of: [9], from: all, selected: 1, sharesTitles: true))
        XCTAssertNil(LoomTokenRemoval(of: [], from: all, selected: 1, sharesTitles: true))
    }

    func testRearrangingFollowsTheSelectionAndRedrawsRenamedTokens() {
        let all = tokens("A", "B", "C")
        let list = [all[2], LoomInputToken(id: 0, title: "D"), all[1]]
        let arrangement = LoomTokenArrangement(from: all, to: list, selected: 1)
        XCTAssertEqual(arrangement.order, [2, 0, 1])
        XCTAssertEqual(arrangement.renamed, [1])
        XCTAssertEqual(arrangement.selected, 2)
        XCTAssertNil(LoomTokenArrangement(from: all, to: list, selected: nil).selected)
        let same = LoomTokenArrangement(from: all, to: all, selected: 0)
        XCTAssertEqual(same.order, [0, 1, 2])
        XCTAssertEqual(same.renamed, [])
        XCTAssertEqual(same.selected, 0)
    }

    func testTheHeightGrowsToItsLimitAndIsAppliedOnce() throws {
        var height = LoomTokenHeight()
        let first = try XCTUnwrap(height.apply(30))
        XCTAssertEqual(first.height, 30)
        XCTAssertTrue(first.isFirst)
        XCTAssertNil(height.apply(30))
        let grown = try XCTUnwrap(height.apply(500))
        XCTAssertEqual(grown.height, LoomTokenFlow.maximumHeight)
        XCTAssertFalse(grown.isFirst)
        XCTAssertNil(height.apply(900))
    }

    func testAFailedTokenKeepsItsColorWhenSelected() {
        XCTAssertEqual([(false, false), (true, false), (false, true), (true, true)].map { LoomTokenInk(selected: $0.0, failed: $0.1) },
                       [.accent, .accentSelected, .failed, .failedSelected])
        XCTAssertEqual(LoomTokenInk.lighter(0.25), 0.35, accuracy: 1e-12)
        XCTAssertEqual(LoomTokenInk.lighter(0.95), 1)
    }
}
