import XCTest
@testable import LoomCore
@testable import LoomCompiler

final class LazyGridLayoutTests: XCTestCase {
    func testSectionCursorHandlesPinnedHeadersAndOutOfOrderCells() {
        for headers in [[], [0], [3, 4, 10, 23], [0, 1, 2, 20, 21, 22]] {
            var cursor = GridSectionCursor(headers)
            for index in Array(0...28) + [2, 21, 4, 4, 0, 23, 3, 27] + Array((0...28).reversed()) {
                let start = headers.last(where: { $0 < index }).map { $0 + 1 } ?? 0
                let expected = headers.contains(index) ? nil : (index - start) % 4
                XCTAssertEqual(cursor.column(index, columns: 4), expected)
            }
        }
    }

    private func runtime(_ source: String, items: [Value]) throws -> (LoomRuntime, LayoutEngine) {
        let rt = LoomRuntime(document: try LoomCompiler.compile(source))
        rt.set("items", .list(items))
        _ = rt.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        realiseAll(rt, engine)
        return (rt, engine)
    }

    private func realiseAll(_ rt: LoomRuntime, _ engine: LayoutEngine) {
        if let fe = rt.lazyForEaches.first { for i in 0..<fe.rowCount { rt.realize(fe, row: i) } }
        _ = rt.flush()
        engine.layout(rt.root, in: CGSize(width: 320, height: 480))
    }

    private func forEach(_ rt: LoomRuntime) throws -> Element { try XCTUnwrap(rt.lazyForEaches.first) }

    private let source = """
    state items = []
    ScrollView {
        LazyGrid(columns: 4, spacing: 8, rowSpacing: 12) {
            for item in items key item.id {
                if item.head {
                    Rect().frame(height: 24).section()
                } else {
                    Rect().frame(height: item.h)
                }
            }
        }
    }
    """

    private func cell(_ id: Int, h: Double = 50, head: Bool = false) -> Value {
        .record(["id": .int(id), "h": .double(h), "head": .bool(head)])
    }

    func testOnlyChangedRowsAreMeasuredAgainAndMatchAFreshLayout() throws {
        for container in ["LazyGrid(columns: 4, spacing: 8, rowSpacing: 12)", "List(spacing: 6)"] {
            let source = self.source.replacingOccurrences(of: "LazyGrid(columns: 4, spacing: 8, rowSpacing: 12)", with: container)
            var items = (0..<24).map { cell($0, h: Double(40 + $0 % 5)) }
            let (rt, engine) = try runtime(source, items: items)
            let rows = try forEach(rt)
            XCTAssertTrue(rows.unsettledChildren().isEmpty)
            for changed in [[23], [0, 9, 10], [5]] {
                for i in changed {
                    items[i] = cell(i, h: 90 + Double(i))
                    XCTAssertTrue(rt.applyListOps("items", [.patch(key: .int(i), fields: ["h": .double(90 + Double(i))])]))
                }
                _ = rt.flush()
                XCTAssertEqual(rows.unsettledChildren().compactMap { $0.locals.last?.asInt }, changed)
                engine.layout(rt.root, in: CGSize(width: 320, height: 480))
                XCTAssertTrue(rows.unsettledChildren().isEmpty)
                let (fresh, _) = try runtime(source, items: items)
                let expected = try forEach(fresh)
                XCTAssertEqual(rows.rowOffsets, expected.rowOffsets)
                XCTAssertEqual(rows.children.map(\.frame), expected.children.map(\.frame))
            }
        }
    }

    func testOnlyGridCellRootsThroughTransparentRowsAreZoomCandidates() throws {
        for (container, isGrid) in [("LazyGrid(columns: 3)", true), ("List()", false)] {
            let (rt, _) = try runtime("""
            state items = []
            ScrollView {
                \(container) {
                    for item in items key item.id {
                        if item.id == 0 {
                            ZStack { Rect().fillWidth().fillHeight() }.frame(height: 60)
                        }
                    }
                }
            }
            """, items: [cell(0)])
            let rows = try forEach(rt)
            let tile = try XCTUnwrap(rows.layoutChildren.first)
            XCTAssertEqual(tile.isLazyGridCell, isGrid)
            XCTAssertFalse(try XCTUnwrap(tile.children.first).isLazyGridCell)
        }
    }

    func testSingleHeaderKindEvaluatesTheConditionOncePerItem() throws {
        for modifier in ["sticky", "section"] {
            let libraries = LoomLibraries([LoomLibrary(name: "probe", summary: "Header scan", functions: [
                LoomFunction("header", ["index"], kind: .pure, access: .public, summary: "Section start")
            ])])
            var reads = 0
            libraries.implement("probe.header") { args in
                reads += 1
                return .bool((args[0].asInt ?? -1) % 4 == 0)
            }
            let document = try LoomCompiler.compile("""
            import probe
            state items = range(12)
            ScrollView {
                LazyGrid(columns: 3) {
                    for item in items key item {
                        if probe.header(item) { Rect().\(modifier)() }
                        else { Rect() }
                    }
                }
            }
            """, libraries: libraries)
            let rt = LoomRuntime(document: document, libraries: libraries)
            let rows = try forEach(rt)
            XCTAssertEqual(rows.sectionRows, [0, 4, 8])
            XCTAssertEqual(rows.stickyRows, modifier == "sticky" ? [0, 4, 8] : nil)
            XCTAssertEqual(reads, 12)
            let engine = LayoutEngine(measurer: FixedMeasurer())
            engine.layout(rt.root, in: CGSize(width: 320, height: 480))
            reads = 0
            XCTAssertTrue(rt.applyListOps("items", [.insert(at: 5, record: 16)]))
            _ = rt.flush()
            XCTAssertEqual(rows.sectionRows, [0, 4, 5, 9])
            XCTAssertEqual(reads, 1)
        }
    }

    func testStickyRowsAndHeightHintsTrackSeparatedSnapshotEdits() throws {
        let document = try LoomCompiler.compile("""
        state items = []
        ScrollView {
            List(spacing: 0) {
                for item in items key item.id {
                    Rect().frame(height: item.h).sticky(item.head).section(item.id == 42)
                }
            }
        }
        """)
        for hints in [false, true] {
            let rt = LoomRuntime(document: document, trust: .app)
            if hints {
                rt.rowHeightHint = { _, value in
                    guard case let .record(record) = value, let h = record["h"]?.asDouble else { return nil }
                    return CGFloat(h)
                }
            }
            let engine = LayoutEngine(measurer: FixedMeasurer())
            var items = (0..<100).map { cell($0) }
            func update(_ headers: [Int], section: Int) throws {
                rt.set("items", .list(items))
                _ = rt.flush()
                engine.layout(rt.root, in: CGSize(width: 320, height: 480))
                let rows = try forEach(rt)
                XCTAssertEqual(rows.stickyRows, headers.isEmpty ? nil : headers)
                XCTAssertEqual(rows.sectionRows, (headers + [section]).sorted())
                if hints {
                    XCTAssertEqual(rows.rowHeightList, items.indices.map { headers.contains($0) ? 24 : 50 })
                }
            }
            try update([], section: 42)
            items[0] = cell(0, h: 24, head: true)
            items[5] = cell(5, h: 24, head: true)
            try update([0, 5], section: 42)
            items[5] = cell(5)
            items.insert(cell(100, h: 24, head: true), at: 1)
            try update([0, 1], section: 43)
            items[81] = cell(80, h: 24, head: true)
            items.remove(at: 99)
            try update([0, 1, 81], section: 43)
            items[48] = cell(47, h: 24, head: true)
            items[51] = cell(50, h: 24, head: true)
            try update([0, 1, 48, 51, 81], section: 43)
        }
    }

    func testMixedSectionAndStickyRowsKeepBothHeaderKinds() throws {
        let (rt, engine) = try runtime("""
        state items = []
        ScrollView {
            LazyGrid(columns: 2) {
                for item in items key item.id {
                    Rect().frame(height: 24).sticky(item.head).section(item.id == 1)
                }
            }
        }
        """, items: [cell(0, head: true), cell(1), cell(2)])
        let rows = try forEach(rt)
        XCTAssertEqual(rows.stickyRows, [0])
        XCTAssertEqual(rows.sectionRows, [0, 1])
        XCTAssertTrue(rt.applyListOps("items", [.patch(key: 2, fields: ["head": true])]))
        realiseAll(rt, engine)
        XCTAssertEqual(rows.stickyRows, [0, 2])
        XCTAssertEqual(rows.sectionRows, [0, 1, 2])
    }

    func testSectionBehindRowBindingsSpansGridAndTracksEdits() throws {
        let source = """
        state items = []
        state enabled = true
        ScrollView {
            LazyGrid(columns: 4, spacing: 8, rowSpacing: 12) {
                for item in items key item.id {
                    let isHeader = enabled && item.head
                    let height = isHeader ? 24 : item.h
                    Rect().frame(height: height).section(isHeader)
                }
            }
        }
        """
        let items = [cell(0), cell(1, head: true), cell(2), cell(3)]
        let (rt, engine) = try runtime(source, items: items)
        let rows = try forEach(rt)
        XCTAssertEqual(rows.sectionRows, [1])
        XCTAssertEqual(rows.gridCellRect(1), CGRect(x: 0, y: 62, width: 320, height: 24))
        XCTAssertEqual(rows.rowOffsets, [0, 62, 98, 98])
        rt.set("enabled", false)
        realiseAll(rt, engine)
        XCTAssertEqual(rows.sectionRows, [])
        XCTAssertEqual(rows.rowOffsets, [0, 0, 0, 0])
        rt.set("enabled", true)
        realiseAll(rt, engine)
        XCTAssertEqual(rows.sectionRows, [1])
        rt.applyListOps("items", [.patch(key: 2, fields: ["head": true])])
        realiseAll(rt, engine)
        XCTAssertEqual(rows.sectionRows, [1, 2])
        XCTAssertEqual(rows.rowOffsets, [0, 62, 98, 134])
    }

    func testStickyBindingFollowsIndexThroughConditionalAndInsert() throws {
        let source = """
        state items = []
        state show = true
        ScrollView {
            List {
                for item, i in items key item.id {
                    let even = i % 2 == 0
                    let visible = even && show
                    if visible {
                        let mode = item.head ? "fixed" : true
                        Rect().frame(height: 24).sticky(mode)
                    } else {
                        Rect().frame(height: 40)
                    }
                }
            }
        }
        """
        let (rt, engine) = try runtime(source, items: [cell(0, head: true), cell(1), cell(2), cell(3)])
        let rows = try forEach(rt)
        XCTAssertEqual(rows.stickyRows, [0, 2])
        XCTAssertTrue(rows.stickyFixed)
        XCTAssertEqual(rows.stickyHeader(top: 70)?.row, 2)
        XCTAssertTrue(rt.applyListOps("items", [.insert(at: 0, record: cell(4))]))
        realiseAll(rt, engine)
        XCTAssertEqual(rows.stickyRows, [0, 2, 4])
        XCTAssertFalse(rows.stickyFixed)
        rt.set("show", false)
        realiseAll(rt, engine)
        XCTAssertEqual(rows.stickyRows, [])
    }

    func testSingleIndexHeadersOnlyEvaluateTheCandidateRow() throws {
        for condition in ["i == 2", "2 == i"] {
            let document = try LoomCompiler.compile("""
            state items = []
            ScrollView {
                List {
                    for item, i in items key item.id {
                        if \(condition) { Text("Header").sticky(item.head).section() }
                        Text("Row")
                    }
                }
            }
            """)
            let items = (0..<500).map { cell($0, head: $0 == 2) }
            let rt = LoomRuntime(document: document, initialState: ["items": .list(items)], trust: .app)
            let rows = try forEach(rt)
            XCTAssertEqual(rows.stickyRows, [2])
            XCTAssertEqual(rows.sectionRows, [2])
            XCTAssertLessThan(rt.stats.evaluations, 20)
            rt.set("items", .list(Array(items.prefix(2))))
            _ = rt.flush()
            XCTAssertEqual(rows.sectionRows, [])
            rt.set("items", .list(Array(items.reversed())))
            _ = rt.flush()
            XCTAssertNil(rows.stickyRows)
            XCTAssertEqual(rows.sectionRows, [2])
        }
    }

    func testIndexHeaderDoesNotHideOtherSections() throws {
        let document = try LoomCompiler.compile("""
        state items = range(5)
        ScrollView {
            List {
                for item, i in items key item {
                    if i == 1 { Text("Header").sticky() } else { Text("Other").section(i == 3) }
                    Text("Row").section(i == 1)
                }
            }
        }
        """)
        let rt = LoomRuntime(document: document, trust: .app)
        let rows = try forEach(rt)
        XCTAssertEqual(rows.stickyRows, [1])
        XCTAssertEqual(rows.sectionRows, [1, 3])
    }

    func testPrefixedRowKeysReadTheItemFieldWithoutEvaluatingEveryRow() throws {
        let document = try LoomCompiler.compile("""
        state items = []
        ScrollView {
            List {
                for item in items key "row:\\(item.id)" { Text("Row") }
            }
        }
        """)
        let items = (0..<500).map { cell($0) } + [.record(["id": "東京"])]
        let rt = LoomRuntime(document: document, initialState: ["items": .list(items)], trust: .app)
        let rows = try forEach(rt)
        let before = rt.stats.evaluations
        XCTAssertEqual(rt.lazyIndex(of: .string("row:東京"), in: rows), 500)
        XCTAssertEqual(rt.lazyIndex(of: .string("row:42"), in: rows), 42)
        XCTAssertEqual(rt.stats.evaluations, before)
        let row = try XCTUnwrap(rt.realize(rows, row: 42))
        XCTAssertEqual(rt.rowKey(of: row), .string("row:42"))
    }

    func testHeadersThatReadNeighboursFollowListOps() throws {
        let conditions = [
            ("i == 0 || item.h != items[i - 1].h", true),
            ("item.h != items[i + 1].h && show", true),
            ("items[i - 2].h == items[i + 1].h", true),
            ("i == 3 || items[i - 1].head", false),
            ("i == items.count - 1 || items[i - 1].head", false),
            ("(show ? others : items)[i - 1].head", false)
        ]
        for (condition, local) in conditions {
            let document = try LoomCompiler.compile("""
            state items = []
            state others = [["head": true], ["head": false], ["head": true]]
            state show = true
            ScrollView {
                List(spacing: 0) {
                    for item, i in items key item.id {
                        if \(condition) { Rect().frame(height: 24).sticky() }
                        Rect().frame(height: 40)
                    }
                }
            }
            """)
            func make(_ items: [Value]) -> LoomRuntime {
                let rt = LoomRuntime(document: document, trust: .app)
                rt.set("items", .list(items))
                _ = rt.flush()
                LayoutEngine(measurer: FixedMeasurer()).layout(rt.root, in: CGSize(width: 320, height: 480))
                return rt
            }
            var items = (0..<400).map { cell($0, h: Double($0 / 3 % 2), head: $0 % 5 == 0) }
            let rt = make(items)
            let rows = try forEach(rt)
            func apply(_ ops: [LoomListOp]) throws {
                let before = rt.stats.evaluations
                XCTAssertTrue(rt.applyListOps("items", ops), condition)
                _ = rt.flush()
                if local { XCTAssertLessThan(rt.stats.evaluations - before, 100, condition) }
                LayoutEngine(measurer: FixedMeasurer()).layout(rt.root, in: CGSize(width: 320, height: 480))
                XCTAssertEqual(rt.value(of: "items"), .list(items), condition)
                XCTAssertEqual(rows.stickyRows, try forEach(make(items)).stickyRows, condition)
            }
            items.append(cell(400, h: 5))
            try apply([.insert(at: 400, record: items[400])])
            items.insert(cell(401, h: 6), at: 0)
            try apply([.insert(at: 0, record: items[0])])
            items.remove(at: 0)
            try apply([.remove(key: 401, at: 0)])
            items.remove(at: 200)
            try apply([.remove(key: 200, at: 200)])
            items.insert(items.remove(at: 10), at: 300)
            try apply([.move(key: 10, to: 300, from: 10)])
            items[50] = cell(51, h: 9, head: true)
            try apply([.patch(key: 51, fields: ["h": .double(9), "head": .bool(true)], at: 50)])
            items.insert(contentsOf: [cell(402, h: 7), cell(403, h: 7)], at: 100)
            items.remove(at: 20)
            items.insert(items.remove(at: 250), at: 5)
            guard case let .record(record) = items[5], let moved = record["id"] else { return XCTFail(condition) }
            try apply([.insert(at: 100, record: cell(402, h: 7)), .insert(at: 101, record: cell(403, h: 7)),
                       .remove(key: 21, at: 20), .move(key: moved, to: 5, from: 250)])
        }
    }

    func testGridReflowsWhenAnInsertionMakesThePreviousCellASection() throws {
        let doc = try LoomCompiler.compile("""
        state items = []
        ScrollView {
            LazyGrid(columns: 3, spacing: 8, rowSpacing: 8, cellHeight: 40) {
                for item, i in items key item.id {
                    Rect().frame(height: 40).section(items[i + 1].head)
                }
            }
        }
        """)
        for useOps in [true, false] {
            var items = (0..<12).map { cell($0) }
            let rt = LoomRuntime(document: doc, initialState: ["items": .list(items)], trust: .app)
            let engine = LayoutEngine(measurer: FixedMeasurer())
            realiseAll(rt, engine)
            let rows = try forEach(rt)
            XCTAssertEqual(rows.rowOffsets[4], 48)
            items.insert(cell(12, head: true), at: 5)
            if useOps {
                XCTAssertTrue(rt.applyListOps("items", [.insert(at: 5, record: items[5])]))
            } else {
                rt.set("items", .list(items))
            }
            _ = rt.flush()
            engine.layout(rt.root, in: CGSize(width: 320, height: 480))
            XCTAssertEqual(rows.sectionRows, [4])
            XCTAssertEqual(rows.rowOffsets[4], 96)
            XCTAssertEqual(rows.rowOffsets[5], 144)
            XCTAssertEqual(rows.totalHeight, 280)
            let header = try XCTUnwrap(rows.lazyRows?[4]?.layoutChildren.first)
            XCTAssertEqual(header.frame.minY, 96)
            XCTAssertEqual(header.frame.width, 320)
        }
    }

    func testHeaderScanSkipsUnrelatedBindingsUntilRowIsRealized() throws {
        let libraries = LoomLibraries([LoomLibrary(name: "probe", summary: "Row content", functions: [
            LoomFunction("title", ["index"], kind: .pure, access: .public, summary: "Row title")
        ])])
        var reads = 0
        libraries.implement("probe.title") { args in
            reads += 1
            return .string(args[0].text)
        }
        let document = try LoomCompiler.compile("""
        import probe
        state items = range(1000)
        ScrollView {
            List {
                for item in items key item {
                    let title = probe.title(item)
                    let group = item % 100
                    let header = group == 0
                    Text(title).sticky(header)
                }
            }
        }
        """, libraries: libraries)
        let rt = LoomRuntime(document: document, libraries: libraries)
        let rows = try forEach(rt)
        XCTAssertEqual(rows.stickyRows, Array(stride(from: 0, to: 1000, by: 100)))
        XCTAssertEqual(reads, 0)
        rt.realize(rows, row: 5)
        XCTAssertEqual(reads, 1)
    }

    func testGeometryForFixedAndAdaptiveColumns() throws {
        let (rt, _) = try runtime(source, items: (0..<5).map { cell($0) })
        let g = try XCTUnwrap(try forEach(rt).gridGeometry)
        XCTAssertEqual(g.columns, 4)
        XCTAssertEqual(g.cellWidth, 74)
        XCTAssertEqual(g.x(column: 3), 246)
        let (rt2, _) = try runtime(source.replacingOccurrences(of: "columns: 4", with: "minCellWidth: 100"), items: (0..<5).map { cell($0) })
        XCTAssertEqual(try forEach(rt2).gridGeometry?.columns, 3)
        let (rt3, _) = try runtime(source.replacingOccurrences(of: "columns: 4", with: "minCellWidth: 400"), items: (0..<5).map { cell($0) })
        XCTAssertEqual(try forEach(rt3).gridGeometry?.columns, 1)
    }

    func testAdaptiveColumnsStayBoundedForTinyOrCancelledCellPitch() throws {
        let adaptive = """
        state items = []
        state minimum = 100
        state gap = 0
        ScrollView {
            LazyGrid(minCellWidth: minimum, spacing: gap, rowSpacing: 8) {
                for item in items key item.id { Rect().frame(height: 20) }
            }
        }
        """
        let (rt, engine) = try runtime(adaptive, items: (0..<65).map { cell($0) })
        let list = try forEach(rt)
        XCTAssertEqual(list.gridGeometry?.columns, 3)
        rt.set("minimum", .double(1e-30))
        realiseAll(rt, engine)
        XCTAssertEqual(list.gridGeometry?.columns, 64)
        XCTAssertEqual(list.gridCellRect(64), CGRect(x: 0, y: 28, width: 5, height: 20))
        rt.set("minimum", .int(20))
        rt.set("gap", .int(-20))
        realiseAll(rt, engine)
        XCTAssertEqual(list.gridGeometry?.columns, 1)
        XCTAssertEqual(list.gridCellRect(1), CGRect(x: 0, y: 28, width: 320, height: 20))
    }

    func testGridHitAboveFirstRowPreservesTheTargetColumn() throws {
        let (rt, _) = try runtime(source, items: [cell(0), cell(1), cell(2), cell(3, head: true)])
        let rows = try forEach(rt)
        XCTAssertEqual(rows.gridIndex(at: CGPoint(x: 90, y: -1)), 1)
        XCTAssertEqual(rows.gridIndex(at: CGPoint(x: 319, y: -10)), 2)
        XCTAssertEqual(rows.gridIndex(at: CGPoint(x: 319, y: 0)), 2)
    }

    func testGridHitTestingKeepsCollapsedColumnsInTheirRow() throws {
        let (rt, engine) = try runtime(source.replacingOccurrences(of: "spacing: 8", with: "spacing: 0"), items: (0..<6).map { cell($0) })
        let list = try forEach(rt)
        engine.layout(rt.root, in: CGSize(width: 0, height: 480))
        XCTAssertEqual(list.gridGeometry?.cellWidth, 0)
        XCTAssertEqual(list.gridIndex(at: CGPoint(x: 0, y: 65)), 4)
        realiseAll(rt, engine)
        XCTAssertEqual(list.gridIndex(at: CGPoint(x: CGFloat.nan, y: 65)), 4)
        XCTAssertEqual(list.gridIndex(at: CGPoint(x: CGFloat.greatestFiniteMagnitude, y: 65)), 5)
        XCTAssertEqual(list.gridIndex(at: CGPoint(x: -CGFloat.greatestFiniteMagnitude, y: 0)), 0)
        XCTAssertEqual(list.gridIndex(at: CGPoint(x: 160, y: 0)), 2)
    }

    func testOffsetsShareARowAndTakeTheTallestCell() throws {
        let (rt, _) = try runtime(source, items: [cell(0), cell(1, h: 70), cell(2), cell(3), cell(4), cell(5)])
        let fe = try forEach(rt)
        XCTAssertEqual(fe.rowOffsets, [0, 0, 0, 0, 82, 82])
        XCTAssertEqual(fe.totalHeight, 132)
        XCTAssertEqual(fe.gridColumn(5), 1)
        XCTAssertEqual(fe.gridRowStart(5), 4)
        XCTAssertEqual(fe.gridCellRect(5), CGRect(x: 82, y: 82, width: 74, height: 50))
    }

    func testShorterCellEditsKeepOffsetsUntilTheRowHeightChanges() throws {
        var items = [cell(0, head: true), cell(1, h: 80), cell(2), cell(3, head: true), cell(4, h: 120), cell(5)]
        let (rt, engine) = try runtime(source, items: items)
        let rows = try forEach(rt)
        func edit(_ index: Int, _ height: Double, reflows: Bool) throws {
            let walks = engine.listWalks
            items[index] = cell(index, h: height)
            XCTAssertTrue(rt.applyListOps("items", [.patch(key: .int(index), fields: ["h": .double(height)])]))
            _ = rt.flush()
            engine.layout(rt.root, in: CGSize(width: 320, height: 480))
            XCTAssertEqual(engine.listWalks > walks, reflows)
            let (fresh, _) = try runtime(source, items: items)
            let expected = try forEach(fresh)
            XCTAssertEqual(rows.rowOffsets, expected.rowOffsets)
            XCTAssertEqual(rows.totalHeight, expected.totalHeight)
            XCTAssertEqual(rows.children.flatMap(\.layoutChildren).map(\.frame), expected.children.flatMap(\.layoutChildren).map(\.frame))
        }
        try edit(2, 80, reflows: false)
        try edit(1, 40, reflows: false)
        try edit(2, 70, reflows: true)
        try edit(5, 90, reflows: false)
        try edit(5, 130, reflows: true)
    }

    func testUnmeasuredStickyHeadersUseTheGridHeaderHeight() throws {
        let sticky = source.replacingOccurrences(of: ".section()", with: ".section().sticky()")
        let rt = LoomRuntime(document: try LoomCompiler.compile(sticky))
        rt.set("items", .list((0..<6).map { cell($0, head: $0.isMultiple(of: 2)) }))
        _ = rt.flush()
        let rows = try forEach(rt)
        rt.realize(rows, row: 0)
        rt.realize(rows, row: 1)
        _ = rt.flush()
        LayoutEngine(measurer: FixedMeasurer()).layout(rt.root, in: CGSize(width: 320, height: 480))
        XCTAssertFalse(LayoutEngine.measured(rows.rowHeights[2]))
        XCTAssertEqual(rows.gridCellRect(2)?.height, 24)
        XCTAssertEqual(rows.stickyHeader(top: 160)?.y, 160)
        XCTAssertEqual(rows.stickyHeader(top: 190)?.y, 172)
        XCTAssertEqual(rows.stickyHeader(top: 270)?.y, 258)
    }

    func testSectionsRestartColumns() throws {
        let items = [cell(0, head: true), cell(1), cell(2), cell(3, head: true), cell(4), cell(5), cell(6), cell(7), cell(8)]
        let (rt, _) = try runtime(source, items: items)
        let fe = try forEach(rt)
        XCTAssertEqual(fe.sectionRows, [0, 3])
        XCTAssertEqual(fe.rowOffsets, [0, 36, 36, 98, 134, 134, 134, 134, 196])
        XCTAssertEqual(fe.gridColumn(8), 0)
        XCTAssertNil(fe.gridColumn(3))
        XCTAssertEqual(fe.gridIndex(at: CGPoint(x: 200, y: 140)), 6)
        XCTAssertEqual(fe.gridIndex(at: CGPoint(x: 200, y: 100)), 3)
    }

    func testIncrementalEditReflowsFollowingCellsIntoNewColumns() throws {
        let src = source
        let (rt, engine) = try runtime(src, items: (0..<10).map { cell($0) })
        let fe = try forEach(rt)
        XCTAssertEqual(fe.rowOffsets[8], 124)
        rt.set("items", .list((1..<10).map { cell($0) }))
        _ = rt.flush()
        realiseAll(rt, engine)
        XCTAssertEqual(fe.rowOffsets, [0, 0, 0, 0, 62, 62, 62, 62, 124])
        XCTAssertEqual(fe.totalHeight, 174)
        rt.set("items", .list([cell(100)] + (1..<10).map { cell($0) }))
        _ = rt.flush()
        realiseAll(rt, engine)
        XCTAssertEqual(fe.rowOffsets, [0, 0, 0, 0, 62, 62, 62, 62, 124, 124])
    }

    func testAChangedCellMovesTheSettledRowsBelowItAndLeavesTheOthers() throws {
        var items = (0..<20).map { cell($0) }
        let (rt, engine) = try runtime(source, items: items)
        let fe = try forEach(rt)
        func frames() -> [CGRect] { (0..<20).compactMap { fe.lazyRows?[$0]?.layoutChildren.first?.frame } }
        let before = frames()
        XCTAssertEqual(before.count, 20)
        items[5] = cell(5, h: 80)
        rt.set("items", .list(items))
        _ = rt.flush()
        engine.layout(rt.root, in: CGSize(width: 320, height: 480))
        let after = frames()
        XCTAssertEqual(after[5].height, 80)
        for i in 0..<20 { XCTAssertEqual(after[i].minY - before[i].minY, i < 8 ? 0 : 30, "\(i)") }
        XCTAssertFalse(fe.children.contains { $0.subtreeNeedsLayout })
        engine.layout(rt.root, in: CGSize(width: 320, height: 480))
        XCTAssertEqual(frames(), after)
    }

    func testPartialReflowsKeepShortRowsAndConsecutiveHeadersAligned() throws {
        let items = [
            cell(0, h: 10), cell(1, h: 22.5), cell(2, head: true), cell(3, head: true),
            cell(4), cell(5, h: 70), cell(6), cell(7), cell(8, h: 12), cell(9, head: true)
        ]
        let (rt, engine) = try runtime(source, items: items)
        let rows = try forEach(rt)
        let geometry = try XCTUnwrap(rows.gridGeometry)
        for i in items.indices {
            engine.fillGrid(rows, from: i, geometry)
            XCTAssertEqual(rows.rowOffsets, [0, 0, 34.5, 70.5, 106.5, 106.5, 106.5, 106.5, 188.5, 212.5])
            XCTAssertEqual(rows.totalHeight, 236.5)
        }
    }

    func testUniformGridUsesItsCellHeightBeforeRealizationAndReflowsTheFirstHeader() throws {
        let document = try LoomCompiler.compile("""
        state items = range(7)
        ScrollView {
            LazyGrid(columns: 2, spacing: 4, cellHeight: 60) {
                for i in items key i {
                    if i == 2 { Rect().frame(height: 44).section() }
                    else { Rect().frame(height: 60) }
                }
            }
        }
        """)
        let rt = LoomRuntime(document: document)
        let engine = LayoutEngine(measurer: FixedMeasurer())
        let rows = try forEach(rt)
        let size = CGSize(width: 320, height: 480)
        engine.layout(rt.root, in: size)
        XCTAssertEqual(rows.gridCellRect(0)?.height, 60)
        XCTAssertEqual(rows.rowOffsets, [0, 0, 64, 128, 128, 192, 192])
        rt.realize(rows, row: 2)
        _ = rt.flush()
        engine.layout(rt.root, in: size)
        XCTAssertEqual(rows.gridCellRect(2)?.height, 44)
        XCTAssertEqual(rows.rowOffsets, [0, 0, 64, 112, 112, 176, 176])
        XCTAssertEqual(rows.totalHeight, 236)
    }

    func testGridIndexRejectsStaleOffsetsAfterReplacingItems() throws {
        let (rt, engine) = try runtime(source, items: (0..<10).map { cell($0) })
        let rows = try forEach(rt)
        let point = CGPoint(x: 300, y: 1_000)
        XCTAssertEqual(rows.gridIndex(at: point), 9)
        rt.set("items", .list([cell(0), cell(1)]))
        _ = rt.flush()
        XCTAssertEqual(rows.rowCount, 2)
        XCTAssertNil(rows.gridIndex(at: point))
        realiseAll(rt, engine)
        XCTAssertEqual(rows.gridIndex(at: point), 1)
    }

    func testUniformSectionsWithPartialRowsOnColumnChange() throws {
        let grid = "state cols = 3\n" + source.replacingOccurrences(of: "columns: 4", with: "columns: cols, cellHeight: 50")
        let (rt, engine) = try runtime(grid, items: (0..<10).map { cell($0, head: [4, 5, 9].contains($0)) })
        let rows = try forEach(rt)
        XCTAssertEqual(rows.rowOffsets, [0, 0, 0, 62, 124, 160, 196, 196, 196, 258])
        rt.set("cols", .int(2))
        _ = rt.flush()
        engine.layout(rt.root, in: CGSize(width: 320, height: 480))
        XCTAssertEqual(rows.rowOffsets, [0, 0, 62, 62, 124, 160, 196, 196, 258, 320])
        XCTAssertEqual(rows.totalHeight, 344)
    }

    func testUniformGridResizesEvictedCellsWithoutMovingTheSectionWhenTheyReturn() throws {
        let (rt, engine) = try runtime("""
        state items = []
        state tile = 60
        ScrollView {
            LazyGrid(columns: 2, spacing: 4, cellHeight: tile) {
                for item in items key item.id {
                    if item.head { Rect().frame(height: 44).section() }
                    else { Rect().frame(height: tile) }
                }
            }
        }
        """, items: (0..<11).map { cell($0, head: $0 == 4) })
        let rows = try forEach(rt)
        let header = try XCTUnwrap(rows.lazyRows?[4]?.layoutChildren.first)
        XCTAssertEqual(header.frame.minY, 128)
        for i in 0..<4 { rt.unrealize(rows, row: i) }
        rt.set("tile", .int(30))
        _ = rt.flush()
        engine.layout(rt.root, in: CGSize(width: 320, height: 480))
        XCTAssertNil(rows.lazyRows?[0])
        XCTAssertEqual(rows.rowHeightEstimate, 30)
        XCTAssertEqual(rows.gridCellRect(0)?.height, 30)
        XCTAssertEqual(rows.rowOffsets, [0, 0, 34, 34, 68, 116, 116, 150, 150, 184, 184])
        XCTAssertEqual(header.frame.minY, 68)
        XCTAssertEqual(rows.totalHeight, 214)
        let offsets = rows.rowOffsets
        realiseAll(rt, engine)
        XCTAssertEqual(rows.rowOffsets, offsets)
        XCTAssertEqual(header.frame.minY, 68)
    }

    func testUniformCellHeightIsArithmetic() throws {
        let (rt, _) = try runtime("""
        state items = []
        ScrollView {
            LazyGrid(columns: 3, spacing: 4, cellHeight: 40) {
                for item in items key item.id { Rect().frame(height: 999) }
            }
        }
        """, items: (0..<3001).map { cell($0) })
        let fe = try forEach(rt)
        XCTAssertEqual(fe.rowOffsets, (0..<3001).map { CGFloat($0 / 3) * 44 })
        XCTAssertEqual(fe.totalHeight, 1001 * 44 - 4)
    }

    func testGridLookupBoundariesAndAxisUnchangedResize() throws {
        let items = [
            cell(0), cell(1),
            cell(2, head: true),
            cell(3), cell(4), cell(5), cell(6), cell(7),
            cell(8, head: true),
            cell(9)
        ]
        let (rt, engine) = try runtime(source, items: items)
        let fe = try forEach(rt)
        XCTAssertEqual(fe.sectionRows, [2, 8])
        XCTAssertEqual(fe.gridSectionStart(0).start, 0)
        XCTAssertFalse(fe.gridSectionStart(0).header)
        XCTAssertEqual(fe.gridSectionStart(1).start, 0)
        XCTAssertFalse(fe.gridSectionStart(1).header)
        XCTAssertEqual(fe.gridSectionStart(2).start, 2)
        XCTAssertTrue(fe.gridSectionStart(2).header)
        XCTAssertEqual(fe.gridSectionStart(3).start, 3)
        XCTAssertFalse(fe.gridSectionStart(3).header)
        XCTAssertEqual(fe.gridSectionStart(7).start, 3)
        XCTAssertFalse(fe.gridSectionStart(7).header)
        XCTAssertEqual(fe.gridSectionStart(8).start, 8)
        XCTAssertTrue(fe.gridSectionStart(8).header)
        XCTAssertEqual(fe.gridSectionStart(9).start, 9)
        XCTAssertFalse(fe.gridSectionStart(9).header)
        XCTAssertEqual(fe.movableRange(around: 0), 0...1)
        XCTAssertNil(fe.movableRange(around: 2))
        XCTAssertEqual(fe.movableRange(around: 5), 3...7)
        XCTAssertNil(fe.movableRange(around: 8))
        XCTAssertEqual(fe.movableRange(around: 9), 9...9)

        XCTAssertEqual(fe.lazyIndex(atMain: -10), 0)
        XCTAssertEqual(fe.lazyIndex(atMain: 0), 1)
        XCTAssertEqual(fe.lazyIndex(atMain: 62), 2)
        XCTAssertEqual(fe.lazyIndex(atMain: 98), 6)
        XCTAssertEqual(fe.lazyIndex(atMain: 10_000), 9)
        XCTAssertEqual(fe.lazyIndex(atMain: .nan), 0)

        XCTAssertEqual(fe.gridIndex(at: CGPoint(x: -50, y: -10)), 0)
        XCTAssertEqual(fe.gridIndex(at: CGPoint(x: 400, y: 0)), 1)
        XCTAssertEqual(fe.gridIndex(at: CGPoint(x: 0, y: 62)), 2)
        XCTAssertEqual(fe.gridIndex(at: CGPoint(x: 0, y: 98)), 3)
        XCTAssertEqual(fe.gridIndex(at: CGPoint(x: 246, y: 98)), 6)
        XCTAssertEqual(fe.gridIndex(at: CGPoint(x: 300, y: 160)), 7)
        XCTAssertEqual(fe.gridIndex(at: CGPoint(x: 300, y: 10_000)), 9)
        XCTAssertEqual(fe.gridIndex(at: CGPoint(x: 0, y: CGFloat.nan)), 0)

        XCTAssertNil(fe.gridCellRect(-1))
        XCTAssertNil(fe.gridCellRect(10))
        XCTAssertEqual(fe.gridCellRect(2), CGRect(x: 0, y: 62, width: 320, height: 24))
        XCTAssertEqual(fe.gridCellRect(7), CGRect(x: 0, y: 160, width: 74, height: 50))

        engine.fillGrid(fe, from: 6, try XCTUnwrap(fe.gridGeometry))
        XCTAssertEqual(fe.rowOffsets, [0, 0, 62, 98, 98, 98, 98, 160, 222, 258])
        XCTAssertEqual(fe.totalHeight, 308)

        let uniformSource = """
        state items = []
        ScrollView {
            LazyGrid(columns: 4, spacing: 8, rowSpacing: 12, cellHeight: 40) {
                for item in items key item.id { Rect().frame(height: 40) }
            }
        }
        """
        let (rtUniform, engineUniform) = try runtime(uniformSource, items: (0..<12).map { cell($0) })
        let feUniform = try forEach(rtUniform)
        let walksBefore = engineUniform.listWalks
        engineUniform.layout(rtUniform.root, in: CGSize(width: 400, height: 480))
        XCTAssertEqual(engineUniform.listWalks, walksBefore)
        XCTAssertEqual(feUniform.gridGeometry?.columns, 4)
        XCTAssertEqual(feUniform.gridGeometry?.width, 400)
        XCTAssertEqual(feUniform.rowOffsets, [0, 0, 0, 0, 52, 52, 52, 52, 104, 104, 104, 104])
    }

    private static let adaptive = """
    state items = []
    ScrollView {
        LazyGrid(minCellWidth: 60, spacing: 4, cellHeight: 40) {
            for item in items key item.id {
                if item.head { Rect().frame(height: 24).sticky() }
                else { Rect().frame(height: 40) }
            }
        }
    }
    """

    func testKeyedUpdatesAboveTheViewportPreserveTheFirstVisibleCell() throws {
        let items = (0..<200).map { cell($0) }
        let session = LoomLayoutSession(document: try LoomCompiler.compile(source), state: ["items": .list(items)],
                                        measurer: FixedMeasurer(), visibleRowsOnly: true)
        let size = CGSize(width: 320, height: 180)
        _ = session.layout(in: size)
        let rows = try forEach(session.runtime)
        let scroll = try XCTUnwrap(rows.layoutParent?.layoutParent)
        scroll.scrollOffset.y = rows.rowOffsets[40] + 7
        _ = session.layout(in: size)
        let anchor = try XCTUnwrap(rows.lazyRows?[40]?.layoutChildren.first)
        XCTAssertEqual(anchor.frame.minY - scroll.scrollOffset.y, -7)
        XCTAssertTrue(session.runtime.applyListOps("items", [.patch(key: 36, fields: ["h": 80])]))
        _ = session.layout(in: size)
        XCTAssertEqual(anchor.frame.minY, 650)
        XCTAssertEqual(anchor.frame.minY - scroll.scrollOffset.y, -7)
        XCTAssertTrue(session.runtime.applyListOps("items", [.update(key: 36, record: cell(36, head: true))]))
        _ = session.layout(in: size)
        XCTAssertEqual(rows.sectionRows, [36])
        XCTAssertEqual(anchor.frame.minY, 594)
        XCTAssertEqual(anchor.frame.minY - scroll.scrollOffset.y, -7)
        XCTAssertLessThan(rows.children.count, items.count)
    }

    func testPaintOnlyPatchDoesNotPinTheNextGridEditToAnOldViewport() throws {
        let (rt, engine) = try runtime("""
        state items = []
        state columns = 4
        ScrollView {
            LazyGrid(columns: columns, spacing: 8, rowSpacing: 12) {
                for item in items key item.id {
                    VStack { VStack { Rect().frame(height: item.h).opacity(item.head ? 0.5 : 1) } }
                }
            }
        }
        """, items: (0..<120).map { cell($0) })
        let rows = try forEach(rt)
        let scroll = try XCTUnwrap(rows.layoutParent?.layoutParent)
        let size = CGSize(width: 320, height: 480)
        scroll.scrollOffset.y = rows.rowOffsets[20] + 7
        XCTAssertTrue(rt.applyListOps("items", [.patch(key: 20, fields: ["head": true])]))
        XCTAssertFalse(rt.flush().needsLayout)
        scroll.scrollOffset.y = rows.rowOffsets[40] + 7
        XCTAssertTrue(rt.applyListOps("items", [.patch(key: 36, fields: ["h": 80])]))
        _ = rt.flush()
        engine.layout(rt.root, in: size)
        XCTAssertEqual(rows.rowOffsets[40], 650)
        XCTAssertEqual(rows.rowOffsets[40] - scroll.scrollOffset.y, -7)
        XCTAssertTrue(rt.applyListOps("items", [.patch(key: 20, fields: ["head": false])]))
        XCTAssertFalse(rt.flush().needsLayout)
        scroll.scrollOffset.y = rows.rowOffsets[60] + 7
        rt.set("columns", 3)
        _ = rt.flush()
        engine.layout(rt.root, in: size)
        XCTAssertEqual(rows.rowOffsets[60] - scroll.scrollOffset.y, -7)
        XCTAssertTrue(rt.applyListOps("items", [.patch(key: 36, fields: ["h": 50])]))
        _ = rt.flush()
        scroll.scrollOffset.y = 951
        engine.layout(rt.root, in: CGSize(width: 350, height: 480))
        XCTAssertEqual(scroll.scrollOffset.y, 951)
    }

    func testPaintOnlyPatchDoesNotFollowARecycledGridCell() throws {
        let (rt, engine) = try runtime("""
        state items = []
        ScrollView {
            LazyGrid(columns: 4, spacing: 8, rowSpacing: 12) {
                for item in items key item.id {
                    Rect().frame(height: item.h).background(item.head ? "#DD7722" : "#2266AA")
                }
            }
        }
        """, items: (0..<120).map { cell($0) })
        let rows = try forEach(rt)
        let scroll = try XCTUnwrap(rows.layoutParent?.layoutParent)
        let size = CGSize(width: 320, height: 480)
        rt.unrealize(rows, row: 100)
        _ = rt.flush()
        engine.layout(rt.root, in: size)
        let offset = rows.rowOffsets[40] + 7
        scroll.scrollOffset.y = offset
        let first = try XCTUnwrap(rows.lazyRows?[40])
        XCTAssertTrue(rt.applyListOps("items", [.patch(key: 40, fields: ["head": true])]))
        XCTAssertFalse(rt.flush().needsLayout)
        rt.unrealize(rows, row: 40)
        XCTAssertTrue(rt.realize(rows, row: 100) === first)
        rt.realize(rows, row: 40)
        _ = rt.flush()
        engine.layout(rt.root, in: size)
        XCTAssertEqual(scroll.scrollOffset.y, offset)
    }

    func testContentAndDeletionBeforePlacementPreserveTheFirstSurvivor() throws {
        let (rt, engine) = try runtime(source, items: (0..<120).map { cell($0) })
        let rows = try forEach(rt)
        let scroll = try XCTUnwrap(rows.layoutParent?.layoutParent)
        scroll.scrollOffset.y = rows.rowOffsets[40] + 7
        let survivor = try XCTUnwrap(rows.lazyRows?[44]?.layoutChildren.first)
        let y = survivor.frame.minY - scroll.scrollOffset.y
        XCTAssertTrue(rt.applyListOps("items", [.patch(key: 36, fields: ["h": 80])]))
        _ = rt.flush()
        XCTAssertTrue(rt.applyListOps("items", (40..<44).map { .remove(key: .int($0)) }))
        _ = rt.flush()
        engine.layout(rt.root, in: CGSize(width: 320, height: 480))
        XCTAssertEqual(survivor.frame.minY - scroll.scrollOffset.y, y)
    }

    func testReflowWithStickyHeadersAndKeyedEdits() throws {
        let doc = try LoomCompiler.compile(Self.adaptive)
        var items = (0..<180).map { cell($0, head: $0 % 31 == 0) }
        let rt = LoomRuntime(document: doc, initialState: ["items": .list(items)])
        let engine = LayoutEngine(measurer: FixedMeasurer())
        let rows = try forEach(rt)
        let scroll = try XCTUnwrap(rows.layoutParent?.layoutParent)
        var size = CGSize(width: 320, height: 240)
        func layout(_ runtime: LoomRuntime, _ engine: LayoutEngine) throws -> Element {
            _ = runtime.flush()
            let grid = try forEach(runtime)
            for i in items.indices where !grid.isLazyRowRealized(i) { runtime.realize(grid, row: i) }
            _ = runtime.flush()
            engine.layout(runtime.root, in: size)
            return grid
        }
        _ = try layout(rt, engine)
        var random = RelayoutFuzzTests.Generator(state: 191)
        for step in 0..<80 {
            let at = 30 + random.next(90)
            let top = rows.rowOffsets[at] + 7
            scroll.scrollOffset.y = top
            let visible = items.indices.filter {
                rows.rowOffsets[$0] + rows.rowHeights[$0] > top && rows.rowOffsets[$0] < top + size.height
                    && !(rows.sectionRows ?? []).contains($0)
            }.map { (items[$0], rows.rowOffsets[$0] - top) }
            let first = try XCTUnwrap(visible.first)
            let index = try XCTUnwrap(items.firstIndex(of: first.0))
            switch step % 5 {
            case 0: break
            case 1:
                let new = cell(200 + step, head: step % 2 == 0)
                items.insert(new, at: 0)
                XCTAssertTrue(rt.applyListOps("items", [.insert(at: 0, record: new)]))
            case 2:
                items.remove(at: index)
                rt.set("items", .list(items))
            case 3:
                let key = try XCTUnwrap(rt.rowKey(of: XCTUnwrap(rows.lazyRows?[index])))
                items.insert(items.remove(at: index), at: 65)
                XCTAssertTrue(rt.applyListOps("items", [.move(key: key, to: 65)]))
            default:
                items.swapAt(index, 90)
                rt.set("items", .list(items))
            }
            size.width = CGFloat(200 + random.next(350))
            _ = try layout(rt, engine)
            let fresh = LoomRuntime(document: doc, initialState: ["items": .list(items)])
            let reference = try layout(fresh, LayoutEngine(measurer: FixedMeasurer()))
            XCTAssertEqual(rows.rowOffsets, reference.rowOffsets, "step \(step)")
            XCTAssertEqual(rows.sectionRows, reference.sectionRows)
            let survivor = try XCTUnwrap(visible.first { items.contains($0.0) })
            let i = try XCTUnwrap(items.firstIndex(of: survivor.0))
            let target = min(max(0, reference.rowOffsets[i] - survivor.1), scroll.maxScrollOffset)
            XCTAssertEqual(scroll.scrollOffset.y, target, accuracy: 0.5, "step \(step)")
            XCTAssertEqual(rows.lazyRows?.compactMap { $0 }.compactMap { rt.rowKey(of: $0) },
                           reference.lazyRows?.compactMap { $0 }.compactMap { fresh.rowKey(of: $0) })
        }
    }

    func testLargeGridLiveReflow() throws {
        let doc = try LoomCompiler.compile(Self.adaptive)
        let items = (0..<50_000).map { cell($0) }
        let rt = LoomRuntime(document: doc, initialState: ["items": .list(items)], trust: .app)
        let engine = LayoutEngine(measurer: FixedMeasurer())
        let grid = try forEach(rt)
        let scroll = try XCTUnwrap(grid.layoutParent?.layoutParent)
        var size = CGSize(width: 320, height: 480)
        engine.layout(rt.root, in: size)
        engine.visibleResizeOnly = true
        var times = [UInt64]()
        var maxError: CGFloat = 0
        var peak = 0
        var realized = 0
        var random = RelayoutFuzzTests.Generator(state: 191)
        for _ in 0..<1_000 {
            let columns = try XCTUnwrap(grid.gridGeometry).columns
            let first = 25_000 / columns * columns
            scroll.scrollOffset.y = grid.rowOffsets[first] + 9
            let window = first..<(first + 120)
            for row in grid.children {
                if let i = row.locals.last?.asInt, !window.contains(i) { rt.unrealize(grid, row: i) }
            }
            for i in window where !grid.isLazyRowRealized(i) { rt.realize(grid, row: i); realized += 1 }
            _ = rt.flush()
            engine.layout(rt.root, in: size)
            size.width = size.width < 450 ? CGFloat(460 + random.next(160)) : CGFloat(210 + random.next(210))
            let start = DispatchTime.now().uptimeNanoseconds
            engine.layout(rt.root, in: size)
            times.append(DispatchTime.now().uptimeNanoseconds - start)
            maxError = max(maxError, abs(grid.rowOffsets[first] - scroll.scrollOffset.y + 9))
            peak = max(peak, grid.children.count)
            let keys = grid.children.compactMap { rt.rowKey(of: $0)?.asInt }
            XCTAssertEqual(Set(keys).count, grid.children.count)
        }
        print("LazyGrid p95 ns \(times.sorted()[949]), error \(maxError), peak cells \(peak), realized \(realized)")
        XCTAssertLessThanOrEqual(maxError, 0.5)
        XCTAssertLessThanOrEqual(peak, 120)
    }

    func testDeletedViewportClampsAndExplicitScrollWins() throws {
        var items = (0..<120).map { cell($0) }
        let (rt, engine) = try runtime(Self.adaptive, items: items)
        let grid = try forEach(rt)
        let scroll = try XCTUnwrap(grid.layoutParent?.layoutParent)
        let size = CGSize(width: 320, height: 140)
        engine.layout(rt.root, in: size)
        scroll.scrollOffset.y = grid.rowOffsets[35] + 8
        items.removeSubrange(35..<65)
        rt.set("items", .list(items))
        _ = rt.flush()
        engine.layout(rt.root, in: CGSize(width: 200, height: 140))
        XCTAssertEqual(scroll.scrollOffset.y, grid.rowOffsets[35] + 8)
        items.insert(cell(999), at: 0)
        rt.set("items", .list(items))
        _ = rt.flush()
        scroll.scrollOffset.y = 25
        engine.layout(rt.root, in: size)
        XCTAssertEqual(scroll.scrollOffset.y, 25)
        scroll.scrollOffset.y = scroll.maxScrollOffset
        rt.set("items", .list(Array(items.prefix(30))))
        _ = rt.flush()
        engine.layout(rt.root, in: size)
        XCTAssertEqual(scroll.scrollOffset.y, scroll.maxScrollOffset)
        rt.set("items", .list([]))
        _ = rt.flush()
        engine.layout(rt.root, in: size)
        XCTAssertEqual(scroll.scrollOffset.y, 0)
    }

    func testSectionedGridFlingSkipsFillGridWalksAfterFirstHeader() throws {
        let itemsPerSection = 50
        var items: [Value] = []
        for i in 0..<1_000 {
            items.append(cell(i, h: 120, head: i % itemsPerSection == 0))
        }
        let rt = LoomRuntime(document: try LoomCompiler.compile(source))
        rt.set("items", .list(items))
        _ = rt.flush()
        let grid = try forEach(rt)
        let engine = LayoutEngine(measurer: FixedMeasurer())
        let size = CGSize(width: 320, height: 480)

        for i in 0..<12 { rt.realize(grid, row: i) }
        _ = rt.flush()
        engine.layout(rt.root, in: size)
        let walksAfterFirstSection = engine.listWalks

        for section in 1...10 {
            let sectionHeaderIndex = section * itemsPerSection
            for i in sectionHeaderIndex..<(sectionHeaderIndex + 8) { rt.realize(grid, row: i) }
            _ = rt.flush()
            engine.layout(rt.root, in: size)
        }
        XCTAssertEqual(engine.listWalks, walksAfterFirstSection)
        XCTAssertEqual(grid.gridCellRect(50)?.height, 24)
        XCTAssertEqual(grid.gridCellRect(500)?.height, 24)
        XCTAssertEqual(grid.gridCellRect(501)?.height, 120)
    }
}
