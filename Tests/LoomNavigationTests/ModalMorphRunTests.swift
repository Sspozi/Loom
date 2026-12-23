import LoomCoreAnimation
@testable import LoomNavigation
import XCTest

final class ModalMorphRunTests: XCTestCase {
    private let control = CGRect(x: 10, y: 20, width: 40, height: 30)
    private let modal = CGRect(x: 100, y: 50, width: 300, height: 400)
    private let springs: ModalMotion.Springs = (.init(omega: 20, damping: 1), .init(omega: 20, damping: 1), .init(omega: 20, damping: 1))

    private func motion(opening: Bool = true) -> ModalMotion {
        ModalMotion(control: control, modal: modal, opening: opening, springs: springs)
    }

    func testAMorphNeedsMotionContentAndBothPlaces() {
        func starts(reducesMotion: Bool = false, hasContent: Bool = true, control: CGRect? = nil, modal: CGRect? = nil) -> Bool {
            ModalMorphRun.canStart(reducesMotion: reducesMotion, hasContent: hasContent, control: control ?? self.control, modal: modal ?? self.modal)
        }
        XCTAssertTrue(starts())
        XCTAssertFalse(starts(reducesMotion: true))
        XCTAssertFalse(starts(hasContent: false))
        XCTAssertFalse(starts(control: CGRect(x: 0, y: 0, width: 0.5, height: 20)))
        XCTAssertFalse(starts(control: CGRect(x: 0, y: 0, width: 20, height: 0.5)))
        XCTAssertFalse(starts(modal: CGRect(x: 0, y: 0, width: 0, height: 20)))
        XCTAssertFalse(starts(modal: CGRect(x: 0, y: 0, width: 20, height: 0)))
    }

    func testOnlyContentWithAVisiblePointMovesIntoTheMorph() {
        XCTAssertTrue(ModalMorphRun.movesContent(of: CGSize(width: 1, height: 1)))
        XCTAssertFalse(ModalMorphRun.movesContent(of: CGSize(width: 0.5, height: 40)))
        XCTAssertFalse(ModalMorphRun.movesContent(of: CGSize(width: 40, height: 0)))
    }

    func testAnOpeningMorphFinishesOnceAndShowsTheModal() {
        var run = ModalMorphRun(opening: true, landsLive: false)
        let generation = run.play(motion())
        XCTAssertTrue(run.isOpening)
        XCTAssertEqual(run.stopped(generation), .finishes)
        XCTAssertEqual(run.finish(), .init(showsModal: true, removesBubble: true))
        XCTAssertFalse(run.isOpening)
        XCTAssertNil(run.finish())
        XCTAssertNil(run.cancel())
    }

    func testAClosingMorphKeepsItsLastFrameUntilTheOwnerRemovesIt() {
        var run = ModalMorphRun(opening: false, landsLive: false)
        let generation = run.play(motion(opening: false))
        XCTAssertFalse(run.isOpening)
        XCTAssertEqual(run.stopped(generation), .waits)
        XCTAssertEqual(run.cancel(), .init(showsModal: false, removesBubble: false))
    }

    func testAMorphOntoALiveControlRemovesTheBubble() {
        var run = ModalMorphRun(opening: false, landsLive: true)
        let generation = run.play(motion(opening: false))
        XCTAssertEqual(run.stopped(generation), .finishes)
        XCTAssertEqual(run.finish(), .init(showsModal: false, removesBubble: true))
    }

    func testAnAnimationReplacedByARetargetDoesNotFinishTheMorph() throws {
        var run = ModalMorphRun(opening: true, landsLive: false)
        let first = run.play(motion())
        let target = modal.insetBy(dx: 10, dy: 20)
        let next = try XCTUnwrap(run.retargeted(to: target, springs: springs) { 0.1 })
        XCTAssertEqual(next.modal, target)
        XCTAssertEqual(next.sample(at: 0).rect.midX, motion().channels[0].value(at: 0.1), accuracy: 0.0001)
        let second = run.play(next)
        XCTAssertEqual(run.stopped(first), .outdated)
        XCTAssertEqual(run.stopped(second), .finishes)
    }

    func testACancelledMorphIgnoresItsAnimation() {
        var run = ModalMorphRun(opening: true, landsLive: false)
        let generation = run.play(motion())
        XCTAssertEqual(run.cancel(), .init(showsModal: true, removesBubble: true))
        XCTAssertEqual(run.stopped(generation), .outdated)
    }

    func testOnlyARunningOpeningMorphIsRetargeted() {
        let target = modal.insetBy(dx: 10, dy: 20)
        func time() -> Double {
            XCTFail("The time of a morph that cannot be retargeted is not read")
            return 0
        }
        var opening = ModalMorphRun(opening: true, landsLive: false)
        XCTAssertNil(opening.retargeted(to: target, springs: springs, elapsed: time))
        _ = opening.play(motion())
        XCTAssertNil(opening.retargeted(to: modal, springs: springs, elapsed: time))
        XCTAssertNil(opening.retargeted(to: CGRect(x: 0, y: 0, width: 0, height: 9), springs: springs, elapsed: time))
        _ = opening.finish()
        XCTAssertNil(opening.retargeted(to: target, springs: springs, elapsed: time))
        var closing = ModalMorphRun(opening: false, landsLive: false)
        _ = closing.play(motion(opening: false))
        XCTAssertNil(closing.retargeted(to: target, springs: springs, elapsed: time))
    }
}
