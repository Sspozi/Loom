import Foundation
import LoomCore
import LoomGeometry
import XCTest

final class CubeFacesTests: XCTestCase {
    private let frame = CGRect(x: 30, y: 10, width: 200, height: 80)

    private func cube(_ fields: [String: Value]) throws -> LoomCubeState { try XCTUnwrap(LoomCubeState(.record(LoomRecord(fields)))) }

    private func place(_ p: CGPoint, _ t: LoomTransform3D) -> CGPoint {
        let w = t.m14 * p.x + t.m24 * p.y + t.m44
        return CGPoint(x: (t.m11 * p.x + t.m21 * p.y + t.m41) / w, y: (t.m12 * p.x + t.m22 * p.y + t.m42) / w)
    }

    private func assertEqual(_ a: CGPoint, _ b: CGPoint, _ message: String, line: UInt = #line) {
        XCTAssertEqual(a.x, b.x, accuracy: 1e-6, message, line: line)
        XCTAssertEqual(a.y, b.y, accuracy: 1e-6, message, line: line)
    }

    func testTheShownFaceLiesFlatAtBothEnds() throws {
        for direction in ["left", "right"] {
            let state = try cube(["direction": .string(direction)])
            for face in 0...1 {
                let t = LoomCubeGeometry.transform(state: state, face: face, at: CGFloat(face), in: frame)
                for p in [frame.origin, CGPoint(x: frame.maxX, y: frame.maxY)] { assertEqual(place(p, t), p, "\(direction) \(face)") }
            }
        }
    }

    func testTheFacesShareAnEdgeAllTheWay() throws {
        for (direction, first, second) in [("right", frame.minX, frame.maxX), ("left", frame.maxX, frame.minX)] {
            let state = try cube(["direction": .string(direction)])
            for progress in [0.1, 0.5, 0.9] {
                let turns = (0...1).map { LoomCubeGeometry.transform(state: state, face: $0, at: CGFloat(progress), in: frame) }
                for y in [frame.minY, frame.maxY] {
                    assertEqual(place(CGPoint(x: first, y: y), turns[0]), place(CGPoint(x: second, y: y), turns[1]), "\(direction) \(progress)")
                }
            }
        }
    }

    func testLargerFacesTurnAboutTheBox() throws {
        let state = try cube(["direction": .string("right")]), box = CGRect(x: 80, y: 30, width: 100, height: 40)
        for face in 0...1 {
            let small = LoomCubeGeometry.transform(state: state, face: face, at: 0.4, in: box)
            XCTAssertEqual(LoomCubeGeometry.transform(state: state, face: face, at: 0.4, around: box, in: box), small)
            XCTAssertNotEqual(LoomCubeGeometry.transform(state: state, face: face, at: 0.4, around: frame, in: frame), small)
        }
    }
}
