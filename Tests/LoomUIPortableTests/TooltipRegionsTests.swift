import LoomCompiler
import LoomCore
import LoomGeometry
@testable import LoomUI
import XCTest

final class TooltipRegionsTests: XCTestCase {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { .zero }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    private final class Host: LoomHitPoseHost {
        static var poses: [String: LoomTransform3D] = [:]
        static func localPose(_ e: Element) -> LoomTransform3D? { poses[e.style.id] }

        let session: LoomLayoutSession

        init(_ source: String) throws {
            session = LoomLayoutSession(document: try LoomCompiler.compile(source), measurer: Measurer())
            _ = session.layout(in: CGSize(width: 200, height: 200))
        }

        func element(_ id: String) throws -> Element {
            var match = session.runtime.root.style.id == id ? session.runtime.root : nil
            session.runtime.root.forEachDescendant { if $0.style.id == id { match = $0 } }
            return try XCTUnwrap(match)
        }

        func regions(clip: CGRect = CGRect(x: 0, y: 0, width: 200, height: 200)) throws -> [LoomTooltipRegion] {
            Self.tooltipRegions(under: session.runtime.root, clip: clip, nodes: try XCTUnwrap(session.runtime.document.tooltipNodes))
        }
    }

    private static func tip(_ id: String, _ rest: String = "") -> String {
        "Rect().frame(width: 40, height: 30).tooltip(\"\(id)\").id(\"\(id)\")\(rest)"
    }

    override func tearDown() {
        Host.poses = [:]
        super.tearDown()
    }

    func testHiddenAndClearViewsAndTheirChildrenHaveNone() throws {
        let host = try Host("""
        VStack(alignment: .leading, spacing: 0) {
            \(Self.tip("shown"))
            \(Self.tip("hidden", ".hidden(true)"))
            \(Self.tip("clear", ".opacity(0)"))
            VStack { \(Self.tip("inside")) }.opacity(0)
        }.frame(width: 200, height: 200, alignment: .topLeading).id("root")
        """)
        XCTAssertEqual(try host.regions().map(\.text), ["shown"])
        XCTAssertEqual(try host.regions().first?.rect.size, CGSize(width: 40, height: 30))
    }

    func testAScrolledViewMovesItsRegionsAndCutsThemAtItsEdge() throws {
        let host = try Host("""
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    \(Self.tip("first"))
                    \(Self.tip("second"))
                    \(Self.tip("third"))
                    \(Self.tip("fourth"))
                }
            }.frame(width: 200, height: 60).id("scroll")
        }.frame(width: 200, height: 200, alignment: .topLeading).id("root")
        """)
        let scroll = try host.element("scroll"), top = scroll.frame.minY
        XCTAssertEqual(try host.regions().map(\.text), ["first", "second"])
        scroll.scrollOffset.y = 40
        let regions = try host.regions()
        XCTAssertEqual(regions.map(\.text), ["second", "third", "fourth"])
        XCTAssertEqual(regions.map(\.rect.height), [20, 30, 10])
        XCTAssertEqual(regions.map { $0.rect.minY - top }, [0, 20, 50])
    }

    func testAViewShiftedOutOfAClippedBoxHasNoRegion() throws {
        func texts(clipped: Bool) throws -> [String] {
            let host = try Host("""
            ZStack(alignment: .topLeading) {
                ZStack(alignment: .topLeading) { \(Self.tip("moved")) }.frame(width: 50, height: 50)\(clipped ? ".clip()" : "").id("box")
            }.frame(width: 200, height: 200, alignment: .topLeading).id("root")
            """)
            let moved = try host.element("moved")
            Host.poses = ["moved": LoomTransform3D.identity.translatedBy(x: 100, y: 0, z: 0)]
            Host.notePose(moved, true)
            return try host.regions().map(\.text)
        }
        XCTAssertEqual(try texts(clipped: false), ["moved"])
        XCTAssertEqual(try texts(clipped: true), [])
    }

    func testAPosedViewReportsWhereItIsDrawn() throws {
        let host = try Host("ZStack(alignment: .topLeading) { \(Self.tip("big")) }.frame(width: 200, height: 200, alignment: .topLeading).id(\"root\")")
        let before = try XCTUnwrap(host.regions().first).rect
        Host.poses = ["big": LoomTransform3D.identity.translatedBy(x: 25, y: 5, z: 0)]
        Host.notePose(try host.element("big"), true)
        XCTAssertEqual(try host.regions().first?.rect, before.offsetBy(dx: 25, dy: 5))
    }

    func testOnlyRegionsBeforeTheFirstMovedOneStay() {
        let a = CGRect(x: 0, y: 0, width: 10, height: 10), b = a.offsetBy(dx: 0, dy: 10), c = a.offsetBy(dx: 0, dy: 20)
        func unchanged(_ found: [CGRect], _ registered: [CGRect]) -> Int {
            LoomTooltipRegion.unchanged(found.map { LoomTooltipRegion(rect: $0, text: "new") }, since: registered)
        }
        XCTAssertEqual(unchanged([a, b, c], [a, b, c]), 3)
        XCTAssertEqual(unchanged([a, c, b], [a, b, c]), 1)
        XCTAssertEqual(unchanged([a], [a, b]), 1)
        XCTAssertEqual(unchanged([a, b], []), 0)
        XCTAssertEqual(unchanged([], [a]), 0)
    }
}
