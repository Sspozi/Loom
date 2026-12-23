import LoomCore
@testable import LoomUI
import XCTest

final class NavigationPagesTests: XCTestCase {
    private let stage = NavigationStageMetrics(size: CGSize(width: 900, height: 600), hostWidth: 1000, headerInset: 40, headerOverflow: 6)
    private let page = NavigationPageTraits(left: 10, top: 8, right: 12, bottom: 14, keepLeft: 300, barHeight: 50)

    func testEachModePlacesThePage() {
        func rect(_ mode: NavigationPageMode, top: CGFloat = 5, full: Bool = false) -> CGRect {
            NavigationPageFrame(mode, stage: stage, page: page, top: top, fullSlide: full).rect
        }
        XCTAssertEqual(rect(.load), CGRect(x: 10, y: 48, width: 878, height: 538))
        XCTAssertEqual(rect(.update), CGRect(x: 10, y: 53, width: 878, height: 533))
        XCTAssertEqual(rect(.resize), CGRect(x: 310, y: 53, width: 578, height: 538))
        XCTAssertEqual(rect(.show), CGRect(x: 310, y: 53, width: 578, height: 533))
        XCTAssertEqual(rect(.swipe), CGRect(x: 10, y: 48, width: 878, height: 538))
        XCTAssertEqual(rect(.swipe, full: true), CGRect(x: -990, y: 48, width: 878, height: 538))
        XCTAssertEqual(rect(.tied), CGRect(x: 0, y: 90, width: 900, height: 510))
        XCTAssertEqual(NavigationPageFrame(.show, stage: stage, page: page).keep, 300)
        XCTAssertEqual(NavigationPageFrame(.update, stage: stage, page: page).keep, 0)
    }

    func testAPageCanReachBehindTheHeadersOrTakeTheirOverflow() {
        var page = self.page
        XCTAssertEqual(NavigationPageFrame(.load, stage: stage, page: page).offset, 6)
        page.absorbsHeaderOverflow = true
        let absorbing = NavigationPageFrame(.load, stage: stage, page: page)
        XCTAssertEqual(absorbing.rect.minY, 54)
        XCTAssertEqual(absorbing.offset, 0)
        page.extendsBehindHeaders = true
        let behind = NavigationPageFrame(.load, stage: stage, page: page)
        XCTAssertEqual(behind.rect.minY, 8)
        XCTAssertEqual(behind.offset, 46)
    }

    func testAShownPageKeepsItsPlaceAndANewOneIsMirrored() {
        let frame = NavigationPageFrame(.update, stage: stage, page: page)
        let current = CGRect(x: 77, y: 1, width: 333, height: 2)
        XCTAssertEqual(frame.placed(over: current) { _ in XCTFail(); return 0 }, CGRect(x: 77, y: 48, width: 333, height: 538))
        XCTAssertEqual(frame.placed(over: nil) { 900 - $0.minX - $0.width }, CGRect(x: 12, y: 48, width: 878, height: 538))
        XCTAssertEqual(NavigationPageFrame.initial(in: CGRect(x: 1, y: 2, width: 100, height: 30), left: 10, top: 20), CGRect(x: 11, y: 22, width: 80, height: 0))
    }

    private func columns(width: CGFloat = 900, keepLeft: CGFloat = 300, rightToLeft: Bool = false, reserved: CGFloat? = nil, hosted: CGFloat? = nil) -> NavigationColumns {
        NavigationColumns(width: width, leading: 20, trailing: 30, keepLeft: keepLeft, rightToLeft: rightToLeft, reserved: reserved, hosted: hosted)
    }

    func testColumnsBesideAPageAndItsHeaders() {
        let plain = columns()
        XCTAssertEqual(plain.leading.asDouble, 20)
        XCTAssertEqual(plain.trailing.asDouble, 30)
        XCTAssertEqual(plain.enteringHeader(height: 44), CGRect(x: 320, y: -44, width: 550, height: 44))
        XCTAssertEqual(columns(width: 300).enteringHeader(height: 44), CGRect(x: 20, y: -44, width: 250, height: 44))
        XCTAssertEqual(columns(rightToLeft: true).headerX, 20)
        XCTAssertEqual(columns(reserved: 100, hosted: 100).trailing.asDouble, 100)
        XCTAssertEqual(columns(hosted: 100).trailing.asDouble, 0)
        XCTAssertEqual(columns(rightToLeft: true, hosted: 100).leading.asDouble, 0)
        XCTAssertEqual(columns(rightToLeft: true, hosted: 40).leading.asDouble, 10)
        XCTAssertEqual(columns(rightToLeft: true, reserved: 100, hosted: 100).leading.asDouble, 20)
    }

    func testABarFloatsOverTheBodyOrPushesItDown() {
        var traits = page
        let rect = CGRect(x: 10, y: 53, width: 600, height: 533)
        let floating = NavigationPageLayout(page: rect, offset: 6, traits: traits, columns: columns())
        XCTAssertEqual(floating.owner, CGRect(x: 20, y: 0, width: 550, height: 533))
        XCTAssertEqual(floating.backdrop, CGRect(x: 0, y: -53, width: 600, height: 586))
        XCTAssertEqual(floating.trailing, CGRect(x: 0, y: -53, width: 600, height: 586))
        XCTAssertEqual(floating.surface, CGRect(x: 0, y: 0, width: 600, height: 56))
        XCTAssertTrue(floating.showsBar)
        XCTAssertEqual(floating.chrome["blur"], .bool(true))
        XCTAssertEqual(floating.chrome["inset"]?.asDouble, 50)
        XCTAssertEqual(floating.chrome["barX"]?.asDouble, 20)
        XCTAssertEqual(floating.chrome["barY"]?.asDouble, 6)
        XCTAssertEqual(floating.chrome["barW"]?.asDouble, 550)
        XCTAssertEqual(floating.chrome["barH"]?.asDouble, 50)
        traits.barIsReal = true
        let real = NavigationPageLayout(page: rect, offset: 6, traits: traits, columns: columns())
        XCTAssertEqual(real.owner, CGRect(x: 20, y: 56, width: 550, height: 477))
        XCTAssertEqual(real.chrome["blur"], .bool(false))
        XCTAssertEqual(real.chrome["inset"]?.asDouble, 56)
        traits.barHeight = 0
        XCTAssertFalse(NavigationPageLayout(page: rect, offset: 0, traits: traits, columns: columns()).showsBar)
    }

    private final class Surface {}

    func testHeadersKeepTheirOrderAndReserveTheirHeight() {
        var headers = NavigationHeaders<Surface>()
        let call = Surface(), audio = Surface(), extra = Surface()
        XCTAssertEqual(headers.inset, 0)
        _ = headers.show(extra, in: .additional, height: 7, realHeight: 7)
        _ = headers.show(audio, in: .audio, height: 30, realHeight: 34)
        _ = headers.show(call, in: .call, height: 20, realHeight: 26)
        XCTAssertEqual(headers.ordered.map { ObjectIdentifier($0.surface) }, [call, audio, extra].map(ObjectIdentifier.init))
        XCTAssertEqual(headers.ordered.map(\.realHeight), [26, 34, 7])
        XCTAssertEqual(headers.inset, 57)
        XCTAssertEqual(headers.mainPage(in: CGSize(width: 500, height: 400), leading: 60, trailing: 40), CGRect(x: 0, y: 50, width: 400, height: 350))
        XCTAssertTrue(headers.hide(.audio)?.surface === audio)
        XCTAssertFalse(headers.contains(.audio))
        XCTAssertNil(headers.hide(.audio))
        XCTAssertEqual(headers.inset, 27)
    }

    func testAHeaderEntersResizesOrStays() {
        var headers = NavigationHeaders<Surface>()
        let first = Surface(), second = Surface()
        guard case .entered(replacing: .none) = headers.show(first, in: .call, height: 20, realHeight: 26) else { return XCTFail() }
        guard case .unchanged = headers.show(first, in: .call, height: 20, realHeight: 26) else { return XCTFail() }
        XCTAssertEqual(headers.inset, 20)
        guard case .resized = headers.show(first, in: .call, height: 22, realHeight: 26) else { return XCTFail() }
        XCTAssertEqual(headers.inset, 22)
        guard case .resized = headers.show(first, in: .call, height: 24, realHeight: 30) else { return XCTFail() }
        XCTAssertEqual(headers.inset, 24)
        guard case let .entered(replacing: previous?) = headers.show(second, in: .call, height: 24, realHeight: 30) else { return XCTFail() }
        XCTAssertTrue(previous.surface === first)
        XCTAssertEqual(previous.realHeight, 30)
        XCTAssertTrue(headers.ordered.first?.surface === second)
    }

    func testTheBarContent() {
        let full = NavigationBarPlan.content(back: true, kind: "close", label: "Close", hostsCenter: false, title: "Profile", status: nil, actions: nil)
        XCTAssertEqual(full, .record(["back": .record(["kind": .string("close"), "label": .string("Close")]), "title": .string("Profile"), "status": .string("")]))
        let hosted = NavigationBarPlan.content(back: false, kind: "back", label: "", hostsCenter: true, title: "Profile", status: "online", actions: [])
        XCTAssertEqual(hosted, .record(["actions": .list([])]))
    }

    func testANewSlotGetsAnUnusedRevision() {
        XCTAssertTrue(NavigationBarPlan.revisions(center: nil, trailing: nil, hasCenter: true, hasTrailing: false) == (1, 0))
        XCTAssertTrue(NavigationBarPlan.revisions(center: .int(1), trailing: .int(4), hasCenter: true, hasTrailing: true) == (5, 5))
        XCTAssertTrue(NavigationBarPlan.revisions(center: .int(6), trailing: .int(4), hasCenter: false, hasTrailing: true) == (0, 7))
    }

    func testTheFirstVisibleActionBoundsTheTitle() {
        func action(_ id: String, hidden: Bool = false) -> Value { .record(["id": .string(id), "hidden": .bool(hidden)]) }
        let frames = ["navigation.action.a": CGRect(x: 50, y: 0, width: 10, height: 10), "navigation.action.b": CGRect(x: 40, y: 0, width: 10, height: 10),
                      "navigation.action.c": CGRect(x: 10, y: 0, width: 0, height: 10), "navigation.action.d": CGRect(x: 5, y: 0, width: 10, height: 10)]
        let bar: Value = .record(["actions": .list([action("a"), action("b"), action("c"), action("d", hidden: true), action("missing")])])
        XCTAssertEqual(NavigationBarPlan.actionsLeadingEdge(bar) { frames[$0] }, 40)
        XCTAssertNil(NavigationBarPlan.actionsLeadingEdge(.record(["actions": .list([action("c")])])) { frames[$0] })
        XCTAssertNil(NavigationBarPlan.actionsLeadingEdge(.null) { frames[$0] })
    }

    func testTheBackLabelNamesOnlyARealTitle() {
        XCTAssertEqual(NavigationBarPlan.backTitle(" Settings\n", identity: "SettingsController"), "Settings")
        XCTAssertNil(NavigationBarPlan.backTitle(" \n", identity: "SettingsController"))
        XCTAssertNil(NavigationBarPlan.backTitle("SettingsController", identity: "SettingsController"))
        XCTAssertNil(NavigationBarPlan.backTitle("Settings.Title", identity: "SettingsController"))
    }

    func testTokensReplaceTheMetrics() {
        var installed: [String: Int]?
        let previous = ContainerLayout.onInstallTokens
        ContainerLayout.onInstallTokens = { installed = $0 }
        defer {
            ContainerLayout.onInstallTokens = previous
            ContainerLayout.adopt([:])
        }
        XCTAssertEqual(ContainerLayout.metric("bar"), 64)
        ContainerLayout.adopt(["navigationBarHeight": 70, "navigationDuration": 250])
        XCTAssertEqual(ContainerLayout.metric("bar"), 70)
        XCTAssertEqual(ContainerLayout.metric("motion"), 0.25)
        XCTAssertEqual(installed, ["navigationBarHeight": 70, "navigationDuration": 250])
        XCTAssertEqual(ContainerLayout.motionCurve("navigationCurve"), .spring)
        XCTAssertEqual(ContainerLayout.motionCurve("headerCurve"), .easeOut)
        XCTAssertEqual(ContainerLayout.controller(CGRect(x: 4, y: 8, width: 620, height: 440), bar: 64, leading: 200), CGRect(x: 4, y: 8, width: 420, height: 376))
    }
}
