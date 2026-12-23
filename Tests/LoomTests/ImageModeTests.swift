import LoomCore
import XCTest

final class ImageModeTests: XCTestCase {
    func testEveryNameOfAMode() {
        let modes: [(String, LoomImagePlacement?)] = [
            ("fit", .fit), ("aspect", .fit), ("fill", .fill), ("aspectFill", .fill), ("stretch", .stretch), ("resize", .stretch), ("center", .center),
            ("", nil), ("original", nil), ("aspectFit", nil), ("Fill", nil),
            ("slice", .slice(Insets())), ("slice 3", .slice(Insets(top: 3, leading: 3, bottom: 3, trailing: 3))),
            ("slice 3 5", .slice(Insets(top: 3, leading: 5, bottom: 3, trailing: 5))), ("slice 3 5 7", .slice(Insets())),
            ("slice 3 5 3 15", .slice(Insets(top: 3, leading: 5, bottom: 3, trailing: 15))), ("slice 1 2 3 4 5", .slice(Insets())),
            ("nine 0,4, 0.5,17", .nine(Insets(top: 0, leading: 4, bottom: 0.5, trailing: 17))), ("nine -4", .nine(Insets())),
            ("slice -2 3", .slice(Insets(leading: 3, trailing: 3))), ("nine 2 -3 2 4", .nine(Insets(top: 2, bottom: 2, trailing: 4))),
            ("viewport 0 -30 600 860", .viewport(CGRect(x: 0, y: -30, width: 600, height: 860))),
            ("viewport 0.5,-30.25, 600.0, 860", .viewport(CGRect(x: 0.5, y: -30.25, width: 600, height: 860))),
            ("viewport", nil), ("viewport 0 -30 600", nil), ("viewport 0 -30 0 860", nil), ("viewport 0 -30 600 -1", nil), ("viewport a b c d", nil), ("viewport 0 0 inf 1", nil),
        ]
        for (name, placement) in modes { XCTAssertEqual(LoomImagePlacement(name), placement, name) }
    }

    func testAPictureLiesInItsFrame() {
        let frame = CGRect(x: 10, y: 20, width: 40, height: 40), size = CGSize(width: 80, height: 40), covering = CGRect(x: -10, y: 20, width: 80, height: 40)
        let places: [(LoomImagePlacement, CGRect, clips: Bool)] = [
            (.fit, CGRect(x: 10, y: 30, width: 40, height: 20), false), (.fill, covering, true), (.stretch, frame, false),
            (.center, covering, true), (.slice(Insets()), covering, false), (.nine(Insets()), covering, false), (.viewport(frame), covering, false),
        ]
        for (placement, rect, clips) in places {
            XCTAssertEqual(placement.rect(of: size, in: frame), rect, "\(placement)")
            XCTAssertEqual(placement.rect(of: CGSize(width: 80, height: 0), in: frame), frame, "\(placement)")
            XCTAssertEqual(placement.clips, clips, "\(placement)")
        }
        XCTAssertEqual(LoomImagePlacement.center.rect(of: CGSize(width: 10, height: 6), in: frame), CGRect(x: 25, y: 37, width: 10, height: 6))
    }

    func testASlicedPictureKeepsItsCorners() throws {
        let frame = CGRect(x: 10, y: 20, width: 70, height: 40), size = CGSize(width: 40, height: 20)
        let parts = LoomImagePlacement.slice(Insets(top: 2, leading: 3, bottom: 4, trailing: 5)).parts(of: size, in: frame)
        XCTAssertEqual(parts.map(\.target), [
            CGRect(x: 10, y: 20, width: 3, height: 2), CGRect(x: 13, y: 20, width: 62, height: 2), CGRect(x: 75, y: 20, width: 5, height: 2),
            CGRect(x: 10, y: 22, width: 3, height: 34), CGRect(x: 13, y: 22, width: 62, height: 34), CGRect(x: 75, y: 22, width: 5, height: 34),
            CGRect(x: 10, y: 56, width: 3, height: 4), CGRect(x: 13, y: 56, width: 62, height: 4), CGRect(x: 75, y: 56, width: 5, height: 4),
        ])
        XCTAssertEqual(parts[0].picture, CGRect(x: 10, y: 20, width: 40, height: 20))
        XCTAssertEqual(parts[8].picture, CGRect(x: 40, y: 40, width: 40, height: 20))
        XCTAssertEqual(parts[4].picture.minX, 13 - 3 * 62 / 32, accuracy: 1e-9)
        XCTAssertEqual(parts[4].picture.height, 20 * 34 / 14, accuracy: 1e-9)
    }

    func testPartsWithoutRoomAreLeftOut() {
        func targets(_ insets: Insets, _ size: CGSize, _ frame: CGRect) -> [CGRect] { LoomImagePlacement.nine(insets).parts(of: size, in: frame).map(\.target) }
        let wide = CGRect(x: 0, y: 0, width: 12, height: 8), size = CGSize(width: 6, height: 8)
        XCTAssertEqual(targets(Insets(), size, wide), [wide])
        XCTAssertEqual(targets(Insets(leading: 3, trailing: 3), size, wide), [CGRect(x: 0, y: 0, width: 3, height: 8), CGRect(x: 9, y: 0, width: 3, height: 8)])
        XCTAssertEqual(targets(Insets(leading: 9, trailing: 9), size, wide), [CGRect(x: 0, y: 0, width: 6, height: 8)])
        XCTAssertEqual(targets(Insets(leading: 2, trailing: 2), size, CGRect(x: 0, y: 0, width: 3, height: 8)), [CGRect(x: 0, y: 0, width: 2, height: 8), CGRect(x: 1, y: 0, width: 2, height: 8)])
        XCTAssertEqual(targets(Insets(leading: 3, trailing: 3), .zero, wide), [wide])
        XCTAssertEqual(LoomImagePlacement.fit.parts(of: size, in: wide).map(\.picture), [CGRect(x: 3, y: 0, width: 6, height: 8)])
    }
}
