import Foundation
import XCTest
@testable import LoomCore

final class ElementKindRatchetTests: XCTestCase {
    struct Baseline: Decodable {
        let rule: String
        let kinds: [String: UInt8]
        let allowed: [String: String]
        let retired: [String: UInt8]
        let retiredProperties: [String: UInt16]
    }

    func baseline() throws -> Baseline {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/element-kinds.json")
        return try JSONDecoder().decode(Baseline.self, from: Data(contentsOf: url))
    }

    func testElementKindsOnlyShrink() throws {
        let baseline = try baseline()
        let retiredNumbers = Set(baseline.retired.values)
        for kind in NodeKind.allCases {
            let name = String(describing: kind)
            XCTAssertFalse(retiredNumbers.contains(kind.rawValue), "NodeKind.\(name) reuses the number \(kind.rawValue) of a retired kind")
            XCTAssertNil(baseline.retired[name], "NodeKind.\(name) was retired and may not come back")
            if let recorded = baseline.kinds[name] {
                XCTAssertEqual(recorded, kind.rawValue, "NodeKind.\(name) changed its number; documents compiled before would decode it as another kind")
            } else if let reason = baseline.allowed[name] {
                XCTAssertFalse(reason.trimmingCharacters(in: .whitespaces).isEmpty, "NodeKind.\(name) is allowed without a reason")
            } else {
                XCTFail("NodeKind.\(name) is a new element kind. \(baseline.rule)")
            }
        }
        let names = Set(NodeKind.allCases.map { String(describing: $0) })
        for name in baseline.kinds.keys where !names.contains(name) {
            XCTFail("NodeKind.\(name) is gone: move it from kinds to retired in Tests/Fixtures/element-kinds.json")
        }
    }

    func testRetiredPropertyNumbersStayUnused() throws {
        let baseline = try baseline()
        let retired = Set(baseline.retiredProperties.values)
        for key in PropKey.allCases {
            XCTAssertFalse(retired.contains(key.rawValue), "PropKey.\(key) reuses the number \(key.rawValue) of a retired property")
            XCTAssertNil(baseline.retiredProperties[String(describing: key)], "PropKey.\(key) was retired and may not come back")
        }
    }
}
