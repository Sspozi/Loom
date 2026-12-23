@testable import LoomCore
import XCTest

final class KeyframeSettleTests: XCTestCase {
    private func frames(_ tracks: [String], settle: Double) throws -> LoomKeyframes {
        var fields = LoomRecord(["settle": .double(settle), "duration": .double(1)])
        for track in tracks { fields[track] = .list([.int(0), .int(1)]) }
        return try XCTUnwrap(LoomKeyframes.parse(.record(fields)))
    }

    func testOnlyTracksOfTheTransformAndOpacitySettle() throws {
        let settle = try XCTUnwrap(LoomKeyframeSettle(leaving: frames(["y", "width", "opacity", "cornerRadius", "scaleX"], settle: 0.5)))
        XCTAssertEqual(settle.tracks, ["opacity", "scaleX", "y"])
        XCTAssertTrue(settle.moves("scaleX"))
        XCTAssertFalse(settle.moves("width"))
    }

    func testNothingSettlesWithoutATimeOrATrack() throws {
        XCTAssertNil(LoomKeyframeSettle(leaving: try frames(["x"], settle: 0)))
        XCTAssertNil(LoomKeyframeSettle(leaving: try frames(["x"], settle: -1)))
        XCTAssertNil(LoomKeyframeSettle(leaving: try frames(["width", "blur"], settle: 1)))
        XCTAssertNil(LoomKeyframeSettle(leaving: try frames(["x"], settle: 1), maximumDuration: 0)?.share(after: 0))
    }

    func testTheWayBackIsLinearAndEnds() throws {
        let settle = try XCTUnwrap(LoomKeyframeSettle(leaving: frames(["x"], settle: 4), maximumDuration: 2))
        XCTAssertEqual(settle.duration, 2)
        XCTAssertEqual(settle.share(after: -1), 0)
        XCTAssertEqual(settle.share(after: 0), 0)
        XCTAssertEqual(settle.share(after: 0.5), 0.25)
        XCTAssertNil(settle.share(after: 2))
    }

    func testATurnSettlesFromTheAngleOnScreen() {
        XCTAssertEqual(LoomKeyframeSettle.degrees(from: 350, to: 0, share: 0), -10)
        XCTAssertEqual(LoomKeyframeSettle.degrees(from: 350, to: 0, share: 0.5), -5)
        XCTAssertEqual(LoomKeyframeSettle.degrees(from: 720, to: 30, share: 0.5), 15)
        XCTAssertEqual(LoomKeyframeSettle.degrees(from: 90, to: 360, share: 1), 0)
    }
}
