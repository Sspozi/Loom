import LoomGeometry
import XCTest
@testable import LoomUI

final class ImageRequestSlotTests: XCTestCase {
    private var cancelled: [String] = []
    private var delivered: [String] = []

    private func request(_ name: String) -> LoomImageRequest {
        LoomImageRequest { [weak self] in self?.cancelled.append(name) }
    }

    func testANewLoadCancelsTheOldOneAndDropsItsLateResult() {
        let slot = LoomImageRequestSlot<String>()
        var first: ((String, Bool) -> Void)?
        slot.load({ first = $0; return request("first") }, deliver: { image, _ in self.delivered.append(image) })
        first?("early", false)
        slot.load({ $0("second", true); return request("second") }, deliver: { image, animated in self.delivered.append("\(image) \(animated)") })
        first?("late", false)
        XCTAssertEqual(cancelled, ["first"])
        XCTAssertEqual(delivered, ["early", "second true"])
    }

    func testCancelStopsDeliveryAndCancelsOnce() {
        let slot = LoomImageRequestSlot<String>()
        var deliver: ((String, Bool) -> Void)?
        slot.load({ deliver = $0; return request("only") }, deliver: { image, _ in self.delivered.append(image) })
        slot.cancel()
        slot.cancel()
        deliver?("late", false)
        XCTAssertEqual(cancelled, ["only"])
        XCTAssertEqual(delivered, [])
    }

    func testALoadReplacedWhileItStartsIsCancelled() {
        let slot = LoomImageRequestSlot<String>()
        slot.load({ _ in
            slot.load({ _ in self.request("inner") }, deliver: { _, _ in })
            return self.request("outer")
        }, deliver: { _, _ in })
        XCTAssertEqual(cancelled, ["outer"])
        slot.cancel()
        XCTAssertEqual(cancelled, ["outer", "inner"])
    }

    func testReleasingTheSlotCancelsItsRequest() {
        var slot: LoomImageRequestSlot<String>? = LoomImageRequestSlot()
        slot?.load({ _ in request("held") }, deliver: { _, _ in })
        slot = nil
        XCTAssertEqual(cancelled, ["held"])
    }

    func testCenteredSizeRoundsItsOrigin() {
        XCTAssertEqual(CGSize(width: 101, height: 50).centered(in: CGSize(width: 200, height: 101)), CGRect(x: 50, y: 26, width: 101, height: 50))
    }
}
