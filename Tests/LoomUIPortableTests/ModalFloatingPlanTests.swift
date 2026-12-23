import LoomCore
import XCTest
@testable import LoomUI

final class ModalFloatingPlanTests: XCTestCase {
    func testSheetsKeepToTheirEdgeAndInsideTheWindow() {
        let window = CGSize(width: 320, height: 240)
        func sheet(_ width: CGFloat, _ height: CGFloat, _ edge: String) -> CGRect {
            ModalContainerLayout.sheet(CGSize(width: width, height: height), in: window, edge: edge)
        }
        XCTAssertEqual(sheet(400, 200, "bottom"), CGRect(x: 0, y: 40, width: 320, height: 200))
        XCTAssertEqual(sheet(241, 120, "top"), CGRect(x: 40, y: 0, width: 241, height: 120))
        XCTAssertEqual(sheet(200, 101, "center"), CGRect(x: 60, y: 70, width: 200, height: 101))
        XCTAssertEqual(sheet(200, 500, "top"), CGRect(x: 60, y: 0, width: 200, height: 240))
    }
}
