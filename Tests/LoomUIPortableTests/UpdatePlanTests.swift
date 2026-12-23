import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import XCTest

final class UpdatePlanTests: XCTestCase {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { CGSize(width: 40, height: 16) }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    private var runtime: LoomRuntime!
    private let curve = LoomCurve(kind: .timing("easeIn"), duration: 0.3, delay: 0)

    private func update(_ source: String, _ name: String, _ value: Value) throws -> UpdateResult {
        runtime = LoomRuntime(document: try LoomCompiler.compile(source))
        _ = runtime.flush()
        LayoutEngine(measurer: Measurer()).layout(runtime.root, in: CGSize(width: 200, height: 200))
        settle(runtime.root)
        runtime.set(name, value)
        return runtime.flush()
    }

    private func settle(_ element: Element) {
        element.touched = false
        element.dirty = []
        element.children.forEach(settle)
    }

    private func change(_ result: UpdateResult = UpdateResult(), isForced: Bool = false, rowsChanged: Bool = false, fieldsChanged: Bool = false,
                        holdsStill: Bool = false, requested: Double? = nil) -> LoomUpdateChange {
        LoomUpdateChange(result, isForced: isForced, rowsChanged: rowsChanged, fieldsChanged: fieldsChanged, holdsStill: holdsStill, requested: requested, structuralDuration: 0.25)
    }

    private func drawing(isForced: Bool = false, isResized: Bool = false, insetsChanged: Bool = false, change: LoomUpdateChange? = nil,
                         needsLayout: Bool = false, removesRows: Bool = false, hasCurve: Bool = false) -> LoomUpdateDrawing {
        LoomUpdateDrawing(scope: LoomUpdateScope(isForced: isForced, isResized: isResized, insetsChanged: insetsChanged), change: change ?? self.change(),
                          needsLayout: needsLayout, removesRows: removesRows, hasCurve: hasCurve)
    }

    func testALaterUpdateJoinsTheHeldOne() throws {
        var held = try update("state label = \"a\"\nVStack { Text(label) Rect() }", "label", .string("bb"))
        let text = held.changed
        held.animation = 0.4
        held.animationCurve = curve
        var later = UpdateResult()
        later.removed = [runtime.root]
        later.animation = 0.2
        XCTAssertFalse(text.isEmpty)
        held.needsLayout = false
        held.merge(later)
        XCTAssertEqual(held.changed.map(ObjectIdentifier.init), text.map(ObjectIdentifier.init))
        XCTAssertEqual(held.removed.count, 1)
        XCTAssertEqual(held.animation, 0.4)
        XCTAssertEqual(held.animationCurve, curve)
        XCTAssertFalse(held.needsLayout)
        later.needsLayout = true
        later.animationCurve = LoomCurve(kind: .timing("linear"), duration: 1, delay: 0)
        held.merge(later)
        XCTAssertTrue(held.needsLayout)
        XCTAssertEqual(held.animationCurve, later.animationCurve)
        XCTAssertEqual(held.removed.count, 2)
    }

    func testAnUpdateIsEmptyOnlyWithoutAnyWork() {
        XCTAssertTrue(UpdateResult().isEmpty)
        var result = UpdateResult()
        result.animation = 1
        XCTAssertTrue(result.isEmpty)
        result.needsLayout = true
        XCTAssertFalse(result.isEmpty)
    }

    func testANewTextRepaintsATextAlone() throws {
        let document = "state label = \"a\"\nstate wide = false\nVStack { Text(label) Rect().frame(width: wide ? 20 : 10) }"
        var result = try update(document, "label", .string("bb"))
        XCTAssertTrue(result.repaintsText)
        result.removed = [runtime.root]
        XCTAssertFalse(result.repaintsText)
        XCTAssertFalse(try update(document, "wide", .bool(true)).repaintsText)
    }

    func testAnyReasonLaysOut() {
        var result = UpdateResult()
        XCTAssertFalse(LoomUpdateScope(isForced: false, isResized: false, insetsChanged: false).laysOut(result))
        XCTAssertTrue(LoomUpdateScope(isForced: true, isResized: false, insetsChanged: false).laysOut(result))
        XCTAssertTrue(LoomUpdateScope(isForced: false, isResized: true, insetsChanged: false).laysOut(result))
        XCTAssertTrue(LoomUpdateScope(isForced: false, isResized: false, insetsChanged: true).laysOut(result))
        result.needsLayout = true
        XCTAssertTrue(LoomUpdateScope(isForced: false, isResized: false, insetsChanged: false).laysOut(result))
        XCTAssertTrue(LoomUpdateScope(isForced: true, isResized: true, insetsChanged: false).onlyResizes)
        XCTAssertFalse(LoomUpdateScope(isForced: false, isResized: true, insetsChanged: true).onlyResizes)
    }

    func testRemovedRowsAndNewChildrenAreStructural() throws {
        XCTAssertFalse(change().isStructural)
        XCTAssertTrue(change(rowsChanged: true).isStructural)
        let shown = try update("state open = false\nVStack { Rect() if open { Rect() } }", "open", .bool(true))
        XCTAssertTrue(change(shown).isStructural)
        XCTAssertFalse(change(shown, isForced: true, rowsChanged: true, fieldsChanged: true).isStructural)
        XCTAssertFalse(change(shown, isForced: true, fieldsChanged: true).grows)
        XCTAssertFalse(change(try update("state wide = 1\nRect().frame(width: wide)", "wide", .int(2))).isStructural)
    }

    func testTheAskedDurationWinsThenTheOneOfTheUpdate() {
        var animated = UpdateResult()
        animated.animation = 0.4
        XCTAssertEqual(change(animated, rowsChanged: true, requested: 0.1).duration, 0.1)
        XCTAssertEqual(change(animated, rowsChanged: true, requested: 0).duration, 0)
        XCTAssertEqual(change(animated, rowsChanged: true).duration, 0.4)
        XCTAssertEqual(change(rowsChanged: true).duration, 0.25)
        XCTAssertEqual(change(fieldsChanged: true).duration, 0.25)
        XCTAssertEqual(change().duration, 0)
        XCTAssertEqual(change(animated, rowsChanged: true, holdsStill: true, requested: 0.1).duration, 0)
    }

    func testOnlyAMotionSkipsTheTree() {
        XCTAssertFalse(drawing().walksTree(textsPlaced: false))
        XCTAssertFalse(drawing(needsLayout: true).walksTree(textsPlaced: true))
        XCTAssertTrue(drawing(needsLayout: true).walksTree(textsPlaced: false))
        XCTAssertTrue(drawing(isForced: true).walksTree(textsPlaced: true))
        XCTAssertTrue(drawing(isResized: true).walksTree(textsPlaced: true))
        XCTAssertTrue(drawing(insetsChanged: true).walksTree(textsPlaced: true))
        XCTAssertTrue(drawing(removesRows: true).walksTree(textsPlaced: true))
        XCTAssertTrue(drawing(hasCurve: true).walksTree(textsPlaced: true))
        XCTAssertTrue(drawing(change: change(rowsChanged: true, holdsStill: true)).walksTree(textsPlaced: true))
        XCTAssertTrue(drawing(change: change(fieldsChanged: true, holdsStill: true)).walksTree(textsPlaced: true))
        XCTAssertTrue(drawing(change: change(requested: 0.1)).walksTree(textsPlaced: true))
    }

    func testTheReasonsKeepTheirOrder() {
        XCTAssertEqual(drawing().reasons(changesElements: false), [])
        XCTAssertEqual(drawing().reasons(changesElements: true).map(\.rawValue), ["element changes"])
        let all = drawing(isForced: true, insetsChanged: true, change: change(requested: 0.1), needsLayout: true, removesRows: true)
        XCTAssertEqual(all.reasons(changesElements: true).map(\.rawValue), ["initial or forced", "viewport", "layout invalidation", "structure", "animation", "element changes"])
    }
}
