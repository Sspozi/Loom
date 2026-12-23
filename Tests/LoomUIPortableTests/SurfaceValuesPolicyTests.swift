import LoomCore
@testable import LoomUI
import XCTest

final class SurfaceValuesPolicyTests: XCTestCase {
    func testGlassFieldsAndUnplaced() {
        let v = Value.record(["radius": .null, "cornerRadius": .int(6), "x": .int(2), "playing": .bool(true)])
        XCTAssertEqual(LoomSurfaceValues.field(v, "radius", "cornerRadius"), .null)
        XCTAssertEqual(LoomSurfaceValues.number(v, "radius", "cornerRadius", default: 1), 6)
        XCTAssertEqual(LoomSurfaceValues.unplaced(v), .record(["radius": .null, "cornerRadius": .int(6)]))
    }

    func testStrokeAndFilters() {
        XCTAssertNil(LoomSurfaceStyle.dashPattern(.list([])))
        XCTAssertEqual(LoomSurfaceStyle.dashPattern(.record(["pattern": .list([.int(-1), .null, .double(2.5)])])), [0, 0, 2.5])
        XCTAssertEqual(LoomSurfaceStyle.lineCap("square"), .square)
        XCTAssertEqual(LoomSurfaceStyle.lineCap("other"), .butt)
        XCTAssertEqual(LoomSurfaceStyle.lineJoin("bevel"), .bevel)
        XCTAssertEqual(LoomSurfaceStyle.lineJoin("other"), .miter)
        let filters = LoomSurfaceStyle.samplingFilters("trilinear")
        XCTAssertEqual(filters.minify, .trilinear)
        XCTAssertEqual(filters.magnify, .linear)
        XCTAssertEqual(LoomSurfaceStyle.samplingFilters("nearest").magnify, .nearest)
        XCTAssertEqual(LoomSurfaceStyle.blendFilter("multiplyBlendMode"), .named("multiplyBlendMode"))
        XCTAssertEqual(LoomSurfaceStyle.blendFilter("multiply"), .filter("CIMultiplyBlendMode"))
        XCTAssertEqual(LoomSurfaceStyle.blendFilter("sourceIn"), .filter("CISourceInCompositing"))
        XCTAssertNil(LoomSurfaceStyle.blendFilter("unknown"))
    }
}
