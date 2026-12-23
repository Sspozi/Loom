import XCTest
import LoomCompiler
@testable import LoomCore
import LoomGeometry

final class LazyRowRecycleTests: XCTestCase {
    private struct Snapshot: Equatable {
        var kind: NodeKind
        var key: Value
        var text: String
        var id: String
        var hidden: Bool
        var background: String
        var binding: Int32?
        var children: [Snapshot]
    }

    private func snapshot(_ e: Element) -> Snapshot {
        Snapshot(kind: e.kind, key: e.key, text: e.style.text, id: e.style.id, hidden: e.style.hidden,
                 background: String(describing: e.style.background), binding: e.style.binding, children: e.children.map(snapshot))
    }

    private func frames(_ e: Element) -> [CGRect] {
        var out = [e.frame]
        for child in e.children { out.append(contentsOf: frames(child)) }
        return out
    }

    private struct Transient: Equatable {
        var kind: NodeKind
        var scrollOffset: CGPoint
        var contentSize: CGSize
        var fitsChoice: Int
        var pagerOffset: CGFloat
        var pagerKeep: Int
        var revealed: String
        var sticksToBottom: Bool
        var awaitsMeasure: Bool
        var rendered: Bool
        var children: [Transient]
    }

    private func transient(_ e: Element) -> Transient {
        Transient(kind: e.kind, scrollOffset: e.scrollOffset, contentSize: e.contentSize, fitsChoice: e.fitsChoice,
                  pagerOffset: e.pagerOffset, pagerKeep: e.pagerKeep, revealed: e.revealed.id ?? "",
                  sticksToBottom: e.sticksToBottom, awaitsMeasure: e.awaitsMeasure, rendered: e.rendered,
                  children: e.children.map(transient))
    }

    private func first(_ kind: NodeKind, _ root: Element) -> Element? {
        if root.kind == kind { return root }
        for child in root.children {
            if let found = first(kind, child) { return found }
        }
        return nil
    }

    private func paint(_ e: Element) {
        e.rendered = true
        e.renderObject = NSObject()
        e.textLayout = NSObject()
        for child in e.children { paint(child) }
    }

    private func runtime(_ source: String, state: [String: Value] = [:], trust: LoomTrust = .app) throws -> LoomRuntime {
        LoomRuntime(document: try LoomCompiler.compile(source), initialState: state, trust: trust)
    }

    private func list(_ rt: LoomRuntime) throws -> Element {
        try XCTUnwrap(rt.lazyForEaches.first)
    }

    private func realizeWindow(_ rt: LoomRuntime, _ list: Element, _ range: Range<Int>) {
        for i in range { _ = rt.realize(list, row: i) }
        _ = rt.flush()
    }

    private func layout(_ rt: LoomRuntime) {
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.layout(rt.root, in: CGSize(width: 320, height: 480))
    }

    private func freshRow(_ source: String, state: [String: Value], row: Int) throws -> (Element, LoomRuntime) {
        let rt = try runtime(source, state: state)
        let list = try list(rt)
        let realized = try XCTUnwrap(rt.realize(list, row: row))
        _ = rt.flush()
        layout(rt)
        return (realized, rt)
    }

    func testReboundRowMatchesFreshRealizationAfterScroll() throws {
        let source = """
        state items = []
        ScrollView {
            List {
                for it in items key it.id {
                    HStack {
                        Text(it.name).id(str(it.id))
                        Text("\\(it.id)")
                    }
                }
            }
        }
        """
        let items = (0..<40).map { Value.record(["id": .int($0), "name": .string("n\($0)")]) }
        let rt = try runtime(source, state: ["items": .list(items)])
        let rows = try list(rt)
        realizeWindow(rt, rows, 0..<8)
        layout(rt)
        for i in 0..<8 { rt.unrealize(rows, row: i) }
        realizeWindow(rt, rows, 8..<16)
        layout(rt)
        let recycled = try XCTUnwrap(rows.lazyRows?[12] ?? nil)
        let (fresh, _) = try freshRow(source, state: ["items": .list(items)], row: 12)
        XCTAssertEqual(snapshot(recycled), snapshot(fresh))
        XCTAssertEqual(recycled.key, .int(12))
        XCTAssertEqual(frames(recycled).count, frames(fresh).count)
        XCTAssertEqual(recycled.children.first?.children.first?.style.text, "n12")
        XCTAssertEqual(recycled.children.first?.children.first?.style.id, "12")
    }

    func testConditionalBranchesMatchFreshTrees() throws {
        let source = """
        state items = []
        ScrollView {
            LazyGrid(columns: 2, spacing: 2) {
                for it in items key it.id {
                    if it.header { Text(it.title).id("h") }
                    else {
                        VStack {
                            Text(it.name)
                            if it.video { Text(it.duration).id("v") }
                            if it.picked { Rect().id("p") }
                        }
                    }
                }
            }
        }
        """
        var items: [Value] = []
        for i in 0..<30 {
            if i % 7 == 0 {
                items.append(.record(["id": .int(1000 + i), "header": .bool(true), "title": .string("H\(i)"), "name": .string(""), "video": .bool(false), "duration": .string(""), "picked": .bool(false)]))
            }
            items.append(.record(["id": .int(i), "header": .bool(false), "title": .string(""), "name": .string("t\(i)"), "video": .bool(i % 2 == 0), "duration": .string("0:\(10 + i)"), "picked": .bool(i % 3 == 0)]))
        }
        let rt = try runtime(source, state: ["items": .list(items)])
        let rows = try list(rt)
        realizeWindow(rt, rows, 0..<10)
        for i in 0..<10 { rt.unrealize(rows, row: i) }
        realizeWindow(rt, rows, 10..<20)
        layout(rt)
        for i in 10..<20 {
            let recycled = try XCTUnwrap(rows.lazyRows?[i] ?? nil)
            let (fresh, _) = try freshRow(source, state: ["items": .list(items)], row: i)
            XCTAssertEqual(snapshot(recycled), snapshot(fresh), "row \(i)")
        }
    }

    func testTemplateSwitchDoesNotLeakPreviousBranch() throws {
        let source = """
        state items = []
        ScrollView {
            List {
                for it in items key it.id {
                    if it.kind == "a" { Text(it.name).id("a") }
                    else { HStack { Text(it.name); Text("b").id("b") } }
                }
            }
        }
        """
        let items: [Value] = (0..<12).map { i in
            .record(["id": .int(i), "kind": .string(i < 6 ? "a" : "b"), "name": .string("n\(i)")])
        }
        let rt = try runtime(source, state: ["items": .list(items)])
        let rows = try list(rt)
        realizeWindow(rt, rows, 0..<4)
        let first = try XCTUnwrap(rows.lazyRows?[0] ?? nil)
        let (freshA, _) = try freshRow(source, state: ["items": .list(items)], row: 0)
        XCTAssertEqual(snapshot(first), snapshot(freshA))
        for i in 0..<4 { rt.unrealize(rows, row: i) }
        realizeWindow(rt, rows, 6..<10)
        let rebound = try XCTUnwrap(rows.lazyRows?[6] ?? nil)
        let (fresh, _) = try freshRow(source, state: ["items": .list(items)], row: 6)
        XCTAssertEqual(snapshot(rebound), snapshot(fresh))
        XCTAssertFalse(rebound.children.contains { $0.style.id == "a" })
    }

    func testNestedLoopsAndLetsMatchFreshRealization() throws {
        let source = """
        state items = []
        ScrollView {
            List {
                for it in items key it.id {
                    VStack {
                        let label = "\\(it.name)-\\(it.id)"
                        Text(label)
                        HStack {
                            for n in range(3) key n { Text("\\(it.id)-\\(n)") }
                        }
                    }
                }
            }
        }
        """
        let items = (0..<16).map { Value.record(["id": .int($0), "name": .string("r\($0)")]) }
        let rt = try runtime(source, state: ["items": .list(items)])
        let rows = try list(rt)
        realizeWindow(rt, rows, 0..<5)
        for i in 0..<5 { rt.unrealize(rows, row: i) }
        realizeWindow(rt, rows, 5..<10)
        layout(rt)
        for i in 5..<10 {
            let recycled = try XCTUnwrap(rows.lazyRows?[i] ?? nil)
            let (fresh, _) = try freshRow(source, state: ["items": .list(items)], row: i)
            XCTAssertEqual(snapshot(recycled), snapshot(fresh), "row \(i)")
            XCTAssertEqual(recycled.locals.last, .int(i))
        }
    }

    func testDynamicStateAndBindingsFollowTheReboundItem() throws {
        let source = """
        state items = []
        state selected = -1
        state name = "old"
        ScrollView {
            List {
                for it in items key it.id {
                    VStack {
                        Text(it.name).hidden(selected == it.id)
                        Text(name)
                        TextField($name)
                    }
                }
            }
        }
        """
        let items = (0..<10).map { Value.record(["id": .int($0), "name": .string("n\($0)")]) }
        let rt = try runtime(source, state: ["items": .list(items), "selected": .int(1), "name": .string("old")])
        let rows = try list(rt)
        realizeWindow(rt, rows, 0..<4)
        XCTAssertTrue(rows.lazyRows?[1]?.children.first?.children.first?.style.hidden ?? false)
        for i in 0..<4 { rt.unrealize(rows, row: i) }
        realizeWindow(rt, rows, 4..<8)
        let rebound = try XCTUnwrap(rows.lazyRows?[5] ?? nil)
        XCTAssertEqual(rebound.children.first?.children.first?.style.text, "n5")
        XCTAssertFalse(rebound.children.first?.children.first?.style.hidden ?? true)
        rt.set("selected", .int(5))
        rt.set("name", .string("new"))
        _ = rt.flush()
        XCTAssertTrue(rebound.children.first?.children.first?.style.hidden ?? false)
        XCTAssertEqual(rebound.children.first?.children.dropFirst().first?.style.text, "new")
        let field = try XCTUnwrap(rebound.children.first?.children.last)
        XCTAssertEqual(field.kind, .textField)
        XCTAssertNotNil(field.style.binding)
        let (fresh, freshRt) = try freshRow(source, state: ["items": .list(items), "selected": .int(5), "name": .string("new")], row: 5)
        XCTAssertEqual(snapshot(rebound), snapshot(fresh))
        XCTAssertEqual(freshRt.value(of: "name"), .string("new"))
    }

    func testReboundRowKeepsTheLayerForItsDynamicBackground() throws {
        let rt = try runtime("""
        state ink = "accent"
        List {
            for name in ["a", "b", "c"] key name {
                VStack { Text(name) }.background(ink)
            }
        }
        """)
        let list = try XCTUnwrap(rt.lazyForEaches.first)
        let first = try XCTUnwrap(rt.realize(list, row: 0)?.children.first)
        XCTAssertTrue(first.mayPaint)
        rt.unrealize(list, row: 0)
        let rebound = try XCTUnwrap(rt.realize(list, row: 1)?.children.first)
        XCTAssertTrue(rebound === first)
        XCTAssertTrue(rebound.mayPaint)
    }

    func testReboundRowReadsStateDuringFlush() throws {
        let rt = try runtime("""
        state items = []
        state draft = "old"
        state title = "Old title"
        VStack {
            ScrollView {
                List {
                    for item in items { Text(item) }
                }
            }
            ScrollView {
                List {
                    for i in range(24) {
                        VStack {
                            Text(title)
                            TextField("Message", text: $draft)
                        }
                    }
                }
            }
        }
        """)
        let heights = try list(rt)
        let rows = try XCTUnwrap(rt.lazyForEaches.dropFirst().first)
        _ = try XCTUnwrap(rt.realize(rows, row: 0))
        _ = rt.flush()
        var rebound: Element?
        rt.rowHeightHint = { [weak rt] list, _ in
            if list === heights, rebound == nil, let rt {
                rt.unrealize(rows, row: 0)
                rt.set("draft", .string("new"))
                rebound = rt.realize(rows, row: 1)
                XCTAssertEqual(rebound.flatMap { self.first(.text, $0) }?.style.text, "New title")
                XCTAssertEqual(rebound.flatMap { self.first(.textField, $0) }?.style.text, "new")
            }
            return nil
        }
        rt.set("items", .list([.string("item")]))
        rt.set("title", .string("New title"))
        _ = rt.flush()
        let visible = try XCTUnwrap(rows.lazyRows?[1] ?? nil)
        XCTAssertTrue(visible === rebound)
        XCTAssertEqual(first(.text, visible)?.style.text, "New title")
        XCTAssertEqual(first(.textField, visible)?.style.text, "new")
    }

    func testReboundRowDoesNotReplayActiveListMove() throws {
        try verifyActiveListUpdate(parkFirstRow: true)
    }

    func testFreshRowDoesNotReplayActiveListMove() throws {
        try verifyActiveListUpdate(parkFirstRow: false)
    }

    func testFreshEagerListDefersMoveQueuedDuringActiveUpdate() throws {
        try verifyActiveListUpdate(parkFirstRow: false, queueOperationDuringUpdate: true)
    }

    func testFreshLazyListDefersRemovalQueuedDuringActiveUpdate() throws {
        try verifyActiveListUpdate(parkFirstRow: false, queueOperationDuringUpdate: true, nestedLazy: true)
    }

    func testFreshLazyListKeepsHeightsAfterSynchronousRowMove() throws {
        try verifySynchronousMoveWithActiveUpdate(expectedTexts: ["b", "updated", "c"],
                                                  expectedHeights: [21, 11, 31], section: 2)
    }

    func testFreshLazyListKeepsHeightsAfterSynchronousRowMoveWithQueuedInsert() throws {
        let inserted = Value.record(["id": .string("d"), "title": .string("d"), "h": .int(40)])
        try verifySynchronousMoveWithActiveUpdate(pending: .insert(at: 0, record: inserted),
                                                  expectedTexts: ["updated", nil, "b", "c"],
                                                  expectedHeights: [11, 41, 21, 31], section: 3)
    }

    func testFreshLazyListKeepsHeightsAfterSynchronousRowMoveWithQueuedMove() throws {
        try verifySynchronousMoveWithActiveUpdate(pending: .move(key: .string("c"), to: 0, from: 2),
                                                  expectedTexts: ["updated", "c", "b"],
                                                  expectedHeights: [11, 31, 21], section: 1)
    }

    func testFreshLazyListKeepsHeightsAfterSynchronousRowMoveWithQueuedPatch() throws {
        let patch = LoomListOp.patch(key: .string("b"), fields: ["title": .string("patched"), "h": .int(45)], at: 1)
        try verifySynchronousMoveWithActiveUpdate(pending: patch, expectedTexts: ["patched", "updated", "c"],
                                                  expectedHeights: [46, 11, 31], section: 2)
    }

    private func verifySynchronousMoveWithActiveUpdate(pending: LoomListOp? = nil, expectedTexts: [String?],
                                                       expectedHeights: [CGFloat], section: Int) throws {
        let rt = try runtime("""
        state items = []
        state nested = []
        state extra = 0
        VStack {
            ScrollView { List { for item in items { Text(item) } } }
            ScrollView {
                List {
                    for i in range(24) {
                        VStack {
                            ScrollView {
                                List {
                                    for item in nested key item.id {
                                        Text(item.title).section(extra > 0 && item.id == "c")
                                    }.rowHeight(item.h + extra)
                                }
                            }
                        }
                    }
                }
            }
        }
        """, state: ["nested": .list(["a", "b", "c"].enumerated().map { index, id in
            .record(["id": .string(id), "title": .string(id), "h": .int((index + 1) * 10)])
        })])
        let heights = try list(rt)
        let rows = try XCTUnwrap(rt.lazyForEaches.dropFirst().first)
        let expectedOrder = expectedTexts.count == 4 ? [1, 0, 2, 3] : [1, 0, 2]
        func checkRows(_ nested: Element) -> Bool {
            XCTAssertEqual(nested.lazyRows?.map { $0.flatMap { first(.text, $0)?.style.text } }, expectedTexts)
            XCTAssertEqual(nested.displayOrder, expectedOrder)
            guard nested.rowHeights.count == nested.rowCount else {
                XCTFail("Число высот строк \(nested.rowHeights.count) отличается от числа строк \(nested.rowCount)")
                return false
            }
            XCTAssertEqual(nested.rowHeights, expectedHeights)
            XCTAssertEqual(nested.sectionRows, [section])
            return true
        }
        var movedList: Element?
        rt.rowHeightHint = { [weak rt] list, _ in
            if list === heights, movedList == nil, let rt {
                guard let outer = rt.realize(rows, row: 0), let nested = self.first(.forEach, outer) else {
                    XCTFail("Вложенный список не создан")
                    return nil
                }
                movedList = nested
                for index in 0..<3 { XCTAssertNotNil(rt.realize(nested, row: index)) }
                if let pending { XCTAssertTrue(rt.applyListOps("nested", [pending])) }
                XCTAssertTrue(rt.moveRow(nested, from: 0, to: 1))
                _ = checkRows(nested)
            }
            return nil
        }
        XCTAssertTrue(rt.applyListOps("nested", [.patch(key: .string("a"), fields: ["title": .string("updated")], at: 0)]))
        rt.set("items", .list([.string("item")]))
        rt.set("extra", .int(1))
        _ = rt.flush()
        let nested = try XCTUnwrap(movedList)
        guard checkRows(nested) else { return }
        _ = rt.flush()
        _ = checkRows(nested)
    }

    func testPartiallyUpdatedEagerListDefersMoveQueuedDuringFlush() throws {
        try verifyPartiallyUpdatedListDefersOperation(nestedLazy: false)
    }

    func testPartiallyUpdatedLazyListDefersRemovalQueuedDuringFlush() throws {
        try verifyPartiallyUpdatedListDefersOperation(nestedLazy: true)
    }

    private func verifyPartiallyUpdatedListDefersOperation(nestedLazy: Bool) throws {
        let section = nestedLazy ? #".section(extra > 0 && item.id == "c")"# : ""
        let nestedLoop = "for item in nested key item.id { Text(item.title)\(section) }"
        let nestedList = nestedLazy ? "ScrollView { List { \(nestedLoop).rowHeight(item.h + extra) } }" : nestedLoop
        let rt = try runtime("""
        state items = []
        state nested = []
        state extra = 0
        VStack {
            ScrollView { List { for item in items { Text(item) } } }
            ScrollView {
                List {
                    for i in range(24) {
                        VStack { \(nestedList) }
                    }
                }
            }
        }
        """, state: ["nested": .list(["a", "b", "c"].enumerated().map { index, id in
            .record(["id": .string(id), "title": .string(id), "h": .int((index + 1) * 10)])
        })])
        let heights = try list(rt)
        let rows = try XCTUnwrap(rt.lazyForEaches.dropFirst().first)
        XCTAssertTrue(rt.applyListOps("nested", [.patch(key: .string("a"), fields: ["title": .string("first")], at: 0)]))
        let outer = try XCTUnwrap(rt.realize(rows, row: 0))
        let nested = try XCTUnwrap(first(.forEach, outer))
        if nestedLazy {
            XCTAssertTrue(nested.isLazy)
            for index in 0..<3 { _ = try XCTUnwrap(rt.realize(nested, row: index)) }
        }
        XCTAssertTrue(rt.applyListOps("nested", [.patch(key: .string("b"), fields: ["title": .string("second"), "h": .int(25)], at: 1)]))
        let pending: LoomListOp = nestedLazy ? .remove(key: .string("c"), at: 2) : .move(key: .string("a"), to: 2, from: 0)
        var queued = false
        rt.rowHeightHint = { [weak rt] list, _ in
            if list === heights, !queued, let rt {
                queued = true
                XCTAssertTrue(rt.applyListOps("nested", [pending]))
            }
            return nil
        }
        rt.set("items", .list([.string("item")]))
        rt.set("extra", .int(1))
        _ = rt.flush()
        XCTAssertEqual(listRowTexts(nested), ["first", "second", "c"])
        if nestedLazy {
            guard nested.rowHeights.count == nested.rowCount else {
                XCTFail("Число высот строк \(nested.rowHeights.count) отличается от числа строк \(nested.rowCount)")
                return
            }
            XCTAssertEqual(nested.rowHeights, [11, 26, 31])
            XCTAssertEqual(nested.sectionRows, [2])
        }
        _ = rt.flush()
        XCTAssertTrue(queued)
        XCTAssertEqual(listRowTexts(nested), nestedLazy ? ["first", "second"] : ["second", "c", "first"])
        if nestedLazy {
            XCTAssertEqual(nested.rowHeights, [11, 26])
            XCTAssertEqual(nested.sectionRows, [])
        }
    }

    private func listRowTexts(_ list: Element) -> [String] {
        let rows = list.lazyRows?.compactMap { $0 } ?? list.children
        return rows.compactMap { first(.text, $0)?.style.text }
    }

    private func verifyActiveListUpdate(parkFirstRow: Bool, queueOperationDuringUpdate: Bool = false, nestedLazy: Bool = false) throws {
        let section = nestedLazy ? #".section(extra > 0 && item.id == "c")"# : ""
        let nestedLoop = "for item in nested key item.id { Text(item.title)\(section) }"
        let nestedList = nestedLazy ? "ScrollView { List { \(nestedLoop).rowHeight(item.h + extra) } }" : nestedLoop
        let rt = try runtime("""
        state items = []
        state nested = []
        state extra = 0
        VStack {
            ScrollView {
                List {
                    for item in items { Text(item) }
                }
            }
            ScrollView {
                List {
                    for i in range(24) {
                        VStack {
                            \(nestedList)
                        }
                    }
                }
            }
        }
        """, state: ["nested": .list(["a", "b", "c"].enumerated().map { index, id in
            .record(["id": .string(id), "title": .string(id), "h": .int((index + 1) * 10)])
        })])
        let heights = try list(rt)
        let rows = try XCTUnwrap(rt.lazyForEaches.dropFirst().first)
        if parkFirstRow {
            _ = try XCTUnwrap(rt.realize(rows, row: 0))
            _ = rt.flush()
            rt.unrealize(rows, row: 0)
        }
        let move = LoomListOp.move(key: .string("a"), to: 2, from: 0)
        let pending: LoomListOp = nestedLazy ? .remove(key: .string("c"), at: 2) : move
        let afterActiveUpdate = queueOperationDuringUpdate ? ["updated", "b", "c"] : ["b", "c", "a"]
        let afterPending = nestedLazy ? ["updated", "b"] : ["b", "c", "updated"]
        var rebound: Element?
        rt.rowHeightHint = { [weak rt] list, _ in
            if list === heights, rebound == nil, let rt {
                rebound = rt.realize(rows, row: 1)
                guard let nested = rebound.flatMap({ self.first(.forEach, $0) }) else {
                    XCTFail("Вложенный список не создан")
                    return nil
                }
                if nestedLazy {
                    XCTAssertTrue(nested.isLazy)
                    for index in 0..<3 { XCTAssertNotNil(rt.realize(nested, row: index)) }
                }
                XCTAssertEqual(self.listRowTexts(nested), afterActiveUpdate)
                if queueOperationDuringUpdate { XCTAssertTrue(rt.applyListOps("nested", [pending])) }
            }
            return nil
        }
        let active = queueOperationDuringUpdate ? LoomListOp.patch(key: .string("a"), fields: ["title": .string("updated")], at: 0) : move
        XCTAssertTrue(rt.applyListOps("nested", [active]))
        rt.set("items", .list([.string("item")]))
        rt.set("extra", .int(1))
        _ = rt.flush()
        let visible = try XCTUnwrap(rows.lazyRows?[1] ?? nil)
        let nested = try XCTUnwrap(first(.forEach, visible))
        XCTAssertEqual(listRowTexts(nested), afterActiveUpdate)
        if queueOperationDuringUpdate {
            if nestedLazy {
                guard nested.rowHeights.count == nested.rowCount else {
                    XCTFail("Число высот строк \(nested.rowHeights.count) отличается от числа строк \(nested.rowCount)")
                    return
                }
                XCTAssertEqual(nested.rowHeights, [11, 21, 31])
                XCTAssertEqual(nested.sectionRows, [2])
            }
            _ = rt.flush()
            let updated = try XCTUnwrap(rows.lazyRows?[1] ?? nil)
            let updatedNested = try XCTUnwrap(first(.forEach, updated))
            XCTAssertEqual(listRowTexts(updatedNested), afterPending)
            if nestedLazy {
                XCTAssertEqual(updatedNested.rowHeights, [11, 21])
                XCTAssertEqual(updatedNested.sectionRows, [])
            }
        }
    }

    func testReboundRowDoesNotReplayPendingListMove() throws {
        let rt = try runtime("""
        state nested = []
        List {
            for i in range(24) {
                VStack {
                    for item in nested key item.id { Text(item.id) }
                }
            }
        }
        """, state: ["nested": .list(["a", "b", "c"].map { .record(["id": .string($0)]) })])
        let rows = try list(rt)
        _ = try XCTUnwrap(rt.realize(rows, row: 0))
        _ = rt.flush()
        XCTAssertTrue(rt.applyListOps("nested", [.move(key: .string("a"), to: 2, from: 0)]))
        rt.unrealize(rows, row: 0)
        let rebound = try XCTUnwrap(rt.realize(rows, row: 1))
        let nested = first(.forEach, rebound)
        let expected = ["b", "c", "a"]
        XCTAssertEqual(nested?.children.compactMap { self.first(.text, $0)?.style.text }, expected)
        _ = rt.flush()
        XCTAssertEqual(nested?.children.compactMap { self.first(.text, $0)?.style.text }, expected)
    }

    func testFreshNestedLazyListMapsOnlyMovesQueuedAfterRealization() throws {
        let rt = try runtime("""
        state nested = []
        List {
            for i in range(24) {
                ScrollView {
                    List {
                        for item in nested key item.id { Text(item.id) }
                    }
                }
            }
        }
        """, state: ["nested": .list(["a", "b", "c"].map { .record(["id": .string($0)]) })])
        let rows = try list(rt)
        XCTAssertTrue(rt.applyListOps("nested", [.move(key: .string("a"), to: 2, from: 0)]))
        let outer = try XCTUnwrap(rt.realize(rows, row: 0))
        let nested = try XCTUnwrap(first(.forEach, outer))
        XCTAssertTrue(nested.isLazy)
        let firstRow = try XCTUnwrap(rt.realize(nested, row: 0))
        XCTAssertEqual(first(.text, firstRow)?.style.text, "b")

        XCTAssertTrue(rt.applyListOps("nested", [.move(key: .string("c"), to: 0, from: 1)]))
        let secondRow = try XCTUnwrap(rt.realize(nested, row: 1))
        XCTAssertEqual(first(.text, secondRow)?.style.text, "c")
        _ = rt.flush()
        let visibleFirst = try XCTUnwrap(nested.lazyRows?[0] ?? nil)
        let visibleSecond = try XCTUnwrap(nested.lazyRows?[1] ?? nil)
        XCTAssertEqual(first(.text, visibleFirst)?.style.text, "c")
        XCTAssertEqual(first(.text, visibleSecond)?.style.text, "b")
    }

    func testReboundRowReadsStateFlushedByResourceRetirement() throws {
        let rt = try runtime("""
        state draft = "old"
        List {
            for i in range(24) key i {
                TextField("Message", text: $draft)
            }
        }
        """)
        let rows = try list(rt)
        XCTAssertTrue(rt.bindLazyRowResources(to: rows, prepare: { _, _ in }, retire: { [weak rt] _ in
            rt?.set("draft", .string("new"))
            _ = rt?.flush()
        }))
        _ = try XCTUnwrap(rt.realize(rows, row: 0))
        _ = rt.flush()

        rt.unrealize(rows, row: 0)
        let rebound = try XCTUnwrap(rt.realize(rows, row: 1))
        XCTAssertEqual(first(.textField, rebound)?.style.text, "old")
        XCTAssertTrue(rt.hasPendingLazyRowRemovals)
        rt.finishLazyRowRemovals([])
        XCTAssertFalse(rt.hasPendingLazyRowRemovals)
        XCTAssertEqual(first(.textField, rebound)?.style.text, "new")
    }

    func testReboundRowSurvivesUnrelatedStateFlushedByResourceRetirement() throws {
        let rt = try runtime("""
        state draft = "old"
        state unrelated = false
        List {
            for i in range(24) key i {
                TextField("Message", text: $draft)
            }
        }
        """)
        let rows = try list(rt)
        XCTAssertTrue(rt.bindLazyRowResources(to: rows, prepare: { _, _ in }, retire: { [weak rt] _ in
            rt?.set("unrelated", .bool(true))
            _ = rt?.flush()
        }))
        let original = try XCTUnwrap(rt.realize(rows, row: 0))
        _ = rt.flush()

        rt.unrealize(rows, row: 0)
        let rebound = try XCTUnwrap(rt.realize(rows, row: 1))
        XCTAssertEqual(rt.value(of: "unrelated"), .bool(false))
        rt.finishLazyRowRemovals([])
        XCTAssertEqual(rt.value(of: "unrelated"), .bool(true))
        XCTAssertTrue(rebound === original)
        XCTAssertTrue(rows.lazyRows?[1] === rebound)
        XCTAssertEqual(first(.textField, rebound)?.style.text, "old")
    }

    func testSelectorsUseReboundLocals() throws {
        let source = """
        state rows = []
        state selected = ""
        ScrollView {
            List {
                for row in rows key row.id {
                    Rect().hidden(selected == row.group).id(str(row.id))
                }
            }
        }
        """
        let items = (0..<8).map { Value.record(["id": .int($0), "group": .string("g\($0)")]) }
        let rt = try runtime(source, state: ["rows": .list(items), "selected": .string("g1")])
        let list = try list(rt)
        realizeWindow(rt, list, 0..<3)
        XCTAssertTrue(list.lazyRows?[1]?.children.first?.style.hidden ?? false)
        for i in 0..<3 { rt.unrealize(list, row: i) }
        realizeWindow(rt, list, 3..<6)
        rt.set("selected", .string("g4"))
        _ = rt.flush()
        XCTAssertTrue(list.lazyRows?[4]?.children.first?.style.hidden ?? false)
        XCTAssertFalse(list.lazyRows?[3]?.children.first?.style.hidden ?? true)
        XCTAssertEqual(list.lazyRows?[4]?.children.first?.style.id, "4")
    }

    func testFlingKeepsElementCountStableAndLayoutAgrees() throws {
        let source = """
        state items = []
        ScrollView {
            LazyGrid(columns: 4, spacing: 3) {
                for p in items key p.id { Rect().id(str(p.id)).frame(width: "100%").aspect(1) }
            }
        }
        """
        let items = (0..<400).map { Value.record(["id": .int($0)]) }
        let recycled = try runtime(source, state: ["items": .list(items)])
        let recycledList = try list(recycled)
        realizeWindow(recycled, recycledList, 0..<24)
        layout(recycled)
        let created = recycled.stats.elements
        for step in 0..<30 {
            for i in step..<(step + 4) { recycled.unrealize(recycledList, row: i) }
            realizeWindow(recycled, recycledList, (24 + step)..<(28 + step))
            layout(recycled)
        }
        XCTAssertEqual(recycled.stats.elements, created)
        let fresh = try runtime(source, state: ["items": .list(items)])
        let freshList = try list(fresh)
        realizeWindow(fresh, freshList, 34..<54)
        layout(fresh)
        layout(recycled)
        for i in 34..<54 {
            let a = try XCTUnwrap(recycledList.lazyRows?[i] ?? nil)
            let b = try XCTUnwrap(freshList.lazyRows?[i] ?? nil)
            XCTAssertEqual(snapshot(a), snapshot(b), "row \(i)")
            XCTAssertEqual(a.children.first?.frame.size, b.children.first?.frame.size)
            XCTAssertEqual(a.children.first?.style.id, "\(i)")
        }
    }

    func testReleaseTileFlingRealizationCost() throws {
        let source = """
        state items = []
        state picked = []
        ScrollView {
            LazyGrid(columns: 10, spacing: 2) {
                for it in items key it.id {
                    if it.header { Text(it.title).font(size: 14, weight: "semibold").padding(h: 12, v: 8).fillWidth() }
                    else {
                        ZStack(alignment: .bottomTrailing) {
                            ZStack {
                                Rect().fill(hsl(it.hue, 34, 76)).fillWidth().fillHeight()
                                Image(it.photo).fillWidth().fillHeight()
                            }
                            if it.video { Text(it.duration).font(size: 11, weight: "medium") }
                            if contains(picked, it.id) { Rect().fill("#00000040").fillWidth().fillHeight() }
                        }.frame(width: "100%").aspect(1)
                    }
                }
            }
        }
        """
        var items: [Value] = []
        for id in 1...4_000 {
            if id % 90 == 1 {
                items.append(.record(["id": .int(1_000_000 + id), "header": .bool(true), "title": .string("Day \(id)"), "photo": .string(""), "hue": .int(0), "video": .bool(false), "duration": .string("")]))
            }
            items.append(.record(["id": .int(id), "header": .bool(false), "title": .string(""), "photo": .string("photo:\(id % 400)"), "hue": .int(id % 360), "video": .bool(id % 4 == 0), "duration": .string("0:\(10 + id % 49)")]))
        }
        let rt = try runtime(source, state: ["items": .list(items), "picked": .list([])])
        let grid = try list(rt)
        realizeWindow(rt, grid, 0..<120)
        layout(rt)
        let created = rt.stats.elements
        var top = 0
        let start = DispatchTime.now()
        for _ in 0..<80 {
            for i in top..<(top + 10) { rt.unrealize(grid, row: i) }
            top += 10
            realizeWindow(rt, grid, (top + 110)..<(top + 120))
            layout(rt)
        }
        let ms = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1e6
        print(String(format: "tile-fling recycle steps=80 ms=%.2f newElements=%d live=%d", ms, rt.stats.elements - created, rt.liveElements))
        XCTAssertLessThan(rt.stats.elements - created, 400)
        XCTAssertEqual(grid.children.count, 120)
        let sample = try XCTUnwrap(grid.lazyRows?[top + 115] ?? nil)
        XCTAssertEqual(sample.locals.last, .int(top + 115))
    }

    func testReboundRowResetsInnerScrollAndTransientState() throws {
        let source = """
        state items = []
        ScrollView { List { for it in items key it.id {
            VStack { ScrollView(.horizontal) { Rect().frame(width: 900, height: 20) } }
        } } }
        """
        let items = (0..<20).map { Value.record(["id": .int($0)]) }
        let rt = try runtime(source, state: ["items": .list(items)])
        let rows = try list(rt)
        realizeWindow(rt, rows, 0..<4)
        layout(rt)
        let firstRow = try XCTUnwrap(rows.lazyRows?[0] ?? nil)
        let inner = try XCTUnwrap(first(.hscroll, firstRow))
        inner.scrollOffset.x = 300
        inner.fitsChoice = 2
        inner.pagerOffset = 40
        inner.pagerKeep = 1
        inner.revealed = ("keep", 12)
        inner.elasticOffsets = true
        paint(firstRow)
        XCTAssertEqual(inner.scrollOffset.x, 300)
        for i in 0..<4 { rt.unrealize(rows, row: i) }
        realizeWindow(rt, rows, 10..<14)
        layout(rt)
        let recycled = try XCTUnwrap(rows.lazyRows?[10] ?? nil)
        let recycledInner = try XCTUnwrap(first(.hscroll, recycled))
        let (fresh, _) = try freshRow(source, state: ["items": .list(items)], row: 10)
        let freshInner = try XCTUnwrap(first(.hscroll, fresh))
        XCTAssertEqual(recycledInner.scrollOffset.x, 0)
        XCTAssertEqual(freshInner.scrollOffset.x, 0)
        XCTAssertEqual(recycledInner.scrollOffset, freshInner.scrollOffset)
        XCTAssertEqual(transient(recycled), transient(fresh))
        XCTAssertEqual(snapshot(recycled), snapshot(fresh))
        XCTAssertNil(recycledInner.textLayout)
        XCTAssertFalse(recycledInner.rendered)
        XCTAssertEqual(recycledInner.fitsChoice, 0)
        XCTAssertEqual(recycledInner.pagerOffset, 0)
        XCTAssertEqual(recycledInner.pagerKeep, -1)
        XCTAssertNil(recycledInner.revealed.id)
        XCTAssertFalse(recycledInner.elasticOffsets)
    }

    func testReboundRowMatchesFreshNestedPagerFitsAndLazyStrip() throws {
        let source = """
        state items = []
        state page = 1
        ScrollView {
            List {
                for it in items key it.id {
                    VStack {
                        ScrollView(.horizontal) { Rect().frame(width: 900, height: 20) }
                        Pager(selection: $page) {
                            Text("a")
                            Text("b")
                            Text("c")
                        }.frame(height: 20)
                        ViewThatFits {
                            Text(it.name)
                            Text("fallback")
                        }
                        ScrollView(.horizontal) {
                            List(.horizontal, spacing: 0) {
                                for n in range(8) key n { Text("\\(it.id)-\\(n)").frame(width: 40, height: 16) }
                            }
                        }.frame(height: 16)
                    }
                }
            }
        }
        """
        let items = (0..<16).map { Value.record(["id": .int($0), "name": .string("n\($0)")]) }
        let rt = try runtime(source, state: ["items": .list(items), "page": .int(1)])
        let rows = try list(rt)
        realizeWindow(rt, rows, 0..<3)
        layout(rt)
        let row = try XCTUnwrap(rows.lazyRows?[0] ?? nil)
        row.forEachDescendant { element in
            if element.kind.isScroll {
                element.scrollOffset.x = 300
                element.pagerOffset = 24
                element.pagerKeep = 2
            }
            if element.kind == .fits { element.fitsChoice = 1 }
        }
        paint(row)
        for i in 0..<3 { rt.unrealize(rows, row: i) }
        realizeWindow(rt, rows, 8..<11)
        layout(rt)
        for i in 8..<11 {
            let recycled = try XCTUnwrap(rows.lazyRows?[i] ?? nil)
            let (fresh, _) = try freshRow(source, state: ["items": .list(items), "page": .int(1)], row: i)
            XCTAssertEqual(transient(recycled), transient(fresh), "row \(i)")
            XCTAssertEqual(snapshot(recycled), snapshot(fresh), "row \(i)")
            XCTAssertEqual(try XCTUnwrap(first(.hscroll, recycled)).scrollOffset.x, 0, "row \(i)")
        }
    }

    func testParkedPoolHoldsOneRealizedWindowOfRows() throws {
        let source = """
        state items = []
        ScrollView {
            List {
                for it in items key it.id { Text(it.name) }
            }
        }
        """
        let items = (0..<400).map { Value.record(["id": .int($0), "name": .string("n\($0)")]) }
        let rt = try runtime(source, state: ["items": .list(items)])
        let rows = try list(rt)
        realizeWindow(rt, rows, 0..<200)
        layout(rt)
        let created = rt.stats.elements
        for i in 0..<200 { rt.unrealize(rows, row: i) }
        realizeWindow(rt, rows, 200..<400)
        layout(rt)
        XCTAssertEqual(rt.stats.elements, created)
        XCTAssertEqual(rows.children.count, 200)
        let recycled = try XCTUnwrap(rows.lazyRows?[200] ?? nil)
        let (fresh, _) = try freshRow(source, state: ["items": .list(items)], row: 200)
        XCTAssertEqual(snapshot(recycled), snapshot(fresh))
        XCTAssertEqual(transient(recycled), transient(fresh))
    }

    func testParkedPoolFollowsTheRealizedWindow() throws {
        let source = """
        state items = []
        ScrollView {
            List {
                for it in items key it.id { Text(it.name) }
            }
        }
        """
        let items = (0..<80).map { Value.record(["id": .int($0), "name": .string("n\($0)")]) }
        let rt = try runtime(source, state: ["items": .list(items)])
        let rows = try list(rt)
        realizeWindow(rt, rows, 0..<20)
        layout(rt)
        let created = rt.stats.elements
        for i in 0..<20 { rt.unrealize(rows, row: i) }
        realizeWindow(rt, rows, 20..<40)
        layout(rt)
        XCTAssertEqual(rt.stats.elements, created)
        for i in 20..<40 { rt.unrealize(rows, row: i) }
        realizeWindow(rt, rows, 40..<80)
        layout(rt)
        XCTAssertEqual(rt.stats.elements - created, 20 * 2)
    }

    func testUnrealizingAnOuterRowAlsoRetiresItsNestedGrid() throws {
        let rt = try runtime("""
        ScrollView {
            List {
                for i in range(2) {
                    LazyGrid(columns: 1, cellHeight: 20) {
                        for j in range(4) { Text(str(j)) }
                    }
                }
            }
        }
        """)
        let outer = try list(rt)
        rt.realize(outer, row: 0)
        let grid = try XCTUnwrap(rt.lazyForEaches.first { $0 !== outer })
        XCTAssertNotNil(rt.realize(grid, row: 0))
        _ = rt.flush()
        rt.unrealize(outer, row: 0)
        let remaining = rt.liveElements
        rt.unrealize(grid, row: 0)
        XCTAssertEqual(rt.liveElements, remaining)
        XCTAssertNil(rt.realize(grid, row: 1))
        rt.realize(outer, row: 1)
        XCTAssertTrue(rt.lazyForEaches.contains { $0 === grid })
        XCTAssertEqual(grid.children.count, 1)
        rt.unrealize(grid, row: 0)
        XCTAssertTrue(grid.children.isEmpty)
        XCTAssertNotNil(rt.realize(grid, row: 1))
    }

    func testSameFrameRecycleKeepsRenderObjectUntilRendererDetaches() throws {
        let source = """
        state items = []
        ScrollView { List { for it in items key it.id { Text(it.name) } } }
        """
        let items = (0..<8).map { Value.record(["id": .int($0), "name": .string("n\($0)")]) }
        let rt = try runtime(source, state: ["items": .list(items)])
        let rows = try list(rt)
        let first = try XCTUnwrap(rt.realize(rows, row: 0))
        _ = rt.flush()
        paint(first)
        let held = first.renderObject
        rt.unrealize(rows, row: 0)
        let rebound = try XCTUnwrap(rt.realize(rows, row: 4))
        _ = rt.flush()
        XCTAssertTrue(rebound === first)
        XCTAssertTrue(rebound.renderObject === held)
        rt.unrealize(rows, row: 4)
        _ = rt.flush()
        rebound.renderObject = nil
        rebound.rendered = false
        let later = try XCTUnwrap(rt.realize(rows, row: 6))
        _ = rt.flush()
        XCTAssertTrue(later === first)
        XCTAssertNil(later.renderObject)
    }

    func testCachedRowStructureMatchesConditionalBranchesAndPreservesLiveCount() throws {
        let source = """
        state items = []
        ScrollView {
            List {
                for it in items key it.id {
                    if it.header {
                        Text(it.title).section().sticky()
                    } else {
                        HStack {
                            Text(it.title)
                            if it.badge { Text("!") }
                        }
                    }
                }
            }
        }
        """
        let items = (0..<12).map { i in
            Value.record([
                "id": .int(i),
                "header": .bool(i % 4 == 0),
                "badge": .bool(i % 2 == 1),
                "title": .string("row-\(i)"),
            ])
        }
        let rt = try runtime(source, state: ["items": .list(items)])
        let rows = try list(rt)
        let header0 = try XCTUnwrap(rt.realize(rows, row: 0))
        let plain2 = try XCTUnwrap(rt.realize(rows, row: 2))
        let badged1 = try XCTUnwrap(rt.realize(rows, row: 1))
        _ = rt.flush()
        let liveBefore = rt.liveElements
        rt.unrealize(rows, row: 0)
        rt.unrealize(rows, row: 1)
        rt.unrealize(rows, row: 2)
        let header4 = try XCTUnwrap(rt.realize(rows, row: 4))
        let badged5 = try XCTUnwrap(rt.realize(rows, row: 5))
        let plain6 = try XCTUnwrap(rt.realize(rows, row: 6))
        _ = rt.flush()
        XCTAssertTrue(header4 === header0)
        XCTAssertTrue(badged5 === badged1)
        XCTAssertTrue(plain6 === plain2)
        XCTAssertEqual(rt.liveElements, liveBefore)
    }
}
