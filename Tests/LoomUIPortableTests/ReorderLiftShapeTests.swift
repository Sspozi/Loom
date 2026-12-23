import Foundation
@testable import LoomUI
import XCTest

final class ReorderLiftShapeTests: XCTestCase {
    func testOnlyARowAtTheEdgeOfItsCardTakesTheCardCorners() {
        let card = CGRect(x: 0, y: 0, width: 100, height: 200)
        func shape(_ y: CGFloat, radius: CGFloat = 12) -> ReorderLiftShape {
            ReorderLiftShape(slot: CGRect(x: 0, y: y, width: 100, height: 40), card: card, cornerRadius: radius)
        }
        XCTAssertNil(shape(80).card)
        XCTAssertEqual(shape(0).card, card)
        XCTAssertEqual(shape(160).card, card.offsetBy(dx: 0, dy: -160))
        XCTAssertEqual(shape(0, radius: 500).radius, 50)
        XCTAssertNil(ReorderLiftShape(slot: card, card: nil, cornerRadius: 9).card)
        XCTAssertEqual(ReorderLiftShape(slot: card, card: nil, cornerRadius: 9).radius, 0)
    }
}
