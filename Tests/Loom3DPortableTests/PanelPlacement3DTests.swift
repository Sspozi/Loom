import Foundation
@testable import Loom3D
import LoomSIMD
import XCTest

final class PanelPlacement3DTests: XCTestCase {
    let size = CGSize(width: 400, height: 200)
    let frame = CGRect(x: 10, y: 20, width: 100, height: 50)

    func testPanelProjection() {
        let matrix = PanelPlacement.panelMatrix(size: size, panelWidth: 0, frame: frame, viewProj: M3D.identity, world: M3D.identity)
        XCTAssertEqual(matrix * F4(1, 1, 0, 1), F4(142, 56, 0, 1))
        var world = M3D.identity
        world.columns.3.x = 0.5
        let wide = PanelPlacement.panelMatrix(size: size, panelWidth: 2, frame: frame, viewProj: M3D.identity, world: world)
        XCTAssertEqual(wide * F4(1, 1, 0, 1), F4(244, 57, 0, 1))
    }

    func testVisibilityAndOcclusion() {
        var projection = M3D.identity
        var checks = 0
        func place(_ depth: UInt8, mode: UInt8 = 0) -> PanelPlacement {
            PanelPlacement(size: size, panelWidth: 2, frame: frame, viewProj: projection, world: M3D.identity,
                           centre: .zero, eye: F3(0, 0, 5), shown: true, panelDepth: depth, panelMode: mode) { centre, distance in
                checks += 1
                return centre == .zero && distance == 5
            }
        }
        let automatic = place(0, mode: 1)
        XCTAssertTrue(automatic.visible && automatic.behind && automatic.texture)
        XCTAssertFalse(automatic.hittable)
        XCTAssertTrue(place(1).hittable)
        XCTAssertTrue(place(2).behind)
        projection.columns.0.w = 0.5
        projection.columns.1.w = 1
        XCTAssertFalse(place(0).visible)
        projection = M3D.identity
        projection.columns.3.w = 1e-3
        XCTAssertFalse(place(0).visible)
        XCTAssertEqual(checks, 1)
    }

    func testFarToNearSlots() {
        func place(_ distance: Float, _ depth: UInt8) -> PanelPlacement {
            PanelPlacement(size: size, panelWidth: 0, frame: frame, viewProj: M3D.identity, world: M3D.identity,
                           centre: .zero, eye: F3(0, 0, distance), shown: true, panelDepth: depth, panelMode: 0) { _, _ in false }
        }
        var panels = [("a", place(1, 1)), ("b", place(4, 2)), ("c", place(2, 2)), ("d", place(3, 1))]
        PanelPlacement.sortByDepth(&panels)
        XCTAssertEqual(panels.map { $0.0 }, ["b", "d", "c", "a"])
        var slots = PanelPlacement.Slots()
        XCTAssertEqual(panels.map { slots.next(behind: $0.1.behind) }, [-1000, 1, -999, 2])
    }

    func testZeroWidthAndNonFiniteProjectionAreHidden() {
        var behind = M3D.identity
        behind.columns.3.w = -1
        let zeroFrame = CGRect(x: 0, y: 0, width: 0, height: 100)
        let placed = PanelPlacement(size: size, panelWidth: 2, frame: zeroFrame, viewProj: behind, world: M3D.identity,
                                    centre: .zero, eye: F3(0, 0, 5), shown: true, panelDepth: 1, panelMode: 0) { _, _ in false }
        XCTAssertFalse(placed.visible)

        var invalid = M3D.identity
        invalid.columns.3.w = .nan
        let nonFinite = PanelPlacement(size: size, panelWidth: 2, frame: frame, viewProj: invalid, world: M3D.identity,
                                       centre: .zero, eye: F3(0, 0, 5), shown: true, panelDepth: 1, panelMode: 0) { _, _ in false }
        XCTAssertFalse(nonFinite.visible)
    }
}
