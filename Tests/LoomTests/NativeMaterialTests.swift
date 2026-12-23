import LoomCore
import XCTest

final class NativeMaterialTests: XCTestCase {
    private struct Filter {
        var name: String?
        var values: [String: Float] = [:]
    }

    private func read(_ filters: Filter...) -> [Float]? {
        LoomBackdropFilters(filters, name: \.name) { $0.values[$1] }.map { [$0.blur, $0.saturation, $0.brightness] }
    }

    private let blur = Filter(name: "CIGaussianBlur", values: ["inputRadius": 30, "inputSaturation": 4])
    private let color = Filter(name: "CIColorControls", values: ["inputSaturation": 2.2, "inputBrightness": -0.1, "inputRadius": 4])

    func testEachFilterGivesItsOwnValues() {
        XCTAssertEqual(read(blur), [30, 1, 0])
        XCTAssertEqual(read(color), [0, 2.2, -0.1])
        XCTAssertEqual(read(blur, color), [30, 2.2, -0.1])
        XCTAssertEqual(read(color, blur), [30, 2.2, -0.1])
    }

    func testOnlyALayerWithoutFiltersHasNoBackdrop() {
        XCTAssertNil(read())
        XCTAssertEqual(read(Filter(name: "CIColorInvert", values: ["inputRadius": 9, "inputSaturation": 9])), [0, 1, 0])
        XCTAssertEqual(read(Filter(name: nil, values: ["inputRadius": 9])), [0, 1, 0])
        XCTAssertEqual(read(Filter(name: nil), blur), [30, 1, 0])
    }

    func testAValueThatIsNotANumberIsZero() {
        XCTAssertEqual(read(Filter(name: "CIGaussianBlur")), [0, 1, 0])
        XCTAssertEqual(read(Filter(name: "CIColorControls", values: ["inputBrightness": 0.25])), [0, 0, 0.25])
        XCTAssertEqual(read(Filter(name: "CIColorControls", values: ["inputSaturation": 0.5])), [0, 0.5, 0])
    }

    func testTheLastFilterOfAKindWins() {
        XCTAssertEqual(read(blur, Filter(name: "CIGaussianBlur", values: ["inputRadius": 8])), [8, 1, 0])
        XCTAssertEqual(read(color, Filter(name: "CIColorControls", values: ["inputSaturation": 1.5])), [0, 1.5, 0])
    }
}
