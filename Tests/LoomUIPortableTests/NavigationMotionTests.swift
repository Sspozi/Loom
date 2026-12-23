import LoomCore
import LoomNavigation
@testable import LoomUI
import XCTest

final class NavigationMotionTests: XCTestCase {
    private func push(_ requested: ViewControllerStyle? = nil, animated: Bool = true, depth: Int = 3, clears: Bool = false, showsDefault: Bool = false,
                      immediate: Bool = false, always: Bool = false, primary: Bool = false, main: Bool = true) -> NavigationPush {
        NavigationPush(requested: requested, animated: animated, depth: depth, clearsStack: clears, showsDefault: showsDefault,
                       immediate: immediate, always: always, opensPrimary: primary, isMain: main)
    }

    func testAPushKeepsTheStackUnlessItIsClearedOrOpensAPrimaryScreen() {
        XCTAssertFalse(push().replacesStack)
        XCTAssertTrue(push(clears: true).replacesStack)
        XCTAssertTrue(push(primary: true).replacesStack)
        XCTAssertFalse(push(depth: 2, showsDefault: true, immediate: true).replacesStack)
    }

    func testReplacingTheStackSlidesOnlyWhenAScreenIsLeft() {
        XCTAssertEqual(push().style, .push)
        XCTAssertEqual(push(animated: false).style, .none)
        XCTAssertEqual(push(depth: 0).style, .none)
        XCTAssertEqual(push(depth: 2).style, .push)
        XCTAssertEqual(push(depth: 2, clears: true).style, .none)
        XCTAssertEqual(push(depth: 2, always: true, primary: true).style, .push)
        XCTAssertEqual(push(clears: true, immediate: true).style, .none)
        XCTAssertEqual(push(clears: true, immediate: true, main: false).style, .push)
        XCTAssertEqual(push(showsDefault: true).style, .push)
        XCTAssertEqual(push(clears: true, showsDefault: true, always: true).style, .none)
        XCTAssertEqual(push(clears: true, showsDefault: true, main: false).style, .push)
    }

    func testARequestedStyleWins() {
        XCTAssertEqual(push(.pop, animated: false).style, .pop)
        XCTAssertEqual(push(ViewControllerStyle.none).style, .none)
        XCTAssertTrue(push(ViewControllerStyle.none, clears: true).replacesStack)
    }

    private func transition(_ style: ViewControllerStyle, attached: Bool = true, swiping: Bool = false, leaves: Bool = false, keepLeft: CGFloat = 0) -> NavigationTransition {
        NavigationTransition(style, attached: attached, swiping: swiping, leavesStack: leaves, keepLeft: keepLeft)
    }

    func testAScreenWithoutAWindowChangesAtOnce() {
        XCTAssertEqual(transition(.push).style, .push)
        XCTAssertEqual(transition(.pop).style, .pop)
        XCTAssertTrue(transition(.pop).animated)
        XCTAssertEqual(transition(.push, attached: false).style, .none)
        XCTAssertFalse(transition(.push, attached: false).animated)
        XCTAssertFalse(transition(.none).animated)
    }

    func testALiveSwipeStopsForAPushAndAnImmediateChange() {
        XCTAssertFalse(transition(.push).abortsSwipe)
        XCTAssertTrue(transition(.push, swiping: true).abortsSwipe)
        XCTAssertFalse(transition(.pop, swiping: true).abortsSwipe)
        XCTAssertTrue(transition(.none).abortsSwipe)
        XCTAssertFalse(transition(.none, attached: false, swiping: true).abortsSwipe)
    }

    func testAScreenThatKeepsAColumnOrIsShownOnceLeavesTheStack() {
        XCTAssertFalse(transition(.push).removesPrevious)
        XCTAssertTrue(transition(.push, leaves: true).removesPrevious)
        XCTAssertTrue(transition(.none, attached: false, keepLeft: 1).removesPrevious)
    }

    func testAPreviousScreenStaysOnlyBesideTheNewOne() {
        XCTAssertEqual(NavigationDeparture(isInStack: false, animated: true, keepLeft: 300, previousKeepLeft: 0), .release)
        XCTAssertEqual(NavigationDeparture(isInStack: true, animated: true, keepLeft: 0, previousKeepLeft: 0), .detach)
        XCTAssertEqual(NavigationDeparture(isInStack: true, animated: false, keepLeft: 300, previousKeepLeft: 0), .detach)
        XCTAssertEqual(NavigationDeparture(isInStack: true, animated: true, keepLeft: 300, previousKeepLeft: 300), .detach)
        XCTAssertEqual(NavigationDeparture(isInStack: true, animated: true, keepLeft: 300, previousKeepLeft: 0), .stay)
    }

    func testTheShownScreenIsReleasedAfterItsReplacementIsDrawn() {
        XCTAssertEqual(NavigationRelease(isShown: false, replacedWith: .push), .now)
        XCTAssertEqual(NavigationRelease(isShown: false, replacedWith: ViewControllerStyle.none), .now)
        XCTAssertEqual(NavigationRelease(isShown: true, replacedWith: nil), .now)
        XCTAssertEqual(NavigationRelease(isShown: true, replacedWith: ViewControllerStyle.none), .afterCommit)
        XCTAssertEqual(NavigationRelease(isShown: true, replacedWith: .push), .afterTransition)
        XCTAssertEqual(NavigationRelease(isShown: true, replacedWith: .pop), .afterTransition)
    }

    private func target(_ action: NavigationTarget.Action, _ index: Int? = nil, depth: Int = 3, locked: Bool = false, root: Bool = false) -> NavigationTarget {
        NavigationTarget(action, index: index, depth: depth, locked: locked, showsRoot: root)
    }

    func testReturningToAScreenOfTheStack() {
        XCTAssertEqual(target(.index, 1), .screen(1))
        XCTAssertEqual(target(.index, 0), .screen(0))
        XCTAssertEqual(target(.index, 3), .stay)
        XCTAssertEqual(target(.index), .stay)
        XCTAssertEqual(target(.index, -1), .root)
        XCTAssertEqual(target(.index, -1, root: true), .stay)
        XCTAssertEqual(target(.index, 0, depth: 1), .stay)
        XCTAssertEqual(target(.empty), .root)
        XCTAssertEqual(target(.empty, depth: 1, locked: true), .root)
        XCTAssertEqual(target(.empty, root: true), .stay)
        XCTAssertEqual(target(.close, root: true), .root)
        XCTAssertEqual(target(.close, locked: true), .stay)
        XCTAssertEqual(target(.close, depth: 1), .stay)
    }

    func testRemovingOneScreen() {
        XCTAssertEqual(NavigationRemoval(index: nil, depth: 3, isRoot: false, opensNext: true), .ignore)
        XCTAssertEqual(NavigationRemoval(index: 0, depth: 3, isRoot: true, opensNext: true), .ignore)
        XCTAssertEqual(NavigationRemoval(index: 2, depth: 3, isRoot: false, opensNext: true), .remove(showsPrevious: true))
        XCTAssertEqual(NavigationRemoval(index: 2, depth: 3, isRoot: false, opensNext: false), .remove(showsPrevious: false))
        XCTAssertEqual(NavigationRemoval(index: 1, depth: 3, isRoot: false, opensNext: true), .remove(showsPrevious: false))
        XCTAssertEqual(NavigationRemoval(index: 0, depth: 1, isRoot: false, opensNext: true), .returnToRoot)
        XCTAssertEqual(NavigationRemoval(index: 0, depth: 1, isRoot: false, opensNext: false), .remove(showsPrevious: false))
        XCTAssertEqual(NavigationRemoval.kept(through: 2), 3)
        XCTAssertEqual(NavigationRemoval.kept(through: nil), 1)
    }

    func testBackSlidesUnlessItReachesTheEmptyScreen() {
        XCTAssertEqual(ContainerLayout.back(.pop, animated: true), .pop)
        XCTAssertEqual(ContainerLayout.back(.pop, animated: false), .none)
        XCTAssertEqual(ContainerLayout.back(.pop, animated: true, empty: true), .none)
        XCTAssertEqual(ContainerLayout.back(.push, animated: false, empty: true, forced: true), .push)
        XCTAssertEqual(ContainerLayout.back(.pop, animated: false, always: true), .pop)
    }

    private final class Stage: NavigationSwipeStage {
        var pageIsMoving = false
        var isCovered = false
        var pointerIsClaimed = false
        var canGoBack = true
        var hasOpenSwipe = false
        var log: [String] = []
        var onUnlock: () -> Void = {}

        func announce(_ swipe: LoomSwipeTracker) { log.append("announce \(swipe.phase) \(Int(swipe.distance))") }
        func begin() { log.append("begin") }
        func track(_ distance: CGFloat) -> CGFloat { log.append("track \(Int(distance))"); return distance / 2 }
        func unlock() { log.append("unlock"); onUnlock() }
        func goBack() { log.append("back") }
        func abort() { log.append("abort") }
        func settle(animated: Bool) { log.append("settle \(animated)") }
    }

    private func dragged(_ distance: CGFloat) -> LoomSwipeTracker {
        var swipe = LoomSwipeTracker(fingerDelta: 5, at: 0)
        swipe.track(fingerDelta: 0, at: 0.01)
        swipe.track(fingerDelta: distance, at: 0.02)
        return swipe
    }

    func testASwipeStartsOnlyOnAnIdleUncoveredPage() {
        for block in [\Stage.pageIsMoving, \Stage.isCovered, \Stage.pointerIsClaimed] {
            let stage = Stage()
            stage[keyPath: block] = true
            var swipe = LoomSwipeTracker(fingerDelta: 5, at: 0)
            XCTAssertFalse(swipe.navigate(stage, animated: true))
            XCTAssertEqual(stage.log, [])
        }
        let stage = Stage()
        var forward = LoomSwipeTracker(fingerDelta: -5, at: 0)
        XCTAssertFalse(forward.navigate(stage, animated: true))
        XCTAssertEqual(stage.log, [])
        var swipe = LoomSwipeTracker(fingerDelta: 5, at: 0)
        XCTAssertTrue(swipe.navigate(stage, animated: true))
        XCTAssertEqual(stage.log, ["announce began 0", "begin"])
        stage.log = []
        stage.canGoBack = false
        XCTAssertFalse(swipe.navigate(stage, animated: true))
        XCTAssertEqual(stage.log, ["announce began 0"])
    }

    func testAMovingSwipeStopsWhereThePageStops() {
        let stage = Stage()
        stage.isCovered = true
        stage.pageIsMoving = true
        var swipe = dragged(80)
        XCTAssertFalse(swipe.navigate(stage, animated: true))
        XCTAssertEqual(stage.log, ["announce changed 80", "track 80"])
        XCTAssertEqual(swipe.distance, 40)
    }

    func testACompletedSwipeGoesBackUnlessSomethingCoversThePage() {
        let stage = Stage()
        var swipe = dragged(300).ending(width: 800, at: 1, cancelled: false, flings: false)
        XCTAssertFalse(swipe.navigate(stage, animated: true))
        XCTAssertEqual(stage.log, ["announce committed 300", "unlock", "back"])
        stage.log = []
        stage.hasOpenSwipe = true
        stage.onUnlock = { stage.isCovered = true }
        XCTAssertFalse(swipe.navigate(stage, animated: true))
        XCTAssertEqual(stage.log, ["announce committed 300", "unlock", "abort"])
    }

    func testACancelledSwipeReturns() {
        let stage = Stage()
        var swipe = dragged(30).ending(width: 800, at: 1, cancelled: false, flings: false)
        XCTAssertFalse(swipe.navigate(stage, animated: false))
        XCTAssertEqual(stage.log, ["announce cancelled 30", "settle false"])
    }

    func testKeysOfAMainAndAnEmbeddedStack() {
        XCTAssertEqual(NavigationKey.commandBack.rawValue, 33)
        XCTAssertEqual(NavigationKey.plain(inMainStack: true).map(\.rawValue), [53, 36, 123, 124])
        XCTAssertEqual(NavigationKey.plain(inMainStack: false).map(\.rawValue), [53])
        XCTAssertEqual(NavigationKey.escape.priority(inMainStack: true, own: .low), .medium)
        XCTAssertEqual(NavigationKey.escape.priority(inMainStack: false, own: .low), .low)
        XCTAssertEqual(NavigationKey.submit.priority(inMainStack: true, own: .low), .low)
        XCTAssertLessThan(HandlerPriority.low, .medium)
    }

    func testABackKeyGoesBackWhenTheScreenRejectsIt() {
        func press(locked: Bool = false, covered: Bool = false, depth: Int = 2, _ answer: KeyHandlerResult) -> (KeyHandlerResult, String) {
            var log = ""
            let result = NavigationKeyRoute(locked: locked, covered: covered, depth: depth).back({ log += "screen "; return answer }, goBack: { log += "back" })
            return (result, log)
        }
        XCTAssertTrue(press(.rejected) == (.invoked, "screen back"))
        XCTAssertTrue(press(depth: 1, .rejected) == (.rejected, "screen back"))
        XCTAssertTrue(press(.invoked) == (.invoked, "screen "))
        XCTAssertTrue(press(.invokeNext) == (.invokeNext, "screen "))
        XCTAssertTrue(press(locked: true, covered: true, .rejected) == (.invoked, ""))
        XCTAssertTrue(press(covered: true, .rejected) == (.invokeNext, ""))
    }

    func testTheNextKeyAndEmbeddedStacks() {
        XCTAssertEqual(NavigationKeyRoute(locked: false, covered: false, depth: 1).next { .rejected }, .rejected)
        XCTAssertEqual(NavigationKeyRoute(locked: true, covered: false, depth: 1).next { .rejected }, .invoked)
        XCTAssertEqual(NavigationKeyRoute(locked: false, covered: true, depth: 1).next { .rejected }, .invokeNext)
        var steps = 0
        XCTAssertEqual(NavigationKeyRoute.embedded(.rejected, depth: 2) { steps += 1 }, .invoked)
        XCTAssertEqual(steps, 1)
        XCTAssertEqual(NavigationKeyRoute.embedded(.rejected, depth: 1) { steps += 1 }, .rejected)
        XCTAssertEqual(NavigationKeyRoute.embedded(.invokeNext, depth: 2) { steps += 1 }, .invokeNext)
        XCTAssertEqual(steps, 1)
    }
}
