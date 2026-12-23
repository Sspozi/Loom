import LoomCore
import LoomGeometry
@testable import LoomUI
import XCTest

final class ChartTextMemoTests: XCTestCase {
    private typealias Key = ChartLabelKey<String, String>

    private func key(_ text: String = "12.5K", size: CGFloat = 11, weight: ChartFontWeightCode = .regular, color: String = "grey", scale: CGFloat = 2,
                     currencyIcon: String = "", space: String = "sRGB", maxWidth: CGFloat = .infinity) -> Key {
        Key(text: ChartTextWidthKey(text: text, size: size, weightRaw: weight.rawValue), color: color, scale: scale, currencyIcon: currencyIcon, space: space, maxWidth: maxWidth)
    }

    func testLabelsAreSharedOnlyWhenTheyLookTheSame() {
        XCTAssertEqual(key(size: 11.01), key(size: 10.96))
        for other in [key("12.5M"), key(size: 11.1), key(weight: .bold), key(color: "red"), key(scale: 1), key(currencyIcon: "TON"), key(space: "P3"), key(maxWidth: 40)] {
            XCTAssertNotEqual(key(), other)
        }
    }

    func testFractionalDisplayScalesHaveTheirOwnLabels() {
        XCTAssertEqual(Set([1, 1.25, 1.3, 1.5, 1.75, 1.8, 2, 2.04].map { key(scale: $0) }).count, 8)
        XCTAssertEqual(key(scale: 1.25).scale, 1.25)
    }

    func testAScaleBelowOneOrWithoutAValueCountsAsOne() {
        for scale in [0.5, 0, -2, .nan, .infinity, -.infinity] as [CGFloat] {
            XCTAssertEqual(key(scale: scale), key(scale: 1))
        }
    }

    func testAnUnusableFontSizeHasAKey() {
        for size in [.nan, .infinity, -.infinity, .greatestFiniteMagnitude] as [CGFloat] {
            XCTAssertEqual(ChartTextWidthKey(text: "A", size: size, weightRaw: 0).sizeTenths, 0)
        }
    }

    func testARasterCoversTheLabelAtItsScale() throws {
        let text = LoomLineMetrics(width: 30.2, trailingWhitespace: 0, ascent: 10.6, descent: 2.6, leading: 0)
        let plain = try XCTUnwrap(ChartLabelRaster(text: text, hasIcon: false, scale: 2))
        XCTAssertEqual(plain.size, CGSize(width: 33, height: 16))
        XCTAssertEqual([plain.width, plain.height], [66, 32])
        XCTAssertEqual(plain.baseline, CGPoint(x: 0.5, y: 11.5))

        let icon = try XCTUnwrap(ChartLabelRaster(text: text, hasIcon: true, scale: 1.25))
        XCTAssertEqual(icon.size, CGSize(width: 44, height: 16))
        XCTAssertEqual([icon.width, icon.height], [55, 20])
        XCTAssertEqual(icon.baseline, CGPoint(x: 11.5, y: 11.5))
        XCTAssertEqual(icon.iconOrigin, CGPoint(x: 0.5, y: 4))
        XCTAssertEqual(try XCTUnwrap(ChartLabelRaster(text: text, hasIcon: false, scale: 1.25)).width, 42)
    }

    func testALabelWithoutAUsableSizeHasNoRaster() {
        func raster(width: CGFloat, ascent: CGFloat = 10, scale: CGFloat = 1) -> ChartLabelRaster? {
            ChartLabelRaster(text: LoomLineMetrics(width: width, trailingWhitespace: 0, ascent: ascent, descent: 2, leading: 0), hasIcon: false, scale: scale)
        }
        XCTAssertNotNil(raster(width: 0))
        XCTAssertNil(raster(width: -2))
        XCTAssertNil(raster(width: .infinity))
        XCTAssertNil(raster(width: .nan))
        XCTAssertNil(raster(width: 5, ascent: .infinity))
        XCTAssertNil(raster(width: 5, ascent: -4))
        XCTAssertNil(raster(width: 1e18, scale: 100))
    }

    func testAKnownValueIsNotMadeAgain() {
        let memo = ChartTextMemo<String, Int>(byteLimit: 100, countLimit: 10) { $0 }
        XCTAssertEqual(memo.value(for: "a") { 30 }, 30)
        XCTAssertEqual(memo.value(for: "a") { XCTFail("made twice"); return 40 }, 30)
        XCTAssertEqual(memo.value(for: "b") { 20 }, 20)
        XCTAssertEqual(memo.bytes, 50)
        XCTAssertEqual(memo.count, 2)
    }

    func testAFailureIsTriedAgain() {
        let memo = ChartTextMemo<String, Int>(byteLimit: 100, countLimit: 10) { $0 }
        XCTAssertNil(memo.value(for: "a") { nil })
        XCTAssertEqual(memo.count, 0)
        XCTAssertEqual(memo.value(for: "a") { 5 }, 5)
        XCTAssertEqual(memo.bytes, 5)
    }

    private func holds(_ memo: ChartTextMemo<Int, Int>, _ key: Int) -> Bool {
        var made = false
        _ = memo.value(for: key) { made = true; return nil }
        return !made
    }

    func testTheOldestLabelsGoUntilAQuarterOfTheBytesIsFree() {
        let memo = ChartTextMemo<Int, Int>(byteLimit: 100, countLimit: 1000) { $0 }
        for key in 0..<10 { _ = memo.value(for: key) { 10 } }
        XCTAssertEqual(memo.bytes, 100)
        XCTAssertEqual(memo.count, 10)
        _ = memo.value(for: 10) { 10 }
        XCTAssertEqual(memo.bytes, 70)
        XCTAssertEqual((0...10).filter { holds(memo, $0) }, [4, 5, 6, 7, 8, 9, 10])
    }

    func testTheNumberOfValuesIsLimitedToo() {
        let memo = ChartTextMemo<Int, Int>(countLimit: 8)
        for key in 0..<8 { _ = memo.value(for: key) { key } }
        XCTAssertEqual(memo.count, 8)
        _ = memo.value(for: 8) { 8 }
        XCTAssertEqual(memo.count, 6)
        XCTAssertEqual((0...8).filter { holds(memo, $0) }, [3, 4, 5, 6, 7, 8])
        XCTAssertEqual(memo.bytes, 0)
    }

    func testLabelsOnScreenStayWhileATitleChangesInEveryFrame() {
        let memo = ChartTextMemo<Int, Int>(byteLimit: 8 << 20, countLimit: 1024) { $0 }
        var made = 0
        var most = 0
        for frame in 0..<2000 {
            for axis in 0..<20 { _ = memo.value(for: axis) { made += 1; return 9 << 10 } }
            _ = memo.value(for: 1000 + frame) { 54 << 10 }
            most = max(most, memo.bytes)
        }
        XCTAssertEqual(made, 20)
        XCTAssertLessThanOrEqual(most, 8 << 20)
        XCTAssertGreaterThan(most, 6 << 20)
    }

    func testALabelLargerThanTheLimitIsUsedOnceAndDisplacesNothing() {
        let memo = ChartTextMemo<Int, Int>(byteLimit: 100, countLimit: 10) { $0 }
        _ = memo.value(for: 1) { 40 }
        XCTAssertEqual(memo.value(for: 2) { 101 }, 101)
        XCTAssertEqual(memo.bytes, 40)
        XCTAssertTrue(holds(memo, 1))
        XCTAssertFalse(holds(memo, 2))
        XCTAssertEqual(memo.value(for: 3) { 100 }, 100)
        XCTAssertEqual(memo.bytes, 100)
        XCTAssertFalse(holds(memo, 1))
        XCTAssertTrue(holds(memo, 3))
    }

    func testAPurgeForgetsEverything() {
        let memo = ChartTextMemo<Int, Int>(byteLimit: 100, countLimit: 10) { $0 }
        _ = memo.value(for: 1) { 40 }
        memo.removeAll()
        XCTAssertEqual(memo.bytes, 0)
        XCTAssertEqual(memo.count, 0)
        XCTAssertFalse(holds(memo, 1))
        _ = memo.value(for: 1) { 30 }
        XCTAssertEqual(memo.bytes, 30)
    }
}
