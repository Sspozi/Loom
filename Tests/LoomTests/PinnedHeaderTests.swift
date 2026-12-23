import LoomCompiler
@testable import LoomCore
import XCTest

final class PinnedHeaderTests: XCTestCase {
    private let size = CGSize(width: 200, height: 400)

    private static let list = """
    state items = []
    ScrollView {
        List(spacing: 0) {
            for item in items key item.id { Rect().fillWidth().frame(height: item.head ? 30 : 44).sticky(item.head).id("row-\\(item.id)") }
        }
    }.fillWidth().fillHeight()
    """

    private static func sections(_ count: Int, rows: Int = 5) -> [Value] {
        (0..<count).flatMap { section in
            (0...rows).map { .record(["id": .int(section * 100 + $0), "head": .bool($0 == 0)]) }
        }
    }

    private func open(_ source: String, _ items: [Value]) throws -> LoomLayoutSession {
        LoomLayoutSession(document: try LoomCompiler.compile(source), state: ["items": .list(items)], measurer: FixedMeasurer(), visibleRowsOnly: true)
    }

    private func scroll(_ session: LoomLayoutSession, to offset: CGFloat) {
        session.runtime.root.scrollOffset.y = offset
        _ = session.layout(in: size)
    }

    private func pin(_ session: LoomLayoutSession, _ list: Int = 0) -> String? {
        let loop = session.runtime.lazyForEaches[list]
        return loop.pinnedHeader.map { "\($0.row.locals.last?.asInt ?? -1) +\(Int($0.dy))" }
    }

    func testAHeaderStaysUntilTheNextOnePushesItOff() throws {
        let session = try open(Self.list, Self.sections(12))
        _ = session.layout(in: size)
        XCTAssertNil(pin(session))
        for (offset, expected) in [(100, "0 +100"), (219, "0 +219"), (235, "0 +220"), (249, "0 +220"), (251, "6 +1"), (400, "6 +150")] {
            scroll(session, to: CGFloat(offset))
            XCTAssertEqual(pin(session), expected, "\(offset)")
        }
        scroll(session, to: 0)
        XCTAssertNil(pin(session))
    }

    func testAFixedHeaderIsNotPushed() throws {
        let session = try open(Self.list.replacingOccurrences(of: ".sticky(item.head)", with: ".sticky(item.head ? \"fixed\" : false)"), Self.sections(12))
        _ = session.layout(in: size)
        scroll(session, to: 245)
        XCTAssertEqual(pin(session), "0 +245")
    }

    func testAHeaderStaysBelowTheContentInset() throws {
        let session = try open(Self.list.replacingOccurrences(of: ".fillWidth().fillHeight()\n", with: ".contentInsets(top: 50).fillWidth().fillHeight()\n"), Self.sections(12))
        _ = session.layout(in: size)
        XCTAssertNil(pin(session))
        scroll(session, to: 40)
        XCTAssertEqual(pin(session), "0 +40")
    }

    func testAFarHeaderIsMadeAndKeptWhileItIsPinned() throws {
        let session = try open(Self.list, Self.sections(20, rows: 400))
        _ = session.layout(in: size)
        let loop = try XCTUnwrap(session.runtime.lazyForEaches.first)
        for offset in [10_000, 100_000, 100_040, 101_000, 12_000, 300_000] {
            scroll(session, to: CGFloat(offset))
            let header = try XCTUnwrap(loop.pinnedHeader, "\(offset)").row
            XCTAssertEqual(loop.rowOffsets[try XCTUnwrap(header.locals.last?.asInt)] + (loop.pinnedHeader?.dy ?? 0), session.runtime.root.scrollOffset.y, accuracy: 0.01)
            XCTAssertEqual(header.locals.last?.asInt, loop.stickyRows?.last { loop.rowOffsets[$0] <= session.runtime.root.scrollOffset.y }, "\(offset)")
            XCTAssertLessThan(loop.children.count, 60)
            _ = session.layout(in: size)
            XCTAssertTrue(loop.pinnedHeader?.row === header)
        }
        scroll(session, to: 0)
        XCTAssertNil(loop.pinnedHeader)
        XCTAssertLessThan(loop.children.count, 60)
    }

    func testTheLastHeaderLeavesWithItsList() throws {
        for footer in ["List(spacing: 0) { LOOP; Rect().fillWidth().frame(height: 900) }", "VStack(spacing: 0) { List(spacing: 0) { LOOP }; Rect().fillWidth().frame(height: 900) }"] {
            let loop = "for item in items key item.id { Rect().fillWidth().frame(height: item.head ? 30 : 44).sticky(item.head) }"
            let session = try open("state items = []\nScrollView { \(footer.replacingOccurrences(of: "LOOP", with: loop)) }.fillWidth().fillHeight()", Self.sections(2))
            _ = session.layout(in: size)
            for (offset, expected) in [(400, "6 +150"), (460, "6 +210"), (480, "6 +220"), (520, nil)] as [(Int, String?)] {
                scroll(session, to: CGFloat(offset))
                XCTAssertEqual(pin(session), expected, "\(offset) \(footer)")
            }
        }
    }

    func testTheLastHeaderSlidesOutBelowTheContentInset() throws {
        let session = try open("""
        state items = []
        ScrollView {
            List(spacing: 0) {
                for item in items key item.id { Rect().fillWidth().frame(height: item.head ? 30 : 44).sticky(item.head) }
                Rect().fillWidth().frame(height: 900)
            }
        }.contentInsets(top: 50).fillWidth().fillHeight()
        """, Self.sections(2))
        _ = session.layout(in: size)
        for (offset, expected) in [(460, "6 +210"), (480, "6 +220"), (520, "6 +220"), (549, "6 +220"), (551, nil)] as [(Int, String?)] {
            scroll(session, to: CGFloat(offset))
            XCTAssertEqual(pin(session), expected, "\(offset)")
        }
    }

    func testAFixedHeaderStaysForTheRestOfItsList() throws {
        let loop = "for item in items key item.id { Rect().fillWidth().frame(height: item.head ? 30 : 44).sticky(item.head ? \"fixed\" : false) }"
        for (content, places) in [("List(spacing: 0) { \(loop); Rect().fillWidth().frame(height: 900) }", [(460, "6 +210"), (800, "6 +550"), (1000, "6 +750")]),
                                  ("VStack(spacing: 0) { List(spacing: 0) { \(loop) }; Rect().fillWidth().frame(height: 900) }", [(460, "6 +210"), (480, "6 +220"), (520, nil)])] as [(String, [(Int, String?)])] {
            let session = try open("state items = []\nScrollView { \(content) }.fillWidth().fillHeight()", Self.sections(2))
            _ = session.layout(in: size)
            for (offset, expected) in places {
                scroll(session, to: CGFloat(offset))
                XCTAssertEqual(pin(session), expected, "\(offset) \(content)")
            }
        }
    }

    func testARowInsertedUnderThePinnedHeaderMovesNothingOnScreen() throws {
        var items = Self.sections(12)
        let session = try open(Self.list, items)
        _ = session.layout(in: size)
        scroll(session, to: 10)
        XCTAssertEqual(pin(session), "0 +10")
        items.insert(.record(["id": .int(900), "head": .bool(false)]), at: 1)
        session.runtime.set("items", .list(items))
        _ = session.layout(in: size)
        XCTAssertEqual(session.runtime.root.scrollOffset.y, 54)
        XCTAssertEqual(pin(session), "0 +54")
    }

    func testChangedRowsKeepTheRightHeader() throws {
        var items = Self.sections(12)
        let session = try open(Self.list, items)
        _ = session.layout(in: size)
        scroll(session, to: 400)
        XCTAssertEqual(pin(session), "6 +150")
        let header = session.runtime.lazyForEaches[0].pinnedHeader?.row
        items.insert(.record(["id": .int(900), "head": .bool(false)]), at: 8)
        session.runtime.set("items", .list(items))
        _ = session.layout(in: size)
        XCTAssertTrue(session.runtime.lazyForEaches[0].pinnedHeader?.row === header)
        session.runtime.set("items", .list(items.filter { item in
            guard case let .record(record) = item else { return false }
            return record["head"]?.isTruthy == false || record["id"]?.asInt == 0
        }))
        _ = session.layout(in: size)
        XCTAssertEqual(pin(session)?.hasPrefix("0 +"), true)
    }

    func testRowsRemovedAboveAPinnedHeaderKeepIt() throws {
        let items = Self.sections(12), session = try open(Self.list, items)
        _ = session.layout(in: size)
        scroll(session, to: 400)
        XCTAssertEqual(pin(session), "6 +150")
        let header = session.runtime.lazyForEaches[0].pinnedHeader?.row
        session.runtime.set("items", .list([items[0]] + items[3...]))
        _ = session.layout(in: size)
        XCTAssertEqual(session.runtime.root.scrollOffset.y, 312)
        XCTAssertEqual(pin(session), "4 +150")
        XCTAssertTrue(session.runtime.lazyForEaches[0].pinnedHeader?.row === header)
    }

    func testAGridPinsItsSectionHeader() throws {
        let session = try open("""
        state items = []
        ScrollView {
            LazyGrid(columns: 4, spacing: 0) {
                for item in items key item.id {
                    if item.head { Rect().fillWidth().frame(height: 30).section().sticky() } else { Rect().fillWidth().frame(height: 50) }
                }
            }
        }.fillWidth().fillHeight()
        """, Self.sections(20, rows: 16))
        _ = session.layout(in: size)
        scroll(session, to: 300)
        XCTAssertEqual(pin(session), "17 +70")
        scroll(session, to: 215)
        XCTAssertEqual(pin(session), "0 +200")
    }

    func testOnlyLoopsWithStickyRowsCanPin() throws {
        for sticky in [true, false] {
            let source = sticky ? Self.list : Self.list.replacingOccurrences(of: ".sticky(item.head)", with: "")
            let session = try open(source, Self.sections(12))
            for offset in [0, 100, 400, 1_000] {
                scroll(session, to: CGFloat(offset))
                let loop = try XCTUnwrap(session.runtime.lazyForEaches.first)
                XCTAssertEqual(session.headers.mayStick(loop), sticky)
                XCTAssertEqual(session.headers.headerIndex(of: loop) != nil, sticky)
            }
        }
    }

    func testListsWithoutHeadersPinNothing() throws {
        let session = try open(Self.list.replacingOccurrences(of: ".sticky(item.head)", with: ""), Self.sections(12))
        _ = session.layout(in: size)
        scroll(session, to: 400)
        XCTAssertNil(session.runtime.lazyForEaches[0].headerPin)
    }
}
