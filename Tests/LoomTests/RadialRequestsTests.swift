import LoomCore
import XCTest

final class RadialRequestsTests: XCTestCase {
    private var requests = RadialRequests<Int>()

    private func apply(_ kind: String = "fetching", icon: String = "", progress: Double = 0.5, force: Bool = false, id: Int? = nil, paint: Int = 1, animated: Bool = true) -> RadialRequests<Int>.Change {
        requests.apply(RadialState(kind, icon: icon, progress: progress, force: force), named: [kind, icon], updateID: id, paint: paint, animated: animated)
    }

    func testTheFirstStateAppearsWithoutMotion() {
        XCTAssertFalse(requests.isConfigured)
        XCTAssertEqual(apply(), .show(animated: false))
        XCTAssertTrue(requests.isConfigured)
        XCTAssertEqual(requests.paint, 1)
        XCTAssertEqual(apply(progress: 0.6), .show(animated: true))
        XCTAssertEqual(apply(progress: 0.7, animated: false), .show(animated: false))
    }

    func testTheSameStateIsKeptAndANewStyleOnlyRepaintsIt() {
        _ = apply()
        XCTAssertEqual(apply(), .none)
        XCTAssertEqual(apply(animated: false), .none)
        XCTAssertEqual(apply(paint: 2), .repaint)
        XCTAssertEqual(requests.paint, 2)
        XCTAssertEqual(apply(paint: 2), .none)
        XCTAssertEqual(apply("play", paint: 3), .show(animated: true))
        requests.paint = 4
        XCTAssertEqual(apply("play", paint: 3), .repaint)
    }

    func testEveryPartOfAStateAndItsUpdateNumberCount() {
        _ = apply(id: 1)
        XCTAssertEqual(apply(id: 1), .none)
        XCTAssertEqual(apply(id: 2), .show(animated: true))
        XCTAssertEqual(apply(), .show(animated: true))
        XCTAssertEqual(apply(force: true), .show(animated: true))
        XCTAssertEqual(apply("loading", force: true), .show(animated: true))
        XCTAssertEqual(apply("icon", icon: "a", force: true), .show(animated: true))
        XCTAssertEqual(apply("icon", icon: "b", force: true), .show(animated: true))
        requests = RadialRequests()
        XCTAssertEqual(apply("icon", icon: "b", force: true), .show(animated: false))
    }

    func testProgressStaysBetweenEmptyAndFull() {
        XCTAssertEqual(RadialState("download", icon: "", progress: 1.5, force: true), RadialState(glyph: .remote, progress: 1, force: true))
        XCTAssertEqual(RadialState("icon", icon: "", progress: -1, force: false), RadialState(glyph: .none, progress: 0, force: false))
    }
}
