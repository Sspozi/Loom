import LoomCompiler
import LoomCore
import LoomCoreAnimation
import XCTest

final class ContentTransitionTests: XCTestCase {
    private func text(_ name: String, _ old: String = "3", _ new: String = "12", reduced: Bool = false) -> LoomContentTransition? {
        LoomContentTransition.text(name, from: old, to: new, reducesMotion: reduced)
    }

    func testTextKindsUseTheRendererDirectionsAndDurations() throws {
        for name in ["fade", "textMorph", "fadeWithDefaultTiming", "numeric"] {
            let fade = try XCTUnwrap(text(name))
            XCTAssertEqual(fade.entersFrom, 0, name)
            XCTAssertEqual(fade.timing.duration, 0.22, name)
        }
        XCTAssertEqual(text("push")?.entersFrom, -1)
        XCTAssertEqual(text("pushUp")?.entersFrom, 1)
        XCTAssertEqual(text("pushNumeric")?.entersFrom, -1)
        XCTAssertEqual(text("pushNumeric")?.timing.duration, 0.2)
        XCTAssertEqual(text("pushNumeric", "1,000", "999")?.entersFrom, 1)
        XCTAssertEqual(text("pushNumeric", "-3", "\u{2212}4")?.entersFrom, 1)
        XCTAssertNil(text("pushNumeric", "one", "two"))
        XCTAssertNil(text("pushNumeric", "05", "5"))
        XCTAssertNil(text(""))
        XCTAssertNil(text("push", "same", "same"))
    }

    func testPushNumericReadsTheSignBehindADirectionMark() {
        for mark in ["\u{200E}", "\u{200F}", "\u{061C}"] {
            XCTAssertEqual(text("pushNumeric", "\(mark)-6", "\(mark)-5")?.entersFrom, -1, mark)
            XCTAssertEqual(text("pushNumeric", "\(mark)-5", "\(mark)-6")?.entersFrom, 1, mark)
            XCTAssertEqual(text("pushNumeric", "\(mark)\u{2212}\u{6F5}", "\u{6F1}")?.entersFrom, -1, mark)
            XCTAssertEqual(text("pushNumeric", "\(mark)-3", "3")?.entersFrom, -1, mark)
            XCTAssertEqual(text("pushNumeric", "3", "\(mark)-3")?.entersFrom, 1, mark)
            XCTAssertEqual(text("pushNumeric", "\(mark)5", "\(mark)6")?.entersFrom, -1, mark)
        }
    }

    func testReducedMotionKeepsOnlyFades() {
        for name in ["push", "pushDown", "pushUp", "fade", "textMorph"] { XCTAssertEqual(text(name, reduced: true)?.entersFrom, 0, name) }
        XCTAssertNil(text("pushNumeric", reduced: true))
        XCTAssertNil(text("stream", reduced: true))
    }

    func testImagesFadeByTheirSource() throws {
        func image(_ old: LoomContentTransition.Picture, _ new: LoomContentTransition.Picture, hosted: Bool = false, seconds: Double = 0.3) -> LoomContentTransition? {
            LoomContentTransition.image(seconds, from: old, to: new, hosted: hosted)
        }
        XCTAssertEqual(image(.plain, .plain)?.timing, LoomAnimationTiming(kind: .timing("linear"), duration: 0.3, delay: 0))
        XCTAssertEqual(image(.none, .plain)?.timing.kind, .timing("easeOut"))
        XCTAssertNotNil(image(.plain, .none))
        XCTAssertNil(image(.hosted, .hosted))
        XCTAssertNotNil(image(.hosted, .hosted, hosted: true))
        XCTAssertNil(image(.none, .hosted, hosted: true))
        XCTAssertNil(image(.plain, .plain, seconds: 0))
    }

    func testAnInterruptedSwapContinuesFromWhatIsShown() throws {
        let push = try XCTUnwrap(text("push"))
        var swap = LoomContentSwap<String>()
        XCTAssertFalse(swap.isRunning(at: 5))
        XCTAssertEqual(swap.entering(at: 5), .rest)
        swap.replace("a", with: push, at: 5)
        XCTAssertEqual(swap.entering(at: 5), LoomContentPose(offset: -1, opacity: 0))
        XCTAssertEqual(swap.leaving(at: 5).map(\.pose), [.rest])
        let entering = swap.entering(at: 5.1), leaving = swap.leaving(at: 5.1)
        XCTAssertEqual(entering.opacity + leaving[0].pose.opacity, 1, accuracy: 1e-9)
        swap.replace("b", with: push, at: 5.1)
        let shown = swap.leaving(at: 5.1)
        XCTAssertEqual(shown.map(\.content), ["a", "b"])
        XCTAssertEqual(shown.map(\.pose), [leaving[0].pose, entering])
        XCTAssertEqual(swap.entering(at: 5.1).opacity, 0)
        XCTAssertTrue(swap.isRunning(at: 5.31))
        XCTAssertFalse(swap.isRunning(at: 5.33))
        XCTAssertTrue(swap.leaving(at: 5.33).isEmpty)
        XCTAssertEqual(swap.entering(at: 5.33), .rest)
    }

    func testConstantChangesKeepABoundedNumberOfLayers() throws {
        let fade = try XCTUnwrap(text("fade"))
        var swap = LoomContentSwap<Int>()
        for i in 0..<200 { swap.replace(i, with: fade, at: Double(i) / 120) }
        XCTAssertLessThanOrEqual(swap.leaving(at: 199.0 / 120).count, LoomContentSwap<Int>.maxLeaving)
    }

    func testLeavingTextStaysInPlaceUnlessItsRowMoved() {
        let old = CGRect(x: 40, y: 10, width: 20, height: 16)
        XCTAssertEqual(LoomContentTransition.origin(leaving: old, for: CGRect(x: 30, y: 10, width: 40, height: 16)), old.origin)
        XCTAssertEqual(LoomContentTransition.origin(leaving: old, for: CGRect(x: 40, y: 70, width: 20, height: 16)), CGPoint(x: 40, y: 70))
    }

    func testOnlyNodesThatDeclareATransitionAreFollowed() throws {
        XCTAssertEqual(try LoomCompiler.compile("VStack { Text(\"a\") Image(\"b\") }").contentTransitionNodes, [])
        let document = try LoomCompiler.compile("""
        state on = false
        VStack { Text("a") Text("b").contentTransition(on ? "fade" : "") Text("c").counter() Image("d").crossfade(on ? 0.2 : 0) }
        """)
        let found = document.contentTransitionNodes
        XCTAssertEqual(found.count, document.nodes.count)
        XCTAssertEqual(found.filter { $0 }.count, 3)
        XCTAssertEqual(zip(document.nodes, found).filter { $0.1 }.map { $0.0.kind }, [.text, .text, .image])
    }
}
