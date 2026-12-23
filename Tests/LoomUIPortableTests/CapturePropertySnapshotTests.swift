import XCTest
import LoomCore
@testable import LoomUI

final class CapturePropertySnapshotTests: XCTestCase {
    private final class Token {
        let name: String

        init(_ name: String) { self.name = name }
    }

    func testCaptureAndRestorePreserveOrderAndUseFilterCopiesWhenAvailable() {
        let bounds = Token("bounds")
        let cornerCurve = Token("cornerCurve")
        let lineWidth = Token("lineWidth")
        let contents = Token("contents")
        let original = Token("original")
        let copy = Token("copy")
        let uncopiable = Token("uncopiable")
        let values = ["lineWidth": lineWidth, "cornerCurve": cornerCurve, "bounds": bounds]
        var captureCalls: [String] = []
        let snapshot = LoomCapturePropertySnapshot(
            kind: .shape,
            includeCornerCurve: true,
            readValue: {
                captureCalls.append("read \($0)")
                return values[$0]
            },
            captureContents: {
                captureCalls.append("capture contents")
                return contents
            },
            readFilters: {
                captureCalls.append("read filters")
                return [original, uncopiable]
            },
            copyFilter: {
                captureCalls.append("copy \($0.name)")
                return $0 === original ? copy : nil
            }
        )
        let keys = LoomCaptureKeyPolicy.keys(for: .shape, includeCornerCurve: true)
        let expectedCapture = keys.map { "read \($0)" } + ["capture contents", "read filters", "copy original", "copy uncopiable"]
        XCTAssertEqual(captureCalls, expectedCapture)

        for _ in 0..<2 {
            var restoreCalls: [String] = []
            snapshot.apply(
                writeValue: { key, value in
                    restoreCalls.append("write \(key)")
                    XCTAssertTrue(value === values[key])
                },
                writeContents: {
                    restoreCalls.append("write contents")
                    XCTAssertTrue($0 === contents)
                },
                writeFilters: {
                    restoreCalls.append("write filters")
                    XCTAssertEqual($0?.count, 2)
                    XCTAssertTrue($0?.first === copy)
                    XCTAssertTrue($0?.last === uncopiable)
                }
            )
            XCTAssertEqual(restoreCalls, ["write bounds", "write cornerCurve", "write lineWidth", "write contents", "write filters"])
        }
        XCTAssertEqual(captureCalls, expectedCapture)
    }

    func testRestoreKeepsAbsentAndEmptyFiltersDistinct() {
        for filters: [Token]? in [nil, []] {
            var contentsCaptured = false
            let snapshot = LoomCapturePropertySnapshot<Token>(
                kind: .plain,
                includeCornerCurve: false,
                readValue: { _ in nil },
                captureContents: {
                    contentsCaptured = true
                    return nil
                },
                readFilters: {
                    XCTAssertTrue(contentsCaptured)
                    return filters
                },
                copyFilter: { _ in
                    XCTFail("No filter was captured")
                    return nil
                }
            )
            var clearedContents = false
            var restoredFilters = false
            snapshot.apply(
                writeValue: { _, _ in XCTFail("No property value was captured") },
                writeContents: {
                    XCTAssertNil($0)
                    clearedContents = true
                },
                writeFilters: {
                    XCTAssertTrue(clearedContents)
                    XCTAssertEqual($0?.count, filters?.count)
                    restoredFilters = true
                }
            )
            XCTAssertTrue(restoredFilters)
        }
    }
}
