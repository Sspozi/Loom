import LoomCore
import XCTest
@testable import LoomUI

final class EntranceTracksTests: XCTestCase {
    private typealias Track = LoomEntranceTrack

    private func tracks(_ side: String, curve: LoomCurve? = nil, animation: Double = 0.25) -> [LoomEntranceTrack] {
        LoomEntranceTrack.tracks(LoomTransition(side).enter, duration: 0.4, curve: curve, animation: animation, outside: -90)
    }

    func testASoftViewGrowsOnTheSlowSpringAndFadesOnItsOwnTime() {
        XCTAssertEqual(tracks("softGrow@1.15"), [Track(property: .scale, from: 1.15, to: 1, motion: .spring(.soft, seconds: 0.4)),
                                                Track(property: .opacity, from: 0, to: 1, motion: .timed(0.2, .out))])
        XCTAssertEqual(tracks("nativeSoftGrow").first?.from, 0.1)
        XCTAssertEqual(["softGrow", "nativeSoftGrow", "softGrowHold"].map { tracks($0)[0].holds }, [false, false, true])
    }

    func testAGrowingViewFadesAsLongAsItGrows() {
        let fade = Track(property: .opacity, from: 0, motion: .timed(0.4, .side))
        XCTAssertEqual(tracks("grow"), [Track(property: .scale, from: 0.2, to: 1, motion: .timed(0.4, .side)), fade])
        XCTAssertEqual(tracks("springGrow@0.7"), [Track(property: .scale, from: 0.7, to: 1, motion: .spring(.stiff, seconds: 0.4)), fade])
    }

    func testAFadeTakesTheCurveOfTheSideThenOfTheViewThenOfTheUpdate() {
        let own = LoomCurve(kind: .timing("easeIn"), duration: 0.7, delay: 0.1)
        for name in ["fade", "opacity"] {
            XCTAssertEqual(tracks("\(name)/0.4/linear", curve: own).map(\.motion), [.timed(0.4, .side)])
            XCTAssertEqual(tracks("\(name)/0.4/spring", curve: own).map(\.motion), [.spring(.soft, seconds: 0.4)])
            XCTAssertEqual(tracks(name, curve: own).map(\.motion), [.curve(own)])
            XCTAssertEqual(tracks(name, animation: 0.3).map(\.motion), [.timed(0.3, .plain)])
            XCTAssertEqual(tracks(name, animation: 0).map(\.motion), [.timed(0.2, .plain)])
        }
        let instant = Track.tracks(LoomTransition("fade/0/spring").enter, duration: 0, curve: nil, animation: 0, outside: 0)
        XCTAssertEqual(instant.map(\.motion), [.spring(.soft, seconds: 0.001)])
    }

    func testAFadeWithItsOwnDurationLastsThatLongWhateverTheUpdate() {
        let own = LoomCurve(kind: .timing("easeIn"), duration: 0.7, delay: 0.1)
        for name in ["fade", "opacity"] {
            for animation in [0, 0.25, 1] {
                let side = LoomTransition("\(name)/0.5|\(name)/0.5").enter
                let fade = Track.tracks(side, duration: 0.5, curve: nil, animation: animation, outside: 0)
                XCTAssertEqual(fade, [Track(property: .opacity, from: 0, motion: .timed(0.5, .side))], "\(name) \(animation)")
            }
            XCTAssertEqual(tracks("\(name)/0.4", curve: own).map(\.motion), [.timed(0.4, .side)])
            XCTAssertEqual(tracks("\(name)/0.4").map(\.motion), tracks("\(name)/0.4/easeInOut").map(\.motion))
        }
    }

    func testAPopSettlesByItselfAndABounceInAFixedTime() {
        for name in ["pop", "scale"] { XCTAssertEqual(tracks("\(name)@0.9")[0], Track(property: .scale, from: 0.6, to: 1, motion: .spring(.loose, seconds: nil))) }
        XCTAssertEqual(tracks("bounce")[0], Track(property: .scale, from: 0.1, to: 1, motion: .spring(.stiff, seconds: 0.3)))
        XCTAssertEqual([tracks("pop")[1].motion, tracks("bounce")[1].motion], [.timed(0.2, .plain), .timed(0.2, .out)])
    }

    func testAScaledOrMirroredViewGrowsToItsOwnScale() {
        for (own, name, from) in [(0.5, "grow@0.2", 0.1), (-1, "softGrow@0.1", -0.1), (-2, "pop", -1.2), (0.5, "bounce@0.4", 0.2)] as [(CGFloat, String, CGFloat)] {
            let grow = Track.tracks(LoomTransition(name).enter, duration: 0.4, curve: nil, animation: 0.25, scale: own, outside: 0)[0]
            XCTAssertEqual(grow.from, from, accuracy: 1e-9, name)
            XCTAssertEqual(grow.to, own, name)
        }
        XCTAssertEqual(Track.tracks(LoomTransition("slide").enter, duration: 0.4, curve: nil, animation: 0.25, scale: 0.5, outside: 0)[0].from, 12)
    }

    func testASlideStartsBesideItsPlace() {
        XCTAssertEqual(tracks("slideLeading")[0], Track(property: .x, from: -90, motion: .timed(0.2, .out)))
        XCTAssertEqual(tracks("slide")[0], Track(property: .y, from: 12, motion: .timed(0.25, .out)))
        let frame = CGRect(x: 30, y: 5, width: 60, height: 20)
        XCTAssertEqual(Track.outside(frame, containerWidth: 200, mirrored: false), -90)
        XCTAssertEqual(Track.outside(frame, containerWidth: 200, mirrored: true), 170)
        XCTAssertEqual(Track.outside(frame, containerWidth: nil, mirrored: true), 60)
    }

    func testAViewWithoutATransitionFadesOnlyInAnAnimatedUpdate() {
        for name in ["", "unknown"] {
            XCTAssertEqual(tracks(name), [Track(property: .opacity, from: 0, motion: .timed(0.25, .out))])
            XCTAssertEqual(tracks(name, animation: 0), [])
        }
    }
}
