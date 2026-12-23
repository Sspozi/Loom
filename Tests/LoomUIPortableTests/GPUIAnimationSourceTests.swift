#if DEBUG || os(Linux) || os(Windows)
import Foundation
import LoomGeometry
import XCTest
@testable import LoomUI

final class GPUIAnimationSourceTests: XCTestCase {
    private typealias Tracks = GPUILayerTracks
    private typealias Source = GPUIAnimationSource

    private func tracks(_ sources: [Source?], transform: LoomTransform3D? = nil) -> Tracks? {
        Tracks(sources, transform: transform) { _, value in (value as? Double).map { SIMD4(repeating: $0) } }
    }

    private func basic(_ path: String? = "opacity", from: Any? = 0.0, to: Any? = 1.0, begin: Double = 1, duration: Double = 1,
                       hasBy: Bool = false, additive: Bool = false, cumulative: Bool = false, function: Bool = false,
                       ease: Tracks.Ease? = nil, stiffness: Double? = nil) -> Source {
        let property = Source.Property(path: path, isAdditive: additive, isCumulative: cumulative, hasValueFunction: function)
        let spring = stiffness.map { (mass: 1.0, stiffness: $0, damping: 20.0, velocity: 0.0) }
        return Source(clock: .init(begin: begin, duration: duration), ease: ease,
                      kind: .basic(property, .init(from: from, to: to, hasBy: hasBy, spring: spring)))
    }

    private func keys(_ keys: Source.Keys) -> Source {
        Source(clock: .init(begin: 1, duration: 1), ease: nil, kind: .keys(.init(path: "opacity"), keys))
    }

    private func opacity(_ tracks: Tracks?, at time: Double, from model: Float = 0.5) throws -> Double {
        var shown = GPUIAnimated(position: .zero, bounds: .zero, opacity: Double(model), cornerRadius: 0)
        XCTAssertTrue(try XCTUnwrap(tracks).apply(at: time, to: &shown))
        return shown.opacity
    }

    func testBasicAnimationMovesBetweenItsEndsAndTheModel() throws {
        XCTAssertEqual(try opacity(tracks([basic()]), at: 1.25), 0.25, accuracy: 1e-9)
        XCTAssertEqual(try opacity(tracks([basic(from: nil)]), at: 1.5), 0.75, accuracy: 1e-9)
        XCTAssertEqual(try opacity(tracks([basic(to: nil, additive: false)]), at: 1.5), 0.25, accuracy: 1e-9)
        XCTAssertEqual(try opacity(tracks([basic(additive: true)]), at: 1.5), 1, accuracy: 1e-9)
    }

    func testUnsupportedAnimationsLeaveTheLayerUntracked() {
        XCTAssertNotNil(tracks([basic()]))
        XCTAssertNil(tracks([basic(), nil]))
        XCTAssertNil(tracks([basic(begin: 0)]))
        XCTAssertNil(tracks([basic(nil)]))
        XCTAssertNil(tracks([basic("shadowRadius")]))
        XCTAssertNil(tracks([basic(function: true)]))
        XCTAssertNil(tracks([basic(cumulative: true)]))
        XCTAssertNil(tracks([basic("transform.scale", additive: true)]))
        XCTAssertNil(tracks([basic(hasBy: true)]))
        XCTAssertNil(tracks([basic(from: nil, to: nil)]))
        XCTAssertNil(tracks([basic(from: "red")]))
        XCTAssertNil(tracks([basic(to: nil, additive: true)]))
        XCTAssertNil(tracks([Source(clock: .init(begin: 1, duration: 1), ease: nil, kind: .other)]))
    }

    func testSpringRejectsATimingFunctionAndABouncelessLimit() {
        XCTAssertNotNil(tracks([basic(stiffness: 100)]))
        XCTAssertNil(tracks([basic(ease: .init(), stiffness: 100)]))
        XCTAssertNil(tracks([basic(stiffness: 1)]))
    }

    func testKeyframesNeedPlainValuesAndOrderedTimes() throws {
        let values: [Any] = [0.0, 1.0, 0.0]
        XCTAssertEqual(try opacity(tracks([keys(.init(values: values))]), at: 1.25), 0.5, accuracy: 1e-9)
        XCTAssertEqual(try opacity(tracks([keys(.init(values: values, mode: .discrete))]), at: 1.5), 1, accuracy: 1e-9)
        XCTAssertNil(tracks([keys(.init(values: values, mode: .smooth))]))
        XCTAssertNil(tracks([keys(.init(values: values, followsPath: true))]))
        XCTAssertNil(tracks([keys(.init(values: values, rotates: true))]))
        XCTAssertNil(tracks([keys(.init(values: nil))]))
        XCTAssertNil(tracks([keys(.init(values: [1.0]))]))
        XCTAssertNil(tracks([keys(.init(values: [0.0, "red"]))]))
        XCTAssertNil(tracks([keys(.init(values: values, times: [0, 1]))]))
    }

    func testGroupLendsItsDurationAndRejectsNestedGroups() throws {
        func group(_ children: [Source?], duration: Double = 2) -> Source {
            Source(clock: .init(begin: 1, duration: duration), ease: nil, kind: .group(children))
        }
        let child = basic(begin: 0, duration: 0)
        XCTAssertEqual(try opacity(tracks([group([child])]), at: 2), 0.5, accuracy: 1e-9)
        XCTAssertEqual(try opacity(tracks([group([child], duration: 0)]), at: 1.125), 0.5, accuracy: 1e-9)
        XCTAssertNotNil(tracks([group([])]))
        XCTAssertNil(tracks([group([nil])]))
        XCTAssertNil(tracks([group([group([child])])]))
    }
}
#endif
