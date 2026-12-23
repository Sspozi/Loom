import XCTest
@testable import LoomUI

final class ControlGeometryTests: XCTestCase {
    func testPickerPlaneAndBrightnessPreserveEachOthersChannels() {
        let picker = ColorPickerGeometry(size: CGSize(width: 350, height: 122))
        let red = LoomHSV(hue: 0, saturation: 1, brightness: 1)
        let color = picker.pick(.color, at: CGPoint(x: 175, y: 41), clampX: false, from: red)
        XCTAssertEqual(color.hex, "#80ffff")
        XCTAssertEqual(picker.knobOrigin(color), CGPoint(x: 152.5, y: 18.5))
        XCTAssertEqual(picker.barFrame, CGRect(x: 42, y: 82, width: 266, height: 29))
        let dark = picker.pick(.brightness, at: CGPoint(x: 400, y: 90), clampX: true, from: color)
        XCTAssertEqual(dark, LoomHSV(hue: 0.5, saturation: 0.5, brightness: 0))
        XCTAssertEqual(picker.pointerFrame(dark.brightness), CGRect(x: 302, y: 76, width: 12, height: 42))
        let edge = picker.pick(.color, at: CGPoint(x: -10, y: -3), clampX: true, from: dark)
        XCTAssertEqual(edge, LoomHSV(hue: 1 / 350, saturation: 1, brightness: 0))
        XCTAssertEqual(picker.knobOrigin(edge), .zero)
    }

    func testDrawerReservesGapAndSlidesTowardsLeadingEdge() {
        let left = DrawerGeometry(size: CGSize(width: 300, height: 200), maximumPanelWidth: 304, minimumGap: 36, rightToLeft: false)
        XCTAssertEqual(left.panelFrame, CGRect(x: 0, y: 0, width: 264, height: 200))
        XCTAssertEqual(left.closedOffset, -264)
        let right = DrawerGeometry(size: CGSize(width: 500, height: 200), maximumPanelWidth: 304, minimumGap: 36, rightToLeft: true)
        XCTAssertEqual(right.panelFrame, CGRect(x: 196, y: 0, width: 304, height: 200))
        XCTAssertEqual(right.closedOffset, 304)
    }
}
