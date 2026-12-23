import LoomCore
@testable import LoomUI
import XCTest

final class AccessibilityActionsTests: XCTestCase {
    private func host(_ view: String) throws -> AccessibilityHostStub {
        try AccessibilityHostStub("VStack { \(view).id(\"view\") }")
    }

    func testNamedActionsKeepTheirIndexAndLeaveOutEmptyNames() throws {
        let host = try host("Rect().accessibilityAction([on ? \"\" : \"Install\", name]) { chosen = \"\\(action)\" }.disabled(pick == 2).hidden(pick == 3)")
        let view = try host.element(), named = LoomNamedAction.offered(by: view)
        XCTAssertEqual(named.map(\.name), ["Ann"])
        let ann = try XCTUnwrap(named.first)
        XCTAssertEqual(ann.index, 1)
        XCTAssertTrue(ann.isOffered(by: view))
        XCTAssertFalse(LoomNamedAction(name: "Ann", index: 0, action: ann.action).isOffered(by: view))
        XCTAssertFalse(LoomNamedAction(name: "Ann", index: 2, action: ann.action).isOffered(by: view))
        XCTAssertFalse(LoomNamedAction(name: "Ann", index: 1, action: ann.action + 1).isOffered(by: view))
        host.change("on", .bool(false))
        XCTAssertEqual(LoomNamedAction.offered(by: view).map(\.name), ["Install", "Ann"])
        XCTAssertTrue(ann.isOffered(by: view))
        host.change("pick", .int(2))
        XCTAssertEqual(LoomNamedAction.offered(by: view), [])
        XCTAssertFalse(ann.isOffered(by: view))
        host.change("pick", .int(3))
        XCTAssertFalse(ann.isOffered(by: view))
        host.change("pick", .int(1))
        host.change("name", .string("Bob"))
        XCTAssertFalse(ann.isOffered(by: view))
    }

    func testASingleNameIsOneAction() throws {
        let host = try host("Rect().accessibilityAction(\"Reset\") { on = false }"), view = try host.element()
        let reset = try XCTUnwrap(LoomNamedAction.offered(by: view).first)
        XCTAssertEqual(reset, LoomNamedAction(name: "Reset", index: 0, action: try XCTUnwrap(view.style.onAccessibilityAction)))
        XCTAssertTrue(reset.isOffered(by: view))
        XCTAssertEqual(LoomNamedAction.offered(by: try self.host("Rect()").element()), [])
        XCTAssertEqual(LoomNamedAction.offered(by: try self.host("Rect().accessibilityAction(\"\") { on = false }").element()), [])
    }

    func testARowOffersItsSwipesToTheViewsInside() throws {
        let host = try AccessibilityHostStub("""
        HStack {
            VStack { Text("Anna").accessibilityAction("Mute") { on = false }.id("title") }
        }.reveal(leading: [["id": "pin", "title": on ? "Pin" : ""]], trailing: [["id": "mute", "title": "Mute"], ["id": "delete", "title": "Delete"]]) { chosen = action }
            .disabled(pick == 2).id("row")
        """)
        let row = try host.element("row"), title = try host.element("title")
        let inside = try XCTUnwrap(LoomSwipeAction.offered(to: title)), own = try XCTUnwrap(LoomSwipeAction.offered(to: row))
        XCTAssertTrue(inside.row === row && own.row === row)
        XCTAssertEqual(inside.options.map(\.title), ["Pin", "Delete"])
        XCTAssertEqual(own.options.map(\.title), ["Pin", "Mute", "Delete"])
        XCTAssertEqual(LoomSwipeAction.action(for: "mute", of: row), try XCTUnwrap(row.style.onReveal))
        XCTAssertNil(LoomSwipeAction.action(for: "archive", of: row))
        host.change("on", .bool(false))
        XCTAssertEqual(LoomSwipeAction.offered(to: row)?.options.map(\.title), ["Mute", "Delete"])
        host.change("pick", .int(2))
        XCTAssertNil(LoomSwipeAction.offered(to: title))
        XCTAssertNil(LoomSwipeAction.action(for: "mute", of: row))
    }

    func testOnlySwipesWithButtonsAreOffered() throws {
        XCTAssertNil(LoomSwipeAction.offered(to: try host("Rect()").element()))
        let dragged = try host("Rect().reveal(trailing: [[\"id\": \"delete\", \"title\": \"Delete\"]], drag: true) { chosen = action }").element()
        XCTAssertEqual(LoomSwipeAction.offered(to: dragged)?.options, [])
        XCTAssertNil(LoomSwipeAction.action(for: "delete", of: dragged))
    }

    func testAChartPreviewStepsByPeriodsOrPages() throws {
        let host = try host("ChartPreview(type: .line, series: []).disabled(!on)"), view = try host.element()
        let periods: [LoomChartStep] = [.period(.shorter), .period(.longer), .period(.whole)]
        XCTAssertEqual(host.chartSteps(for: view).map(\.step), periods)
        host.shown = .chartPreview(0...0.5, zoomed: false)
        XCTAssertEqual(host.chartSteps(for: view).map(\.step), periods)
        XCTAssertEqual(host.chartSteps(for: view).map(\.name), ["Shorter Period", "Longer Period", "Reset Range"])
        host.shown = .chartPreview(0...0.5, zoomed: true)
        XCTAssertEqual(host.chartSteps(for: view).map(\.step), [.page(-1), .page(1)])
        XCTAssertEqual(host.chartSteps(for: view).map(\.name), ["Previous", "Next"])
        host.runtime.environment = DefaultEnvironment(strings: ["VoiceOver.Common.Next": "Weiter"])
        XCTAssertEqual(host.chartSteps(for: view).map(\.name), ["Previous", "Weiter"])
        host.change("on", .bool(false))
        XCTAssertTrue(host.chartSteps(for: view).isEmpty)
    }

    func testAChartLegendTogglesItsSeries() throws {
        let host = try host("ChartLegend(series: [])"), view = try host.element()
        XCTAssertTrue(host.chartSteps(for: view).isEmpty)
        host.shown = .chartLegend(["Joined", "Left"].map { ChartSeries(id: $0, name: $0, color: nil, darkColor: nil, values: []) }, visible: [false, true])
        XCTAssertEqual(host.chartSteps(for: view).map(\.name), ["Joined", "Left"])
        XCTAssertEqual(host.chartSteps(for: view).map(\.step), [.series(0), .series(1)])
        XCTAssertTrue(host.chartSteps(for: try self.host("Chart(type: .line, series: [])").element()).isEmpty)
    }

    func testOnlySlidersThatWriteTheirValueAreAdjusted() throws {
        for (view, adjusts) in [
            ("Slider(v)", false), ("Slider(value: $v)", true), ("Slider(v).onChange { v = newValue }", true), ("Slider(value: $v).disabled(true)", false),
            ("Slider(value: $v).onTap { }.disabled(true)", false),
            ("StepSlider(value: pick, steps: [\"S\", \"M\"])", false), ("StepSlider(value: pick, steps: [\"S\", \"M\"]).onChange { pick = newValue }", true),
            ("Rect()", false), ("Toggle($on)", false), ("Rect().accessibilityAdjustable(increment: { v = 1 }, decrement: { v = 0 })", true),
            ("Rect().accessibilityAdjustable(increment: { v = 1 }, decrement: { v = 0 }).disabled(true)", false),
        ] {
            let host = try host(view)
            XCTAssertEqual(host.takesAccessibilityAdjust(try host.element()), adjusts, view)
        }
    }

    func testAPressIsTakenByControlsLinksAndPressActions() throws {
        for (view, trusted, others) in [
            ("Rect()", false, false), ("Rect().onTap { }", true, true), ("Button(\"Go\") { }.disabled(true)", false, false),
            ("Text(\"[Terms](terms)\").markdown()", true, true), ("Text(\"Read [Terms](terms)\").markdown()", false, false),
            ("Text(\"[Terms](terms)\").markdown().disabled(true)", false, false),
            ("Rect().onAccessibilityPress { }", true, false), ("Rect().onAccessibilityPress { }.disabled(true)", false, false),
            ("Rect().onTap { }.onAccessibilityPress { }.disabled(true)", false, true),
        ] {
            let host = try host(view)
            XCTAssertEqual(host.takesAccessibilityPress(try host.element()), trusted, view)
            host.trust = .user
            XCTAssertEqual(host.takesAccessibilityPress(try host.element()), others, view)
        }
    }
}
